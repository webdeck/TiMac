//
//  TIPILocalServer.swift
//  TI994A
//
//  The built-in TIPI: runs TIPI's own services from the bundled runtime (Resources/TIPI,
//  made by tools/build-tipi-runtime.sh) as sandboxed child processes on 127.0.0.1, in place
//  of a Raspberry Pi. TIPIDSR connects to it like any other TIPI. See docs/tipi.md.
//

import Foundation

final class TIPILocalServer {
    static let shared = TIPILocalServer()

    /// The bundled runtime, or nil when this build doesn't include it (or can't run it: arm64 only).
    static let runtimeURL: URL? = {
        #if arch(arm64)
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("TIPI"),
              FileManager.default.isExecutableFile(atPath: url.appendingPathComponent("python/bin/python3").path) else {
            return nil
        }
        return url
        #else
        return nil
        #endif
    }()
    static var isAvailable: Bool { runtimeURL != nil }

    /// TIPI's service (websocket on 9901), web UI (9900) and the web UI's file monitor,
    /// as emulation/local/run.sh in the TIPI repository starts them.
    private static let services: [(name: String, folder: String, script: String)] = [
        ("tipi", "services", "TipiService.py"),
        ("tipiweb", "htdocs", "route.py"),
        ("tipimon", "htdocs", "tipi_monitor.py"),
    ]

    private let queue = DispatchQueue(label: "TIPILocalServer")
    private var processes: [String: Process] = [:]
    private var home: URL?
    private var flagTimer: DispatchSourceTimer?
    private let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("tipi")

    /// Starts or stops the services to match Settings (TIPI on, built-in). `restart` restarts
    /// running services, after the folder changes.
    func update(restart: Bool = false) {
        let wanted = SettingsModel.getTIPIEnabled() && SettingsModel.getTIPIBuiltIn() && Self.isAvailable
        queue.async {
            if !wanted || restart {
                self.stopAll()
            }
            if wanted && self.home == nil {
                self.startAll()
            }
        }
    }

    /// Stops the services and waits for them, at quit.
    func stop() {
        queue.sync { stopAll() }
    }

    // MARK: on the queue

    private func startAll() {
        guard let runtime = Self.runtimeURL, let home = SettingsModel.getTIPIFolderURL() else { return }
        do {
            try prepare(home: home, runtime: runtime)
        } catch {
            print("TIPILocalServer: Unable to prepare \(home.path): \(error.localizedDescription)")
            return
        }
        self.home = home
        for service in Self.services {
            launch(service, home: home, runtime: runtime)
        }
        startFlagTimer()
    }

    private func stopAll() {
        flagTimer?.cancel()
        flagTimer = nil
        home = nil
        let running = Array(processes.values)
        processes.removeAll()
        end(running)
    }

    /// Terminates the processes and waits up to a second for each, then kills it.
    private func end(_ running: [Process]) {
        for process in running where process.isRunning {
            process.terminate()
        }
        for process in running {
            // Not waitUntilExit, which spins the run loop
            for _ in 0..<20 where process.isRunning {
                usleep(50_000)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }

    /// What tipiboot.sh does on a Pi, and run.sh locally: the folders, a UUID, emulation mode,
    /// and TIPICFG and friends in tipi_disk without replacing the user's copies.
    private func prepare(home: URL, runtime: URL) throws {
        let fm = FileManager.default
        for folder in ["tipi_disk", "log", ".tipivars", "web-tmp"] {
            try fm.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try fm.createDirectory(at: tmpURL, withIntermediateDirectories: true)
        let uuid = home.appendingPathComponent("tipi.uuid")
        if ((try? Data(contentsOf: uuid))?.isEmpty ?? true) {
            try (UUID().uuidString.lowercased() + "\n").write(to: uuid, atomically: true, encoding: .utf8)
        }
        let emulation = home.appendingPathComponent(".emulation")
        if !fm.fileExists(atPath: emulation.path) {
            try "NFS_ENABLED=0\nPDF_ENABLED=0\n".write(to: emulation, atomically: true, encoding: .utf8)
        }
        let bin = runtime.appendingPathComponent("tipi/setup/bin")
        for name in (try? fm.contentsOfDirectory(atPath: bin.path)) ?? [] {
            let target = home.appendingPathComponent("tipi_disk").appendingPathComponent(name)
            if !fm.fileExists(atPath: target.path) {
                try? fm.copyItem(at: bin.appendingPathComponent(name), to: target)
            }
        }
    }

    private func launch(_ service: (name: String, folder: String, script: String), home: URL, runtime: URL) {
        let repo = runtime.appendingPathComponent("tipi")
        let python = runtime.appendingPathComponent("python/bin")
        var env = ProcessInfo.processInfo.environment
        env["TIPI_HOME"] = home.path
        env["TIPI_REPO"] = repo.path
        env["TIPI_WEBSOCK"] = repo.appendingPathComponent("htdocs").path
        env["TIPI_NO_PDF"] = "true"
        env["TIPI_BIND_LOCAL"] = "1"
        env["TIPI_NO_PI"] = "1"                 // PI.REBOOT and PI.UPGRADE restart the service
        env["TIPI_TMP"] = tmpURL.path
        env["TIPI_XDT99"] = runtime.appendingPathComponent("xdt99").path
        env["PYTHONDONTWRITEBYTECODE"] = "1"    // the app bundle is read-only
        env["PYTHONUNBUFFERED"] = "1"
        env["PATH"] = [python.path, runtime.appendingPathComponent("xdt99").path, "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
            .joined(separator: ":")
        if service.name == "tipiweb" {
            env["TMPDIR"] = home.appendingPathComponent("web-tmp").path
        }

        let process = Process()
        process.executableURL = python.appendingPathComponent("python3")
        // launch.py (tools/tipi-launch.py) ends the script if the app goes away without stopping it
        process.arguments = [repo.appendingPathComponent("launch.py").path, service.script]
        process.currentDirectoryURL = repo.appendingPathComponent(service.folder)
        process.environment = env
        let logURL = home.appendingPathComponent("log/\(service.name).out")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        if let log = try? FileHandle(forWritingTo: logURL) {
            log.seekToEndOfFile()
            process.standardOutput = log
            process.standardError = log
        }
        // TIPI's service exits on RESET from the TI and to restart; keep it running, as systemd does
        process.terminationHandler = { [weak self] ended in
            print("TIPILocalServer: \(service.name) exited with status \(ended.terminationStatus); see \(logURL.path)")
            self?.queue.asyncAfter(deadline: .now() + 1) {
                guard let self = self, self.processes[service.name] === ended, let home = self.home else { return }
                self.launch(service, home: home, runtime: runtime)
            }
        }
        do {
            try process.run()
            processes[service.name] = process
        } catch {
            print("TIPILocalServer: Unable to start \(service.name): \(error.localizedDescription)")
        }
    }

    /// Stands in for TipiSuper.py: the web UI asks for a service restart, a backup or a restore
    /// with a flag file and waits for it to go; the Pi-only requests are dropped.
    private func startFlagTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            let fm = FileManager.default
            let restart = self.tmpURL.appendingPathComponent("tipi_restart")
            if fm.fileExists(atPath: restart.path) {
                self.processes["tipi"]?.terminate()    // relaunched by its termination handler
                try? fm.removeItem(at: restart)
            }
            let backup = self.tmpURL.appendingPathComponent("tipi_backup")
            if fm.fileExists(atPath: backup.path) {
                self.backup()
                try? fm.removeItem(at: backup)    // last: the web UI shows "in progress" until then
            }
            let restore = self.tmpURL.appendingPathComponent("tipi_restore")
            if let archive = try? String(contentsOf: restore, encoding: .utf8) {
                self.restore(archive.trimmingCharacters(in: .whitespacesAndNewlines))
                try? fm.removeItem(at: restore)
            }
            for request in ["tipihalt", "tipireboot", "tipiupgrade", "tz", "wificonfig"] {
                try? fm.removeItem(at: self.tmpURL.appendingPathComponent(request))
            }
        }
        timer.resume()
        flagTimer = timer
    }

    /// Runs /usr/bin/tar in the TIPI folder; true when it succeeds. Output goes to log/backup.out.
    @discardableResult
    private func tar(_ arguments: [String], home: URL, output: FileHandle? = nil) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = arguments
        process.currentDirectoryURL = home
        let log = try? FileHandle(forWritingTo: home.appendingPathComponent("log/backup.out"))
        log?.seekToEndOfFile()
        process.standardOutput = output ?? log
        process.standardError = log
        do {
            try process.run()
        } catch {
            print("TIPILocalServer: Unable to run tar: \(error.localizedDescription)")
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// setup/backup.sh: tipi-backup-<time>.tar.gz in the TIPI folder, which the web UI lists.
    private func backup() {
        guard let home = home else { return }
        let fm = FileManager.default
        FileManager.default.createFile(atPath: home.appendingPathComponent("log/backup.out").path, contents: nil)
        let items = ["pdf_share", "tipi_disk", ".tipivars", "tipi.config", "tipi.uuid", ".emulation"]
            .filter { fm.fileExists(atPath: home.appendingPathComponent($0).path) }
        // As `date -Isecond | sed 's/://g'`: the web UI reads the time back from the name
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HHmmssZ"
        let archive = "tipi-backup-\(formatter.string(from: Date())).tar.gz"
        tar(["-czf", archive, "--exclude", "tipi_disk/TIPICF?", "--exclude", "tipi_disk/NET", "--one-file-system"] + items,
            home: home)
    }

    /// setup/restore.sh: extracts a backup over the TIPI folder with the service and the file
    /// monitor stopped, and leaves the result in restore_state for the web UI.
    private func restore(_ archive: String) {
        guard let home = home else { return }
        let state = tmpURL.appendingPathComponent("restore_state")
        let url = URL(fileURLWithPath: archive)
        // Only a backup in the TIPI folder, as the web UI offers
        guard url.deletingLastPathComponent().standardizedFileURL.path == home.standardizedFileURL.path,
              FileManager.default.fileExists(atPath: url.path) else {
            try? "invalid tipi archive\n".write(to: state, atomically: true, encoding: .utf8)
            return
        }
        // To a file, not a pipe: a large listing would fill the pipe while tar is waited for
        let listURL = tmpURL.appendingPathComponent("restore_list")
        FileManager.default.createFile(atPath: listURL.path, contents: nil)
        tar(["-tzf", url.path], home: home, output: try? FileHandle(forWritingTo: listURL))
        let listing = (try? String(contentsOf: listURL, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: listURL)
        guard listing.split(separator: "\n").contains(where: { $0 == "tipi_disk/" || $0 == "tipi_disk" }) else {
            try? "invalid tipi archive\n".write(to: state, atomically: true, encoding: .utf8)
            return
        }
        // Relaunched by their termination handlers, which run on this queue once the restore is done
        end(["tipi", "tipimon"].compactMap { processes[$0] })
        let ok = tar(["-xzf", url.path], home: home)
        try? (ok ? "completed\n" : "invalid tipi archive\n").write(to: state, atomically: true, encoding: .utf8)
    }
}

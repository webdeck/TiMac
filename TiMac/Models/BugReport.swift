//
//  BugReport.swift
//  TiMac
//
//  Help > Report a Bug…: one .zip with what's needed to investigate (the user's description, the
//  Mac and app versions, settings, a saved state, the screen, recent output, the disk command log,
//  crash reports,
//  and the loaded media's names and SHA-1s, never their contents), then a prefilled GitHub issue.
//  See docs/bug-reports.md.
//

import AppKit
import CryptoKit


/// The app's recent stdout and stderr (every `print`), for bug reports. `start()` points both at
/// pipes; a thread per pipe passes the output on to where it went before and keeps the last lines.
final class LogRing: @unchecked Sendable {
    static let shared = LogRing()
    static let capacity = 2000

    private let lock = NSLock()
    private var lines: [String] = []

    func start() {
        // A pipe makes stdout block-buffered: flush each line, so stdout and stderr stay in order
        setvbuf(stdout, nil, _IOLBF, 0)
        for fd in [STDOUT_FILENO, STDERR_FILENO] {
            var ends: [Int32] = [0, 0]
            let original = dup(fd)
            guard original >= 0, pipe(&ends) == 0 else { continue }
            dup2(ends[1], fd)
            close(ends[1])
            let reader = ends[0]
            let thread = Thread { [self] in
                let time = DateFormatter()
                time.dateFormat = "HH:mm:ss.SSS"
                var buffer = [UInt8](repeating: 0, count: 4096)
                var partial = ""
                while true {
                    let count = read(reader, &buffer, buffer.count)
                    if (count < 0 && errno == EINTR) {
                        continue
                    }
                    guard count > 0 else { break }
                    _ = buffer.withUnsafeBytes { write(original, $0.baseAddress, count) }
                    partial += String(decoding: buffer[0..<count], as: UTF8.self)
                    var complete = partial.split(separator: "\n", omittingEmptySubsequences: false)
                    partial = String(complete.removeLast())
                    let stamp = time.string(from: Date())
                    append(complete.map { "\(stamp) \($0)" })
                }
            }
            thread.name = "LogRing"
            thread.start()
        }
    }

    private func append(_ newLines: [String]) {
        lock.lock()
        defer { lock.unlock() }
        lines += newLines
        if (lines.count > Self.capacity + Self.capacity / 4) {
            lines.removeFirst(lines.count - Self.capacity)
        }
    }

    func text() -> String {
        lock.lock()
        defer { lock.unlock() }
        return lines.suffix(Self.capacity).joined(separator: "\n") + "\n"
    }
}


@MainActor
enum BugReport {
    struct Description {
        var happened = ""
        var steps = ""
        var expected = ""
    }

    /// Typed text must be at least this long, so a report says something
    static let minimumLength = 20

    static let newIssueURL = AboutView.sourceURL.appendingPathComponent("issues/new")

    static var defaultFileName: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "TiMac-bug-\(formatter.string(from: Date())).zip"
    }

    /// Asks where to save the report, writes it, then opens a prefilled GitHub issue.
    /// `done` gets true once it's saved. The CPU must be paused to include the saved state.
    static func saveWithPanel(_ description: Description, includeState: Bool, done: @escaping (Bool) -> Void) {
        let panel = NSSavePanel()
        panel.title = "Save Bug Report"
        panel.prompt = "Save"
        panel.nameFieldStringValue = defaultFileName
        panel.allowedContentTypes = [.zip]
        guard let url = Automation.run(panel).first else {
            done(false)
            return
        }

        // What needs the main thread; hashing media and zipping go on in the background
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
        let report: String
        do {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            report = try gather(description, includeState: includeState, into: folder)
        } catch {
            fail(url, error)
            done(false)
            return
        }
        let media = mediaBookmarks()

        Task.detached {
            do {
                let mediaText = media.map { mediaLine($0.slot, $0.bookmark) }.joined(separator: "\n")
                let full = report + "\n## Media\n\n| Slot | File | Size | SHA-1 |\n|---|---|---|---|\n" + mediaText + "\n"
                try redact(full).write(to: folder.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
                try zip(folder, to: url)
                try? FileManager.default.removeItem(at: folder)
                await MainActor.run {
                    Automation.report("Saved bug report \(url.lastPathComponent)")
                    openIssue(description, report: report, fileName: url.lastPathComponent)
                    done(true)
                }
            } catch {
                await MainActor.run {
                    fail(url, error)
                    done(false)
                }
            }
        }
    }

    private static func fail(_ url: URL, _ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Unable to save the bug report"
        alert.informativeText = "\(url.lastPathComponent): \(error.localizedDescription)"
        Automation.show(alert)
    }

    /// Writes every file but report.md into `folder`, and returns report.md without its media table
    private static func gather(_ description: Description, includeState: Bool, into folder: URL) throws -> String {
        func write(_ text: String, _ name: String) throws {
            try redact(text).write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }

        if (includeState) {
            try EmulatorStateModel.shared.save(to: folder.appendingPathComponent("state.tistate"))
        }
        if let image = VDP.current.latestFrame(ifNewerThan: -1)?.image,
           let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try png.write(to: folder.appendingPathComponent("screen.png"))
        }
        try write(AutomationStateView.stateText(watch: nil), "emulator.txt")
        try write(LogRing.shared.text(), "log.txt")
        let diskLog = DiskCommandLog.shared.snapshot()
        if (!diskLog.isEmpty) {
            try write(diskLog.map { String(format: "%14.3f µs  %@  %@%@", $0.time / 1000, $0.source, $0.isError ? "ERROR " : "", $0.text) }
                        .joined(separator: "\n") + "\n", "disk-commands.txt")
        }
        try write(settingsText(), "settings.txt")
        try copyLogFiles(to: folder)
        try copyCrashReports(to: folder)
        return reportText(description)
    }

    /// Every stored setting, one per line. File bookmarks and paths show only that they're set, or the file's name.
    private static func settingsText() -> String {
        let domain = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "com.webdeck.TiMac") ?? [:]
        return "Settings not listed are at their defaults.\n\n" + domain.filter { !$0.key.hasPrefix("NS") }
            .sorted { $0.key < $1.key }
            .map { "\($0.key) = \(settingText($0.key, $0.value))" }
            .joined(separator: "\n") + "\n"
    }

    private static func settingText(_ key: String, _ value: Any) -> String {
        if let index = KeyboardMatrix.keyMapKeys.firstIndex(of: key), let map = KeyMap(saved: value, fortyKey: index == 1) {
            return keyMapText(map, fortyKey: index == 1)
        }
        guard !key.contains("Bookmark") else { return "set" }
        guard let data = value as? Data else { return "\(withoutLocations(value))" }
        // Breakpoints, serial connections, the thermal printer's output…
        guard let json = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed),
              let text = try? JSONSerialization.data(withJSONObject: withoutLocations(json), options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]) else {
            return "\(data.count) bytes"
        }
        return String(decoding: text, as: UTF8.self)
    }

    private static func withoutLocations(_ json: Any) -> Any {
        if let object = json as? [String: Any] {
            return Dictionary(uniqueKeysWithValues: object.map { key, value in
                (key, key.localizedCaseInsensitiveContains("bookmark") ? "set" : withoutLocations(value))
            })
        }
        if let array = json as? [Any] { return array.map(withoutLocations) }
        if let string = json as? String, string.hasPrefix("/") { return URL(fileURLWithPath: string).lastPathComponent }
        return json
    }

    /// The Mac keys that differ from the built-in map
    private static func keyMapText(_ map: KeyMap, fortyKey: Bool) -> String {
        let layout = TIKeyboardLayout(fortyKey: fortyKey)
        let standard = KeyboardMatrix.defaultKeyMap(fortyKey: fortyKey).keys
        return Set(map.keys.keys).union(standard.keys).filter { map.keys[$0] != standard[$0] }
            .sorted { $0.rawValue < $1.rawValue }
            .map { "\(KeyRecorder.name($0.rawValue)) = \(map.keys[$0].map(layout.name) ?? "nothing")" }
            .joined(separator: ", ")
    }

    /// The last 64 KB of each swift-log file (~/Library/Logs in the container) written since this launch
    private static func copyLogFiles(to folder: URL) throws {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        let launched = Date(timeIntervalSinceNow: -ProcessInfo.processInfo.systemUptime + CartridgeModel.launchUptime)
        let files = ((try? FileManager.default.contentsOfDirectory(at: logs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { !$0.hasDirectoryPath && ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >= launched }
        guard !files.isEmpty else { return }
        let destination = folder.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for file in files {
            guard let data = try? Data(contentsOf: file) else { continue }
            try redact(String(decoding: data.suffix(65536), as: UTF8.self))
                .write(to: destination.appendingPathComponent(file.lastPathComponent), atomically: true, encoding: .utf8)
        }
    }

    private static func reportText(_ description: Description) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let roms = BIOSStore.ROMSet.allCases.map {
            "\($0.zipName) \(BIOSStore.shared.isAvailable($0) ? "found" : "missing")"
        }.joined(separator: ", ")
        let cpu = TMS9900CPU.shared
        return """
            # TiMac bug report

            ## What happened

            \(description.happened)

            ## Steps to reproduce

            \(description.steps)

            ## What was expected

            \(description.expected.isEmpty ? "(not given)" : description.expected)

            ## System

            - TiMac \(version)
            - macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
            - \(sysctl("hw.model")), \(sysctl("machdep.cpu.brand_string")), \(arch)\(isTranslated ? " (Rosetta)" : "")

            ## Emulator

            - Console: \(Console.current.title)
            - VDP: \(VDP.currentType.title)
            - Cartridge: \(CartridgeModel.shared.loadedModuleName ?? "none")
            - PC >\(String(format: "%04X", cpu.pc)), turbo \(cpu.turboMode), speed \(SettingsModel.getCPUSpeed().title)
            - ROM sets: \(roms)

            """
    }

    private static var isTranslated: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &value, &size, nil, 0) == 0 && value == 1
    }

    private static func sysctl(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "?" }
        return String(cString: bytes)
    }

    private static func mediaBookmarks() -> [(slot: String, bookmark: Data)] {
        EmulatorStateModel.mediaKeys.compactMap { key in
            UserDefaults.standard.data(forKey: key).map { (slotName(key), $0) }
        }
    }
    /// The newest 5 crash reports macOS wrote for this app. It moves the ones sent to Apple to Retired.
    /// The sandbox lets the app read this folder through an exception in TiMac.entitlements.
    private static func copyCrashReports(to folder: URL) throws {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return }
        let reports = URL(fileURLWithPath: String(cString: home)).appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
        let files = [reports, reports.appendingPathComponent("Retired", isDirectory: true)]
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.lastPathComponent.hasPrefix("TiMac-") && $0.pathExtension == "ips" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }  // the name holds the date
        // The first line is a JSON header. Its bundle ID tells TiMac from the test build
        let texts = Array(files.lazy.compactMap { file -> (name: String, text: String)? in
            guard let text = try? String(contentsOf: file, encoding: .utf8), let header = text.split(separator: "\n").first,
                  let json = try? JSONSerialization.jsonObject(with: Data(header.utf8)) as? [String: Any],
                  json["bundleID"] as? String == Bundle.main.bundleIdentifier else { return nil }
            return (file.lastPathComponent, text)
        }.prefix(5))
        guard !texts.isEmpty else { return }
        let destination = folder.appendingPathComponent("crashes", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for (name, text) in texts {
            // JSON may write / as \/, which would hide the home folder from redact
            try redact(text.replacingOccurrences(of: "\\/", with: "/"))
                .write(to: destination.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }

    private static func slotName(_ key: String) -> String {
        if (key == "loadedModuleBookmark") {
            return "Cartridge"
        }
        if (key == DiskDrivesModel.cfBookmarkKey) {
            return "CF card"
        }
        for (prefix, name) in [("HFDCFloppyBookmark", "Floppy "), ("HFDCHardDiskBookmark", "Hard disk "), ("CassetteBookmark", "Cassette CS"), ("SCSIBookmark", "SCSI ID ")]
            where key.hasPrefix(prefix) {
            return name + key.dropFirst(prefix.count)
        }
        return key
    }

    /// One media table row: the file's name, size and SHA-1, read in 1 MB pieces
    nonisolated private static func mediaLine(_ slot: String, _ bookmark: Data) -> String {
        EmulatorStateModel.withMediaURL(bookmark) { url -> String in
            let name = url.lastPathComponent
            guard let handle = try? FileHandle(forReadingFrom: url) else {
                return "| \(slot) | \(name) | | unreadable |"
            }
            defer { try? handle.close() }
            var hash = Insecure.SHA1()
            var size = 0
            while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                hash.update(data: chunk)
                size += chunk.count
            }
            let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
            return "| \(slot) | \(name) | \(size) | \(digest) |"
        } ?? "| \(slot) | (can't find the file) | | |"
    }

    /// Zips `folder` with the system's own zip (a coordinated read "for uploading")
    nonisolated private static func zip(_ folder: URL, to url: URL) throws {
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinatorError) { zipped in
            do {
                try? FileManager.default.removeItem(at: url)
                try FileManager.default.copyItem(at: zipped, to: url)
            } catch {
                copyError = error
            }
        }
        if let error = coordinatorError ?? copyError {
            throw error
        }
    }

    /// Replaces the home folder (and the sandbox container's) with ~, so a public issue doesn't show the user's name
    nonisolated private static func redact(_ text: String) -> String {
        var homes = [NSHomeDirectory()]
        if let home = getpwuid(getuid())?.pointee.pw_dir {
            homes.append(String(cString: home))
        }
        return homes.reduce(text) { $0.replacingOccurrences(of: $1, with: "~") }
    }

    /// Opens GitHub's new-issue page with the description and system summary filled in
    private static func openIssue(_ description: Description, report: String, fileName: String) {
        let firstLine = description.happened.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Bug"
        // shortcut: GitHub rejects very long URLs, so the body is cut at 6000 characters; the zip has it all
        let body = String(redact(report).prefix(6000))
            + "\n\n**Attach the bug report:** drag \(fileName) into this box. It holds a saved state, the screen, settings and logs.\n"
        var components = URLComponents(url: newIssueURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "title", value: String(firstLine.prefix(80))),
                                 URLQueryItem(name: "body", value: body)]
        if let url = components.url {
            NSWorkspace.shared.open(url)
        }
    }
}

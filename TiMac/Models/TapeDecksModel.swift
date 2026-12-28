//
//  TapeDecksModel.swift
//  TiMac
//
//  The tapes in the cassette decks: chosen from the Tapes menu, remembered with
//  security-scoped bookmarks, restored at launch, and written back when a recording stops.
//

import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers


@MainActor
@Observable
final class TapeDecksModel {
    static let shared = TapeDecksModel()
    static let deckNames = ["CS1", "CS2"]
    /// MAME's tape steps (ui/tapectrl.cpp)
    static let skipSeconds = 30.0

    /// What the menus show; `refresh()` changes it only when a whole second or the state changes
    struct Deck: Equatable {
        var name: String? = nil
        var isReadOnly = false
        var transport = TapeTransport.stopped
        var isMotorOn = false
        var position = 0
        var length = 0

        var isMoving: Bool { return name != nil && transport != .stopped && isMotorOn }

        /// "Playing — 0:42 / 1:45"
        var statusText: String {
            guard name != nil else { return "No tape" }
            let state: String
            switch (transport) {
            case .stopped: state = "Stopped"
            case .play:    state = isMotorOn ? "Playing" : "Play (motor off)"
            case .record:  state = isMotorOn ? "Recording" : "Record (motor off)"
            }
            return "\(state) — \(Self.time(position)) / \(Self.time(length))"
        }

        static func time(_ seconds: Int) -> String {
            return String(format: "%d:%02d", seconds / 60, seconds % 60)
        }
    }

    private(set) var decks = [Deck(), Deck()]

    @ObservationIgnored private var urls: [URL?] = [nil, nil]
    @ObservationIgnored private let writeQueue = DispatchQueue(label: "com.webdeck.TiMac.tape-writer", qos: .utility)
    @ObservationIgnored private var port: CassettePort { return CassettePort.shared }

    private static func bookmarkKey(_ index: Int) -> String { return "CassetteBookmark\(index + 1)" }
    private static let wavType = UTType(filenameExtension: "wav") ?? .wav


    private init() {
        // Write back recordings when the app quits
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                TapeDecksModel.shared.flushAll()
            }
        }

        insertFromBookmarks()
    }

    /// Inserts the tapes the settings' bookmarks name; one that can't be read is forgotten.
    private func insertFromBookmarks() {
        for index in 0..<CassettePort.driveCount {
            if let url = Self.resolveBookmark(key: Self.bookmarkKey(index)) {
                if (!insertTape(index, url: url, showErrors: false)) {
                    UserDefaults.standard.removeObject(forKey: Self.bookmarkKey(index))
                }
            }
        }
    }

    /// Replaces both tapes with the ones the settings name, after a saved state replaced them.
    func reloadFromDefaults() {
        let defaults = UserDefaults.standard
        let bookmarks = (0..<CassettePort.driveCount).map { defaults.data(forKey: Self.bookmarkKey($0)) }
        // Ejecting forgets each deck's bookmark, so they're put back after
        for index in 0..<CassettePort.driveCount {
            eject(index)
            defaults.set(bookmarks[index], forKey: Self.bookmarkKey(index))
        }
        insertFromBookmarks()
    }

    private static func resolveBookmark(key: String) -> URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: key) else {
            return nil
        }
        var isStale = false
        return try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    private static func saveBookmark(_ url: URL, key: String) {
        if let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: key)
        } else {
            print("TapeDecksModel: Unable to create bookmark for \(url.path); it won't be restored at launch")
        }
    }

    private static func showError(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        Automation.show(alert)
    }


    // MARK: State

    /// Called on every display-link tick: updates `decks` and starts the write-back of a
    /// recording that stopped.
    func refresh() {
        let now = port.now
        for index in 0..<CassettePort.driveCount {
            let drive = port.drives[index]
            let status = drive.status(now: now)
            var deck = decks[index]
            deck.transport = status.transport
            deck.isMotorOn = status.isMotorOn
            deck.position = Int(status.position)
            deck.length = Int(status.length.rounded(.up))
            if (deck != decks[index]) {
                decks[index] = deck
            }
            if (drive.needsSave) {
                save(index)
            }
        }
    }

    /// The tape's exact position and length, for the slider
    func position(_ index: Int) -> (position: Double, length: Double) {
        let status = port.drives[index].status(now: port.now)
        return (status.position, status.length)
    }

    func url(_ index: Int) -> URL? { return urls[index] }


    // MARK: Inserting and ejecting

    func chooseTape(_ index: Int) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Insert Tape in \(Self.deckNames[index])"
        panel.prompt = "Insert"
        panel.allowedContentTypes = index == 0 ? [Self.wavType, .zip] : [Self.wavType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard let url = Automation.run(panel).first else {
            return
        }
        insertTape(index, url: url, showErrors: true)
    }

    /// Creates an empty .wav (MAME's blank tape: 44.1 kHz, mono, 16-bit) and inserts it.
    func insertBlankTape(_ index: Int) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "Insert Blank Tape in \(Self.deckNames[index])"
        panel.prompt = "Insert"
        panel.nameFieldStringValue = "Untitled.wav"
        panel.allowedContentTypes = [Self.wavType]
        guard let url = Automation.run(panel).first else {
            return
        }
        do {
            try WAVFile.encode(.blank).write(to: url)
        } catch {
            Self.showError("Unable to create \(url.lastPathComponent)", error.localizedDescription)
            return
        }
        insertTape(index, url: url, showErrors: true)
    }

    /// Reads the tape and puts it in the deck at the CPU's next instruction boundary. A blank
    /// Every tape starts stopped and rewound, as in a real deck: GROM's power-up code turns both
    /// motors on, so a tape in Play or Record would run (or erase itself) from the title screen.
    /// Press Play or Record when the TI asks.
    /// A file already in the other deck is ejected from it first.
    @discardableResult
    func insertTape(_ index: Int, url: URL, showErrors: Bool) -> Bool {
        guard Self.canInsert(url, in: index) else {
            if (showErrors) {
                Self.showError("Unable to insert tape", "\(url.lastPathComponent): \(Self.deckNames[index]) can only record, and a zipped tape is read-only.")
            }
            return false
        }
        for other in 0..<CassettePort.driveCount where other != index && urls[other]?.standardizedFileURL == url.standardizedFileURL {
            // Ejected here and now, so its recording is on disk before the read below
            let drive = port.drives[other]
            let port = self.port
            if let unsaved = TMS9900CPU.shared.synchronized({ drive.eject(now: port.cycles) }) {
                writeQueue.sync { Self.write(unsaved, to: url) }
            }
            writeQueue.async { url.stopAccessingSecurityScopedResource() }
            urls[other] = nil
            decks[other] = Deck()
            UserDefaults.standard.removeObject(forKey: Self.bookmarkKey(other))
        }
        let accessing = url.startAccessingSecurityScopedResource()
        let tape: TapeWaveform
        do {
            tape = try Self.readTape(url)
        } catch {
            if (accessing) {
                url.stopAccessingSecurityScopedResource()
            }
            if (showErrors) {
                Self.showError("Unable to insert tape", "\(url.lastPathComponent): \(error.localizedDescription)")
            } else {
                print("TapeDecksModel: Unable to restore \(url.lastPathComponent): \(error.localizedDescription)")
            }
            return false
        }
        // A recording can't be written back into a zip
        let readOnly = Self.isZip(url) || !FileManager.default.isWritableFile(atPath: url.path)

        let oldURL = urls[index]
        let drive = port.drives[index]
        let port = self.port
        let queue = writeQueue
        TMS9900CPU.shared.performAtInstructionBoundary {
            if let unsaved = drive.eject(now: port.cycles), let oldURL = oldURL {
                queue.async { Self.write(unsaved, to: oldURL) }
            }
            drive.insert(tape, transport: .stopped, readOnly: readOnly, now: port.cycles)
            if let oldURL = oldURL, oldURL != url {
                queue.async { oldURL.stopAccessingSecurityScopedResource() }
            }
        }

        urls[index] = url
        decks[index].name = url.lastPathComponent + (readOnly ? " (read-only)" : "")
        decks[index].isReadOnly = readOnly
        Self.saveBookmark(url, key: Self.bookmarkKey(index))
        if (showErrors) {
            RecentFiles.shared.note(url, kind: .tape)
        }
        refresh()
        return true
    }

    func eject(_ index: Int) {
        guard let url = urls[index] else {
            return
        }
        let drive = port.drives[index]
        let port = self.port
        let queue = writeQueue
        TMS9900CPU.shared.performAtInstructionBoundary {
            let unsaved = drive.eject(now: port.cycles)
            queue.async {
                if let unsaved = unsaved {
                    Self.write(unsaved, to: url)
                }
                url.stopAccessingSecurityScopedResource()
            }
        }
        urls[index] = nil
        decks[index] = Deck()
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey(index))
    }

    /// A .wav or .zip handed to the app (Finder, `open -a TiMac tape.wav`): asks which deck gets it (a .zip: CS1 only).
    /// Under automation it goes to CS1, or a .wav to CS2 when CS1 is full.
    func openTapeURL(_ url: URL) {
        NSApp.performWhenNoModal { [self] in
            let count = Self.canInsert(url, in: 1) ? 2 : 1
            let contents = decks.prefix(count).enumerated()
                .map { "\(Self.deckNames[$0.offset]): \($0.element.name ?? "empty")" }
                .joined(separator: "\n")
            guard let index = DiskDrivesModel.askDrive(message: "Insert \(url.lastPathComponent)?",
                                                       detail: contents + (count == 2 ? "\n\nCS2 can only record." : ""),
                                                       drives: Array(Self.deckNames.prefix(count)),
                                                       noDefault: true,
                                                       automationChoice: decks[0].name == nil ? 0 : count - 1) else {
                return
            }
            insertTape(index, url: url, showErrors: true)
        }
    }

    static func isTape(_ url: URL) -> Bool {
        return url.isFileURL && (url.pathExtension.lowercased() == "wav" || isZip(url))
    }

    /// CS2 only records, and a zipped tape is read-only.
    static func canInsert(_ url: URL, in index: Int) -> Bool {
        return index == 0 || !isZip(url)
    }

    private static func isZip(_ url: URL) -> Bool {
        return url.pathExtension.lowercased() == "zip"
    }

    /// Reads a .wav, or the only .wav in a .zip.
    private static func readTape(_ url: URL) throws -> TapeWaveform {
        let data = try Data(contentsOf: url)
        guard isZip(url) else {
            return try WAVFile.decode(data)
        }
        let archive = try ZipArchive(data: data)
        // The Finder's zips hold a "__MACOSX/._name.wav" with each file's attributes
        let tapes = archive.entries.filter {
            let name = ($0.name as NSString).lastPathComponent.lowercased()
            return name.hasSuffix(".wav") && !name.hasPrefix("._")
        }
        guard let entry = tapes.first else {
            throw WAVFile.FormatError("The ZIP archive has no WAV file.")
        }
        guard tapes.count == 1 else {
            throw WAVFile.FormatError("The ZIP archive has \(tapes.count) WAV files. Unzip it and insert the one you want.")
        }
        return try WAVFile.decode(try archive.contents(of: entry))
    }


    // MARK: Transport

    func setTransport(_ index: Int, _ transport: TapeTransport) {
        let drive = port.drives[index]
        let port = self.port
        TMS9900CPU.shared.performAtInstructionBoundary {
            drive.setTransport(transport, now: port.cycles)
        }
        refresh()
    }

    func seek(_ index: Int, to seconds: Double, scrub: Bool = false) {
        let drive = port.drives[index]
        let port = self.port
        TMS9900CPU.shared.performAtInstructionBoundary {
            drive.seek(to: seconds, now: port.cycles)
        }
        if (scrub) {
            port.scrub(index, at: seconds)
        }
        refresh()
    }

    func skip(_ index: Int, by seconds: Double) {
        seek(index, to: position(index).position + seconds)
    }


    // MARK: Writing back

    private func save(_ index: Int) {
        guard let url = urls[index] else { return }
        let drive = port.drives[index]
        let port = self.port
        let queue = writeQueue
        TMS9900CPU.shared.performAtInstructionBoundary {
            if let tape = drive.takeTapeToSave(now: port.cycles) {
                queue.async { Self.write(tape, to: url) }
            }
        }
    }

    /// Writes every recording, including one still running, before the app quits.
    func flushAll() {
        let port = self.port
        let tapes = TMS9900CPU.shared.synchronized {
            port.drives.map { $0.takeTapeToSave(now: port.cycles, force: true) }
        }
        for index in 0..<CassettePort.driveCount {
            if let tape = tapes[index], let url = urls[index] {
                writeQueue.async { Self.write(tape, to: url) }
            }
        }
        writeQueue.sync {}
    }

    nonisolated private static func write(_ tape: TapeWaveform, to url: URL) {
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: WAVFile.encode(tape))
        } catch {
            print("TapeDecksModel: Unable to write \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}

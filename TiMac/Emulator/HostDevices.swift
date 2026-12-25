//
//  HostDevices.swift
//  TiMac
//

import AppKit

/// Classic99's CLIP and CLOCK devices (its manual, 5.3.2 and 5.3.3): the Mac clipboard as a DISPLAY
/// file, and the Mac's date and time. No such card exists. Its ROM is made here: each device's DSR
/// writes the device number to >5FF0, then waits for >5FF2 to read nonzero, so the CPU keeps running
/// while the main thread reads the clipboard.
final class HostDevicesCard: DSRMemoryPool {
    static let enabledKey = "HostDevices"
    /// The bases to fit at, best first: nothing depends on the address, so it takes a free one, late
    /// in the search order so a real card's device of the same name is found first. >1E00 is the SuperAMS.
    static let cruChoices: [UInt16] = [0x1d00, 0x1c00, 0x1b00, 0x1a00, 0x1f00, 0x1900, 0x1800, 0x1700, 0x1600, 0x1500, 0x1400, 0x1200, 0x1300, 0x1000]

    private static let startRegister: UInt16 = 0x1ff0
    private static let doneRegister: UInt16 = 0x1ff2

    private static let rom: [UInt16] = [
        0xaa01, 0, 0, 0, 0x4010, 0, 0, 0,           // >4008: the device list
        0x401a, 0x4024, 0x0443, 0x4c49, 0x5000,     // >4010: CLIP
        0x0000, 0x402a, 0x0543, 0x4c4f, 0x434b,     // >401A: CLOCK
        0x0200, 0x0001, 0x1002,                     // >4024: LI R0,1; JMP >402E
        0x0200, 0x0002,                             // >402A: LI R0,2
        0xc800, 0x5ff0,                             // >402E: MOV R0,@>5FF0
        0xc020, 0x5ff2, 0x13fd,                     // >4032: MOV @>5FF2,R0; JEQ >4032
        0x05cb, 0x045b,                             // INCT R11; B *R11
    ]

    enum Device: UInt16, Codable { case clip = 1, clock }

    /// PAB error codes, in the top three bits of its flag byte
    enum FileError: UInt8, Error {
        case writeProtected = 1, badAttribute, illegalOperation, outOfSpace, endOfFile, deviceError, fileError
    }

    struct Record: Codable, Equatable {
        var bytes: [UInt8]
        var endsLine = true
    }

    /// An open file, by its PAB's address.
    struct OpenFile: Codable {
        enum Mode: UInt8, Codable { case update, output, input, append }
        var device: Device
        var mode: Mode
        var isFixed: Bool
        var recordLength: Int
        var endsLines: Bool
        var records: [Record] = []
        var position = 0
        var isChanged = false
    }

    struct SavedState: Codable {
        var files: [UInt16: OpenFile]
        var waitingPAB: UInt16?
    }

    private var files: [UInt16: OpenFile] = [:]
    /// The PAB of an open that waits for the clipboard. CPU thread, like `files`.
    private var waitingPAB: UInt16?

    private let lock = NSLock()
    private var request = 0                 // under `lock`: the latest clipboard read
    private var clipboard: String?          // under `lock`: its result

    init() {
        super.init(cruAddress: Self.cruChoices[0] / 2)
        isEnabled = false
        for (i, word) in Self.rom.enumerated() {
            bytes[i * 2] = UInt8(word >> 8)
            bytes[i * 2 + 1] = UInt8(word & 0xff)
        }
    }

    override func resetCard() {
        files = [:]
        waitingPAB = nil
    }

    var savedState: SavedState { SavedState(files: files, waitingPAB: waitingPAB) }

    func restore(_ state: SavedState) {
        files = state.files
        waitingPAB = state.waitingPAB
        if (waitingPAB != nil) { requestClipboard() }
    }

    // MARK: Registers

    override func isWritable(_ address: UInt16) -> Bool { address & 0x1ffe == Self.startRegister }

    override func heatOffset(_ address: UInt16) -> Int? {
        address & 0x1fff < Self.startRegister ? Int(address & 0x1fff) : nil
    }

    override func getWord(_ address: UInt16) -> UInt16 {
        guard address & 0x1ffe == Self.doneRegister else { return super.getWord(address) }
        return finishWaitingOpen() ? 1 : 0
    }

    override func peekWord(_ address: UInt16) -> UInt16 { super.getWord(address) }

    override func setWord(_ address: UInt16, _ value: UInt16) {
        guard address & 0x1ffe == Self.startRegister, let device = Device(rawValue: value) else { return }
        // DSRLNK leaves the name's length at >8354 and the address after it at >8356
        let word = { MemoryBus.shared.readWord($0, ignoreSideEffects: true) }
        call(device, pab: (word(0x8356) &- word(0x8354) &- 10) & 0x3fff)
    }

    // MARK: Files

    /// Live: the copy in `vram` is up to a frame old, and a DSR call can follow the PAB's setup sooner than that
    private func vram(_ address: Int) -> UInt8 { VDP.current.liveVRAMByte(address & 0x3fff) }
    private func setVRAM(_ address: Int, _ value: UInt8) { VDP.current.pokeVRAM(address & 0x3fff, value) }

    private func setError(_ pab: UInt16, _ error: FileError?) {
        setVRAM(Int(pab) + 1, vram(Int(pab) + 1) & 0x1f | (error?.rawValue ?? 0) << 5)
    }

    private func call(_ device: Device, pab: UInt16) {
        do {
            try perform(device, pab)
            setError(pab, nil)
        } catch {
            setError(pab, error as? FileError ?? .deviceError)
        }
    }

    private func perform(_ device: Device, _ pab: UInt16) throws {
        let base = Int(pab)
        let opcode = vram(base)
        if (opcode == 0) { return try open(device, pab) }
        if (opcode == 9) {
            // STATUS: Classic99 has none, but BASIC's EOF needs it
            let file = files[pab]
            let isAtEnd = file.map { $0.device == .clip && $0.position >= $0.records.count } ?? false
            setVRAM(base + 8, (file?.isFixed == true ? 0 : 0x04) | (isAtEnd ? 0x01 : 0))
            return
        }
        guard var file = files[pab], file.device == device else {
            if (opcode == 1) { return }     // closing what isn't open is harmless
            throw (1...4).contains(opcode) ? FileError.fileError : FileError.illegalOperation
        }
        let buffer = Int(vram(base + 2)) << 8 | Int(vram(base + 3))
        switch opcode {
        case 1:
            files[pab] = nil
            if (file.isChanged) { Self.putOnClipboard(file.records) }
            return
        case 2:
            guard file.mode == .input || file.mode == .update else { throw FileError.illegalOperation }
            var record: [UInt8]
            if (device == .clock) {
                record = [UInt8](Self.clockText(Date()).utf8.prefix(file.recordLength))
            } else {
                guard file.position < file.records.count else { throw FileError.endOfFile }
                record = file.records[file.position].bytes
                file.position += 1
            }
            if (file.isFixed) { record += [UInt8](repeating: 0x20, count: max(0, file.recordLength - record.count)) }
            for (i, byte) in record.enumerated() { setVRAM(buffer + i, byte) }
            setVRAM(base + 5, UInt8(record.count))
        case 3:
            guard device == .clip else { throw FileError.writeProtected }
            guard file.mode != .input else { throw FileError.illegalOperation }
            let count = min(Int(vram(base + 5)), file.recordLength)
            let record = Record(bytes: (0..<count).map { vram(buffer + $0) }, endsLine: file.endsLines)
            // An update replaces the next record, as a sequential disk file does
            if (file.position < file.records.count) {
                file.records[file.position] = record
            } else {
                file.records.append(record)
            }
            file.position += 1
            file.isChanged = true
        case 4:
            guard file.mode != .append else { throw FileError.illegalOperation }
            file.position = 0
        default:
            throw FileError.illegalOperation
        }
        files[pab] = file
    }

    private func open(_ device: Device, _ pab: UInt16) throws {
        let base = Int(pab), flags = vram(base + 1)
        files[pab] = nil
        guard flags & 0x09 == 0, let mode = OpenFile.Mode(rawValue: flags >> 1 & 3),
              device == .clip || mode == .input || mode == .update else { throw FileError.badAttribute }   // no INTERNAL or RELATIVE
        var length = Int(vram(base + 4))
        guard length < 255 else { throw FileError.badAttribute }
        if (length == 0) {
            length = 80
            setVRAM(base + 4, 80)
        }
        let name = String(decoding: (0..<Int(vram(base + 9))).map { vram(base + 10 + $0) }, as: UTF8.self).uppercased()
        files[pab] = OpenFile(device: device, mode: mode, isFixed: flags & 0x10 == 0, recordLength: length,
                              endsLines: !["CLIP.NOCR", "CLIP.NOLF"].contains(name))
        if (device == .clip && mode != .output) {
            waitingPAB = pab
            requestClipboard()
        }
    }

    // MARK: Clipboard

    private func requestClipboard() {
        let id = lock.withLock {
            request += 1
            clipboard = nil
            return request
        }
        DispatchQueue.main.async { [self] in
            let text = NSPasteboard.general.string(forType: .string) ?? ""
            lock.withLock { if (id == request) { clipboard = text } }
        }
    }

    /// Fills in a file that waited for the clipboard; false while it still waits.
    private func finishWaitingOpen() -> Bool {
        guard let pab = waitingPAB else { return true }
        guard let text = lock.withLock({ clipboard }) else { return false }
        waitingPAB = nil
        guard var file = files[pab] else { return true }
        file.records = Self.records(text, length: file.recordLength)
        if (file.mode == .append) {
            // New records start on a line of their own
            if (file.endsLines && !file.records.isEmpty) { file.records[file.records.count - 1].endsLine = true }
            file.position = file.records.count
        }
        files[pab] = file
        return true
    }

    /// Its lines, cut into more records where they're longer than `length`.
    static func records(_ text: String, length: Int) -> [Record] {
        var records: [Record] = []
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let endsWithNewline = lines.last?.isEmpty ?? true
        if (endsWithNewline) { lines = lines.dropLast() }
        for (n, line) in lines.enumerated() {
            let bytes = tiBytes(line)
            for start in stride(from: 0, to: max(bytes.count, 1), by: length) {
                let end = min(start + length, bytes.count)
                records.append(Record(bytes: [UInt8](bytes[start..<end]), endsLine: end == bytes.count && (endsWithNewline || n < lines.count - 1)))
            }
        }
        return records
    }

    private static let plain: [Character: String] = ["\u{2018}": "'", "\u{2019}": "'", "\u{201c}": "\"", "\u{201d}": "\"", "\u{2013}": "-",
                                                     "\u{2014}": "-", "\u{2026}": "...", "\t": " ", "\u{a0}": " "]

    private static func tiBytes(_ line: Substring) -> [UInt8] {
        line.flatMap { character -> [UInt8] in
            if let byte = character.asciiValue, byte >= 0x20 { return [byte] }
            if let text = plain[character] { return [UInt8](text.utf8) }
            let folded = String(character).folding(options: .diacriticInsensitive, locale: nil)
            return folded.first?.asciiValue.map { [$0 >= 0x20 ? $0 : 0x3f] } ?? [0x3f]
        }
    }

    static func text(_ records: [Record]) -> String {
        var bytes: [UInt8] = []
        for record in records {
            bytes += record.bytes
            if (record.endsLine) { bytes.append(0x0a) }
        }
        return String(decoding: bytes.map { byte -> UInt8 in
            (byte >= 0x20 && byte <= 0x7e) || byte == 0x0a || byte == 0x0d ? byte : 0x3f
        }, as: UTF8.self)
    }

    private static func putOnClipboard(_ records: [Record]) {
        let text = text(records)
        DispatchQueue.main.async {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    // MARK: Clock

    /// "3,12/24/26,15:04:05": the weekday (0 is Sunday), the date and the time
    static func clockText(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.weekday, .month, .day, .year, .hour, .minute, .second], from: date)
        return String(format: "%d,%02d/%02d/%02d,%02d:%02d:%02d", (c.weekday ?? 1) - 1, c.month ?? 1, c.day ?? 1, (c.year ?? 0) % 100,
                      c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }
}

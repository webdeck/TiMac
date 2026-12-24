//
//  Grommy2.swift
//  TiMac
//
//  The grommy2 board (Erik Piehl), which replaces the console's three system GROMs (GROM >0000->5FFF)
//  with an STM32 serving four 24K flash banks, a 24K GRAM bank, a failsafe GROM, banking modes 0-3 and
//  a command port at >5FF0->5FFF. A high-level model of the documented behavior (README 0.7.21, the
//  banking presentation, and the config utility's config.gpl); the firmware itself isn't run.
//  See docs/grommy2.md.
//

import Foundation

final class Grommy2 {
    static let shared = Grommy2()

    static let enabledKey = "Grommy2Enabled"
    static let versionKey = "Grommy2Version"
    static let addressWiresKey = "Grommy2AddressWires"
    static let bank1SwitchKey = "Grommy2Bank1Switch"
    static let failsafeSwitchKey = "Grommy2FailsafeSwitch"

    static let pageSize = 0x2000
    /// Flash pages 0-11 are banks 0-3 (bank n = pages 3n...3n+2); page 12 is the failsafe GROM.
    static let flashPageCount = 13
    static let failsafePage = 12
    /// GRAM (bank 8) is pages 128-130.
    static let ramPage = 128
    static let commandAddress: UInt16 = 0x5ff0
    static let unlock = Array("EPGROMMY".utf8)

    /// The firmware versions offered, as the version query reports them: major, minor, build, yy, mm, dd
    /// (from each build's date string). The TePhOS 9t9 installer expects 0.7.91.
    enum Version: String, CaseIterable, Identifiable {
        case v0_7_91 = "0.7.91"
        case v1_0_20 = "1.0.20"
        var id: Self { self }
        var bytes: [UInt8] {
            switch self {
            case .v0_7_91: return [0, 7, 91, 24, 8, 15]
            case .v1_0_20: return [1, 0, 20, 25, 12, 27]
            }
        }
    }

    static let modeNames = ["TI standard banking", "grommy2 banking", "8K paging", "failsafe"]

    /// What the GROM Explorer can show for >0000->5FFF besides the active view.
    enum View: Hashable, Identifiable, CaseIterable {
        case bank(Int)
        case gram
        case failsafe
        static let allCases: [View] = (0..<4).map { .bank($0) } + [.gram, .failsafe]
        var id: Self { self }
        var title: String {
            switch self {
            case .bank(let n): return "Bank \(n)"
            case .gram:        return "GRAM"
            case .failsafe:    return "Failsafe"
            }
        }
        func page(frame: Int) -> Int {
            switch self {
            case .bank(let n): return n * 3 + frame
            case .gram:        return Grommy2.ramPage + frame
            case .failsafe:    return frame == 0 ? Grommy2.failsafePage : Grommy2.ramPage + frame
            }
        }
    }

    // Settings, read on the CPU thread
    private(set) var isEnabled = !Console.current.isSGCPU && !Console.current.isTI998 && UserDefaults.standard.bool(forKey: enabledKey)
    var version: Version { Version(rawValue: UserDefaults.standard.string(forKey: Self.versionKey) ?? "") ?? .v0_7_91 }
    /// Mode 0 decodes the GROM base only with the A12/A13 wires (Settings); kept here, as reads check it.
    var hasAddressWires = UserDefaults.standard.bool(forKey: addressWiresKey)

    private var flash = [UInt8](repeating: 0xff, count: flashPageCount * pageSize)
    private var gram = [UInt8](repeating: 0, count: 3 * pageSize)
    private var flashLoaded = false
    /// The flash came from the console GROMs, not the file: re-seeded when they change.
    private var flashIsSeeded = false

    struct SavedState: Codable {
        var mode: Int
        var bank: Int
        var pages: [Int]
        var shadow: Bool
        var gromBase: Int
        var command: [UInt8]
        var response: [UInt8]?
        var gram: Data
    }

    private(set) var mode = 1
    /// The read bank in mode 1: 0-3, or 8 for GRAM.
    private(set) var bank = 0
    /// The page in each 8K frame in mode 2. This and `response` never move: the explorers read them without
    /// the CPU lock, and replacing an array on each command could free it under them.
    private let pages = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
    private(set) var shadow = false
    /// The GROM base (bits 2-5 of the port address); mode 0 with the A12/A13 wires uses its low two bits.
    var gromBase = 0
    /// Command bytes written so far to >5FF0 onward.
    private var command: [UInt8] = []
    /// The last command's reply, read back at >5FF0->5FFF.
    private let response = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 16)
    private var hasResponse = false

    // MARK: - Power-up

    private init() {
        setPages([0, 1, 2])
        response.initialize(repeating: 0)
        if isEnabled { powerUp() }
    }

    /// Turned on or off inside a console reset (Settings).
    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if enabled { powerUp() }
    }

    /// The state after power-on: mode 1 at bank 0 (bank 1 with /BANK1 low), or failsafe with /FAILSAFE low.
    /// The board can't see the console's reset, so a console reset leaves all this alone.
    func powerUp() {
        loadFlash()
        let defaults = UserDefaults.standard
        mode = defaults.bool(forKey: Self.failsafeSwitchKey) ? 3 : 1
        bank = defaults.bool(forKey: Self.bank1SwitchKey) ? 1 : 0
        setPages([0, 1, 2])
        shadow = false
        command = []
        hasResponse = false
        replaceForReaders(&gram, with: [UInt8](repeating: 0, count: 3 * Self.pageSize))
    }

    private func setPages(_ new: [Int]) {
        for frame in 0..<3 { pages[frame] = new[frame] }
    }

    private func setResponse(_ reply: [UInt8]) {
        for (i, byte) in reply.enumerated() { response[i] = byte }
        hasResponse = true
    }

    // MARK: - Bus

    /// The GROM base the board sees: without the A12/A13 wires its inputs read as base 0.
    private var effectiveBase: Int { hasAddressWires ? gromBase : 0 }

    /// The page (0-12 flash, 128-130 GRAM) in the 8K frame for GROM >0000, >2000 or >4000.
    private func page(frame: Int) -> Int {
        switch mode {
        case 0: return (effectiveBase & 3) * 3 + frame
        case 2: return pages[frame]
        case 3: return View.failsafe.page(frame: frame)
        default: return bank == 8 ? Self.ramPage + frame : bank * 3 + frame
        }
    }

    private func byte(page: Int, offset: Int) -> UInt8 {
        if page >= Self.ramPage {
            let p = page - Self.ramPage
            return p < 3 ? gram[p * Self.pageSize + offset] : 0xff
        }
        return page < Self.flashPageCount ? flash[page * Self.pageSize + offset] : 0xff
    }

    /// A GROM byte below >6000. No side effects: the GROM prefetch and the explorers read through it.
    func read(_ address: UInt16) -> UInt8 {
        if hasResponse, address >= Self.commandAddress {
            return response[Int(address - Self.commandAddress)]
        }
        return byte(page: page(frame: Int(address >> 13)), offset: Int(address) & 0x1fff)
    }

    /// The byte a view shows (GROM Explorer).
    func inspect(_ view: View, _ address: UInt16) -> UInt8 {
        return byte(page: view.page(frame: Int(address >> 13)), offset: Int(address) & 0x1fff)
    }

    /// A data read from the GROM port: it breaks off a command being written.
    func noteDataRead() {
        command.removeAll(keepingCapacity: true)
    }

    /// A data write to GROM below >6000.
    func write(_ address: UInt16, _ value: UInt8, pc: UInt16?) {
        if address >= Self.commandAddress {
            let index = Int(address - Self.commandAddress)
            if index == 0 {
                command = [value]
                return
            }
            if index == command.count {
                command.append(value)
                if command.count == 16 {
                    execute(pc: pc)
                    command.removeAll(keepingCapacity: true)
                }
                return
            }
        }
        command.removeAll(keepingCapacity: true)
        if shadow {
            gram[Int(address)] = value
            return
        }
        let page = page(frame: Int(address >> 13))
        if page >= Self.ramPage, page < Self.ramPage + 3 {
            gram[(page - Self.ramPage) * Self.pageSize + Int(address & 0x1fff)] = value
        }
    }

    /// A GROM Explorer edit: changes the byte the active view shows (flash too), in memory and in the file.
    func patch(_ address: UInt16, _ value: UInt8) {
        let page = page(frame: Int(address >> 13)), offset = Int(address) & 0x1fff
        if page >= Self.ramPage, page < Self.ramPage + 3 {
            gram[(page - Self.ramPage) * Self.pageSize + offset] = value
        } else if page < Self.flashPageCount {
            flash[page * Self.pageSize + offset] = value
            flashChanged()
        }
    }

    // MARK: - Commands

    private func execute(pc: UInt16?) {
        guard command[1] == command[0] ^ 0xff, Array(command[8..<16]) == Self.unlock else {
            record(pc: pc, command: command, ok: nil)
            return
        }
        let p2 = Int(command[2]), p3 = Int(command[3]), p4 = Int(command[4])
        var ok = true
        switch command[0] {
        case 0x00: // query version
            break
        case 0x01: // select read bank
            if (0...3).contains(p2) || p2 == 8 { bank = p2 } else { ok = false }
        case 0x02: // copy a flash bank to GRAM
            if (0...3).contains(p2) {
                gram.replaceSubrange(0..<gram.count, with: flash[(p2 * 3 * Self.pageSize)..<((p2 * 3 + 3) * Self.pageSize)])
            } else { ok = false }
        case 0x03: // shadow mode: writes go to GRAM whatever bank is read
            shadow = (p2 != 0)
        case 0x04: // program a flash bank from GRAM, p3 a mask of 4K pages
            if (0...3).contains(p2) {
                let base = p2 * 3 * Self.pageSize
                for block in 0..<6 where (p3 & (1 << block)) != 0 {
                    let range = (block * 0x1000)..<((block + 1) * 0x1000)
                    flash.replaceSubrange((base + range.lowerBound)..<(base + range.upperBound), with: gram[range])
                }
                flashChanged()
            } else { ok = false }
        case 0x05: // compare GRAM with a flash bank
            if (0...3).contains(p2) {
                ok = flash[(p2 * 3 * Self.pageSize)..<((p2 * 3 + 3) * Self.pageSize)].elementsEqual(gram)
            } else { ok = false }
        case 0x08: // burn the failsafe GROM from the bottom of GRAM (undocumented)
            flash.replaceSubrange((Self.failsafePage * Self.pageSize)..<((Self.failsafePage + 1) * Self.pageSize),
                                  with: gram[0..<Self.pageSize])
            flashChanged()
        case 0x09: // banking mode
            if (0...3).contains(p2) { mode = p2 } else { ok = false }
        case 0x0b: // the 8K page in each frame (mode 2)
            let new = [p2, p3, p4]
            if new.allSatisfy({ $0 < Self.flashPageCount || (Self.ramPage..<(Self.ramPage + 3)).contains($0) }) {
                setPages(new)
            } else { ok = false }
        case 0x0c: // burn 2K pages from GRAM to flash: p2 source page, p3 destination page, p4 count (undocumented)
            let size = 0x800
            if (p2 + p4) * size <= gram.count, (p3 + p4) * size <= Self.failsafePage * Self.pageSize {
                for i in 0..<p4 {
                    flash.replaceSubrange(((p3 + i) * size)..<((p3 + i + 1) * size), with: gram[((p2 + i) * size)..<((p2 + i + 1) * size)])
                }
                flashChanged()
            } else { ok = false }
        default:
            // 06 (firmware update) and 07 (run ARM code) need the real firmware; others don't exist
            ok = false
        }
        let reportedBank = mode == 0 ? (effectiveBase & 3) : bank
        setResponse(Array("OK".utf8) + [ok ? 1 : 0, UInt8((mode << 4) | reportedBank), shadow ? 1 : 0]
            + pages.map { UInt8($0) } + version.bytes + [0, 0])
        record(pc: pc, command: command, ok: ok)
    }

    // MARK: - Flash file

    private static var flashURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent("Grommy2", isDirectory: true).appendingPathComponent("flash.bin")
    }

    private func loadFlash() {
        guard !flashLoaded else { return }
        flashLoaded = true
        if let url = Self.flashURL, let data = try? Data(contentsOf: url), data.count == flash.count {
            replaceForReaders(&flash, with: [UInt8](data))
            flashIsSeeded = false
        } else {
            seedFlash()
        }
    }

    /// Bank 0 and the failsafe GROM from the console GROMs (as shipped), banks 1-3 erased. Kept in memory
    /// until a command writes flash, so a missing BIOS never ends up in the file.
    private func seedFlash() {
        replaceForReaders(&flash, with: [UInt8](repeating: 0xff, count: Self.flashPageCount * Self.pageSize))
        let console = MemoryBus.shared.gromMemory.consoleGROMBytes
        flash.replaceSubrange(0..<console.count, with: console)
        flash.replaceSubrange((Self.failsafePage * Self.pageSize)..<((Self.failsafePage + 1) * Self.pageSize), with: console[0..<Self.pageSize])
        flashIsSeeded = true
    }

    /// The console GROMs were (re)loaded: an unsaved seeded flash follows them.
    func consoleGROMsChanged() {
        if flashLoaded, flashIsSeeded { seedFlash() }
    }

    /// Settings' Restore Stock GROMs: bank 0 and the failsafe GROM back to the console's, saved.
    func restoreStockGROMs() {
        loadFlash()
        let console = MemoryBus.shared.gromMemory.consoleGROMBytes
        flash.replaceSubrange(0..<console.count, with: console)
        flash.replaceSubrange((Self.failsafePage * Self.pageSize)..<((Self.failsafePage + 1) * Self.pageSize), with: console[0..<Self.pageSize])
        flashChanged()
    }

    private func flashChanged() {
        flashIsSeeded = false
        guard let url = Self.flashURL else { return }
        let data = Data(flash)
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                print("Grommy2: couldn't save \(url.path): \(error)")
            }
        }
    }

    // MARK: - State

    var savedState: SavedState {
        SavedState(mode: mode, bank: bank, pages: Array(pages), shadow: shadow, gromBase: gromBase,
                   command: command, response: hasResponse ? Array(response) : nil, gram: Data(gram))
    }

    func restore(_ state: SavedState) {
        loadFlash()
        mode = state.mode
        bank = state.bank
        setPages(state.pages.count == 3 ? state.pages : [0, 1, 2])
        shadow = state.shadow
        gromBase = state.gromBase
        command = state.command
        hasResponse = false
        if let reply = state.response, reply.count == 16 { setResponse(reply) }
        if state.gram.count == gram.count { gram = [UInt8](state.gram) }
    }

    /// One line for Settings, the GROM Explorer and the MCP tool.
    var statusText: String {
        let pageList = (0..<3).map { frame -> String in
            let p = page(frame: frame)
            return p >= Self.ramPage ? "RAM\(p - Self.ramPage)" : (p == Self.failsafePage ? "failsafe" : "\(p)")
        }.joined(separator: ", ")
        let bankText = mode == 0 ? "bank \(effectiveBase & 3) (GROM base \(gromBase)\(hasAddressWires ? "" : ", no A12/A13 wires"))"
            : mode == 1 ? (bank == 8 ? "GRAM" : "bank \(bank)") : nil
        return "Mode \(mode) (\(Self.modeNames[mode]))" + (bankText.map { ", \($0)" } ?? "")
            + ", pages \(pageList), shadow \(shadow ? "on" : "off")"
    }

    // MARK: - Command log

    struct LogEntry {
        let sequence: Int
        let time: Double
        let pc: UInt16?
        let bytes: [UInt8]
        /// nil: rejected (bad complement or unlock string), no reply.
        let ok: Bool?
    }

    static let logCapacity = 1000
    private let logLock = NSLock()
    private var log: [LogEntry] = []
    private var logSequence = 0
    private var logStart = DispatchTime.now().uptimeNanoseconds
    private(set) var isRecording = false

    func startRecording() { logLock.withLock { logStart = DispatchTime.now().uptimeNanoseconds; isRecording = true } }
    func stopRecording() { logLock.withLock { isRecording = false } }
    func clearLog() { logLock.withLock { log.removeAll(); logSequence = 0; logStart = DispatchTime.now().uptimeNanoseconds } }
    func logSnapshot() -> (entries: [LogEntry], total: Int) { logLock.withLock { (log, logSequence) } }

    private func record(pc: UInt16?, command: [UInt8], ok: Bool?) {
        guard isRecording else { return }
        logLock.withLock {
            logSequence += 1
            let time = Double(DispatchTime.now().uptimeNanoseconds - logStart) / 1e6
            log.append(LogEntry(sequence: logSequence, time: time, pc: pc, bytes: command, ok: ok))
            if log.count > Self.logCapacity { log.removeFirst() }
        }
    }

    static func describe(_ entry: LogEntry) -> String {
        let names: [UInt8: String] = [0: "version", 1: "select bank", 2: "copy bank to GRAM", 3: "shadow", 4: "program flash",
                                      5: "compare", 6: "update firmware", 7: "run ARM code", 8: "burn failsafe",
                                      9: "banking mode", 0x0b: "set pages", 0x0c: "burn 2K pages"]
        let params = entry.bytes[2..<8].map { ">" + $0.hex() }.joined(separator: " ")
        let result = entry.ok.map { $0 ? "ok" : "failed" } ?? "rejected"
        return "#\(entry.sequence) \(String(format: "%.1f", entry.time)) ms \(entry.pc.map { "PC >\($0.hex())" } ?? "") " +
            ">\(entry.bytes[0].hex()) \(names[entry.bytes[0]] ?? "unknown") \(params): \(result)"
    }
}

//
//  GRAMKracker.swift
//  TiMac
//
//  Miller's Graphics GRAM Kracker: a cartridge-port device with its own slot for a cartridge, 64K GRAM
//  (GROM 0-7), two 8K RAM banks at >6000, an 8K loader ROM in GROM 1 and five front switches.
//  The inserted cartridge stays in `MemoryBus.module` and is passed through. See docs/gramkracker.md.
//
//  Ported from MAME src/devices/bus/ti99/gromport/gkracker.cpp
//  license:LGPL-2.1+
//  copyright-holders:Michael Zapf
//

import Foundation

final class GRAMKracker {
    static let shared = GRAMKracker()

    static let enabledKey = "GRAMKrackerEnabled"
    /// 0x00000-0x0FFFF GRAM 0-7 (by GROM address), 0x10000 and 0x12000 the >6000 RAM banks 1 and 2
    static let size = 0x14000
    static let bank1 = 0x10000
    static let bank2 = 0x12000

    /// The five front switches, numbered as MAME's GKSWITCH1-5. Values are MAME's.
    enum Switch: Int, CaseIterable, Identifiable {
        case cartridge = 1, gram0, gram12, bank, loader
        var id: Int { rawValue }
        var key: String { "GRAMKrackerSwitch\(rawValue)" }
        var title: String {
            switch self {
            case .cartridge: return "Switch 1 (GRAM 3–7, RAM)"
            case .gram0: return "Switch 2 (GROM 0)"
            case .gram12: return "Switch 3 (GROM 1–2)"
            case .bank: return "Switch 4 (>6000 RAM)"
            case .loader: return "Switch 5 (Loader)"
            }
        }
        /// (value, label) pairs; MCP takes the label's first word, lowercased, or the value.
        var options: [(Int, String)] {
            switch self {
            case .cartridge: return [(0, "GK Off"), (1, "Normal")]
            case .gram0: return [(0, "GRAM 0"), (1, "Op Sys")]
            case .gram12: return [(0, "GRAM 1–2"), (1, "TI BASIC")]
            case .bank: return [(0, "Bank 1"), (1, "W/P"), (2, "Bank 2")]
            case .loader: return [(0, "Loader On"), (1, "Loader Off")]
            }
        }
        var defaultValue: Int { self == .loader ? 0 : 1 }
        var storedValue: Int { UserDefaults.standard.object(forKey: key) as? Int ?? defaultValue }
        func label(_ value: Int) -> String { options.first { $0.0 == value }?.1 ?? "\(value)" }
    }

    private(set) var isEnabled = !Console.current.isSGCPU && !Console.current.isTI998 && UserDefaults.standard.bool(forKey: enabledKey)
    /// Index 1-5 as `Switch.rawValue`; index 0 unused
    @ReadByWindows private var sw = [0] + Switch.allCases.map { $0.storedValue }
    private var ram = [UInt8](repeating: 0, count: size)
    private var ramLoaded = false
    @ReadByWindows private var loader: [UInt8]? = nil
    /// The >6000 bank in W/P mode, set by writes (address bit 1)
    private(set) var ramPage = 0
    private var saveScheduled = false

    struct SavedState: Codable {
        var ramPage: Int
        var ram: Data
    }

    private init() {
        if isEnabled { loadRAM() }
        loadLoader()
    }

    // MARK: - Settings

    func setEnabled(_ enabled: Bool) {
        if !enabled, isEnabled { saveNow() }
        isEnabled = enabled
        if enabled { loadRAM() }
    }

    /// Re-reads the switches from the defaults (Settings and MCP change them there).
    func reloadSwitches() {
        sw = [0] + Switch.allCases.map { $0.storedValue }
    }

    func value(_ s: Switch) -> Int { sw[s.rawValue] }

    var hasLoader: Bool { loader != nil }

    /// The loader ROM from `BIOSStore`. Without it, switch 5 acts as Loader Off.
    func loadLoader() {
        if let data = BIOSStore.shared.data(.gkrackerLoader), data.count >= 0x2000 {
            loader = [UInt8](data.prefix(0x2000))
        } else {
            loader = nil
        }
    }

    private var loaderOn: Bool { loader != nil && sw[5] == 0 }

    func reset() {
        ramPage = 0
    }

    // MARK: - GROM space

    /// Whether the GK's RAM answers this GROM (0-7) for reads.
    private func answersGRAM(_ id: Int) -> Bool {
        switch id {
        case 0: return sw[2] == 0
        case 1: return sw[3] == 0 && !loaderOn
        case 2: return sw[3] == 0
        default: return sw[1] == 1
        }
    }

    /// Whether the GK drives this GROM address (GRAM or the loader).
    func answersGrom(_ address: UInt16) -> Bool {
        let id = Int(address >> 13)
        return (id == 1 && loaderOn) || answersGRAM(id)
    }

    /// Whether GK RAM (not the loader) answers this GROM address, so the GROM Explorer can edit it.
    func isGRAM(_ address: UInt16) -> Bool {
        let id = Int(address >> 13)
        return !(id == 1 && loaderOn) && answersGRAM(id)
    }

    func readGrom(_ address: UInt16) -> UInt8? {
        let a = Int(address)
        if a >> 13 == 1, loaderOn, let loader = loader { return loader[a & 0x1fff] }
        return answersGRAM(a >> 13) ? ram[a] : nil
    }

    /// A GROM data write. GRAM 0 is write-protected by switch 4 in W/P.
    func writeGrom(_ address: UInt16, _ value: UInt8) {
        let id = Int(address >> 13)
        guard answersGRAM(id), !(id == 0 && sw[4] == 1) else { return }
        ram[Int(address)] = value
        changed()
    }

    // MARK: - >6000->7FFF

    var answersRom: Bool { sw[1] == 1 }

    private var romBase: Int {
        (sw[4] == 0 || (sw[4] == 1 && ramPage == 0)) ? Self.bank1 : Self.bank2
    }

    func readRom(_ offset: Int) -> UInt8? {
        answersRom ? ram[romBase | (offset & 0x1fff)] : nil
    }

    /// Bank 1/2: stores. W/P: selects the page by address bit 1, as Extended BASIC's banks.
    func writeRom(_ offset: Int, _ value: UInt8) {
        guard answersRom else { return }
        switch sw[4] {
        case 0: ram[Self.bank1 | (offset & 0x1fff)] = value; changed()
        case 2: ram[Self.bank2 | (offset & 0x1fff)] = value; changed()
        default: ramPage = (offset >> 1) & 1
        }
    }

    // MARK: - Explorers

    /// Any byte of the 80K, for the GROM Explorer (GRAM) and the MCP tool.
    func inspect(_ index: Int) -> UInt8 { ram[index] }

    func patch(_ index: Int, _ value: UInt8) {
        ram[index] = value
        changed()
    }

    /// Settings' Clear GRAM: back to MAME's default contents.
    func clear() {
        replaceForReaders(&ram, with: Self.defaultRAM())
        changed()
    }

    // MARK: - NVRAM file (MAME's raw 80K format)

    static var fileURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent("GRAMKracker", isDirectory: true).appendingPathComponent("gkracker.nvram")
    }

    private func loadRAM() {
        guard !ramLoaded else { return }
        ramLoaded = true
        if let url = Self.fileURL, let data = try? Data(contentsOf: url) {
            replaceForReaders(&ram, with: Self.paddedRAM(data))
        } else {
            replaceForReaders(&ram, with: Self.defaultRAM())
        }
    }

    /// As MAME's nvram_read: a short file leaves the rest zero, extra bytes are ignored.
    private static func paddedRAM(_ data: Data) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: size)
        r.replaceSubrange(0..<min(data.count, size), with: data.prefix(size))
        return r
    }

    /// Settings' Save GRAM: the 80K in MAME's nvram format. CPU lock held.
    var ramData: Data { Data(ram) }

    struct FileError: LocalizedError {
        let errorDescription: String?
    }

    /// Reads a file for `load(_:)`: MAME's nvram format, exactly 80K.
    static func readFile(_ url: URL) throws -> Data {
        let data = try Data(contentsOf: url)
        guard data.count == size else {
            throw FileError(errorDescription: "\(url.lastPathComponent) is \(data.count) bytes, not a GRAM Kracker file (\(size) bytes).")
        }
        return data
    }

    /// Settings' and the MCP tool's Restore GRAM: a file in MAME's nvram format. CPU lock held.
    func load(_ data: Data) {
        ramLoaded = true
        replaceForReaders(&ram, with: Self.paddedRAM(data))
        changed()
    }

    /// MAME's nvram_default: the self-test menu in GRAM 3, each item's program a GPL EXIT.
    static func defaultRAM() -> [UInt8] {
        var r = [UInt8](repeating: 0, count: size)
        r[0x6000] = 0xaa; r[0x6001] = 0x01; r[0x6002] = 0x01
        r[0x6006] = 0x60; r[0x6007] = 0x20
        let items: [(Int, Int, String)] = [(0x60e0, 0x0000, "GROM 3 OK"), (0x60c0, 0x60e0, "GROM 4 OK"),
                                           (0x60a0, 0x60c0, "GROM 5 OK"), (0x6080, 0x60a0, "GROM 6 OK"),
                                           (0x6060, 0x6080, "PROM   OK"), (0x6040, 0x6060, "RAMS   OK"),
                                           (0x6020, 0x6040, "OPTION GRAMS OK")]
        for (at, next, text) in items {
            let bytes = Array(text.utf8)
            r[at] = UInt8(next >> 8); r[at + 1] = UInt8(next & 0xff)
            r[at + 2] = 0x61; r[at + 3] = 0x00
            r[at + 4] = UInt8(bytes.count)
            r.replaceSubrange((at + 5)..<(at + 5 + bytes.count), with: bytes)
        }
        r[0x6100] = 0x0b
        return r
    }

    /// Called with the CPU lock held (CPU thread or a synchronized caller): saves within 5 s.
    private func changed() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.saveNow() }
    }

    /// Writes the file now (quit, turning it off, the timer).
    func saveNow() {
        let data: Data? = TMS9900CPU.shared.synchronized {
            guard saveScheduled else { return nil }
            saveScheduled = false
            return Data(ram)
        }
        guard let data = data, let url = Self.fileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            print("GRAMKracker: couldn't save \(url.path): \(error)")
        }
    }

    // MARK: - State

    var savedState: SavedState { SavedState(ramPage: ramPage, ram: Data(ram)) }

    func restore(_ state: SavedState) {
        ramLoaded = true
        ramPage = state.ramPage & 1
        if state.ram.count == Self.size { ram = [UInt8](state.ram); changed() }
    }

    /// One line for Settings and the MCP tool.
    var statusText: String {
        let switches = Switch.allCases.map { "\($0.rawValue): \($0.label(sw[$0.rawValue]))" }.joined(separator: ", ")
        let page = sw[4] == 1 ? ", W/P page \(ramPage + 1)" : ""
        return switches + page + (hasLoader ? "" : ", no loader ROM (ti99_gkracker.zip)")
    }
}

//
//  PGRAMCard.swift
//  TiMac
//
//  The PGRAM and PGRAM+ cards, ported from MAME's src/devices/bus/ti99/peb/pgram.cpp (LGPL-2.1+,
//  copyright Michael Zapf). See docs/memory-cards.md.
//

import Foundation

/// A card that answers the GROM ports, after the console's GROMs and the cartridge (MAME's datamux
/// order). `address` is the port's: >9800 to >9BFF read, >9C00 to >9FFF write.
protocol GROMPortCard: AnyObject {
    var isEnabled: Bool { get }
    /// Nil when the card leaves the bus to the others. Has the port's side effects.
    func gromPortRead(_ address: UInt16) -> UInt8?
    func gromPortWrite(_ address: UInt16, _ value: UInt8)
}

/// Battery-backed RAM: GRAMs 3-7 (four banks of them in the PGRAM+, by GROM base), 16K at >6000
/// and 16K for the DSR at >4000 in two banks each, and a clock at >8640.
final class PGRAMCard: DSRMemoryPool, RAMBOCard, GROMPortCard {
    static let sizeKey = "PGRAMSize"        // 72, 192, or 0 for none
    static let cruBaseKey = "PGRAMCRUBase"
    static let activeKey = "PGRAMActive"
    static let sizesInKB = [72, 192]
    static let cruChoices: [UInt16] = [0x1000, 0x1200, 0x1300, 0x1400, 0x1500, 0x1600, 0x1700]
    static let ramSize = 0x30000

    static var savedSize: Int? {
        let size = UserDefaults.standard.integer(forKey: sizeKey)
        return sizesInKB.contains(size) ? size : nil
    }
    static var savedCRUBase: UInt16 {
        let base = UInt16(truncatingIfNeeded: UserDefaults.standard.integer(forKey: cruBaseKey))
        return cruChoices.contains(base) ? base : 0x1700     // the manual's advice
    }

    /// GRAM 3 (32K), GRAMs 4-7 (128K), DSR and RAM (32K): MAME's nvram files u22, u21 and u23
    private var ram = [UInt8](repeating: 0, count: ramSize)
    private static let gram4567 = 0x8000, dsrRAM = 0x28000

    private(set) var isPlus = false
    private(set) var isActive = true
    private var latch: UInt8 = 0
    private var flipFlop = false
    private var gramAddress: UInt16 = 0
    private var clock = MM58167A()

    private let file = CardFile(folder: "PGRAM", name: "pgram.nvram")

    init() {
        super.init(cruAddress: 0x1700 / 2)
        isEnabled = false
    }

    /// Inside a system reset's `prepare`
    func configure() {
        isPlus = Self.savedSize == 192
        isActive = UserDefaults.standard.object(forKey: Self.activeKey) as? Bool ?? true
        cruAddress = Self.savedCRUBase / 2
        file.loadOnce { [self] in load($0) }
    }

    override func resetCard() {
        latch = 0
        flipFlop = true
    }

    override func disable() { saveNow() }

    // MARK: CRU

    private func q(_ bit: Int) -> Bool { latch & (1 << bit) != 0 }
    /// Bits 3 and 4 off force the bank; with both off the flip-flop's preset wins
    private var bank: Int { !q(4) ? 0x2000 : !q(3) ? 0 : (flipFlop ? 0x2000 : 0) }

    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        let number = Int(cruAddress & 7)
        latch = bit ? latch | (1 << number) : latch & ~(1 << number)
        if (!q(3) || !q(4)) { flipFlop = !q(4) }
    }

    override func cruBitName(_ bit: Int) -> String? {
        ["DSR RAM at >4000", "GRAM and RAM on", "write protect", "low 8K locked in when off", "high 8K locked in when off"]
            .indices.contains(bit & 7) ? ["DSR RAM at >4000", "GRAM and RAM on", "write protect",
                                          "low 8K locked in when off", "high 8K locked in when off"][bit & 7] : nil
    }

    // MARK: DSR and RAM

    private func write(_ offset: Int, _ value: UInt8) {
        UndoLog.shared.touched(.card)
        if (!q(2)) {
            ram[Self.dsrRAM + (offset & 0x2000) << 1 + bank + (offset & 0x1fff)] = value
            file.modified { [self] in saveNow() }
        }
        // The address line goes into the flip-flop as the write ends
        if (q(3) && q(4)) { flipFlop = offset & 2 != 0 }
    }

    override func getByte(_ address: UInt16) -> UInt8 {
        isActive ? ram[Self.dsrRAM + bank + Int(address & 0x1fff)] : 0
    }
    override func setByte(_ address: UInt16, _ value: UInt8) {
        if (isActive && q(0)) { write(Int(address & 0x1fff), value) }
    }
    override func getWord(_ address: UInt16) -> UInt16 {
        let a = address & 0xfffe
        return UInt16(getByte(a)) << 8 | UInt16(getByte(a + 1))
    }
    override func setWord(_ address: UInt16, _ value: UInt16) {
        let a = address & 0xfffe
        setByte(a + 1, UInt8(value & 0xff))
        setByte(a, UInt8(value >> 8))
    }
    override func isWritable(_ address: UInt16) -> Bool { !q(2) }

    var isRAMBOMapped: Bool { isEnabled && isActive && q(1) }
    func ramboRead(_ address: UInt16) -> UInt8? {
        isRAMBOMapped ? ram[Self.dsrRAM + 0x4000 + bank + Int(address & 0x1fff)] : nil
    }
    func ramboWrite(_ address: UInt16, _ value: UInt8) {
        if (isRAMBOMapped) { write(0x2000 | Int(address & 0x1fff), value) }
    }

    // MARK: GRAM

    private func gramIndex(_ address: UInt16) -> Int? {
        let page = isPlus ? Int(address >> 2) & 3 : 0
        if (gramAddress & 0x8000 != 0) { return Self.gram4567 + page << 15 + Int(gramAddress & 0x7fff) }
        return gramAddress >= 0x6000 ? page << 13 + Int(gramAddress & 0x1fff) : nil
    }

    func gromPortRead(_ address: UInt16) -> UInt8? {
        guard isRAMBOMapped, address & 2 == 0 else { return nil }
        UndoLog.shared.touched(.card)
        defer { gramAddress &+= 1 }
        return gramIndex(address).map { ram[$0] }
    }

    func gromPortWrite(_ address: UInt16, _ value: UInt8) {
        guard isRAMBOMapped else { return }
        UndoLog.shared.touched(.card)
        if (address & 2 != 0) {
            gramAddress = gramAddress << 8 | UInt16(value)
            return
        }
        // MAME writes even with CRU bit 2 on; the manual says that protects all of the card
        if (!q(2)), let index = gramIndex(address) {
            ram[index] = value
            file.modified { [self] in saveNow() }
        }
        gramAddress &+= 1
    }

    // MARK: Clock (>8640 to >867E, even addresses)

    func clockRegister(_ address: UInt16) -> Int? {
        isEnabled && isActive && address & 0xffc1 == 0x8640 ? Int(address >> 1) & 0x1f : nil
    }
    func readClock(_ register: Int) -> UInt8 { clock.read(register) }
    func writeClock(_ register: Int, _ value: UInt8) {
        UndoLog.shared.touched(.card)
        clock.write(register, value)
        file.modified { [self] in saveNow() }
    }

    // MARK: File

    /// The RAM, then the clock's setting
    private func load(_ data: Data) {
        guard data.count >= Self.ramSize else { return }
        ram = [UInt8](data.prefix(Self.ramSize))
        if let saved = try? JSONDecoder().decode(MM58167A.self, from: data.dropFirst(Self.ramSize)) { clock = saved }
    }
    func saveNow() {
        file.saveNow { [self] in Data(ram) + ((try? JSONEncoder().encode(clock)) ?? Data()) }
    }
    /// Under the CPU lock, or inside a reset's `prepare`
    func clear() {
        ram = [UInt8](repeating: 0, count: Self.ramSize)
        file.modified { [self] in saveNow() }
    }

    var statusText: String {
        String(format: "PGRAM%@ at CRU >%04X%@: DSR %@, GRAM and RAM %@, %@, %@ 8K, GRAM address >%04X", isPlus ? "+" : "", Int(cruAddress) * 2,
               isActive ? "" : " (switched off)", q(0) ? "on" : "off", q(1) ? "on" : "off", q(2) ? "write protected" : "writable",
               bank == 0 ? "low" : "high", Int(gramAddress))
    }

    struct SavedState: Codable {
        var ram: Data
        var latch: UInt8
        var flipFlop: Bool
        var gramAddress: UInt16
        var clock: MM58167A
    }
    var savedState: SavedState {
        SavedState(ram: Data(ram), latch: latch, flipFlop: flipFlop, gramAddress: gramAddress, clock: clock)
    }
    func restore(_ state: SavedState) {
        guard state.ram.count == Self.ramSize else { return }
        ram = [UInt8](state.ram)
        latch = state.latch
        flipFlop = state.flipFlop
        gramAddress = state.gramAddress
        clock = state.clock
        file.modified { [self] in saveNow() }
    }
}

/// A card's file in Application Support, written within 5 s of a change and at quit
final class CardFile {
    let folder: String
    let name: String
    private var isLoaded = false
    private var isScheduled = false

    init(folder: String, name: String) {
        self.folder = folder
        self.name = name
    }

    var url: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(folder, isDirectory: true).appendingPathComponent(name)
    }

    func loadOnce(_ load: (Data) -> Void) {
        guard !isLoaded else { return }
        isLoaded = true
        if let url = url, let data = try? Data(contentsOf: url) { load(data) }
    }

    /// CPU lock held
    func modified(_ save: @escaping () -> Void) {
        guard !isScheduled else { return }
        isScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: save)
    }

    func saveNow(_ contents: () -> Data) {
        guard isScheduled else { return }       // also before the CPU exists, as the bus is made
        let data: Data? = TMS9900CPU.shared.synchronized {
            guard isScheduled else { return nil }
            isScheduled = false
            return contents()
        }
        guard let data = data, let url = url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            print("CardFile: couldn't save \(url.path): \(error)")
        }
    }
}

//
//  HorizonRAMDisk.swift
//  TiMac
//
//  The Horizon 4000B RAMdisk, ported from MAME's src/devices/bus/ti99/peb/horizon.cpp
//  (LGPL-2.1+, copyright Michael Zapf). The split follows the Software Developer's Guide to the
//  HRD4000B, not MAME, which drops the other chip bank bits (see `updatePrefix`).
//

import Foundation

/// Battery-backed SRAM in 2K pages, seen at >5800->5FFF, and the ROS (its DSR, in RAM, loaded by
/// the CFG program) at >4000->57FF, both while CRU bit 0 is on. CRU bits 1-15 select the page and
/// chip bank through two 74LS259 latches. Options: an 8K or 32K ROS, a 32K expansion on the card,
/// and RAMBO (bit 15 maps four pages at >6000->7FFF, over the cartridge). Its jumpers can split it
/// in two (`Split`), and a switch hides it. RAM and ROS are kept in a file in MAME's nvram layout
/// (RAM, then ROS).
final class HorizonRAMDisk: DSRMemoryPool, ExpansionRAM, PagedCardRAM, RAMBOCard {
    static let defaultCRUBase: UInt16 = 0x1200
    static let chipSizesInKB = [128, 512]
    static let chipCounts = Array(stride(from: 0, through: 32, by: 4))
    static let defaultChipCount = 16
    static let pageSize = 0x800
    static let dsrRAMSize = 0x8000
    static let maxRAMSize = 32 * 512 * 1024
    /// Sockets M0-M7 and M16-M23 are the Phoenix half, the others the normal one
    static let phoenixCRUChoices: [UInt16] = [0x1400, 0x1600]

    /// Jumpers JP2 and JP4: the guide's operational modes 0 to 2
    enum Split: String, CaseIterable {
        case single
        /// Two cards, the Phoenix half at a CRU base of its own
        case dual
        /// The Geneve's: one CRU base, where a write to bits 0-7 picks the normal half and to bits 8-15 the Phoenix half
        case phoenix

        var title: String {
            switch self {
            case .single: return "None"
            case .dual: return "Two RAMdisks"
            case .phoenix: return "Phoenix (Geneve)"
            }
        }
    }

    static let enabledKey = "HorizonEnabled"
    static let cruBaseKey = "HorizonCRUBase"
    static let chipSizeKey = "HorizonChipSize"
    static let chipCountKey = "HorizonChipCount"
    static let dsr32KKey = "HorizonDSR32K"
    static let opt32KKey = "Horizon32K"
    static let ramboKey = "HorizonRAMBO"
    static let splitKey = "HorizonSplit"
    static let phoenixCRUBaseKey = "HorizonPhoenixCRUBase"
    static let hiddenKey = "HorizonHidden"

    private(set) var chipSizeInKB = 128
    private(set) var chipCount = defaultChipCount
    private(set) var hasDSR32K = false
    private(set) var has32K = false
    private(set) var hasRAMBO = false
    private(set) var split = Split.single
    /// The Phoenix half's CRU bit address, when it has its own
    private(set) var phoenixCRUAddress: UInt16?
    /// The hide switch holds both latches clear, so the ROS, the pages and RAMBO are off. Not the 32K.
    private(set) var isHidden = false

    /// Allocated at the largest size, so a size change never frees it under a window. calloc's zeroed pages take
    /// no memory until they're used.
    private let ram = UnsafeMutableBufferPointer(start: calloc(maxRAMSize, 1)!.assumingMemoryBound(to: UInt8.self),
                                                 count: maxRAMSize)
    private(set) var ramSize = 0
    private var fittedRAM: UnsafeMutableBufferPointer<UInt8> { UnsafeMutableBufferPointer(rebasing: ram[0..<ramSize]) }
    private let dsrRAM: UnsafeMutableBufferPointer<UInt8>
    private let optRAM: UnsafeMutableBufferPointer<UInt8>

    /// U4 holds CRU bits 0-7, U3 bits 8-15
    private var latch1: UInt8 = 0
    private var latch2: UInt8 = 0
    /// U5: the latest CRU write was to the Phoenix half
    private var isPhoenixSelected = false
    private var page = 0
    private var chipBank = 0

    private var fileLoaded = false
    private var saveScheduled = false

    init() {
        dsrRAM = .allocate(capacity: Self.dsrRAMSize)
        dsrRAM.initialize(repeating: 0)
        optRAM = .allocate(capacity: 0x8000)
        optRAM.initialize(repeating: 0)
        super.init(cruAddress: Self.defaultCRUBase / 2)
        isEnabled = false
    }

    // MARK: Configuration

    /// The card as Settings have it.
    struct Configuration: Equatable {
        var isEnabled = false
        var cruBase = HorizonRAMDisk.defaultCRUBase
        var chipSizeInKB = 128
        var chipCount = HorizonRAMDisk.defaultChipCount
        var dsr32K = false
        var opt32K = false
        var rambo = false
        var split = Split.single
        var phoenixCRUBase = HorizonRAMDisk.phoenixCRUChoices[0]
        var isHidden = false

        /// Where the card answers, and its Phoenix half when that has a base of its own
        var cardCRUBase: UInt16 { split == .phoenix ? phoenixCRUBase : cruBase }
        var secondCRUBase: UInt16? { split == .dual ? phoenixCRUBase : nil }
        /// The halves have 16K of the ROS chip each
        var hasDSR32K: Bool { dsr32K || split != .single }

        var ramSize: Int { HorizonRAMDisk.ramSize(chipSizeInKB: chipSizeInKB, chipCount: chipCount) }

        static var saved: Configuration {
            let defaults = UserDefaults.standard
            var c = Configuration()
            c.isEnabled = defaults.bool(forKey: enabledKey)
            let base = UInt16(truncatingIfNeeded: defaults.integer(forKey: cruBaseKey))
            c.cruBase = SettingsModel.tipiCRUChoices.contains(base) ? base : HorizonRAMDisk.defaultCRUBase
            let chipSize = defaults.integer(forKey: chipSizeKey)
            c.chipSizeInKB = HorizonRAMDisk.chipSizesInKB.contains(chipSize) ? chipSize : 128
            let count = defaults.object(forKey: chipCountKey) as? Int ?? HorizonRAMDisk.defaultChipCount
            c.chipCount = HorizonRAMDisk.chipCounts.contains(count) ? count : HorizonRAMDisk.defaultChipCount
            c.dsr32K = defaults.bool(forKey: dsr32KKey)
            c.opt32K = defaults.bool(forKey: opt32KKey)
            c.rambo = defaults.bool(forKey: ramboKey)
            c.split = defaults.string(forKey: splitKey).flatMap(Split.init(rawValue:)) ?? .single
            let phoenixBase = UInt16(truncatingIfNeeded: defaults.integer(forKey: phoenixCRUBaseKey))
            if phoenixCRUChoices.contains(phoenixBase) { c.phoenixCRUBase = phoenixBase }
            c.isHidden = defaults.bool(forKey: hiddenKey)
            return c
        }

        func save() {
            let defaults = UserDefaults.standard
            defaults.set(isEnabled, forKey: enabledKey)
            defaults.set(Int(cruBase), forKey: cruBaseKey)
            defaults.set(chipSizeInKB, forKey: chipSizeKey)
            defaults.set(chipCount, forKey: chipCountKey)
            defaults.set(dsr32K, forKey: dsr32KKey)
            defaults.set(opt32K, forKey: opt32KKey)
            defaults.set(rambo, forKey: ramboKey)
            defaults.set(split.rawValue, forKey: splitKey)
            defaults.set(Int(phoenixCRUBase), forKey: phoenixCRUBaseKey)
            defaults.set(isHidden, forKey: hiddenKey)
        }
    }

    /// RAM and ROS sizes as MAME's get_mem_size: chips × chip size, and 8K or 32K.
    static func ramSize(chipSizeInKB: Int, chipCount: Int) -> Int { chipCount * chipSizeInKB * 1024 }
    var dsrSize: Int { hasDSR32K ? 0x8000 : 0x2000 }

    /// Applies the settings (inside a system reset's `prepare`). A new size keeps the RAM that fits.
    func configure(_ config: Configuration) {
        let newSize = config.ramSize
        let changed = (newSize != ramSize) || (config.hasDSR32K != hasDSR32K)
        if (newSize != ramSize) {
            if (newSize > ramSize) {
                // A smaller size may have left old contents past its end
                UnsafeMutableBufferPointer(rebasing: ram[ramSize..<newSize]).update(repeating: 0)
            }
            ramSize = newSize
        }
        cruAddress = config.cardCRUBase / 2
        phoenixCRUAddress = config.secondCRUBase.map { $0 / 2 }
        split = config.split
        chipSizeInKB = config.chipSizeInKB
        chipCount = config.chipCount
        hasDSR32K = config.hasDSR32K
        has32K = config.opt32K
        hasRAMBO = config.rambo
        isHidden = config.isHidden
        updatePrefix()
        // The file is read (on enabling) with this configuration, as MAME's nvram_read does
        if (fileLoaded && changed) { modified() }
    }

    // MARK: Decoding

    private var is128Kx8: Bool { chipSizeInKB == 128 }
    private var isRAMBOOn: Bool { hasRAMBO && (latch2 & 0x80) != 0 }
    var isROSOn: Bool { (latch1 & 0x01) != 0 }

    /// MAME's get_address_prefix. Latch 2, latch 1: ..lbbbbp ppppppp. (512K), ....lbbb bpppppp. (128K)
    private func updatePrefix() {
        if (is128Kx8) {
            page = Int(latch1 >> 1) & 0x3f
            chipBank = (Int(latch1 >> 7) & 0x01) | ((Int(latch2) << 1) & 0x1e)
        } else {
            page = (Int(latch1 >> 1) & 0x7f) | ((Int(latch2) << 7) & 0x80)
            chipBank = Int(latch2 >> 1) & 0x1f
        }
        // The half takes the place of bank bit D. MAME clears the other bits instead, leaving one chip of each half.
        if (split != .single) { chipBank = (chipBank & ~Self.halfBank) | (isPhoenixSelected ? 0 : Self.halfBank) }
    }

    private static let halfBank = 0x08

    private func ramAddress(page: Int, _ offset2k: Int) -> Int? {
        let address = offset2k | (page << 11) | (chipBank << (is128Kx8 ? 17 : 19))
        return (address < ramSize) ? address : nil
    }

    private enum Target { case dsr(Int), ram(Int), none }

    /// >4000->5FFF while the card is paged in: the ROS below >5800 (the whole 8K in RAMBO mode),
    /// the selected page above.
    private func target(_ offset: UInt16) -> Target {
        let offset8k = Int(offset & 0x1fff)
        var ba = offset8k & 0x1800
        if (isRAMBOOn) { ba &= 0x0f00 }
        if (ba != 0x1800) {
            // A14 is clear for the Phoenix half; A13 is latch 2's Q6
            let bank = hasDSR32K ? ((isPhoenixSelected ? 0 : 0x4000) | ((latch2 & 0x40) != 0 ? 0x2000 : 0)) : 0
            return .dsr(offset8k | bank)
        }
        return ramAddress(page: page, offset8k & 0x07ff).map { .ram($0) } ?? .none
    }

    override func getByte(_ address: UInt16) -> UInt8 {
        switch target(address) {
        case .dsr(let i): return dsrRAM[i]
        case .ram(let i): return ram[i]
        case .none: return 0
        }
    }

    override func setByte(_ address: UInt16, _ value: UInt8) {
        switch target(address) {
        case .dsr(let i): dsrRAM[i] = value
        case .ram(let i): ram[i] = value
        case .none: return
        }
        modified()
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

    override func isWritable(_ address: UInt16) -> Bool {
        if case .none = target(address) { return false }
        return true
    }

    /// RAMBO: with bit 15 on, >6000->7FFF shows four pages (the page with its low two bits
    /// replaced by A3/A4, swapped on the board: base +0, +2, +1, +3). nil when RAMBO is off or the
    /// page is past the RAM, so the cartridge answers.
    func ramboAddress(_ address: UInt16) -> Int? {
        guard isEnabled, isRAMBOOn else { return nil }
        let a3a4 = (Int(address & 0x0800) >> 10) | (Int(address & 0x1000) >> 12)
        return ramAddress(page: (page & 0xfc) | a3a4, Int(address & 0x07ff))
    }

    var isRAMBOMapped: Bool { isEnabled && isRAMBOOn }

    func ramboByte(_ index: Int) -> UInt8 { ram[index] }

    func ramboRead(_ address: UInt16) -> UInt8? { ramboAddress(address).map { ram[$0] } }

    func ramboWrite(_ address: UInt16, _ value: UInt8) {
        if let index = ramboAddress(address) { setRAMBOByte(index, value) }
    }

    func setRAMBOByte(_ index: Int, _ value: UInt8) {
        ram[index] = value
        modified()
    }

    // MARK: ExpansionRAM (the optional 32K, not affected by any CRU bit)

    private static let opt32KOffset: [Int] = [-1, 0x6000, -1, -1, -1, 0x4000, 0x2000, 0x0000]

    func expansionByte(_ address: UInt16) -> UInt8 {
        let base = Self.opt32KOffset[Int(address >> 13)]
        return base < 0 ? 0 : optRAM[base | Int(address & 0x1fff)]
    }

    func setExpansionByte(_ address: UInt16, _ value: UInt8) {
        let base = Self.opt32KOffset[Int(address >> 13)]
        if (base >= 0) { optRAM[base | Int(address & 0x1fff)] = value }
    }

    // MARK: CRU

    /// Which half a CRU write picks, before `writeCRUBit`. The hide switch doesn't stop it.
    func selectHalf(cruAddress: UInt16) {
        switch split {
        case .single: isPhoenixSelected = false
        case .dual: isPhoenixSelected = (cruAddress & 0x0f80) == phoenixCRUAddress
        case .phoenix: isPhoenixSelected = (cruAddress & 0x08) != 0
        }
    }

    /// The hide switch, live as on the card (call `MemoryBus.hideHorizon`)
    func setHidden(_ hidden: Bool) {
        isHidden = hidden
        if (hidden) { resetCard() }
    }

    override var isSelectable: Bool { !isHidden }

    /// The 16 bits repeat through the card's 128 (MAME decodes 4 address bits).
    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        guard !isHidden else { return }
        let index = Int(cruAddress & 0x0f)
        let mask = UInt8(1 << (index & 7))
        if (index < 8) {
            latch1 = bit ? (latch1 | mask) : (latch1 & ~mask)
        } else {
            latch2 = bit ? (latch2 | mask) : (latch2 & ~mask)
        }
        updatePrefix()
    }

    override func cruBitName(_ bit: Int) -> String? {
        let index = bit & 0x0f
        if (index == 0) { return (bit == 0) ? "ROS at >4000, page at >5800" : "ROS and page (bit 0)" }
        if (index == 15 && hasRAMBO) { return "RAMBO: four pages at >6000" }
        if (index == 14 && hasDSR32K) { return "ROS bank (32K ROS)" }
        if (split != .single && index == (is128Kx8 ? 10 : 12)) { return "unused (the split picks the half)" }
        // Latch 2, latch 1 as in updatePrefix
        if (is128Kx8) {
            switch index {
            case 1...6: return "page bit \(index - 1)"
            case 7...11: return "chip bank bit \(index - 7)"
            default: return nil
            }
        }
        switch index {
        case 1...8: return "page bit \(index - 1)"
        case 9...13: return "chip bank bit \(index - 9)"
        default: return nil
        }
    }

    /// The RESET line clears both latches.
    override func resetCard() {
        latch1 = 0
        latch2 = 0
        updatePrefix()
    }

    override func enable() {
        loadFileIfNeeded()
    }

    override func disable() {
        if saveScheduled { saveNow() }
    }

    // MARK: PagedCardRAM

    /// The RAM disk page at >5800 (or the whole window's RAM in RAMBO mode), or RAMBO at >6000.
    func ramHeatOffset(_ address: UInt16) -> Int? {
        if (address >= 0x6000 && address < 0x8000) {
            return ramboAddress(address)
        }
        guard address >= 0x4000 && address < 0x6000, case .ram(let i) = target(address - 0x4000) else { return nil }
        return i
    }

    override var dsrImageSize: Int { dsrRAM.count }
    override var dsrImagePageSize: Int { min(dsrRAM.count, DSRMemoryPool.dsrMemorySize) }
    override func dsrImageByte(_ offset: Int) -> UInt8 { dsrRAM[offset % dsrRAM.count] }
    override func setDSRImageByte(_ offset: Int, _ value: UInt8) { dsrRAM[offset % dsrRAM.count] = value }

    /// The DSR RAM (the ROS); the RAM disk pages are the card's own space.
    override func heatOffset(_ address: UInt16) -> Int? {
        if case .dsr(let i) = target(address) { return i }
        return nil
    }

    var cardRAMStatus: CardRAMStatus {
        let size = ramSize >= 0x100000 ? "\(ramSize / 0x100000) MB" : "\(ramSize / 1024)K"
        var mode = "\(size) · bank \(chipBank) page \(page)"
        if isROSOn { mode += " · ROS on" }
        if isRAMBOOn { mode += " · RAMBO" }
        if (split != .single) { mode += isPhoenixSelected ? " · Phoenix half" : " · normal half" }
        if isHidden { mode += " · hidden" }
        var blocks = [">5800"]
        var pages: [Int?] = [ramAddress(page: page, 0).map { $0 / Self.pageSize }]
        if isRAMBOOn {
            for address: UInt16 in [0x6000, 0x6800, 0x7000, 0x7800] {
                blocks.append(String(format: ">%04X", address))
                pages.append(ramboAddress(address).map { $0 / Self.pageSize })
            }
        }
        return CardRAMStatus(name: "Horizon", mode: mode, pageSize: Self.pageSize,
                             pageCount: max(1, ramSize / Self.pageSize), blocks: blocks, pages: pages)
    }

    func physicalByte(_ offset: Int) -> UInt8 { offset < ramSize ? ram[offset] : 0 }

    func setPhysicalByte(_ offset: Int, _ value: UInt8) {
        guard offset < ramSize else { return }
        ram[offset] = value
        modified()
    }

    // MARK: ROS drives, for the Disk Explorer

    /// A RAM drive the ROS made: `letter` from its DSR name (DSK5 → "5"), its sectors from `offset`,
    /// for `readSector`.
    struct Drive: Equatable {
        var letter: Character
        var isPhoenix = false
        var offset: Int
        var sectorCount: Int
        var volumeName: String
    }

    /// Counts RAM and ROS writes, so the Disk Explorer can tell when to read a drive again.
    private(set) var changeCount = 0

    /// The ROS 8's drives (CPU lock held). Its CFG packs them back to back from page 1 (page 0 is
    /// the ROS's own), in the order of the DSR list's DSKx entries, each its VIB's sector count
    /// rounded up to a 2K page. Checked against ROS 8.42c; other ROSes may differ.
    var drives: [Drive] {
        guard isEnabled else { return [] }
        return (split == .single) ? drives(isPhoenix: false) : drives(isPhoenix: false) + drives(isPhoenix: true)
    }

    /// A split card's normal half counts through its own chips from 0, and the Phoenix half from here
    private static let phoenixStart = maxRAMSize

    /// The place in the RAM of an offset in `drives`' count, or nil past the end
    private func drivePosition(_ offset: Int) -> Int? {
        guard offset >= 0 else { return nil }
        guard split != .single else { return offset < ramSize ? offset : nil }
        let isPhoenix = offset >= Self.phoenixStart
        let half = isPhoenix ? offset - Self.phoenixStart : offset
        let chipSize = chipSizeInKB * 1024
        let chip = half / chipSize
        // M8-M15 then M24-M31, or M0-M7 then M16-M23
        let bank = (chip & 0x07) | ((chip & 0x08) << 1) | (isPhoenix ? 0 : Self.halfBank)
        let position = bank * chipSize + half % chipSize
        return (chip < 16 && position < ramSize) ? position : nil
    }

    private func drives(isPhoenix: Bool) -> [Drive] {
        let size = dsrSize
        func byte(_ i: Int) -> UInt8 { i < size ? dsrRAM[i] : 0 }
        func word(_ i: Int) -> Int { Int(byte(i)) << 8 | Int(byte(i + 1)) }
        // The CPU sees the ROS at >4000 from these offsets (see `target`)
        let bases = !hasDSR32K ? [0] : isPhoenix ? [0, 0x2000] : [0x4000, 0x6000]
        var letters: [Character] = []
        for base in bases where byte(base) == 0xaa {
            var link = word(base + 8)
            var seen = 0
            while (link >= 0x4000 && link < 0x6000 && seen < 64) {
                let entry = base + (link - 0x4000)
                let name = (0..<Int(byte(entry + 4))).map { Character(UnicodeScalar(byte(entry + 5 + $0))) }
                if (name.count == 4 && String(name.prefix(3)) == "DSK" && name[3] != " ") {
                    letters.append(name[3])
                }
                link = word(entry)
                seen += 1
            }
            if (!letters.isEmpty) { break }
        }
        var result: [Drive] = []
        var offset = Self.pageSize + (isPhoenix ? Self.phoenixStart : 0)
        for letter in letters {
            guard let vib = readSector(at: offset), Array(vib[13...15]) == Array("DSK".utf8) else { break }
            let count = Int(vib[10]) << 8 | Int(vib[11])
            let pages = (count * 256 + Self.pageSize - 1) / Self.pageSize
            guard count > 0, drivePosition(offset + pages * Self.pageSize - 1) != nil else { break }
            let name = String(vib[0..<10].map { Character(UnicodeScalar($0)) })
            result.append(Drive(letter: letter, isPhoenix: isPhoenix, offset: offset, sectorCount: count,
                                volumeName: name.trimmingCharacters(in: .whitespaces)))
            offset += pages * Self.pageSize
        }
        return result
    }

    /// The 256 bytes at a drive's sector, `offset` as in `drives` (CPU lock held). Sectors never cross a chip.
    func readSector(at offset: Int) -> [UInt8]? {
        guard let position = drivePosition(offset) else { return nil }
        return Array(ram[position..<(position + 256)])
    }

    /// Writes a drive's sector at `offset` (CPU lock held).
    func writeSector(at offset: Int, _ data: [UInt8]) -> Bool {
        guard data.count == 256, let position = drivePosition(offset) else { return false }
        for i in 0..<256 { ram[position + i] = data[i] }
        modified()
        return true
    }

    // MARK: NVRAM file (MAME's layout: the RAM, then the ROS)

    static var fileURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent("Horizon", isDirectory: true).appendingPathComponent("horizon.nvram")
    }

    /// The RAM and ROS as one file, for Save RAM and the autosave. CPU lock held.
    var nvramData: Data {
        var data = Data(buffer: fittedRAM)
        data.append(UnsafeBufferPointer(rebasing: dsrRAM[0..<dsrSize]))
        return data
    }

    /// As MAME's nvram_read: the ROS is the file's last `dsrSize` bytes, the RAM what comes before
    /// it (a short file leaves the rest zero). A file shorter than the ROS loads nothing.
    @discardableResult
    func load(_ data: Data) -> Bool {
        fileLoaded = true
        let ramCount = data.count - dsrSize
        guard ramCount >= 0 else { return false }
        fittedRAM.update(repeating: 0)
        dsrRAM.initialize(repeating: 0)
        let bytes = [UInt8](data)
        for i in 0..<min(ramCount, ramSize) { ram[i] = bytes[i] }
        for i in 0..<dsrSize { dsrRAM[i] = bytes[ramCount + i] }
        modified()
        return true
    }

    /// Erases the RAM and the ROS (Settings' Clear RAM).
    func clear() {
        fileLoaded = true
        fittedRAM.update(repeating: 0)
        dsrRAM.initialize(repeating: 0)
        modified()
    }

    private func loadFileIfNeeded() {
        guard !fileLoaded else { return }
        fileLoaded = true
        if let url = Self.fileURL, let data = try? Data(contentsOf: url) {
            load(data)
            saveScheduled = false
        }
    }

    /// Called with the CPU lock held: saves within 5 s.
    private func modified() {
        changeCount &+= 1
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.saveNow() }
    }

    /// Writes the file now (quit, removing the card, the timer).
    func saveNow() {
        let data: Data? = TMS9900CPU.shared.synchronized {
            guard saveScheduled else { return nil }
            saveScheduled = false
            return nvramData
        }
        guard let data = data, let url = Self.fileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            print("HorizonRAMDisk: couldn't save \(url.path): \(error)")
        }
    }

    /// One line for Settings and the MCP tool.
    var statusText: String {
        "CRU >\(String(format: "%04X", cruAddress * 2))" + (phoenixCRUAddress.map { " and >\(String(format: "%04X", $0 * 2))" } ?? "")
            + ", \(cardRAMStatus.mode)"
            + (hasDSR32K ? ", 32K ROS" : ", 8K ROS") + (has32K ? ", 32K on card" : "") + (hasRAMBO ? ", RAMBO" : "")
    }

    // MARK: Saved state

    struct SavedState: Codable {
        var latch1: UInt8
        var latch2: UInt8
        var nvram: Data
        var opt32K: Data
        var isPhoenixSelected: Bool? = nil
    }

    var savedState: SavedState {
        SavedState(latch1: latch1, latch2: latch2, nvram: nvramData, opt32K: Data(buffer: optRAM),
                   isPhoenixSelected: isPhoenixSelected)
    }

    func restore(_ state: SavedState) {
        load(state.nvram)
        _ = state.opt32K.copyBytes(to: optRAM)
        latch1 = isHidden ? 0 : state.latch1
        latch2 = isHidden ? 0 : state.latch2
        isPhoenixSelected = (state.isPhoenixSelected ?? false) && split != .single
        updatePrefix()
    }
}

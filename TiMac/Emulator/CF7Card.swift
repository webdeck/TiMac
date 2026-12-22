//
//  CF7Card.swift
//  TiMac
//
//  Jaime Malilong's CF7+ and nanoPEB: a DSR that keeps DSK1-DSK3 in 400K volumes on a CompactFlash
//  card. Decoding from the nanoPEB's logic (nanoPEB_SIO.vhdl) and DSR source; the CF7+'s from its
//  DSR and CFMGR. The nanoPEB's serial half, at >1300, is `RS232Card`'s nanoPEB mode. See docs/cf7.md.
//

import Foundation

final class CF7Card: DSRMemoryPool {
    enum Adapter: String, CaseIterable, Identifiable {
        case cf7 = "cf7", nanoPEB = "nanopeb"
        var id: String { rawValue }
        var name: String { self == .cf7 ? "CF7+" : "nanoPEB" }
        var rom: BIOSStore.ROM { self == .cf7 ? .cf7DSR : .nanoPEBROM }
        /// Where the disk DSR is in its ROM file
        var romOffset: Int { self == .cf7 ? 0 : 0x8000 }
        var hasROM: Bool { BIOSStore.shared.data(rom) != nil }
        /// The CF's registers in the card's space: read here, written at the second
        var readRange: Range<Int> { self == .cf7 ? 0x1e00..<0x1f00 : 0x1f80..<0x1fc0 }
        var writeRange: Range<Int> { self == .cf7 ? 0x1f00..<0x2000 : 0x1fc0..<0x2000 }
    }

    static let defaultCRUBase: UInt16 = 0x1100
    static let adapterKey = "CF7Adapter"
    static let cruBaseKey = "CF7CRUBase"

    struct Configuration: Equatable {
        /// nil: no adapter
        var adapter: Adapter? = nil
        var cruBase = CF7Card.defaultCRUBase

        /// As fitted: none without its ROM
        static var saved: Configuration {
            let defaults = UserDefaults.standard
            let adapter = defaults.string(forKey: adapterKey).flatMap(Adapter.init(rawValue:))
            let base = UInt16(truncatingIfNeeded: defaults.integer(forKey: cruBaseKey))
            return Configuration(adapter: adapter?.hasROM == true ? adapter : nil,
                                 cruBase: SettingsModel.tipiCRUChoices.contains(base) ? base : defaultCRUBase)
        }

        func save() {
            UserDefaults.standard.set(adapter?.rawValue ?? "", forKey: adapterKey)
            UserDefaults.standard.set(Int(cruBase), forKey: cruBaseKey)
        }
    }

    private(set) var adapter = Adapter.cf7
    let drive = ATADrive(index: 0, isCompactFlash: true)
    private(set) var isSelected = false
    /// SET FEATURES >01: the CF takes a word as two byte accesses. Otherwise (>81, power-up) each
    /// access moves a word and the TI's 8-bit bus sees its low half.
    private(set) var is8Bit = false
    /// In 8-bit mode, the first half of a word: read ahead, or waiting for the second
    private var halfWord: UInt8? = nil

    /// Emulated time, for the activity lights and the log
    private(set) var now: EmuTime = 0
    let driveActivity: UnsafeMutablePointer<DriveActivity>
    /// Counts sector writes, for the Disk Explorer's catalog
    private(set) var diskWriteCount = 0

    init() {
        driveActivity = .allocate(capacity: 1)
        driveActivity.initialize(to: DriveActivity())
        super.init(cruAddress: Self.defaultCRUBase / 2)
        isEnabled = false
        drive.onCommand = { [unowned self] _, command, lba, count, isLBA in
            var text = ATADrive.commandName(command)
            if [0x20, 0x21, 0x30, 0x31, 0x40, 0x41, 0xc4, 0xc5].contains(command) {
                let volume = lba / CF7VolumeFormat.sectorsPerVolume + 1
                text += String(format: " %@ >%X ×%d (volume %d, sector %d)", isLBA ? "LBA" : "CHS→", lba, count,
                               volume, lba % CF7VolumeFormat.sectorsPerVolume)
            }
            DiskCommandLog.shared.add(time: now, source: "CF", text)
        }
    }

    /// Applies the settings (inside a system reset's `prepare`).
    func configure(_ adapter: Adapter) {
        self.adapter = adapter
        loadBIOSROM(adapter.rom, from: adapter.romOffset, count: Self.dsrMemorySize)
    }

    // MARK: Registers

    /// The CF is on the odd bytes: A12-A14 pick the register, A11 the control block.
    private static func register(_ offset: Int) -> Int { (offset >> 1) & 7 }

    private func readRegister(_ offset: Int) -> UInt8 {
        guard drive.isPresent else { return 0xff }
        let reg = Self.register(offset)
        if (offset & 0x10 != 0) { return UInt8(drive.readCS1(reg) & 0xff) }
        guard reg == 0 && is8Bit else {
            let value = drive.readCS0(reg)
            noteActivity()
            return UInt8(value & 0xff)
        }
        if let high = halfWord {
            halfWord = nil
            return high
        }
        let word = drive.readCS0(0)
        halfWord = UInt8(word >> 8)
        noteActivity()
        return UInt8(word & 0xff)
    }

    private func writeRegister(_ offset: Int, _ value: UInt8) {
        let reg = Self.register(offset)
        if (offset & 0x10 != 0) {
            halfWord = nil
            drive.writeCS1(reg, UInt16(value))
            return
        }
        if (reg == 0 && is8Bit) {
            guard let low = halfWord else { halfWord = value; return }
            halfWord = nil
            drive.writeCS0(0, UInt16(value) << 8 | UInt16(low))
        } else {
            drive.writeCS0(reg, UInt16(value))
        }
        if (reg == 7) {
            halfWord = nil
            if (value == 0xef) {
                if (drive.feature == 0x01) { is8Bit = true }
                if (drive.feature == 0x81) { is8Bit = false }
            }
        }
        noteActivity()
    }

    private func noteActivity() {
        guard drive.activity.read || drive.activity.write else { return }
        driveActivity.pointee.lastAccess = now
        if (drive.activity.read) { driveActivity.pointee.lastRead = now }
        if (drive.activity.write) {
            driveActivity.pointee.lastWrite = now
            diskWriteCount &+= 1
        }
        drive.activity = (false, false)
    }

    // MARK: Memory

    /// ROM up to the registers, nothing in the write range (so a read before a write is harmless).
    override func getWord(_ address: UInt16) -> UInt16 {
        let a = Int(address & 0x1ffe)
        if (a < adapter.readRange.lowerBound) { return UInt16(bytes[a]) << 8 | UInt16(bytes[a + 1]) }
        return adapter.readRange.contains(a) ? UInt16(readRegister(a)) : 0
    }

    override func setWord(_ address: UInt16, _ value: UInt16) {
        let a = Int(address & 0x1ffe)
        if adapter.writeRange.contains(a) { writeRegister(a, UInt8(value & 0xff)) }
    }

    override func getByte(_ address: UInt16) -> UInt8 {
        let word = getWord(address)
        return address & 1 == 0 ? UInt8(word >> 8) : UInt8(word & 0xff)
    }

    override func setByte(_ address: UInt16, _ value: UInt8) {
        if (address & 1 != 0) { setWord(address, UInt16(value)) }
    }

    /// Without side effects: the ROM; the registers read as 0.
    override func peekWord(_ address: UInt16) -> UInt16 {
        let a = Int(address & 0x1ffe)
        return a < adapter.readRange.lowerBound ? UInt16(bytes[a]) << 8 | UInt16(bytes[a + 1]) : 0
    }

    override func isWritable(_ address: UInt16) -> Bool { adapter.writeRange.contains(Int(address & 0x1fff)) }

    override func heatOffset(_ address: UInt16) -> Int? {
        let a = Int(address & 0x1fff)
        return a < adapter.readRange.lowerBound ? a : nil
    }

    @inline(__always)
    func advance(cycles: Int) {
        now += EmuTime(cycles) * (1000.0 / 3.0)
    }

    // MARK: CRU

    /// The nanoPEB's select bit reads back; nothing on the CF7+ is known to.
    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        return (adapter == .nanoPEB && cruAddress & 0x7f == 0) ? isSelected : nil
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        if (cruAddress & 0x7f == 0) { isSelected = bit }
    }

    override func cruBitName(_ bit: Int) -> String? {
        switch bit {
        case 0: return "card select (ROM at >4000, CF at " + (adapter == .cf7 ? ">5E00 and >5F00)" : ">5F80 and >5FC0)")
        case 1: return adapter == .nanoPEB ? "second 32K RAM bank (not fitted)" : nil
        default: return nil
        }
    }

    override func resetCard() {
        isSelected = false
        is8Bit = false
        halfWord = nil
        drive.reset()
    }

    /// Puts a card image in, or takes it out with nil (CPU lock held).
    func attach(_ image: ATAImage?, url: URL?) {
        drive.attach(image, url: url)
        is8Bit = false
        halfWord = nil
        diskWriteCount &+= 1   // so the Disk Explorer reads the new card
    }

    // MARK: Volumes, for the Disk Explorer (CPU lock held)

    var volumeCount: Int { drive.image.map { CF7VolumeFormat.volumeCount(cardSectors: $0.sectorCount) } ?? 0 }

    func readSector(volume: Int, _ sector: Int) -> [UInt8]? {
        CF7VolumeSectors(volume: volume, readCardSector: { [drive] in drive.image?.read($0) }).readSector(sector)
    }

    @discardableResult
    func writeSector(volume: Int, _ sector: Int, _ data: [UInt8]) -> Bool {
        let lba = CF7VolumeFormat.cardSector(volume: volume, sector: sector)
        guard data.count >= 256, (1...max(1, volumeCount)).contains(volume), (0..<CF7VolumeFormat.sectorsPerVolume).contains(sector),
              let image = drive.image, var card = image.read(lba) else { return false }
        CF7VolumeFormat.pack(data, into: &card)
        diskWriteCount &+= 1
        return image.write(lba, card)
    }

    /// A formatted volume's name
    func volumeName(_ volume: Int) -> String? {
        guard let vib = readSector(volume: volume, 0), CF7VolumeFormat.isVolume(vib: vib) else { return nil }
        return String(decoding: vib[0..<10], as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    /// The volumes in DSK1-DSK3, as saved on the card
    var mounts: [Int] { readSector(volume: 1, 0).map(CF7VolumeFormat.mounts) ?? [] }

    /// One line for Settings and the MCP tool
    var statusText: String {
        String(format: "%@, CRU >%04X, %@, %d volumes", adapter.name, Int(cruAddress) * 2,
               drive.url?.lastPathComponent ?? "no card", volumeCount)
    }

    // MARK: Saved state

    struct SavedState: Codable {
        var isSelected: Bool
        var is8Bit: Bool
        var halfWord: UInt8?
        var drive: ATADrive.SavedState
    }

    var savedState: SavedState {
        SavedState(isSelected: isSelected, is8Bit: is8Bit, halfWord: halfWord, drive: drive.savedState)
    }

    func restore(_ state: SavedState) {
        isSelected = state.isSelected
        is8Bit = state.is8Bit
        halfWord = state.halfWord
        drive.restore(state.drive)
    }
}

//
//  NouspikelIDE.swift
//  TiMac
//
//  Thierry Nouspikel's IDE card, ported from MAME's src/devices/bus/ti99/peb/tn_ide.cpp
//  (LGPL-2.1+, copyright Michael Zapf). TI-99/4A mode only (SW2 at TI99, no Geneve decoding);
//  the drive reset (CRU bit 7) and SW3's power-off interrupt reset aren't emulated, as in MAME.
//

import Foundation

/// The card has no ROM: its DSR lives in 512K of SRAM, kept by the battery (here, a file).
/// CRU bit 0 maps it at >4000->5FFF: >4000->4FFF is page 0 unless bit 3 is on, >5000->5FFF the
/// selected page. With bit 1 equal to the "map at boot" switch (SRAM), >4000->40FF instead holds
/// the clock's XRAM, its registers and the two ATA register blocks. Bit 4 maps the selected page at
/// >6000->7FFF (RAMBO). Two 74543 latches make 16-bit ATA words of the TI's two byte accesses.
final class NouspikelIDE: DSRMemoryPool, RAMBOCard {
    static let defaultCRUBase: UInt16 = 0x1000
    static let sramSize = 0x80000

    static let enabledKey = "IDEEnabled"
    static let cruBaseKey = "IDECRUBase"
    static let clockKey = "IDEClock"

    enum ClockChip: Int, CaseIterable, Identifiable, Codable {
        case rtc65271 = 0, bq4847 = 1, bq4842 = 2, bq4852 = 3
        var id: Int { rawValue }
        var name: String {
            switch self {
            case .rtc65271: return "RTC-65271"
            case .bq4847: return "bq4847"
            case .bq4842: return "bq4842 (128K)"
            case .bq4852: return "bq4852 (512K)"
            }
        }
        /// The bq4842/4852 are the SRAM themselves
        var memSize: Int? {
            switch self {
            case .bq4842: return 0x20000
            case .bq4852: return 0x80000
            default: return nil
            }
        }
    }

    private(set) var clockChip = ClockChip.bq4847
    /// The "map at boot time" switch: SRAM (true) puts the registers at >4000 when CRU bit 1 is on
    let mapsSRAMAtBoot = true

    private let sram: UnsafeMutableBufferPointer<UInt8>
    private(set) var rtc65 = RTC65271()
    private(set) var bq47 = BQ4847()
    /// The bq4842/4852 clock (their registers are in the SRAM)
    private(set) var bq48x2Clock = HostClock()

    let drives = [ATADrive(index: 0), ATADrive(index: 1)]

    /// The LS259 (CRU bits 0-7) and the SRAM page (A9-A14 of a write while bit 2 is on)
    private(set) var latch: UInt8 = 0
    private(set) var page = 0
    /// The 74543s: what the TI reads (from the drive), what it writes (to the drive)
    private(set) var readLatch: UInt16 = 0
    private(set) var writeLatch: UInt16 = 0
    private(set) var isInterruptAsserted = false

    /// Emulated time, for the activity lights and the log
    private(set) var now: EmuTime = 0
    /// Master and slave activity, as the HFDC keeps it
    let driveActivity: UnsafeMutablePointer<DriveActivity>
    /// What the explorer's IDE tab shows; counts every register or SRAM change
    private(set) var changeCount = 0
    /// Counts sector writes, for the Disk Explorer's catalog
    private(set) var diskWriteCount = 0

    private var fileLoaded = false
    private var saveScheduled = false

    init() {
        sram = .allocate(capacity: Self.sramSize)
        sram.initialize(repeating: 0)
        driveActivity = .allocate(capacity: 2)
        driveActivity.initialize(repeating: DriveActivity(), count: 2)
        super.init(cruAddress: Self.defaultCRUBase / 2)
        isEnabled = false
        for drive in drives {
            drive.onCommand = { [unowned self] drive, command, lba, count, isLBA in
                logCommand(drive, command, lba, count, isLBA)
            }
        }
    }

    // MARK: Configuration

    struct Configuration: Equatable {
        var isEnabled = false
        var cruBase = NouspikelIDE.defaultCRUBase
        var clockChip = ClockChip.bq4847

        static var saved: Configuration {
            let defaults = UserDefaults.standard
            var c = Configuration()
            c.isEnabled = defaults.bool(forKey: enabledKey)
            let base = UInt16(truncatingIfNeeded: defaults.integer(forKey: cruBaseKey))
            c.cruBase = SettingsModel.tipiCRUChoices.contains(base) ? base : NouspikelIDE.defaultCRUBase
            if let raw = defaults.object(forKey: clockKey) as? Int, let chip = ClockChip(rawValue: raw) {
                c.clockChip = chip
            }
            return c
        }

        func save() {
            let defaults = UserDefaults.standard
            defaults.set(isEnabled, forKey: enabledKey)
            defaults.set(Int(cruBase), forKey: cruBaseKey)
            defaults.set(clockChip.rawValue, forKey: clockKey)
        }
    }

    /// Applies the settings (inside a system reset's `prepare`).
    func configure(clockChip: ClockChip) {
        self.clockChip = clockChip
    }

    // MARK: Decoding

    private func q(_ bit: Int) -> Bool { (latch >> UInt8(bit)) & 1 != 0 }

    private enum Target {
        case sram(Int)
        case xram(Int)
        case rtc(Int)
        /// cs1 (command block, >4040) or cs3 (control block, >4060)
        case ata(controlBlock: Bool, Int)
        case none
    }

    /// The card's TI/Geneve DIP switch, which always matches the console
    private var isEvenByteFirst: Bool { MemoryBus.shared.geneve != nil }

    /// `offset` is the address in >4000->7FFF less >4000 (>2000 and up is the RAMBO window).
    private func target(_ offset: Int) -> Target {
        let inDSR = offset < 0x2000
        let mmap = inDSR && (offset & 0x1f00) == 0 && q(0) && (q(1) == mapsSRAMAtBoot)
        if mmap {
            switch offset & 0x60 {
            case 0x00: return .xram(offset)
            case 0x20: return .rtc(offset)
            case 0x40: return .ata(controlBlock: false, offset)
            default: return .ata(controlBlock: true, offset)
            }
        }
        guard (inDSR && q(0)) || (!inDSR && q(4)) else { return .none }
        // >4000->4FFF is page 0 unless bit 3 is on
        let p = ((offset & 0x3000) == 0 && !q(3)) ? 0 : page
        return .sram((offset & 0x1fff) | (p << 13))
    }

    /// The byte in the chip: the bq4842's 128K repeats
    private func chipAddress(_ address: Int) -> Int { address & ((clockChip.memSize ?? Self.sramSize) - 1) }

    private func read(_ offset: Int) -> UInt8 {
        switch target(offset) {
        case .sram(let address):
            let a = chipAddress(address)
            if let size = clockChip.memSize, BQ48x2.register(a, memSize: size) != nil {
                BQ48x2.refresh(sram, memSize: size, clock: bq48x2Clock)
            }
            return sram[a]
        case .xram(let offset):
            return clockChip == .rtc65271 ? rtc65.readXRAM((offset & 0x1f) | ((offset & 0x80) >> 2)) : 0
        case .rtc(let offset):
            switch clockChip {
            case .rtc65271: return (offset & 0x10) != 0 ? rtc65.readRTC(data: true) : 0
            case .bq4847: return bq47.read((offset & 0x1e) >> 1)
            default: return 0
            }
        case .ata(let controlBlock, let offset):
            let even = (offset & 1) == 0
            // The TI reads the odd byte first, the Geneve the even one; that access fetches the word (not in
            // the upper half, >4050/>4070, so a read-before-write there leaves the drive alone)
            if even == isEvenByteFirst {
                readLatch = (offset & 0x10) == 0 ? busRead(controlBlock, (offset >> 1) & 7) : 0
            }
            return even ? UInt8(readLatch & 0xff) : UInt8(readLatch >> 8)
        case .none:
            return 0
        }
    }

    private func write(_ offset: Int, _ value: UInt8) {
        switch target(offset) {
        case .sram(let address):
            if q(2) { page = (offset & 0x7e) >> 1 }
            // Bit 5 protects the SRAM
            guard !q(5) else { return }
            let a = chipAddress(address)
            if let size = clockChip.memSize, let reg = BQ48x2.register(a, memSize: size) {
                guard BQ48x2.write(reg, value, sram: sram, memSize: size, clock: &bq48x2Clock) else { return }
            }
            sram[a] = value
            modified()
        case .xram(let offset):
            if clockChip == .rtc65271 {
                rtc65.writeXRAM((offset & 0x1f) | ((offset & 0x80) >> 2), value)
                modified()
            }
        case .rtc(let offset):
            switch clockChip {
            case .rtc65271: rtc65.writeRTC(data: (offset & 0x10) != 0, value)
            case .bq4847: bq47.write((offset & 0x1e) >> 1, value)
            default: return
            }
            modified()
        case .ata(let controlBlock, let offset):
            // The odd byte is the high half; the second byte completes the word and sends it
            let even = (offset & 1) == 0
            writeLatch = even ? (writeLatch & 0xff00) | UInt16(value) : (writeLatch & 0x00ff) | UInt16(value) << 8
            if even != isEvenByteFirst { busWrite(controlBlock, (offset >> 1) & 7, writeLatch) }
        case .none:
            return
        }
    }

    override func getByte(_ address: UInt16) -> UInt8 { read(Int(address & 0x1fff)) }

    override func setByte(_ address: UInt16, _ value: UInt8) { write(Int(address & 0x1fff), value) }

    /// The console's multiplexer reads and writes the odd byte first.
    override func getWord(_ address: UInt16) -> UInt16 {
        let a = Int(address & 0x1ffe)
        let low = read(a + 1)
        return UInt16(read(a)) << 8 | UInt16(low)
    }

    override func setWord(_ address: UInt16, _ value: UInt16) {
        let a = Int(address & 0x1ffe)
        write(a + 1, UInt8(value & 0xff))
        write(a, UInt8(value >> 8))
    }

    /// Without side effects: SRAM, else the latched ATA word.
    override func peekWord(_ address: UInt16) -> UInt16 {
        switch target(Int(address & 0x1ffe)) {
        case .sram(let a):
            let b = chipAddress(a)
            return UInt16(sram[b]) << 8 | UInt16(sram[b + 1])
        case .ata: return readLatch
        default: return 0
        }
    }

    override func isWritable(_ address: UInt16) -> Bool {
        if case .none = target(Int(address & 0x1fff)) { return false }
        return true
    }

    override func heatOffset(_ address: UInt16) -> Int? {
        if case .sram(let a) = target(Int(address & 0x1fff)) { return chipAddress(a) }
        return nil
    }

    override var dsrImageSize: Int { clockChip.memSize ?? Self.sramSize }
    override var dsrImagePageSize: Int { DSRMemoryPool.dsrMemorySize }
    override func dsrImageByte(_ offset: Int) -> UInt8 { sram[offset % dsrImageSize] }
    override func setDSRImageByte(_ offset: Int, _ value: UInt8) {
        sram[offset % dsrImageSize] = value
        modified()
    }

    // MARK: RAMBO (>6000->7FFF while CRU bit 4 is on)

    var isRAMBOMapped: Bool { isEnabled && q(4) }

    func ramboRead(_ address: UInt16) -> UInt8? {
        guard isRAMBOMapped else { return nil }
        return read(Int(address) - 0x4000)
    }

    func ramboWrite(_ address: UInt16, _ value: UInt8) {
        guard isRAMBOMapped else { return }
        write(Int(address) - 0x4000, value)
    }

    // MARK: ATA bus

    /// The drive DEV selects (both hold the same device/head register).
    private var selectedDrive: ATADrive { drives[Int(drives[0].deviceHead >> 4) & 1] }

    private func busRead(_ controlBlock: Bool, _ reg: Int) -> UInt16 {
        let drive = selectedDrive
        guard drive.isPresent else { return 0 }
        let value = controlBlock ? drive.readCS1(reg) : drive.readCS0(reg)
        afterBusAccess(drive)
        return value
    }

    private func busWrite(_ controlBlock: Bool, _ reg: Int, _ value: UInt16) {
        for drive in drives {
            if controlBlock { drive.writeCS1(reg, value) } else { drive.writeCS0(reg, value) }
        }
        afterBusAccess(selectedDrive)
    }

    private func afterBusAccess(_ drive: ATADrive) {
        changeCount &+= 1
        if (drive.activity.read || drive.activity.write) {
            let entry = driveActivity + drive.index
            entry.pointee.lastAccess = now
            if drive.activity.read { entry.pointee.lastRead = now }
            if drive.activity.write {
                entry.pointee.lastWrite = now
                diskWriteCount &+= 1
            }
            drive.activity = (false, false)
        }
        updateInterrupt()
    }

    /// INTA from the drives' INTRQ while CRU bit 6 is on.
    private func updateInterrupt() {
        let asserted = q(6) && drives.contains { $0.isPresent && $0.interruptLine }
        if (asserted != isInterruptAsserted) {
            isInterruptAsserted = asserted
            TMS9901CRU.shared.setPeripheralInterrupt(.ide, asserted: asserted)
        }
    }

    var ideInterrupt: Bool { drives.contains { $0.isPresent && $0.interruptLine } }

    @inline(__always)
    func advance(cycles: Int) {
        now += EmuTime(cycles) * (1000.0 / 3.0)
    }

    private func logCommand(_ drive: ATADrive, _ command: UInt8, _ lba: Int, _ count: Int, _ isLBA: Bool) {
        let name = ATADrive.commandName(command)
        var text = name
        switch command {
        case 0x20, 0x21, 0x30, 0x31, 0x40, 0x41, 0xc4, 0xc5:
            text += String(format: " %@ >%X ×%d", isLBA ? "LBA" : "CHS→", lba, count)
        default:
            break
        }
        DiskCommandLog.shared.add(time: now, source: drive.index == 0 ? "IDE master" : "IDE slave", text)
    }

    // MARK: CRU

    /// Eight bits, repeating through the card's 128.
    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        switch cruAddress & 7 {
        case 0: return ideInterrupt
        case 1: return mapsSRAMAtBoot
        case 2: return true             // RTC interrupt line high: none
        case 3: return true
        case 4: return q(4)
        case 5: return q(5)
        default: return false
        }
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        let mask = UInt8(1) << UInt8(cruAddress & 7)
        latch = bit ? (latch | mask) : (latch & ~mask)
        changeCount &+= 1
        if (mask == 0x40) { updateInterrupt() }
    }

    static let bitNames = ["card on (SRAM at >4000)", "registers at >4000 (with switch)", "page select by writes",
                           "page at >4000 too", "RAMBO: page at >6000", "SRAM write protect",
                           "IDE interrupt enable", "drive reset"]
    static let readBitNames = ["IDE interrupt", "map switch", "clock interrupt (1 = none)", "always 1",
                               "RAMBO", "write protect", "", ""]

    override func cruBitName(_ bit: Int) -> String? {
        let i = bit & 7
        return "out: \(Self.bitNames[i])" + (Self.readBitNames[i].isEmpty ? "" : "; in: \(Self.readBitNames[i])")
    }

    /// The RESET line clears the LS259 and the page.
    override func resetCard() {
        latch = 0
        page = 0
        readLatch = 0
        writeLatch = 0
        for drive in drives { drive.reset() }
        updateInterrupt()
    }

    override func enable() {
        loadFileIfNeeded()
    }

    override func disable() {
        if isInterruptAsserted {
            isInterruptAsserted = false
            TMS9901CRU.shared.setPeripheralInterrupt(.ide, asserted: false)
        }
        if saveScheduled { saveNow() }
    }

    // MARK: Drive sectors, for the Disk Explorer (CPU lock held)

    /// One IDEn volume: the drive and where it starts, in 512-byte sectors.
    struct Volume: Equatable {
        var number: Int
        var drive: Int
        var partition: Int
        var start: Int
        var count: Int
    }

    /// IDE1-IDE8 as the DSR numbers them: the master's partitions, then the slave's; a drive with
    /// no partition table is one volume. (Du2k's Appendix H: sector 0 with >FFFF AUs and "PT".)
    var volumes: [Volume] {
        var list: [Volume] = []
        for drive in drives {
            guard let image = drive.image, let s0 = image.read(0) else { continue }
            for p in IDEVolumeFormat.partitions(sector0: s0, driveSectors: image.sectorCount) {
                list.append(Volume(number: list.count + 1, drive: drive.index, partition: p.partition, start: p.start, count: p.count))
            }
        }
        return Array(list.prefix(8))
    }

    /// TI sector `sector` (256 bytes) of a volume: two to each 512-byte drive sector.
    func readSector(_ volume: Volume, _ sector: Int) -> [UInt8]? {
        guard sector >= 0, sector / 2 < volume.count, let data = drives[volume.drive].image?.read(volume.start + sector / 2) else { return nil }
        let half = (sector & 1) * 256
        return Array(data[half..<half + 256])
    }

    @discardableResult
    func writeSector(_ volume: Volume, _ sector: Int, _ bytes: [UInt8]) -> Bool {
        let lba = volume.start + sector / 2
        guard sector >= 0, sector / 2 < volume.count, let image = drives[volume.drive].image,
              var data = image.read(lba) else { return false }
        let half = (sector & 1) * 256
        data.replaceSubrange(half..<half + 256, with: bytes.prefix(256))
        diskWriteCount &+= 1
        return image.write(lba, data)
    }

    // MARK: NVRAM file (the SRAM, the RTC-65271's registers and XRAM, the bq4847's registers, the clock offsets)

    static var fileURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent("NouspikelIDE", isDirectory: true).appendingPathComponent("ide.nvram")
    }

    private struct ClockState: Codable {
        var rtc65: RTC65271
        var bq47: BQ4847
        var bq48x2: HostClock
    }

    /// The SRAM, then the clocks as JSON.
    var nvramData: Data {
        var data = Data(buffer: sram)
        data.append((try? JSONEncoder().encode(ClockState(rtc65: rtc65, bq47: bq47, bq48x2: bq48x2Clock))) ?? Data())
        return data
    }

    /// The SRAM from the file's first 512K (a shorter file, as an SRAM image to import, fills what
    /// it has); the clocks from what follows, if anything.
    func load(_ data: Data) {
        fileLoaded = true
        sram.initialize(repeating: 0)
        _ = data.prefix(Self.sramSize).copyBytes(to: sram)
        if data.count > Self.sramSize, let clocks = try? JSONDecoder().decode(ClockState.self, from: data.dropFirst(Self.sramSize)) {
            rtc65 = clocks.rtc65
            bq47 = clocks.bq47
            bq48x2Clock = clocks.bq48x2
        }
        modified()
    }

    /// Erases the SRAM (Settings' Clear SRAM); the clocks keep their time.
    func clear() {
        fileLoaded = true
        sram.initialize(repeating: 0)
        modified()
    }

    /// Whether the SRAM holds a DSR (an >AA header at >4000).
    var hasDSR: Bool { sram[0] == 0xaa }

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
            print("NouspikelIDE: couldn't save \(url.path): \(error)")
        }
    }

    /// The clock's time, for the explorer and the MCP tool.
    var clockDate: Date {
        switch clockChip {
        case .rtc65271: return rtc65.clock.date
        case .bq4847: return bq47.clock.date
        default: return bq48x2Clock.date
        }
    }

    /// The clock's 16 (or 64) registers as the TI would read them now, without side effects.
    var clockRegisters: [UInt8] {
        switch clockChip {
        case .rtc65271:
            var copy = rtc65
            return (0..<64).map { i in copy.index = i; return copy.readRTC(data: true) }
        case .bq4847:
            var copy = bq47
            return (0..<16).map { copy.read($0) }
        default:
            let size = clockChip.memSize!
            BQ48x2.refresh(sram, memSize: size, clock: bq48x2Clock)
            return (0..<16).map { sram[size - 1 - $0] }
        }
    }

    /// One line for Settings and the MCP tool.
    var statusText: String {
        let names = drives.map { $0.url?.lastPathComponent ?? "none" }
        return String(format: "CRU >%04X, %@, SRAM %@, master %@, slave %@", Int(cruAddress) * 2, clockChip.name,
                      hasDSR ? "holds a DSR" : "empty", names[0], names[1])
    }

    // MARK: Saved state

    struct SavedState: Codable {
        var latch: UInt8
        var page: Int
        var readLatch: UInt16
        var writeLatch: UInt16
        var nvram: Data
        var drives: [ATADrive.SavedState]
    }

    var savedState: SavedState {
        SavedState(latch: latch, page: page, readLatch: readLatch, writeLatch: writeLatch,
                   nvram: nvramData, drives: drives.map(\.savedState))
    }

    func restore(_ state: SavedState) {
        load(state.nvram)
        latch = state.latch
        page = state.page
        readLatch = state.readLatch
        writeLatch = state.writeLatch
        for (drive, s) in zip(drives, state.drives) { drive.restore(s) }
        isInterruptAsserted = false
        updateInterrupt()
    }
}

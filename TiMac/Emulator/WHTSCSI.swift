//
//  WHTSCSI.swift
//  TiMac
//
//  Western Horizon Technologies' SCSI host adapter, ported from MAME's
//  src/devices/bus/ti99/peb/scsicard.cpp (LGPL-2.1+, copyright Michael Zapf), with the block mode
//  and EOP lines MAME leaves out, from MDOS's SCSI driver (docs/scsi.md).
//

import Foundation

/// 64K of EPROM in 8K banks, 32K of SRAM in 4K banks (no battery) and an NCR 53C80. The controller
/// is at >4FE0 and the SRAM at >5000; CRU bit 5 swaps the two halves.
final class WHTSCSI: DSRMemoryPool {
    static let defaultCRUBase: UInt16 = 0x1200
    static let romSize = 0x10000
    static let sramSize = 0x8000
    /// IDs 0-6; the card is 7
    static let deviceCount = 7

    static let enabledKey = "SCSIEnabled"
    static let cruBaseKey = "SCSICRUBase"
    static let versionKey = "SCSIDSRVersion"
    static let blockModeKey = "SCSIBlockMode"

    /// The DSR versions, the default first
    static let versions: [(name: String, rom: BIOSStore.ROM)] = [("1.5", .scsiDSR15), ("1.6b", .scsiDSR16b)]
    static var hasROM: Bool { versions.contains { BIOSStore.shared.data($0.rom) != nil } }

    @ReadByWindows private var rom = [UInt8](repeating: 0xff, count: WHTSCSI.romSize)
    private let sram: UnsafeMutableBufferPointer<UInt8>
    /// The DSR loaded, or nil without its ROM
    private(set) var version: String?

    let controller = NCR5380()

    /// SW2-1, read at CRU bit 3
    var blockModeSwitch = false

    /// CRU bits 0-15 as last written
    private(set) var latch: UInt16 = 0
    private(set) var isInterruptAsserted = false

    /// Emulated time, for the activity lights and the log
    private(set) var now: EmuTime = 0
    let driveActivity: UnsafeMutablePointer<DriveActivity>
    /// Counts sector writes, for the Disk Explorer's catalog
    private(set) var diskWriteCount = 0
    private var hasReportedHang = false

    /// The CD-ROMs, for the audio callback
    private let audioLock = NSLock()
    private var cdroms: [SCSICDROM] = []

    init() {
        sram = .allocate(capacity: Self.sramSize)
        sram.initialize(repeating: 0)
        driveActivity = .allocate(capacity: Self.deviceCount)
        driveActivity.initialize(repeating: DriveActivity(), count: Self.deviceCount)
        super.init(cruAddress: Self.defaultCRUBase / 2)
        isEnabled = false
        controller.onLineChange = { [unowned self] in updateInterrupt() }
    }

    // MARK: Configuration

    struct Configuration: Equatable {
        var isEnabled = false
        var cruBase = WHTSCSI.defaultCRUBase
        var version = WHTSCSI.versions[0].name
        /// SW2-1: DSR 1.6b transfers sectors in block mode with it on, by programmed I/O with it off (1.5 always)
        var blockMode = false

        /// On only with a DSR: without one the card would answer with an empty DSR space
        static var saved: Configuration {
            let defaults = UserDefaults.standard
            var c = Configuration()
            c.isEnabled = defaults.bool(forKey: enabledKey) && WHTSCSI.hasROM
            let base = UInt16(truncatingIfNeeded: defaults.integer(forKey: cruBaseKey))
            if SettingsModel.tipiCRUChoices.contains(base) { c.cruBase = base }
            if let name = defaults.string(forKey: versionKey), WHTSCSI.versions.contains(where: { $0.name == name }) { c.version = name }
            c.blockMode = defaults.bool(forKey: blockModeKey)
            return c
        }

        func save() {
            let defaults = UserDefaults.standard
            defaults.set(isEnabled, forKey: enabledKey)
            defaults.set(Int(cruBase), forKey: cruBaseKey)
            defaults.set(version, forKey: versionKey)
            defaults.set(blockMode, forKey: blockModeKey)
        }
    }

    /// Loads the preferred DSR, or the other one when the ROMs folder lacks it.
    func loadDSR(preferred: String) {
        version = nil
        var image = [UInt8](repeating: 0xff, count: Self.romSize)
        for (name, romID) in Self.versions.filter({ $0.name == preferred }) + Self.versions.filter({ $0.name != preferred }) {
            guard let data = BIOSStore.shared.data(romID) else { continue }
            image.withUnsafeMutableBytes { _ = data.prefix(Self.romSize).copyBytes(to: $0) }
            version = name
            break
        }
        rom = image
    }

    // MARK: Devices (CPU lock held, or at an instruction boundary)

    var devices: ArraySlice<SCSIDevice?> { controller.devices[0..<Self.deviceCount] }

    func attach(_ device: SCSIDevice?, id: Int) {
        controller.deviceRemoved(id)
        controller.devices[id]?.close()
        controller.devices[id] = device
        device?.onCommand = { [unowned self] device, cdb, range in
            var text = SCSIDevice.commandName(cdb[0])
            if let range { text += String(format: " LBA >%X ×%d", range.lba, range.count) }
            DiskCommandLog.shared.add(time: now, source: "SCSI ID \(device.id)", text)
        }
        let players = controller.devices.compactMap { $0 as? SCSICDROM }
        audioLock.withLock { cdroms = players }
        driveActivity[id] = DriveActivity()
        diskWriteCount &+= 1
    }

    /// Adds the CD-ROMs' audio to the output's left/right pairs (called from the audio callback).
    func mixAudio(into stereo: UnsafeMutablePointer<Int16>, count: Int, outputRate: Float) {
        guard isEnabled, TMS9900CPU.shared.isRunning else { return }
        let players = audioLock.withLock { cdroms }
        guard !players.isEmpty else { return }
        let gain = 0.75 * TMS9919Sound.shared.getMasterVolume()
        for player in players { player.mixAudio(into: stereo, count: count, outputRate: outputRate, gain: gain) }
    }

    // MARK: Decoding

    private func q(_ bit: Int) -> Bool { (latch >> UInt16(bit)) & 1 != 0 }
    var romBank: Int { Int(latch >> 8) & 7 }
    var sramBank: Int { Int(latch >> 12) & 7 }
    private var isWordMode: Bool { q(4) }

    private enum Target {
        case rom(Int)
        case sram(Int)
        case controller(Int)
    }

    /// `offset` is the address less >4000
    @inline(__always)
    private func target(_ offset: Int) -> Target {
        let isUpper = offset & 0x1000 != 0
        // Odd addresses reach the controller only for word transfers
        if offset & 0xfe0 == 0xfe0 && isUpper == q(5) && (offset & 1 == 0 || isWordMode) { return .controller(offset) }
        if q(1) && isUpper != q(5) { return .sram(offset & 0xfff | sramBank << 12) }
        return .rom(offset & 0x1fff | romBank << 13)
    }

    /// The end-of-process line during a DMA access: in a word transfer, only with its second byte
    /// (the even one on the TI, the odd one on the Geneve), or the chip would stop halfway through the last word.
    private func isEOP(_ offset: Int) -> Bool { q(3) && (!isWordMode || (offset & 1 == 0) != isEvenByteFirst) }

    /// The card's TI/Geneve DIP switch, which always matches the console
    private var isEvenByteFirst: Bool { MemoryBus.shared.geneve != nil }

    /// With the DMA handshake on (CRU bit 2), READY holds the CPU until DRQ or IRQ. Targets answer at
    /// once, so if neither is there none will come: a real console hangs here.
    private func reportHang(_ access: String) {
        guard q(2), !controller.irq, !hasReportedHang else { return }
        hasReportedHang = true
        DiskCommandLog.shared.add(time: now, source: "SCSI", "DMA \(access) with no data requested: a real card would hang the console here", isError: true)
    }

    private func read(_ offset: Int) -> UInt8 {
        switch target(offset) {
        case .rom(let address): return rom[address]
        case .sram(let address): return sram[address]
        case .controller(let offset):
            // >4FE0->4FEF; the other half only takes writes
            guard offset & 0x10 == 0 else { return 0 }
            let reg = (offset >> 1) & 7
            defer { afterBusAccess() }
            if reg == 6 {
                if controller.drq { return controller.dmaRead(eop: isEOP(offset)) }
                reportHang("read")
            }
            return controller.read(reg)
        }
    }

    private func write(_ offset: Int, _ value: UInt8) {
        switch target(offset) {
        case .rom: return
        case .sram(let address): sram[address] = value
        case .controller(let offset):
            guard offset & 0x10 != 0 else { return }
            let reg = (offset >> 1) & 7
            if reg == 0 && controller.drq {
                controller.dmaWrite(value, eop: isEOP(offset))
            } else {
                if reg == 0 { reportHang("write") }
                controller.write(reg, value)
            }
            afterBusAccess()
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

    /// Without side effects
    override func peekWord(_ address: UInt16) -> UInt16 {
        func peek(_ offset: Int) -> UInt8 {
            switch target(offset) {
            case .rom(let a): return rom[a]
            case .sram(let a): return sram[a]
            case .controller(let o): return o & 0x10 == 0 ? controller.peek((o >> 1) & 7) : 0
            }
        }
        let a = Int(address & 0x1ffe)
        return UInt16(peek(a)) << 8 | UInt16(peek(a + 1))
    }

    override func isWritable(_ address: UInt16) -> Bool {
        if case .rom = target(Int(address & 0x1fff)) { return false }
        return true
    }

    /// The EPROM, then the SRAM
    override func heatOffset(_ address: UInt16) -> Int? {
        switch target(Int(address & 0x1fff)) {
        case .rom(let a): return a
        case .sram(let a): return Self.romSize + a
        case .controller: return nil
        }
    }

    override var dsrImageSize: Int { Self.romSize + Self.sramSize }
    override func dsrImageByte(_ offset: Int) -> UInt8 {
        let o = offset % dsrImageSize
        return o < Self.romSize ? rom[o] : sram[o - Self.romSize]
    }
    override func setDSRImageByte(_ offset: Int, _ value: UInt8) {
        let o = offset % dsrImageSize
        if o >= Self.romSize { sram[o - Self.romSize] = value }
    }

    private func afterBusAccess() {
        guard let device = controller.state.target.flatMap({ controller.devices[$0] }) else { return }
        guard device.activity.read || device.activity.write else { return }
        let entry = driveActivity + device.id
        entry.pointee.lastAccess = now
        if device.activity.read { entry.pointee.lastRead = now }
        if device.activity.write {
            entry.pointee.lastWrite = now
            diskWriteCount &+= 1
        }
        device.activity = (false, false)
    }

    /// INTA is IRQ or DRQ, as in MAME
    private func updateInterrupt() {
        let asserted = isEnabled && (controller.irq || controller.drq)
        guard asserted != isInterruptAsserted else { return }
        isInterruptAsserted = asserted
        TMS9901CRU.shared.setPeripheralInterrupt(.scsi, asserted: asserted)
    }

    @inline(__always)
    func advance(cycles: Int) {
        now += EmuTime(cycles) * (1000.0 / 3.0)
    }

    // MARK: CRU

    /// Bits 3-7 are SW2: block mode (MAME's "Driver LOAD/Parity enable"), SCSI ID 7, and the TI/Geneve switch
    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        switch cruAddress & 0x7f {
        case 0: return controller.irq
        case 1: return controller.drq
        case 2: return !q(2) || controller.irq || controller.drq
        case 3: return blockModeSwitch
        case 4, 5, 6: return true
        case 7: return isEvenByteFirst
        default: return false
        }
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        let index = cruAddress & 0x7f
        guard index < 16 else { return }
        latch = bit ? latch | 1 << index : latch & ~(1 << index)
        if index == 2 { hasReportedHang = false }
    }

    static let bitNames = ["card on (EPROM at >4000)", "SRAM on", "DMA handshake (READY)", "end of process", "word transfers",
                           "swap halves (SRAM at >4000)", "block mode", "", "EPROM bank bit 0", "EPROM bank bit 1", "EPROM bank bit 2", "",
                           "SRAM bank bit 0", "SRAM bank bit 1", "SRAM bank bit 2", ""]
    static let readBitNames = ["SCSI interrupt", "DMA request", "READY", "block mode switch (SW2-1)", "SCSI ID bit 0", "SCSI ID bit 1", "SCSI ID bit 2", "Geneve switch"]

    override func cruBitName(_ bit: Int) -> String? {
        guard bit < 16 else { return nil }
        let names = [Self.bitNames[bit].isEmpty ? nil : "out: " + Self.bitNames[bit], bit < 8 ? "in: " + Self.readBitNames[bit] : nil]
        let text = names.compactMap { $0 }.joined(separator: "; ")
        return text.isEmpty ? nil : text
    }

    /// The RESET line clears the latches, and the bus with its devices
    override func resetCard() {
        latch = 0
        hasReportedHang = false
        controller.reset()
        updateInterrupt()
    }

    override func disable() {
        controller.reset()
        updateInterrupt()
    }

    // MARK: Drive sectors, for the Disk Explorer (CPU lock held)

    /// TI sector `sector` (256 bytes) of the disk at `id`: two to each 512-byte block.
    func readSector(_ id: Int, _ sector: Int) -> [UInt8]? {
        guard sector >= 0, let disk = controller.devices[id] as? SCSIDisk, let data = disk.image.read(sector / 2) else { return nil }
        let half = (sector & 1) * 256
        return Array(data[half..<half + 256])
    }

    @discardableResult
    func writeSector(_ id: Int, _ sector: Int, _ bytes: [UInt8]) -> Bool {
        guard sector >= 0, let disk = controller.devices[id] as? SCSIDisk, var data = disk.image.read(sector / 2) else { return false }
        let half = (sector & 1) * 256
        data.replaceSubrange(half..<half + 256, with: bytes.prefix(256))
        diskWriteCount &+= 1
        return disk.image.write(sector / 2, data)
    }

    /// What the explorer's SCSI tab and the MCP tool show: the card, then each device.
    func explorerRows() -> (card: [(String, String)], devices: [(title: String, rows: [(String, String)])]) {
        TMS9900CPU.shared.synchronized {
            let hex = { (value: UInt8) in String(format: ">%02X", Int(value)) }
            var card: [(String, String)] = [("CRU base", String(format: ">%04X", Int(cruAddress) * 2)), ("DSR", version ?? "missing")]
            for bit in 0..<7 { card.append(("Bit \(bit)", "\((latch >> UInt16(bit)) & 1)  \(Self.bitNames[bit])")) }
            card.append(("EPROM bank", "\(romBank)"))
            card.append(("SRAM bank", "\(sramBank)"))
            card.append(("Bus", controller.busText))
            card.append(("5380 registers", (0..<8).map { hex(controller.peek($0)) }.joined(separator: " ")))
            card.append(("DMA", controller.state.dma.rawValue))
            card.append(("IRQ, DRQ", "\(controller.irq ? 1 : 0), \(controller.drq ? 1 : 0)"))
            card.append(("INTA", isInterruptAsserted ? "asserted" : "clear"))
            let list = devices.compactMap { $0 }.map { device -> (title: String, rows: [(String, String)]) in
                var rows = [("Image", device.url.lastPathComponent + ((device as? SCSIDisk)?.image.isWritable == false ? " (read-only)" : "")),
                            ("Blocks", "\(device.blockCount) of \(device.blockSize) bytes"),
                            ("Last command", device.lastCommand.first.map { SCSIDevice.commandName($0) + "  " + device.lastCommand.map(hex).joined(separator: " ") } ?? "none"),
                            ("Sense", String(format: "key >%X, code >%02X", Int(device.sense.key), Int(device.sense.asc)))]
                if let cd = device as? SCSICDROM {
                    let audio = cd.audio
                    rows.append(("Tracks", "\(cd.image.tracks.count)" + (cd.image.hasAudio ? " (with audio)" : "")))
                    rows.append(("Audio", audio.state == .none ? "stopped" : "\(audio.state.rawValue) at \(audio.lba) of \(audio.end)"))
                }
                return ("ID \(device.id) (SCS\(device.id + 1)), \(device.typeName)", rows)
            }
            return (card, list)
        }
    }

    /// One line for the MCP tool.
    var statusText: String {
        String(format: "CRU >%04X, DSR %@, block mode switch %@", Int(cruAddress) * 2, version ?? "missing", blockModeSwitch ? "on" : "off")
    }

    // MARK: Saved state

    struct SavedState: Codable {
        var latch: UInt16
        var sram: Data
        var controller: NCR5380.State
        var devices: [SCSIDevice.SavedState]
    }

    var savedState: SavedState {
        SavedState(latch: latch, sram: Data(buffer: sram), controller: controller.state, devices: devices.compactMap { $0?.savedState })
    }

    func restore(_ state: SavedState) {
        latch = state.latch
        _ = state.sram.prefix(Self.sramSize).copyBytes(to: sram)
        for saved in state.devices where (0..<Self.deviceCount).contains(saved.id) { controller.devices[saved.id]?.restore(saved) }
        controller.restore(state.controller)
        isInterruptAsserted = false
        updateInterrupt()
    }
}

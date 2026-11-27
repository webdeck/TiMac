//
//  Breakpoints.swift
//  TI994A
//
//  Breakpoints on PC, memory, VRAM, GROM, CRU and VDP register accesses, and checks for
//  suspicious accesses. See docs/breakpoints.md.
//

import Foundation


enum BreakpointKind: Int, Codable, CaseIterable, Identifiable {
    // Raw values are saved in the settings: append, don't reorder
    case pc = 0
    case memoryRead
    case memoryWrite
    case vramRead
    case vramWrite
    case gromRead
    case gromWrite
    case cruRead
    case cruWrite
    case vdpRegisterWrite

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .pc:               return "PC at"
        case .memoryRead:       return "ROM/RAM read"
        case .memoryWrite:      return "RAM write"
        case .vramRead:         return "VRAM read"
        case .vramWrite:        return "VRAM write"
        case .gromRead:         return "GROM/GRAM read"
        case .gromWrite:        return "GRAM write"
        case .cruRead:          return "CRU read bit"
        case .cruWrite:         return "CRU write bit"
        case .vdpRegisterWrite: return "VDP register write"
        }
    }

    /// Memory breakpoints can be limited to a cartridge ROM bank (>6000->7FFF) or a SAMS page.
    var hasBank: Bool { self == .memoryRead || self == .memoryWrite }

    /// The largest address the kind takes. CRU addresses are R12 values (bit number x 2).
    var maxAddress: UInt16 {
        switch self {
        case .vramRead, .vramWrite: return 0x3fff
        case .cruRead, .cruWrite:   return 0x1ffe
        case .vdpRegisterWrite:     return 0x3f
        default:                    return 0xffff
        }
    }
}


struct Breakpoint: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: BreakpointKind = .pc
    var address: UInt16 = 0
    /// nil: any bank
    var bank: Int? = nil
    var isEnabled = true
}


enum BreakpointCheck: Int, Codable, CaseIterable, Identifiable {
    // Raw values are saved in the settings: append, don't reorder
    case invalidInstruction = 0
    case romWrite
    case gromWrite
    case inputCRUWrite
    case scratchpadMirrorWrite
    case scratchpadMirrorRead
    case nonstandardPortWrite
    case nonstandardPortRead
    case uninitializedRAMRead
    case uninitializedVRAMRead
    // 10 was "Read uninitialized GRAM": saved settings skip it
    case gromPastEndRead = 11
    case readOnlyPortWrite
    case writeOnlyPortRead
    case mirroredCRURead
    case mirroredCRUWrite
    case unpopulatedRead
    case unsupportedInstruction

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .invalidInstruction:    return "Invalid CPU instruction executed"
        case .romWrite:              return "Write to read-only ROM (ignores bank switching addresses)"
        case .gromWrite:             return "Write to read-only GROM"
        case .inputCRUWrite:         return "Write to input-only CRU address"
        case .scratchpadMirrorWrite: return "Write to duplicate scratchpad RAM (>8000->82FF)"
        case .scratchpadMirrorRead:  return "Read from duplicate scratchpad RAM (>8000->82FF)"
        case .nonstandardPortWrite:  return "Write to non-standard port address"
        case .nonstandardPortRead:   return "Read from non-standard port address"
        case .uninitializedRAMRead:  return "Read uninitialized RAM"
        case .uninitializedVRAMRead: return "Read uninitialized VRAM"
        case .gromPastEndRead:       return "Read past end of GROM address space"
        case .readOnlyPortWrite:     return "Write to read-only port"
        case .writeOnlyPortRead:     return "Read from write-only port"
        case .mirroredCRURead:       return "Read from a duplicated CRU bit"
        case .mirroredCRUWrite:      return "Write to a duplicated CRU bit"
        case .unpopulatedRead:       return "Read from unpopulated memory (ignores the console ROM's DSR scan)"
        case .unsupportedInstruction: return "Unsupported CPU instruction executed (RSET, CKON, CKOF, LREX)"
        }
    }

    var isUninitializedCheck: Bool {
        self == .uninitializedRAMRead || self == .uninitializedVRAMRead
    }
}


enum BreakpointTarget: Hashable {
    case breakpoint(UUID)
    case check(BreakpointCheck)
}


struct BreakpointHit: Equatable {
    let target: BreakpointTarget
    let description: String
}


/// The saved form of the Breakpoints window.
struct BreakpointSettings: Codable {
    var breakpoints: [Breakpoint] = []
    var checks: [BreakpointCheck] = []

    init(breakpoints: [Breakpoint] = [], checks: [BreakpointCheck] = []) {
        self.breakpoints = breakpoints
        self.checks = checks
    }

    // Checks are decoded one by one, so a removed check doesn't lose the rest
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        breakpoints = try container.decodeIfPresent([Breakpoint].self, forKey: .breakpoints) ?? []
        let rawChecks = try container.decodeIfPresent([Int].self, forKey: .checks) ?? []
        checks = rawChecks.compactMap { BreakpointCheck(rawValue: $0) }
    }
}


/// One bit per byte: whether it has been written since the last reset.
private struct WrittenMap {
    private var words: [UInt64]

    init(bytes: Int, isWritten: Bool = false) {
        words = [UInt64](repeating: isWritten ? ~0 : 0, count: (bytes + 63) / 64)
    }

    subscript(_ index: Int) -> Bool {
        get { (words[index >> 6] >> UInt64(index & 63)) & 1 != 0 }
        set {
            if newValue {
                words[index >> 6] |= UInt64(1) << UInt64(index & 63)
            } else {
                words[index >> 6] &= ~(UInt64(1) << UInt64(index & 63))
            }
        }
    }
}


/// Every hook is called on the CPU thread with the CPU lock held, and only when `isArmed`.
/// Edits come from the main thread, also under the CPU lock.
final class Breakpoints: @unchecked Sendable {
    static let shared = Breakpoints()

    /// Any breakpoint or check is on. The only thing the hot paths read when nothing is armed.
    private(set) var isArmed = false

    private(set) var breakpoints: [Breakpoint] = []
    private(set) var checks: Set<BreakpointCheck> = []
    private(set) var hitCounts: [BreakpointTarget: Int] = [:]
    private(set) var lastHit: BreakpointHit?
    private var isHitPending = false

    private var byKind = [[Breakpoint]](repeating: [], count: BreakpointKind.allCases.count)

    // Written since the last reset, for the uninitialized-read checks; nil while those are off.
    // CPU RAM is keyed by CPU address, or by SAMS physical offset in SAMS RAM.
    private var writtenRAM: WrittenMap?
    private var writtenSAMS: WrittenMap?
    private var writtenVRAM: WrittenMap?


    private init() {
        let saved = SettingsModel.getBreakpoints()
        set(breakpoints: saved.breakpoints, checks: Set(saved.checks))
    }


    // MARK: Editing (main thread, CPU lock held)

    func set(breakpoints: [Breakpoint], checks: Set<BreakpointCheck>) {
        // An edited breakpoint starts counting again
        for bp in breakpoints {
            if let old = self.breakpoints.first(where: { $0.id == bp.id }),
               (old.kind != bp.kind || old.address != bp.address || old.bank != bp.bank) {
                hitCounts[.breakpoint(bp.id)] = nil
            }
        }
        self.breakpoints = breakpoints
        self.checks = checks
        byKind = [[Breakpoint]](repeating: [], count: BreakpointKind.allCases.count)
        for bp in breakpoints where bp.isEnabled {
            byKind[bp.kind.rawValue].append(bp)
        }
        // A check turned on mid-run counts everything as written until the next reset: what was
        // written before is unknown, and a value only ever read (a workspace register) would fire every frame.
        let sams = MemoryBus.shared.sams.memorySize
        if (!checks.contains(.uninitializedRAMRead)) {
            writtenRAM = nil
            writtenSAMS = nil
        } else if (writtenRAM == nil) {
            writtenRAM = WrittenMap(bytes: 0x10000, isWritten: true)
            writtenSAMS = WrittenMap(bytes: sams, isWritten: true)
        }
        if (!checks.contains(.uninitializedVRAMRead)) {
            writtenVRAM = nil
        } else if (writtenVRAM == nil) {
            writtenVRAM = WrittenMap(bytes: 0x4000, isWritten: true)
        }
        isArmed = !checks.isEmpty || breakpoints.contains { $0.isEnabled }
    }

    /// True once after a hit stopped the CPU.
    func takePendingHit() -> Bool {
        defer { isHitPending = false }
        return isHitPending
    }

    /// The CPU resumes: the last hit is no longer current. Called before the run thread starts.
    func clearLastHit() {
        lastHit = nil
    }

    /// The emulator's reset.
    func resetHitCounts() {
        hitCounts = [:]
    }

    /// A console reset, or software's BLWP @>0000: memory counts as uninitialized again.
    func softReset() {
        if (writtenRAM != nil) {
            writtenRAM = WrittenMap(bytes: 0x10000)
            writtenSAMS = WrittenMap(bytes: MemoryBus.shared.sams.memorySize)
        }
        if (writtenVRAM != nil) {
            writtenVRAM = WrittenMap(bytes: 0x4000)
        }
    }


    // MARK: Hits

    private func hit(_ target: BreakpointTarget, _ what: String, byInstruction: Bool = true) {
        let cpu = TMS9900CPU.shared
        // Never while single-stepping (or paused)
        guard cpu.isRunning else { return }
        hitCounts[target, default: 0] += 1
        if (!isHitPending) {
            isHitPending = true
            var description = what
            if byInstruction, let instruction = cpu.currentInstruction {
                description += " by >\(instruction.address.hex()) \(instruction.description)"
            }
            lastHit = BreakpointHit(target: target, description: description)
        }
        cpu.stopAtBreakpoint()
    }

    private func check(_ check: BreakpointCheck, _ what: @autoclosure () -> String) {
        if (checks.contains(check)) {
            hit(.check(check), what())
        }
    }

    private func match(_ kind: BreakpointKind, _ address: UInt16, _ what: @autoclosure () -> String) {
        for bp in byKind[kind.rawValue] where bp.address == address {
            // A PC breakpoint stops before its instruction runs
            hit(.breakpoint(bp.id), what(), byInstruction: kind != .pc)
        }
    }


    // MARK: CPU

    /// Before the instruction at `pc` runs. True when it stops the CPU.
    func checkPC(_ pc: UInt16) -> Bool {
        let before = isHitPending
        match(.pc, pc, "PC reached >\(pc.hex())")
        return isHitPending && !before
    }

    func invalidInstruction() {
        check(.invalidInstruction, "Invalid instruction")
    }

    /// RSET, CKON, CKOF or LREX: valid TMS9900 instructions the console doesn't wire up.
    func unsupportedInstruction() {
        check(.unsupportedInstruction, "Unsupported instruction")
    }


    // MARK: CPU memory

    /// A data read (not an instruction fetch) of the word or byte at `address`, before the
    /// scratchpad remap.
    func memoryRead(_ address: UInt16, isByte: Bool, value: UInt16) {
        let bus = MemoryBus.shared
        let addr = address & 0xfffe
        let read = "Read \(Self.hex(value, isByte)) from"
        if (!byKind[BreakpointKind.memoryRead.rawValue].isEmpty) {
            matchAccess(.memoryRead, address, isByte: isByte, "\(read) >\(address.hex())")
        }
        if (checks.isEmpty) {
            return
        }
        if (addr >= 0x8000 && addr < 0x8300) {
            check(.scratchpadMirrorRead, "\(read) duplicate scratchpad >\(address.hex())")
        }
        if (addr >= 0x8400 && addr < 0xa000) {
            if (!Self.isStandardPort(address)) {
                check(.nonstandardPortRead, "\(read) non-standard port >\(address.hex())")
            }
            switch (addr & 0xfc00) {
            case 0x8400, 0x8c00, 0x9400, 0x9c00:
                check(.writeOnlyPortRead, "\(read) write-only port >\(address.hex())")
            default:
                break
            }
        }
        if (Self.isExpansionRAM(addr)) {
            if (!bus.has32kExpansion && !bus.sams.isEnabled) {
                check(.unpopulatedRead, "\(read) >\(address.hex()) with no 32K expansion")
            }
        } else if (addr >= 0x6000 && addr < 0x8000) {
            if (bus.module == nil) {
                check(.unpopulatedRead, "\(read) >\(address.hex()) with no cartridge")
            }
        } else if (addr >= 0x4000 && addr < 0x6000) {
            // Console ROM code (below >2000) reads >4000 of every CRU base when it scans for DSRs and card interrupts
            let isConsoleScan = (TMS9900CPU.shared.currentInstruction?.address ?? 0x2000) < 0x2000
            if (bus.activeDSRMemory == nil && !isConsoleScan && !(bus.sams.isEnabled && bus.sams.isMapperAccessEnabled)) {
                check(.unpopulatedRead, "\(read) >\(address.hex()) with no DSR selected")
            }
        }
        if (writtenRAM != nil), checks.contains(.uninitializedRAMRead), let isWritten = isRAMWritten(isByte ? address : addr) {
            if (!isWritten || (!isByte && isRAMWritten(addr | 1) == false)) {
                check(.uninitializedRAMRead, "\(read) uninitialized RAM >\(address.hex())")
            }
        }
    }

    /// A write of the word or byte at `address`, before the scratchpad remap. `isByte` marks
    /// only that byte as written.
    func memoryWrite(_ address: UInt16, isByte: Bool, value: UInt16) {
        let bus = MemoryBus.shared
        let addr = address & 0xfffe
        let wrote = "Wrote \(Self.hex(value, isByte)) to"
        if (!byKind[BreakpointKind.memoryWrite.rawValue].isEmpty) {
            matchAccess(.memoryWrite, address, isByte: isByte, "\(wrote) >\(address.hex())")
        }
        if (writtenRAM != nil) {
            markRAMWritten(isByte ? address : addr)
            if (!isByte) {
                markRAMWritten(addr | 1)
            }
        }
        if (checks.isEmpty) {
            return
        }
        if (addr < 0x2000) {
            check(.romWrite, "\(wrote) console ROM >\(address.hex())")
        } else if (addr >= 0x4000 && addr < 0x6000), !(bus.sams.isEnabled && bus.sams.isMapperAccessEnabled),
                  let dsr = bus.activeDSRMemory {
            // A word write reaches the card as two byte writes
            let offset = address & 0x1fff
            let isWritable = isByte ? dsr.isWritable(offset) : (dsr.isWritable(offset & 0x1ffe) || dsr.isWritable(offset | 1))
            if (!isWritable) {
                check(.romWrite, "\(wrote) DSR ROM >\(address.hex())")
            }
        } else if (addr >= 0x6000 && addr < 0x8000), let module = bus.module, module.isUnbankedROM {
            check(.romWrite, "\(wrote) cartridge ROM >\(address.hex())")
        } else if (addr >= 0x8000 && addr < 0x8300) {
            check(.scratchpadMirrorWrite, "\(wrote) duplicate scratchpad >\(address.hex())")
        } else if (addr >= 0x8400 && addr < 0xa000) {
            if (!Self.isStandardPort(address)) {
                check(.nonstandardPortWrite, "\(wrote) non-standard port >\(address.hex())")
            }
            switch (addr & 0xfc00) {
            case 0x8800, 0x9000, 0x9800:
                check(.readOnlyPortWrite, "\(wrote) read-only port >\(address.hex())")
            default:
                break
            }
        }
    }

    /// A byte access matches its own address; a word access matches either of its bytes.
    private func matchAccess(_ kind: BreakpointKind, _ address: UInt16, isByte: Bool, _ what: @autoclosure () -> String) {
        let addr = address & 0xfffe
        for bp in byKind[kind.rawValue] where (isByte ? bp.address == address : (bp.address & 0xfffe) == addr) {
            let bank = Self.bank(at: addr)
            if let wanted = bp.bank, let bank = bank, bank != wanted {
                continue
            }
            hit(.breakpoint(bp.id), what() + (bank.map { " (bank \($0))" } ?? ""))
        }
    }

    /// The cartridge ROM bank at >6000->7FFF, or the SAMS page of a SAMS RAM address.
    static func bank(at address: UInt16) -> Int? {
        let bus = MemoryBus.shared
        if (address >= 0x6000 && address < 0x8000) {
            return bus.module?.currentRomBank
        }
        if (bus.sams.isEnabled && isExpansionRAM(address)) {
            return bus.sams.page(forBlock: Int(address >> 12))
        }
        return nil
    }

    private static func isExpansionRAM(_ address: UInt16) -> Bool {
        return (address >= 0x2000 && address < 0x4000) || address >= 0xa000
    }

    /// The console's port addresses; anything else in >8400->9FFF reaches a port through
    /// incomplete decoding. GROMs have 16 bases, >9800->983C (read) and >9C00->9C3C (write),
    /// each with a data and an address port: the console scans them, and a module library
    /// (Review Module Library) is selected by its base.
    private static func isStandardPort(_ address: UInt16) -> Bool {
        switch address {
        case 0x8400, 0x8800, 0x8802, 0x8c00, 0x8c02, 0x9000, 0x9400:
            return true
        case 0x9800...0x983e, 0x9c00...0x9c3e:
            return (address & 0x0001) == 0
        default:
            return false
        }
    }

    /// >12 for a byte, >1234 for a word.
    private static func hex(_ value: UInt16, _ isByte: Bool) -> String {
        return ">" + (isByte ? UInt8(value & 0xff).hex() : value.hex())
    }

    // shortcut: tracks scratchpad and 32K/SAMS RAM only, not cartridge or DSR RAM; add those
    // if a board's RAM needs it
    private func isRAMWritten(_ address: UInt16) -> Bool? {
        if (address >= 0x8000 && address < 0x8400) {
            return writtenRAM?[Int(0x8300 | (address & 0x00ff))]
        }
        guard Self.isExpansionRAM(address) else {
            return nil
        }
        let bus = MemoryBus.shared
        if (bus.sams.isEnabled) {
            return writtenSAMS?[bus.sams.ramOffset(address) % bus.sams.memorySize]
        }
        return bus.has32kExpansion ? writtenRAM?[Int(address)] : nil
    }

    private func markRAMWritten(_ address: UInt16) {
        if (address >= 0x8000 && address < 0x8400) {
            writtenRAM?[Int(0x8300 | (address & 0x00ff))] = true
        } else if (Self.isExpansionRAM(address)) {
            let bus = MemoryBus.shared
            if (bus.sams.isEnabled) {
                writtenSAMS?[bus.sams.ramOffset(address) % bus.sams.memorySize] = true
            } else {
                writtenRAM?[Int(address)] = true
            }
        }
    }

    /// A Memory Explorer edit.
    func markCPUByteEdited(_ address: UInt16) {
        markRAMWritten(address)
    }


    // MARK: VDP

    func vramRead(_ address: UInt16, _ value: UInt8) {
        match(.vramRead, address, "Read >\(value.hex()) from VRAM >\(address.hex())")
        if (writtenVRAM?[Int(address & 0x3fff)] == false) {
            check(.uninitializedVRAMRead, "Read >\(value.hex()) from uninitialized VRAM >\(address.hex())")
        }
    }

    func vramWrite(_ address: UInt16, _ value: UInt8) {
        writtenVRAM?[Int(address & 0x3fff)] = true
        match(.vramWrite, address, "Wrote >\(value.hex()) to VRAM >\(address.hex())")
    }

    /// A VRAM view edit.
    func markVRAMEdited(_ address: Int) {
        writtenVRAM?[address & 0x3fff] = true
    }

    func vdpRegisterWrite(_ register: Int, _ value: UInt8) {
        match(.vdpRegisterWrite, UInt16(register), "Wrote >\(value.hex()) to VDP register \(register)")
    }


    // MARK: GROM

    /// A GROM data read of the byte at `address`.
    func gromRead(_ address: UInt16, _ value: UInt8) {
        match(.gromRead, address, "Read >\(value.hex()) from GROM >\(address.hex())")
        if (checks.isEmpty) {
            return
        }
        let isGRAM = MemoryBus.shared.module?.isGRAM(address) ?? false
        if (!isGRAM && (address & 0x1fff) >= 0x1800) {
            // Each GROM is 6K of its 8K slot
            check(.gromPastEndRead, "Read >\(value.hex()) from GROM >\(address.hex()), past the end of its 6K")
        }
    }

    /// A GROM data write of the byte at `address`.
    func gromWrite(_ address: UInt16, _ value: UInt8) {
        match(.gromWrite, address, "Wrote >\(value.hex()) to GROM >\(address.hex())")
        let isGRAM = MemoryBus.shared.module?.isGRAM(address) ?? false
        if (!isGRAM) {
            check(.gromWrite, "Wrote >\(value.hex()) to read-only GROM >\(address.hex())")
        }
    }


    // MARK: CRU

    /// `cruAddress` is the bit number the CPU addressed (R12 / 2, plus the displacement).
    func cruRead(_ cruAddress: UInt16, _ bit: Bool) {
        let r12 = (cruAddress & 0x0fff) << 1
        match(.cruRead, r12, "Read \(bit ? 1 : 0) from CRU bit at R12 >\(r12.hex())")
        if (checks.contains(.mirroredCRURead) && TMS9901CRU.shared.consoleBitAccess(cruAddress).isMirror) {
            check(.mirroredCRURead, "Read \(bit ? 1 : 0) from duplicated CRU bit at R12 >\(r12.hex())")
        }
    }

    func cruWrite(_ cruAddress: UInt16, _ bit: Bool) {
        let r12 = (cruAddress & 0x0fff) << 1
        match(.cruWrite, r12, "Wrote \(bit ? 1 : 0) to CRU bit at R12 >\(r12.hex())")
        if (checks.contains(.mirroredCRUWrite) || checks.contains(.inputCRUWrite)) {
            let access = TMS9901CRU.shared.consoleBitAccess(cruAddress)
            if (access.isMirror) {
                check(.mirroredCRUWrite, "Wrote \(bit ? 1 : 0) to duplicated CRU bit at R12 >\(r12.hex())")
            }
            if (access.isInputOnly) {
                check(.inputCRUWrite, "Wrote \(bit ? 1 : 0) to input-only CRU bit at R12 >\(r12.hex())")
            }
        }
    }
}

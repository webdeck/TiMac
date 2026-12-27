//
//  Breakpoints.swift
//  TiMac
//
//  Breakpoints on PC, memory, VRAM, GROM, CRU and VDP register accesses, and checks for
//  suspicious accesses. See docs/breakpoints.md.
//  Inspired by breakpoints in Classic99.  Used with permission from Tursi.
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
    case memoryReadWord
    case memoryWriteWord
    case interruptMask
    case gplPC
    case soundRegisterWrite
    case speechCommand
    case basicLine
    case basicVariable
    case pcodePC
    case pcodeGROMRead
    case mbxPC
    case mbxRead
    case mbxWrite
    case mbxCommand
    case sidRegisterWrite
    case fortiRegisterWrite
    case v9938PaletteWrite
    case v9938Command
    case mdosCall
    case mdosTaskSwitch

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .pc:               return "PC at"
        case .memoryRead:       return "ROM/RAM read byte"
        case .memoryWrite:      return "RAM write byte"
        case .memoryReadWord:   return "ROM/RAM read word"
        case .memoryWriteWord:  return "RAM write word"
        case .vramRead:         return "VRAM read"
        case .vramWrite:        return "VRAM write"
        case .gromRead:         return "GROM/GRAM read"
        case .gromWrite:        return "GRAM write"
        case .cruRead:          return "CRU read"
        case .cruWrite:         return "CRU write"
        case .vdpRegisterWrite: return "VDP register write"
        case .interruptMask:    return "Interrupt mask change"
        case .gplPC:            return "GPL PC at"
        case .soundRegisterWrite: return "Sound register write"
        case .speechCommand:    return "Speech command"
        case .basicLine:        return "BASIC line"
        case .basicVariable:    return "BASIC variable write"
        case .pcodePC:          return "p-Code PC at"
        case .pcodeGROMRead:    return "P-Code GROM read"
        case .mbxPC:            return "MBX PC at"
        case .mbxRead:          return "MBX read"
        case .mbxWrite:         return "MBX write"
        case .mbxCommand:       return "MBX command"
        case .sidRegisterWrite: return "SID register write"
        case .fortiRegisterWrite: return "FORTi register write"
        case .v9938PaletteWrite: return "V9938 palette write"
        case .v9938Command:     return "V9938 command"
        case .mdosCall:         return "MDOS call"
        case .mdosTaskSwitch:   return "MDOS task switch"
        }
    }

    /// PC and memory breakpoints can be limited to a cartridge ROM bank (>6000->7FFF) or a SAMS page,
    /// and a p-code PC to the memory its code is in (`PCodeLocation.Memory`).
    var hasBank: Bool { self == .pc || self == .pcodePC || self == .memoryRead || self == .memoryWrite || self == .memoryReadWord || self == .memoryWriteWord }

    /// An address the console GROMs' labels can name
    var hasGPLLabel: Bool { self == .gplPC || self == .gromRead || self == .gromWrite }

    /// An address the loaded program's or the console's labels can name
    var hasLabel: Bool { hasGPLLabel || self == .pc || self == .memoryRead || self == .memoryWrite || self == .memoryReadWord || self == .memoryWriteWord }

    /// `LOOP+4`, the label of an address of this kind. Without a bank, one in a cartridge's ROM has to be right in all.
    func location(_ address: some FixedWidthInteger & UnsignedInteger, bank: Int? = nil) -> String? {
        let address = UInt16(truncatingIfNeeded: address)
        return hasGPLLabel ? SymbolTable.currentGPL.gplLocation(address, read: { MemoryBus.shared.gromMemory.getByte($0) })
            : hasLabel ? SymbolTable.all.location(address, bank: bank) : nil
    }

    /// The address a label of this kind names, and the cartridge ROM bank if it's in only one. `bank`'s labels, or
    /// those of the one selected, come first.
    func address(of label: String, bank: Int? = nil) -> (address: UInt16, bank: Int?)? {
        return hasGPLLabel ? SymbolTable.currentGPL.gplAddress(of: label, read: { MemoryBus.shared.gromMemory.getByte($0) }).map { ($0, nil) }
            : hasLabel ? SymbolTable.all.find(label, bank: bank ?? MemoryBus.shared.module?.currentRomBank) : nil
    }

    /// The address is a register number, shown in decimal after "#"
    var isRegisterNumber: Bool { self == .vdpRegisterWrite || self == .soundRegisterWrite || self == .speechCommand || self == .mbxCommand || self == .sidRegisterWrite || self == .fortiRegisterWrite || self == .v9938PaletteWrite || self == .v9938Command }

    var isVRAM: Bool { self == .vramRead || self == .vramWrite }

    var isMBX: Bool { self == .mbxPC || self == .mbxRead || self == .mbxWrite || self == .mbxCommand }

    /// The address is a call (library, then opcode) or the header page of the task switched to
    var isMDOS: Bool { self == .mdosCall || self == .mdosTaskSwitch }

    /// A TI BASIC line number or variable, not an address
    var isBasic: Bool { self == .basicLine || self == .basicVariable }

    var hasAddress: Bool { self != .interruptMask && self != .basicVariable }
    var hasValue: Bool { self != .pc && self != .gplPC && self != .pcodePC && self != .mbxPC && self != .mbxCommand && self != .v9938Command && !isMDOS && !isBasic }
    var hasRange: Bool { self != .interruptMask && !isBasic }
    /// Addresses round down to even: instructions, words, and CRU R12 values (bit number x 2).
    var isEven: Bool { self == .pc || self == .memoryReadWord || self == .memoryWriteWord || self == .cruRead || self == .cruWrite }

    /// The largest address the kind takes.
    var maxAddress: UInt32 {
        switch self {
        case .vramRead, .vramWrite: return UInt32(V9938Registers.vramSize - 1)
        case .cruRead, .cruWrite:   return 0x1ffe
        case .vdpRegisterWrite:     return 0x3f
        case .soundRegisterWrite, .fortiRegisterWrite: return 0x07
        case .sidRegisterWrite:     return 0x1f
        case .speechCommand:        return 0x07
        case .mbxCommand:           return UInt32(MBXLinkLog.commandNames.count - 1)
        case .v9938PaletteWrite, .v9938Command: return 0x0f
        case .mdosCall:             return 0x0fff
        case .mdosTaskSwitch:       return 0xff
        case .interruptMask:        return 0
        case .basicLine:            return 32767
        case .basicVariable:        return 0
        default:                    return isEven ? 0xfffe : 0xffff
        }
    }
}


struct Breakpoint: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: BreakpointKind = .pc
    /// 16 bits, but for a V9938's VRAM
    var address: UInt32 = 0
    /// nil: any bank
    var bank: Int? = nil
    var isEnabled = true
    /// nil: just `address`
    var endAddress: UInt32? = nil
    /// nil: any value
    var value: UInt16? = nil
    /// nil: all bits
    var mask: UInt16? = nil

    // A BASIC variable breakpoint (`basicVariable`): the variable or element (`X`, `A$`, `B(1,2)`,
    // or `A` for any element), and the condition on the value written. See docs/breakpoints.md.
    var variable: String? = nil
    /// nil: any write
    var condition: BasicCondition? = nil
    /// The value compared by =, <>, <, <=, > and >=
    var number: Double? = nil
    /// A string variable's value compared by = and <>
    var text: String? = nil
    var low: Double? = nil
    var high: Double? = nil
    var lowInclusive: Bool? = nil
    var highInclusive: Bool? = nil

    /// A CRU range covers at most 16 bits.
    static let maxCRUSpan: UInt32 = 30

    /// The largest value (and mask) the breakpoint takes.
    var valueMax: UInt16 {
        switch kind {
        case .pc, .gplPC, .pcodePC, .mbxPC, .mbxCommand, .v9938Command, .mdosCall, .mdosTaskSwitch, .basicLine, .basicVariable: return 0
        case .interruptMask:                 return 0xf
        case .memoryReadWord, .memoryWriteWord: return 0xffff
        case .soundRegisterWrite, .fortiRegisterWrite: return 0x3ff
        case .speechCommand:                 return 0x7fff
        case .v9938PaletteWrite:             return 0x777
        case .cruRead, .cruWrite:
            let bits = Int(((endAddress ?? address) &- address) / 2) + 1
            return UInt16(truncatingIfNeeded: (1 << bits) - 1)
        default:                             return 0xff
        }
    }

    func contains(_ a: some FixedWidthInteger & UnsignedInteger) -> Bool {
        return a >= address && a <= (endAddress ?? address)
    }

    func matches(_ v: UInt16) -> Bool {
        guard let value = value else { return true }
        let m = mask ?? 0xffff
        return (v & m) == (value & m)
    }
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
    case reservedCRURead
    case reservedCRUWrite
    case reservedVDPRegisterBits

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
        case .reservedCRURead:       return "Read from reserved CRU address (R12 >0800->0FFE)"
        case .reservedCRUWrite:      return "Write to reserved CRU address (R12 >0800->0FFE, ignores the console ROM's DSR scan)"
        case .reservedVDPRegisterBits: return "Write to reserved VDP register bits (not while F18A/PICO unlocked; ignores the console's boot values)"
        }
    }

    /// The other checks know the TI's memory map, ports and 9901
    var appliesToBoards: Bool {
        switch self {
        case .invalidInstruction, .unsupportedInstruction, .romWrite, .uninitializedVRAMRead, .reservedVDPRegisterBits: return true
        default: return false
        }
    }

    var isUninitializedCheck: Bool {
        self == .uninitializedRAMRead || self == .uninitializedVRAMRead
    }
}


enum BreakpointTarget: Hashable {
    case breakpoint(UUID)
    case check(BreakpointCheck)
    /// c99_brk in the program (`DebugOpcodes`)
    case debugOpcode
}


struct BreakpointHit: Equatable {
    let target: BreakpointTarget
    let description: String
}


/// The saved form of the Breakpoints window.
struct BreakpointSettings: Codable {
    /// The format of the saved JSON. Raise it when a change needs old files converted (a
    /// `BreakpointKind` or `BreakpointCheck` renumbered, a field's meaning changed), and convert
    /// older versions in `init(from:)`. Adding a case or an optional field doesn't need it.
    /// Files without a version are version 1, the first format.
    static let currentVersion = 1

    struct NewerVersionError: LocalizedError {
        let version: Int
        var errorDescription: String? {
            return "It was saved by a newer TiMac (breakpoints format \(version); this version reads up to \(BreakpointSettings.currentVersion))."
        }
    }

    var version = Self.currentVersion
    var breakpoints: [Breakpoint] = []
    var checks: [BreakpointCheck] = []

    init(breakpoints: [Breakpoint] = [], checks: [BreakpointCheck] = []) {
        self.breakpoints = breakpoints
        self.checks = checks
    }

    // Checks are decoded one by one, so a removed check doesn't lose the rest
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let savedVersion = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard savedVersion <= Self.currentVersion else {
            throw NewerVersionError(version: savedVersion)
        }
        // Convert older versions here, before decoding what changed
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

    // BASIC variable breakpoints: the VRAM bytes each one watches (resolved at every line start),
    // and the writes seen since: the line that wrote and the byte, checked at the next line start
    private var basicWatches: [UUID: [BasicRange]] = [:]
    private var basicPending: [UUID: (line: Int?, address: UInt16, inCPU: Bool)] = [:]
    /// The BASIC whose line start last set the watches
    private var basicDialect = BasicDialect.tiBasic
    /// The same for the Geneve's ABASIC, by task, with physical addresses
    private var abasicWatches: [Int: ABasicWatch] = [:]

    private struct ABasicWatch {
        /// `ABasicReader.symbolStamp` when `cells` were found
        var stamp: [UInt8] = []
        var cells: [UUID: Set<Int>] = [:]
        var pending: [UUID: (line: Int?, cell: Int)] = [:]
    }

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
            if var old = self.breakpoints.first(where: { $0.id == bp.id }) {
                old.isEnabled = bp.isEnabled
                if (old != bp) {
                    hitCounts[.breakpoint(bp.id)] = nil
                }
            }
        }
        self.breakpoints = breakpoints
        self.checks = checks
        byKind = [[Breakpoint]](repeating: [], count: BreakpointKind.allCases.count)
        basicWatches = [:]
        basicPending = [:]
        abasicWatches = [:]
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
            writtenVRAM = WrittenMap(bytes: V9938Registers.vramSize, isWritten: true)
        }
        isArmed = !checks.isEmpty || breakpoints.contains { $0.isEnabled }
    }

    /// A hit is stopping the CPU.
    var isStopping: Bool { isHitPending }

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
            writtenVRAM = WrittenMap(bytes: V9938Registers.vramSize)
        }
    }


    // MARK: Hits

    /// ` (LOOP+4)` after a CPU address in the program loaded
    private static func location(_ address: UInt16) -> String {
        return SymbolTable.current.location(address).map { " (\($0))" } ?? ""
    }

    private func hit(_ target: BreakpointTarget, _ what: String, byInstruction: Bool = true) {
        let cpu = TMS9900CPU.shared
        // Never while single-stepping (or paused)
        guard cpu.isRunning else { return }
        hitCounts[target, default: 0] += 1
        if (!isHitPending) {
            isHitPending = true
            var description = what
            if byInstruction, let instruction = cpu.currentInstruction {
                description += " by >\(instruction.address.hex())\(Self.location(instruction.address)) \(instruction.symbolicDescription)"
            }
            lastHit = BreakpointHit(target: target, description: description)
        }
        cpu.stopAtBreakpoint()
    }

    private func check(_ check: BreakpointCheck, _ what: @autoclosure () -> String) {
        if (checks.contains(check) && (check.appliesToBoards || MemoryBus.shared.board == nil)) {
            hit(.check(check), what())
        }
    }

    private func match(_ kind: BreakpointKind, _ address: some FixedWidthInteger & UnsignedInteger, _ value: UInt16 = 0, _ what: @autoclosure () -> String) {
        for bp in byKind[kind.rawValue] where bp.contains(address) && bp.matches(value) {
            // A PC breakpoint stops before its instruction runs
            hit(.breakpoint(bp.id), what(), byInstruction: kind != .pc)
        }
    }


    // MARK: CPU

    /// Before the instruction at `pc` runs. True when it stops the CPU.
    func checkPC(_ pc: UInt16) -> Bool {
        let before = isHitPending
        for bp in byKind[BreakpointKind.pc.rawValue] where bp.contains(pc) {
            // A PC breakpoint stops before its instruction runs
            hitIn(bp, Self.bank(at: pc), "PC reached >\(pc.hex())\(Self.location(pc))", byInstruction: false)
        }
        if (pc == GPL.fetchPC && MemoryBus.shared.runsGPL) {
            // The interpreter is about to fetch the GPL opcode at the prefetched GROM byte
            let gplPC = MemoryBus.shared.gromReadAddress
            for bp in byKind[BreakpointKind.gplPC.rawValue] where bp.contains(gplPC) {
                hit(.breakpoint(bp.id), "GPL PC reached >\(gplPC.hex())\(BreakpointKind.gplPC.location(gplPC).map { " (\($0))" } ?? "")", byInstruction: false)
            }
        }
        if (!byKind[BreakpointKind.pcodePC.rawValue].isEmpty && TMS9900CPU.shared.isAtPCodeFetch), let location = TMS9900CPU.shared.currentPCode {
            for bp in byKind[BreakpointKind.pcodePC.rawValue] where bp.contains(location.address) && (bp.bank ?? location.memory.rawValue) == location.memory.rawValue {
                hit(.breakpoint(bp.id), "p-Code PC reached >\(location.address.hex()) in \(location.memory.name)", byInstruction: false)
            }
        }
        if (!byKind[BreakpointKind.mdosCall.rawValue].isEmpty && TMS9900CPU.shared.isAtMDOSCall) {
            let (call, task, taskName, callPC) = TMS9900CPU.shared.mdosCallAtEntry
            for bp in byKind[BreakpointKind.mdosCall.rawValue] where bp.contains(UInt(call.code)) {
                hit(.breakpoint(bp.id), "MDOS call \(call.name) from \(taskName) (task >\(UInt8(task).hex())) >\(callPC.hex())", byInstruction: false)
            }
        }
        if (MemoryBus.shared.geneve?.isNativeMode == true) {
            if (!byKind[BreakpointKind.basicLine.rawValue].isEmpty || !byKind[BreakpointKind.basicVariable.rawValue].isEmpty),
               let (hook, task) = TMS9900CPU.shared.abasicHook, let reader = TMS9900CPU.shared.abasicReader(task: task), reader.isProgramRunning {
                checkABasic(hook, reader)
            }
        } else if let dialect = BasicDialect.atHook(pc, { MemoryBus.shared.readByte($0, ignoreSideEffects: true) }) {
            if (pc == dialect.lineStart) {
                checkBasicLineStart(dialect)
            } else if (!basicPending.isEmpty) {
                checkBasicWrites(dialect, BasicMemory.live(dialect), updateWatches: false)
            }
        }
        return isHitPending && !before
    }

    /// The console ROM (or XB's) is about to run a program line: line breakpoints, variable
    /// breakpoints written and not yet tested at the line done return, and each variable's watch.
    private func checkBasicLineStart(_ dialect: BasicDialect) {
        let lineBreakpoints = byKind[BreakpointKind.basicLine.rawValue]
        let variableBreakpoints = byKind[BreakpointKind.basicVariable.rawValue]
        guard !lineBreakpoints.isEmpty || !variableBreakpoints.isEmpty else { return }
        basicDialect = dialect
        let memory = BasicMemory.live(dialect)
        let line = BasicReader.currentLineNumber(dialect, memory)
        if let line = line {
            for bp in lineBreakpoints where Int(bp.address) == line {
                hit(.breakpoint(bp.id), "BASIC line \(line) reached", byInstruction: false)
            }
        }
        checkBasicWrites(dialect, memory, updateWatches: true)
    }

    /// Tests variable breakpoints whose watched bytes were written, at the line done return (so the
    /// last line run counts too) or the next line start; at a line start, re-resolves every watch.
    private func checkBasicWrites(_ dialect: BasicDialect, _ memory: BasicMemory, updateWatches: Bool) {
        for bp in byKind[BreakpointKind.basicVariable.rawValue] where updateWatches || basicPending[bp.id] != nil {
            guard let target = bp.variable, !target.isEmpty else { continue }
            // shortcut: resolved at every line start, a walk of the symbol table; cache it if programs with many variables slow down
            let resolved = BasicReader.resolve(target, dialect, memory)
            // Inside an XB SUB the caller's variables don't resolve: keep the write (and the watch) until they do
            if let resolved = resolved, let write = basicPending.removeValue(forKey: bp.id) {
                // A whole array: the element written
                let written = resolved.variable.elements?.first { BasicReader.ranges(of: $0).contains { $0.contains(write.address, cpu: write.inCPU) } }
                    ?? resolved.variable
                if let value = written.value, bp.basicConditionMatches(value) {
                    hit(.breakpoint(bp.id), "BASIC variable \(written.name) written by line \(write.line.map(String.init) ?? "?"), now \(written.valueText)"
                        + ((bp.condition ?? .any) == .any ? "" : " (\(bp.basicConditionText))"), byInstruction: false)
                }
            }
            if (updateWatches) {
                basicWatches[bp.id] = resolved?.ranges ?? (dialect.isExtended ? basicWatches[bp.id] : nil) ?? []
            }
        }
    }

    /// ABASIC is about to run a line or a statement, or is done with a line. Its variables are tested after every statement.
    private func checkABasic(_ hook: ABasicLoop.Hook, _ reader: ABasicReader) {
        if (hook == .lineStart), let line = reader.currentLine {
            for bp in byKind[BreakpointKind.basicLine.rawValue] where Int(bp.address) == line {
                hit(.breakpoint(bp.id), "BASIC line \(line) reached", byInstruction: false)
            }
        }
        let variables = byKind[BreakpointKind.basicVariable.rawValue]
        guard !variables.isEmpty else { return }
        var watch = abasicWatches[reader.task] ?? ABasicWatch()
        if (hook == .lineStart && reader.isAtFirstLine) {
            // RUN has cleared the variables; a statement that ends normally was tested before its line's end
            watch.pending = [:]
        }
        let stamp = reader.symbolStamp, isStale = watch.stamp != stamp
        for bp in variables where isStale || watch.pending[bp.id] != nil {
            guard let target = bp.variable, !target.isEmpty else { continue }
            let resolved = reader.resolve(target)
            // In a SUB the name is another variable, or none: keep the write until it's this one again
            if let write = watch.pending[bp.id], let written = (resolved?.elements ?? [resolved].compactMap { $0 }).first(where: { $0.cells.contains(write.cell) }) {
                watch.pending[bp.id] = nil
                if let value = written.value, bp.basicConditionMatches(value) {
                    hit(.breakpoint(bp.id), "BASIC variable \(written.name) written by line \(write.line.map(String.init) ?? "?"), now \(written.valueText)"
                        + ((bp.condition ?? .any) == .any ? "" : " (\(bp.basicConditionText))"), byInstruction: false)
                }
            }
            if let resolved = resolved, isStale {
                watch.cells[bp.id] = Set((resolved.elements ?? [resolved]).flatMap(\.cells))
            }
        }
        watch.stamp = stamp
        abasicWatches[reader.task] = watch
    }

    /// The status register's interrupt mask changed. `cause` is nil for an instruction (named in
    /// the hit), otherwise "interrupt" or "reset".
    func interruptMaskChanged(from old: Int, to new: Int, cause: String? = nil) {
        for bp in byKind[BreakpointKind.interruptMask.rawValue] where bp.matches(UInt16(new)) {
            hit(.breakpoint(bp.id), "Interrupt mask changed from \(old) to \(new)" + (cause.map { " on \($0)" } ?? ""),
                byInstruction: cause == nil)
        }
    }

    func invalidInstruction() {
        check(.invalidInstruction, "Invalid instruction")
    }

    /// RSET, CKON, CKOF or LREX: valid TMS9900 instructions the console doesn't wire up.
    func debugOpcode() {
        hit(.debugOpcode, "Breakpoint opcode")
    }

    func unsupportedInstruction() {
        check(.unsupportedInstruction, "Unsupported instruction")
    }


    // MARK: CPU memory

    /// A data read (not an instruction fetch) of the word or byte at `address`, before the
    /// scratchpad remap.
    /// `word` is the whole word holding the address (the value itself for a word access).
    func memoryRead(_ address: UInt16, isByte: Bool, value: UInt16, word: UInt16) {
        let bus = MemoryBus.shared
        let addr = address & 0xfffe
        let read = "Read \(Self.hex(value, isByte)) from"
        matchAccess(.memoryRead, .memoryReadWord, address, isByte: isByte, word: word, "\(read) >\(address.hex())\(Self.location(address))")
        if (checks.isEmpty) {
            return
        }
        if (addr >= 0x8000 && addr < 0x8300 && !MemoryBus.shared.sgcpu.isEnabled) {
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
    /// `word` is the whole word after the write (the value itself for a word access).
    func memoryWrite(_ address: UInt16, isByte: Bool, value: UInt16, word: UInt16) {
        let bus = MemoryBus.shared
        let addr = address & 0xfffe
        let wrote = "Wrote \(Self.hex(value, isByte)) to"
        matchAccess(.memoryWrite, .memoryWriteWord, address, isByte: isByte, word: word, "\(wrote) >\(address.hex())\(Self.location(address))")
        if (!abasicWatches.isEmpty) {
            noteABasicWrite(isByte ? address : addr, count: isByte ? 1 : 2)
        }
        noteBasicWrite(isByte ? address : addr, inCPU: true)
        if (!isByte) {
            noteBasicWrite(addr | 1, inCPU: true)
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
        if let board = bus.board {
            if (board.isReadOnlyMemory(addr)) { check(.romWrite, "\(wrote) read-only memory >\(address.hex())") }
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
        } else if (addr >= 0x8000 && addr < 0x8300 && !MemoryBus.shared.sgcpu.isEnabled) {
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

    /// Byte breakpoints match the bytes the access touched, against each byte's value; word
    /// breakpoints match the word holding the access, against the whole word.
    private func matchAccess(_ byteKind: BreakpointKind, _ wordKind: BreakpointKind, _ address: UInt16,
                             isByte: Bool, word: UInt16, _ what: @autoclosure () -> String) {
        let bytes = byKind[byteKind.rawValue]
        let words = byKind[wordKind.rawValue]
        if (bytes.isEmpty && words.isEmpty) {
            return
        }
        let addr = address & 0xfffe
        let bank = Self.bank(at: addr)
        func touches(_ bp: Breakpoint, _ a: UInt16) -> Bool {
            bp.contains(a) && bp.matches(a & 1 == 0 ? word >> 8 : word & 0xff)
        }
        for bp in bytes where (isByte ? touches(bp, address) : (touches(bp, addr) || touches(bp, addr | 1))) {
            hitIn(bp, bank, what())
        }
        for bp in words where bp.contains(addr) && bp.matches(word) {
            hitIn(bp, bank, what())
        }
    }

    private func hitIn(_ bp: Breakpoint, _ bank: Int?, _ what: String, byInstruction: Bool = true) {
        if let wanted = bp.bank, let bank = bank, bank != wanted {
            return
        }
        hit(.breakpoint(bp.id), what + (bank.map { " (bank \($0))" } ?? ""), byInstruction: byInstruction)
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
        case 0x8c04, 0x8c06:
            return MemoryBus.shared.vdp.isV9938Port(address)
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
            return writtenRAM?[Self.scratchpadIndex(address)]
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

    /// The TI's 256 bytes repeat; the SGCPU has all 1K
    private static func scratchpadIndex(_ address: UInt16) -> Int {
        Int(MemoryBus.shared.sgcpu.isEnabled ? address : 0x8300 | (address & 0x00ff))
    }

    private func markRAMWritten(_ address: UInt16) {
        if (address >= 0x8000 && address < 0x8400) {
            writtenRAM?[Self.scratchpadIndex(address)] = true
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

    /// Four digits, or five past the first 64K
    private static func vramHex(_ address: Int) -> String { String(format: ">%04X", address) }

    /// `address`: as in the VDP Explorer's VRAM tab, so interleaved in Graphic 6 and 7.
    func vramRead(_ address: Int, _ value: UInt8) {
        match(.vramRead, UInt32(address), UInt16(value), "Read >\(value.hex()) from VRAM \(Self.vramHex(address))")
        if (writtenVRAM?[address] == false) {
            check(.uninitializedVRAMRead, "Read >\(value.hex()) from uninitialized VRAM \(Self.vramHex(address))")
        }
    }

    func vramWrite(_ address: Int, _ value: UInt8) {
        writtenVRAM?[address] = true
        match(.vramWrite, UInt32(address), UInt16(value), "Wrote >\(value.hex()) to VRAM \(Self.vramHex(address))")
        if (address < 0x4000) {
            noteBasicWrite(UInt16(address), inCPU: false)
        }
    }

    /// A write to bytes a BASIC variable breakpoint watches, tested at the line done return.
    private func noteBasicWrite(_ address: UInt16, inCPU: Bool) {
        guard !basicWatches.isEmpty else { return }
        var address = address, inCPU = inCPU
        if (basicDialect.isBasicII) {
            // Its variables are in the TI-99/8's DRAM, written through the mapper
            guard inCPU, let offset = MemoryBus.shared.ti998?.ramHeatOffset(address) else { return }
            (address, inCPU) = (UInt16(offset), false)
        }
        for (id, ranges) in basicWatches where basicPending[id] == nil && ranges.contains(where: { $0.contains(address, cpu: inCPU) }) {
            basicPending[id] = (BasicReader.currentLineNumber(basicDialect, .live(basicDialect)), address, inCPU)
        }
    }

    /// A write to an ABASIC variable a breakpoint watches, tested when its statement is done. MDOS's math library
    /// writes some (NEXT), with its own workspace and map. Garbage collection (`GARB`) moves strings, with >F020.
    private func noteABasicWrite(_ address: UInt16, count: Int) {
        let cpu = TMS9900CPU.shared
        guard cpu.wp != 0xf020, let board = MemoryBus.shared.geneve, board.isNativeMode, !board.isUnmapped else { return }
        let first = Int(board.map[Int(address >> 13)]) * GeneveBoard.pageSize + Int(address & 0x1fff)
        for (task, watch) in abasicWatches {
            for (id, cells) in watch.cells where watch.pending[id] == nil {
                guard let cell = (first..<(first + count)).first(where: cells.contains) else { continue }
                guard let reader = cpu.abasicReader(task: task), reader.isProgramRunning else { break }
                abasicWatches[task]?.pending[id] = (reader.currentLine, cell)
            }
        }
    }

    /// A VRAM view edit.
    func markVRAMEdited(_ address: Int) {
        writtenVRAM?[address] = true
    }

    /// A V9938 palette entry set through >8C04, as 0x0RGB with three bits a channel.
    func v9938PaletteWrite(_ entry: UInt8, _ rgb: UInt16) {
        match(.v9938PaletteWrite, entry, rgb, "Wrote >\(String(format: "%03X", rgb)) to V9938 palette entry \(entry)")
    }

    /// A write to R#46. `registers`: with the command's other registers as they start it.
    func v9938Command(_ value: UInt8, _ registers: V9938Registers) {
        match(.v9938Command, value >> 4, 0, "V9938 command \(registers.commandDescription(value))")
        // The engine writes VRAM without the ports: its destination counts as written
        if (writtenVRAM != nil) {
            registers.forEachCommandDestination(value >> 4) { writtenVRAM?[$0] = true }
        }
    }

    /// MDOS returned to another task than the last one. The CPU is at its next instruction.
    func mdosTaskSwitch(to page: UInt8, _ name: String, from: UInt8) {
        for bp in byKind[BreakpointKind.mdosTaskSwitch.rawValue] where bp.contains(page) {
            hit(.breakpoint(bp.id), "MDOS switched from task >\(from.hex()) to >\(page.hex()) (\(name))", byInstruction: false)
        }
    }

    /// A write to >8400: the register it changed and its new value (10-bit period, 4-bit attenuation, 3-bit noise control).
    func soundRegisterWrite(_ register: Int, _ value: UInt16) {
        match(.soundRegisterWrite, UInt16(register), value,
              "Wrote >\(String(value, radix: 16, uppercase: true)) to sound register \(register) (\(SoundRegisters.registerNames[register]))")
    }

    /// A write to the FORTi card's chips: register 0-7 and its new value, decoded as `soundRegisterWrite`.
    func fortiRegisterWrite(_ register: Int, _ value: UInt16) {
        match(.fortiRegisterWrite, UInt16(register), value,
              "Wrote >\(String(value, radix: 16, uppercase: true)) to FORTi register \(register) (\(SoundRegisters.registerNames[register]))")
    }

    /// A write the SID Master 99 passes to its SID (>5800->5FFF while selected): register 0-31 and the byte.
    func sidRegisterWrite(_ register: Int, _ value: UInt8) {
        match(.sidRegisterWrite, UInt16(register), UInt16(value),
              "Wrote >\(String(format: "%02X", value)) to SID register \(register) (\(SIDRegisters.name(register)))")
    }

    /// A command written to >9400 (code = bits 4-6): `value` is the VSM address for Speak, the
    /// byte read for Read Byte, else the command's low nibble.
    func speechCommand(_ code: Int, _ value: Int) {
        match(.speechCommand, UInt16(code), UInt16(truncatingIfNeeded: value),
              SpeechLog.commandText(byte: UInt8(code << 4 | (value & 0x0f)), code: code, value: value,
                                    readByte: code == 1 ? UInt8(truncatingIfNeeded: value) : nil))
    }

    // MARK: MBX (its own 6809, so the text names the 6809's instruction)

    /// Before the 6809 instruction at the PC runs. True when it stops the CPU.
    func checkMBXPC(_ r: M6809CPU.State) -> Bool {
        for bp in byKind[BreakpointKind.mbxPC.rawValue] where bp.contains(r.pc) {
            hit(.breakpoint(bp.id), "MBX PC reached >\(r.pc.hex())", byInstruction: false)
        }
        if (!byKind[BreakpointKind.mbxCommand.rawValue].isEmpty), let command = MBXLinkLog.command(at: r) {
            for bp in byKind[BreakpointKind.mbxCommand.rawValue] where bp.contains(UInt16(command)) {
                hit(.breakpoint(bp.id), "MBX received command \(command) (\(MBXLinkLog.commandNames[command]))", byInstruction: false)
            }
        }
        return isHitPending
    }

    func mbxRead(_ address: UInt16, _ value: UInt8) {
        matchMBX(.mbxRead, address, value, "read >\(value.hex()) from >\(address.hex())")
    }

    func mbxWrite(_ address: UInt16, _ value: UInt8) {
        matchMBX(.mbxWrite, address, value, "wrote >\(value.hex()) to >\(address.hex())")
    }

    private func matchMBX(_ kind: BreakpointKind, _ address: UInt16, _ value: UInt8, _ what: @autoclosure () -> String) {
        for bp in byKind[kind.rawValue] where bp.contains(address) && bp.matches(UInt16(value)) {
            guard let board = MBX.shared.board, let pc = board.instructionPC else { return }
            let line = M6809Disassembler.line(at: pc, read: board.peek)
            hit(.breakpoint(bp.id), "MBX \(what()) by >\(line.address.hex()) \(line.text)", byInstruction: false)
        }
    }


    /// TMS9918A bits that must be 0, by register (R3 and R7 use every bit).
    private static let reservedVDPBits: [UInt8] = [0xfc, 0x04, 0xf0, 0x00, 0xf8, 0x80, 0xf8, 0x00]

    /// `isUnlocked`: an F18A or PICO9918 whose extended registers are unlocked, where those bits may mean something.
    /// `numberWritten`: the register number as written (6 bits). Locked, register 57 lands on register 1, so
    /// the F18A unlock (>1C to register 57, twice) isn't a reserved-bit write to register 1.
    func vdpRegisterWrite(_ register: Int, _ value: UInt8, isUnlocked: Bool, numberWritten: Int) {
        match(.vdpRegisterWrite, UInt16(register), UInt16(value), "Wrote >\(value.hex()) to VDP register \(register)")
        if (!isUnlocked && numberWritten < 8) {
            let reserved = value & Self.reservedVDPBits[register]
            if (reserved != 0 && !isConsoleBootVDPWrite()) {
                check(.reservedVDPRegisterBits, "Wrote >\(value.hex()) to VDP register \(register), reserved bits >\(reserved.hex())")
            }
        }
    }

    /// The console ROM's GPL interpreter moving the boot register table from GROM 0, which sets ignored bits.
    /// The GROM byte address has already moved to the prefetched next byte.
    private func isConsoleBootVDPWrite() -> Bool {
        let pc = TMS9900CPU.shared.currentInstruction?.address ?? 0x2000
        return pc < 0x2000 && Console.current.bootVDPRegisterTable.contains(MemoryBus.shared.gromCurrentByteAddress &- 1)
    }

    /// R12 >0800->0FFE: past the console's 9901 mirrors (>0000->07FE), below the cards (>1000).
    private static func isReservedCRU(_ cruAddress: UInt16) -> Bool {
        let bit = cruAddress & 0x0fff
        return bit >= 0x0400 && bit < 0x0800
    }


    // MARK: GROM

    /// A data read from the P-Code card's own GROMs.
    func pcodeGROMRead(_ address: UInt16, _ value: UInt8) {
        match(.pcodeGROMRead, address, UInt16(value), "Read >\(value.hex()) from P-Code GROM >\(address.hex())")
    }

    /// A GROM data read of the byte at `address`.
    func gromRead(_ address: UInt16, _ value: UInt8) {
        match(.gromRead, address, UInt16(value), "Read >\(value.hex()) from GROM >\(address.hex())")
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
        match(.gromWrite, address, UInt16(value), "Wrote >\(value.hex()) to GROM >\(address.hex())")
        let isGRAM = MemoryBus.shared.module?.isGRAM(address) ?? false
        if (!isGRAM) {
            check(.gromWrite, "Wrote >\(value.hex()) to read-only GROM >\(address.hex())")
        }
    }


    // MARK: CRU

    /// One instruction's CRU transfer: `count` bits from bit number `bitAddress`, bit 0 of
    /// `bits` first (SBO, SBZ and TB move one). A breakpoint's value holds its range's bits,
    /// the range start in bit 0; bits the instruction didn't move are don't-care.
    func cruTransfer(isWrite: Bool, bitAddress: UInt16, count: Int, bits: UInt16) {
        let kind: BreakpointKind = isWrite ? .cruWrite : .cruRead
        for bp in byKind[kind.rawValue] {
            var moved: UInt16 = 0
            var got: UInt16 = 0
            for index in 0..<count {
                let r12 = ((bitAddress &+ UInt16(index)) & 0x0fff) << 1
                if (bp.contains(r12)) {
                    let bit = UInt16(1) << ((UInt32(r12) - bp.address) / 2)
                    moved |= bit
                    if ((bits >> index) & 1 != 0) {
                        got |= bit
                    }
                }
            }
            let mask = bp.value == nil ? moved : (bp.mask ?? 0xffff) & moved
            if (mask != 0 && (got ^ (bp.value ?? 0)) & mask == 0) {
                let r12 = (bitAddress & 0x0fff) << 1
                let what = count == 1 ? "\(bits & 1)" : ">\(bits.hex())"
                hit(.breakpoint(bp.id), "\(isWrite ? "Wrote" : "Read") \(what) \(isWrite ? "to" : "from") CRU at R12 >\(r12.hex())"
                    + (count == 1 ? "" : " (\(count) bits)"))
            }
        }
    }

    /// `cruAddress` is the bit number the CPU addressed (R12 / 2, plus the displacement).
    func cruRead(_ cruAddress: UInt16, _ bit: Bool) {
        let r12 = (cruAddress & 0x0fff) << 1
        if (Self.isReservedCRU(cruAddress)) {
            check(.reservedCRURead, "Read \(bit ? 1 : 0) from reserved CRU bit at R12 >\(r12.hex())")
        }
        if (checks.contains(.mirroredCRURead) && TMS9901CRU.shared.consoleBitAccess(cruAddress).isMirror) {
            check(.mirroredCRURead, "Read \(bit ? 1 : 0) from duplicated CRU bit at R12 >\(r12.hex())")
        }
    }

    func cruWrite(_ cruAddress: UInt16, _ bit: Bool) {
        let r12 = (cruAddress & 0x0fff) << 1
        // The console's DSR scan starts at R12 >0F00 and turns off the "previous card" there first
        if (Self.isReservedCRU(cruAddress) && (TMS9900CPU.shared.currentInstruction?.address ?? 0x2000) >= 0x2000) {
            check(.reservedCRUWrite, "Wrote \(bit ? 1 : 0) to reserved CRU bit at R12 >\(r12.hex())")
        }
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

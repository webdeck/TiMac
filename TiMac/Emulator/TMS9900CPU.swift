//
//  TMS9900CPU.swift
//  TiMac
//
//  Created by Mike Riccio on 1/22/24.
//

import Foundation
import Logging


// Add @unchecked Sendable to explicitly declare this class as thread-safe by manual management.
/// Emulator > Speed. The raw value is what's saved.
enum CPUSpeed: Int, CaseIterable, Identifiable {
    case normal = 1, x2 = 2, x4 = 4, x8 = 8, maximum = 0

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .normal: "Normal"
        case .maximum: "Maximum"
        default: "\(rawValue)×"
        }
    }

    /// How long a clock cycle takes: 333 ns at the TI's 3 MHz, more on a TI-99/8. Unused at maximum, which doesn't wait.
    var nanosecondsPerCycle: UInt64 {
        let normal = Console.current.isTI998 ? TI998Board.nanosecondsPerCycle : 333
        return self == .maximum ? normal : normal / UInt64(rawValue)
    }
}

final class TMS9900CPU: InstructionCPU, @unchecked Sendable {
    static let shared = TMS9900CPU(memory: MemoryBus.shared, cru: TMS9901CRU.shared)
    
    var isRunning: Bool = false
    var isIdling: Bool = false
    private var scrambleRAMAtReset = false
    /// No waiting between instructions: the maximum speed, and while text is typed.
    var turboMode: Bool = SettingsModel.getCPUSpeed() == .maximum
    /// Real time per clock cycle. The CPU and what counts its cycles speed up; the VDP, sound and
    /// speech keep real time.
    var nanosecondsPerCycle: UInt64 = 333

    func setClockRate(_ speed: CPUSpeed = SettingsModel.getCPUSpeed()) { nanosecondsPerCycle = speed.nanosecondsPerCycle }

    var pc: UInt16 = 0
    var wp: UInt16 = 0
    var st: TMS9900Status = TMS9900Status()
    
    var instrPC: UInt16 = 0  // same as currentInstruction.address, but enables easy TextField binding...
    var currentInstruction: TMS9900Instruction?
    var previousInstruction: TMS9900Instruction?
    
    var debugInstructions: Bool = SettingsModel.getDebugInstructions()
    
    var memory: MemoryBus
    var cru: TMS9901CRU
    /// The rest of a TMS9995 when this CPU is the Geneve's or the TI-99/8's (`Console.select` changes it), nil on a TI
    @ReadByWindows var tms9995: TMS9995?
    
    // NSRecursiveLock and NSCondition are not Sendable, so the class must be @unchecked Sendable.
    let lock = NSRecursiveLock() 

    private var resetPending: Bool = false
    // Set with resetPending for a full system reset; both are guarded by lock
    private var systemResetPending: Bool = false
    private var systemResetPreparation: (() -> Void)? = nil
    private var loadInterruptPending: Bool = false
    static let singleStepBoardKey = "SingleStepDebuggerBoard"
    /// Single-step debugger board (Settings > Emulator): SBO to CRU >13C0 (E/A DEBUG's S command, not E)
    /// requests a step; after the next RTWP one instruction runs, then LOAD is pulled and the request clears
    var singleStepBoard: Bool = UserDefaults.standard.bool(forKey: TMS9900CPU.singleStepBoardKey) {
        didSet { if (!singleStepBoard) { singleStepRequested = false; singleStepArmed = false } }
    }
    static let singleStepCRUBit: UInt16 = 0x09e0  // R12 = >13C0
    private var singleStepRequested: Bool = false
    private var singleStepArmed: Bool = false
    private var isInterruptRequested: Bool = false  // INTREQ* from the TMS9901, held until the device clears it
    private var skipInterruptCheck: Bool = false
    private var stopRunning: Bool = false
    // A resume that arrived while the run thread was still stopping (isRunning stays true
    // until its exit block runs on the main thread); that block resumes. Main thread only.
    private var resumeAfterStop: Bool = false
    /// Counts resumes: the explorers' undo history ends when the program runs again.
    private(set) var resumeCount = 0
    // Set by resume so a PC breakpoint at the resume address doesn't stop again at once
    private var skipPCBreakpoint: Bool = false
    /// Set while a Step Over runs; CPU thread under lock, cleared by the run loop's exit block
    private(set) var returnTracker: ReturnTracker?
    /// The GROM addresses of the last two GPL instructions the interpreter fetched (at
    /// `GPL.fetchPC`), latest first; nil until it fetches one. CPU thread under lock.
    private(set) var gplPC: UInt16?
    private(set) var previousGPLPC: UInt16?
    /// Set while a GPL Step or Step Over runs; cleared by the run loop's exit block
    private var gplStep: GPLStep?
    private var hasGPLStepStopped = false
    /// The last two p-code instructions the p-System's interpreter fetched, latest first. CPU thread under lock.
    private(set) var pcode: PCodeLocation?
    private(set) var previousPCode: PCodeLocation?
    /// Set while a p-Code Step or Step Over runs; cleared by the run loop's exit block
    private var pcodeStep: PCodeStep?
    private var hasPCodeStepStopped = false
    private var hasMBXStepStopped = false
    /// Set while an MDOS Step Call or Step Over runs; cleared by the run loop's exit block
    private var mdosStep: MDOSStep?
    private var hasMDOSStepStopped = false
    /// The header page of the MDOS task that ran last. CPU thread under lock.
    private var mdosTask: UInt8?
    /// Set while a BASIC Step Line or Step Over runs; cleared by the run loop's exit block
    private var basicStep: BasicStep?
    private var abasicStep: ABasicStep?
    private var hasBasicStepStopped = false
    // Work queued by other threads for the next instruction boundary; guarded by lock
    private var pendingActions: [() -> Void] = []
    private var hasPendingActions: Bool = false
    
    private var instructionDispatchTime: dispatch_time_t = 0

    private var lastInstructions = [String](repeating: "", count: 100)
    private var lastInstructionIndex = 0
    
    private static let logger = Logger(label: "ti-cpu")

    
    private init(memory: MemoryBus, cru: TMS9901CRU) {
        self.memory = memory
        self.cru = cru
        self.instructionDispatchTime = DispatchTime.now().uptimeNanoseconds
    }
    
    
    func pause() {
        resumeAfterStop = false
        if (isRunning) {
            stopRunning = true
        }
    }

    /// A breakpoint hit: stops after the current instruction. CPU thread, lock held.
    func stopAtBreakpoint() {
        stopRunning = true
    }

    /// The MBX's 6809 finished a step, during the current instruction. CPU thread under lock.
    func stopAfterMBXStep() {
        hasMBXStepStopped = true
        stopRunning = true
    }

    /// Runs one instruction of the MBX's 6809, or a whole call. The TI runs on until the MBX gets there.
    func stepMBX(over: Bool = false) {
        guard !isRunning, let board = MBX.shared.board else { return }
        // Left from the last stop, the 6809 may have time to run without the TI
        if (lock.withLock({ board.startStep(over: over) })) {
            refreshUI()
        } else {
            resume()
        }
    }

    /// The next instruction is BL, BLWP or XOP, so Step Over applies. Reads without side effects.
    var isCallAtPC: Bool {
        lock.withLock {
            let opcode = readWord(pc, ignoreSideEffects: true)
            return (opcode & 0xffc0) == 0x0400 || (opcode & 0xffc0) == 0x0680 || (opcode & 0xfc00) == 0x2c00
        }
    }

    /// Runs the call at PC (BL, BLWP or XOP) and pauses when it returns. See `ReturnTracker`.
    func stepOver() {
        guard !isRunning && isCallAtPC else { return }
        let callerWP = wp
        let isBL = (readWord(pc, ignoreSideEffects: true) & 0xffc0) == 0x0680
        // The call itself runs as a Step
        setIsIdling(false)
        instructionDispatchTime = DispatchTime.now().uptimeNanoseconds
        executeCurrentInstruction(isStepping: true)
        lock.withLock {
            guard let call = currentInstruction else { return }
            let returnPC = call.address &+ UInt16(call.words.count * 2)
            let tracker = ReturnTracker(isBL: isBL, callerWP: callerWP, calleeWP: wp, returnPC: returnPC)
            if (isBL) {
                tracker.mark(wp &+ 22)  // R11, after the BL wrote it
            }
            returnTracker = tracker
        }
        resume(skipPCBreakpoint: false)
    }

    // MARK: p-code

    /// The p-System's interpreter is about to fetch an instruction. Under the lock.
    var isAtPCodeFetch: Bool { pc == PME.fetchPC && isPCodeInterpreter }
    private var isPCodeInterpreter: Bool { wp == PME.workspace && memory.pcodeCard.isEnabled }

    /// Where R8 and R13 say the next p-code instruction is, at the fetch
    private var fetchedPCode: PCodeLocation {
        PCodeLocation(port: memory.readWord(PME.workspace + 26, ignoreSideEffects: true),
                      address: memory.readWord(PME.workspace + 16, ignoreSideEffects: true))
    }

    /// The p-code instruction about to be fetched, else the one in progress. Under the lock.
    var currentPCode: PCodeLocation? { isAtPCodeFetch ? fetchedPCode : pcode }

    /// Runs until the interpreter is about to fetch the next p-code instruction.
    func stepPCode() {
        guard !isRunning else { return }
        lock.withLock { pcodeStep = PCodeStep(call: nil, activationRecord: 0, hasLeftFetch: !isAtPCodeFetch) }
        resume()
    }

    /// Paused where Step Over applies: at the fetch of a p-code call. Under the lock.
    var isPCodeCallAtFetch: Bool {
        guard isAtPCodeFetch else { return false }
        let location = fetchedPCode
        return PCodeDisassembler.isCall(location.reader()(Int(location.address)))
    }

    /// Like `stepPCode`, but a call runs until it returns.
    func stepOverPCode() {
        guard !isRunning else { return }
        guard lock.withLock({ isPCodeCallAtFetch }) else {
            stepPCode()
            return
        }
        lock.withLock { pcodeStep = PCodeStep(call: fetchedPCode, activationRecord: pcodeActivationRecord, hasLeftFetch: false) }
        resume()
    }

    private var pcodeActivationRecord: UInt16 { memory.readWord(PME.workspace + 18, ignoreSideEffects: true) }

    /// Before the instruction at `pc` runs, under the lock. True when the p-code step is done.
    private func isPCodeStepDone() -> Bool {
        guard let step = pcodeStep else { return false }
        guard isAtPCodeFetch else {
            if (!step.hasLeftFetch) { pcodeStep?.hasLeftFetch = true }
            return false
        }
        guard step.hasLeftFetch else { return false }
        guard let call = step.call else { return true }
        // The code can move in memory during the call, so it's the caller's activation record that
        // tells. Records grow down: a higher one means an EXIT past the caller. The call itself comes
        // again when its segment had to be read from disk first.
        // shortcut: a switch to a task whose stack is higher also stops here; compare the task's
        // stack bounds if p-System tasks need stepping
        return pcodeActivationRecord >= step.activationRecord && fetchedPCode != call
    }

    // MARK: MDOS

    /// MDOS's memory, once it has run a task since the last reset: until then, what's there can be from before it.
    /// Under the lock.
    var mdosReader: MDOSReader? {
        guard mdosTask != nil, let board = memory.geneve else { return nil }
        let reader = MDOSReader { board.physicalByte($0) }
        return reader.isPresent ? reader : nil
    }

    /// The next instruction is the entry of an MDOS system call, in the calling task's header page. Under the lock.
    var isAtMDOSCall: Bool { pc == MDOS.callPC && isInMDOSHeader }

    /// The code at the start of every task's header page is running: LIMI 0 and MOV *R11,R11 are at `MDOS.callPC`.
    private var isInMDOSHeader: Bool {
        guard wp == MDOS.callWP, let board = memory.geneve, board.isNativeMode, !board.isUnmapped else { return false }
        let entry = Int(board.map[0]) * GeneveBoard.pageSize + Int(MDOS.callPC)
        return board.physicalByte(entry) == 0x03 && board.physicalByte(entry + 1) == 0x00
            && board.physicalByte(entry + 4) == 0xc2 && board.physicalByte(entry + 5) == 0xdb
    }

    private func peekByte(_ address: UInt16) -> UInt8 { memory.readByte(address, ignoreSideEffects: true) }
    private func peekWord(_ address: UInt16) -> UInt16 { memory.readWord(address & 0xfffe, ignoreSideEffects: true) }

    /// The running task's header page and name. In native mode the first 8K is its header.
    private var mdosTaskName: String {
        String(decoding: (0..<8).map { peekByte(UInt16(MDOS.name + $0)) }.map { (0x21..<0x7f).contains($0) ? $0 : 0x20 }, as: UTF8.self)
            .trimmingCharacters(in: .whitespaces)
    }

    /// The call being made, at `isAtMDOSCall`. R11 has the address of the library's number, R13 and R14 are the caller's.
    var mdosCallAtEntry: (call: MDOSCall, task: Int, taskName: String, pc: UInt16) {
        let callerWP = peekWord(wp &+ 26), returnPC = peekWord(wp &+ 28)
        let call = MDOSCall(library: UInt8(truncatingIfNeeded: peekWord(peekWord(wp &+ 22))),
                            registers: (0..<8).map { peekWord(callerWP &+ UInt16($0 * 2)) }, read: peekByte)
        // XOP @LIBRARY,0 is two words, XOP *R1,0 one
        let isLong = (peekWord(returnPC &- 4) & 0xfff0) == 0x2c20
        return (call, Int(memory.geneve?.map[0] ?? 0), mdosDisplayName, returnPC &- (isLong ? 4 : 2))
    }

    private var mdosDisplayName: String {
        let name = mdosTaskName
        return !name.isEmpty ? name : peekByte(UInt16(MDOS.state)) >= 0xfe ? "CLI" : "(no name)"
    }

    /// Runs until a task makes its next system call.
    func stepMDOSCall() {
        guard !isRunning else { return }
        lock.withLock { mdosStep = MDOSStep(task: nil, wp: 0, returnPC: 0, hasLeftCall: !isAtMDOSCall) }
        resume()
    }

    /// At a system call, runs until it returns to its task, whatever other tasks do meanwhile.
    func stepOverMDOSCall() {
        guard !isRunning else { return }
        guard lock.withLock({ isAtMDOSCall }) else {
            stepMDOSCall()
            return
        }
        lock.withLock {
            mdosStep = MDOSStep(task: memory.geneve?.map[0], wp: peekWord(wp &+ 26), returnPC: peekWord(wp &+ 28), hasLeftCall: false)
        }
        resume()
    }

    /// Before the instruction at `pc` runs, under the lock. True when a Step Call is done.
    private func isMDOSStepDone() -> Bool {
        guard let step = mdosStep, step.task == nil else { return false }
        guard isAtMDOSCall else {
            if (!step.hasLeftCall) { mdosStep?.hasLeftCall = true }
            return false
        }
        return step.hasLeftCall
    }

    private func mdosCallStarted() {
        let library = UInt8(truncatingIfNeeded: peekWord(peekWord(wp &+ 22)))
        guard MDOSLog.shared.wants(library) else { return }
        let (call, task, taskName, callPC) = mdosCallAtEntry
        MDOSLog.shared.callStarted(call, task: task, taskName: taskName, pc: callPC,
                                   wp: peekWord(wp &+ 26), returnPC: peekWord(wp &+ 28))
    }

    /// The RTWP to a task has run: a system call or an interrupt is over. True when that ends a Step Over.
    private func mdosReturned() -> Bool {
        guard let task = memory.geneve?.map[0] else { return false }
        if (task != mdosTask) {
            if let last = mdosTask, Breakpoints.shared.isArmed {
                Breakpoints.shared.mdosTaskSwitch(to: task, mdosDisplayName, from: last)
            }
            mdosTask = task
        }
        MDOSLog.shared.taskResumed(task: Int(task), taskName: mdosDisplayName, wp: wp, pc: pc,
                                   registers: (0..<8).map { peekWord(wp &+ UInt16($0 * 2)) }, read: peekByte)
        // Fork's child comes back one word later
        guard let step = mdosStep, step.task == task, step.wp == wp, pc == step.returnPC || pc == step.returnPC &+ 2 else { return false }
        hasMDOSStepStopped = true
        return true
    }

    // MARK: GPL

    /// The GPL instruction about to be fetched (paused at `GPL.fetchPC`), else the one in progress.
    var gplInstructionAddress: UInt16? {
        lock.withLock { isAtGPLFetch ? memory.gromReadAddress : gplPC }
    }

    /// The next instruction is the GPL interpreter's opcode fetch.
    var isAtGPLFetch: Bool { pc == GPL.fetchPC && memory.runsGPL }

    /// Paused where Step Over applies: the GPL instruction about to run or in progress is a CALL.
    var isGPLCallAtPC: Bool {
        lock.withLock {
            guard let address = gplInstructionAddress else { return false }
            return memory.gromMemory.getByte(address) == GPL.callOpcode
        }
    }

    /// Moves the GPL PC while paused at `GPL.fetchPC`; returns the GPL PC that took effect.
    func setGPLPCIfPaused(_ address: UInt16) -> UInt16? {
        lock.withLock {
            if (!isRunning && isAtGPLFetch) {
                memory.setGromReadAddress(address)
            }
            return gplInstructionAddress
        }
    }

    /// CPU RAM bytes the GPL Explorer edits while paused: STATUS, DATSTK, SUBSTK, FAC, ARG.
    func setGPLBytesIfPaused(_ address: UInt16, _ bytes: [UInt8]) {
        lock.withLock {
            if (!isRunning) {
                for (i, byte) in bytes.enumerated() {
                    memory.editCPUByte(address &+ UInt16(i), byte)
                }
            }
        }
    }

    /// Runs until the interpreter is about to fetch the next GPL instruction.
    func stepGPL() {
        guard !isRunning else { return }
        lock.withLock { gplStep = GPLStep(returnAddress: nil, subroutineStack: 0, hasLeftFetch: !isAtGPLFetch) }
        resume()
    }

    /// Like `stepGPL`, but a CALL runs until it returns: the fetch after the CALL, with the
    /// subroutine stack pointer back where it was (so a recursive call doesn't stop early).
    func stepOverGPL() {
        guard !isRunning else { return }
        guard isGPLCallAtPC, let call = gplInstructionAddress else {
            stepGPL()
            return
        }
        lock.withLock {
            gplStep = GPLStep(returnAddress: call &+ 3, subroutineStack: memory.readByte(GPL.subroutineStackPointer, ignoreSideEffects: true),
                              hasLeftFetch: !isAtGPLFetch)
        }
        resume()
    }

    /// Before the instruction at `pc` runs, under the lock. True when the GPL step is done.
    private func isGPLStepDone() -> Bool {
        guard var step = gplStep else { return false }
        if (!isAtGPLFetch) {
            if (!step.hasLeftFetch) {
                step.hasLeftFetch = true
                gplStep = step
            }
            return false
        }
        guard step.hasLeftFetch else { return false }
        if let returnAddress = step.returnAddress {
            return memory.gromReadAddress == returnAddress
                && memory.readByte(GPL.subroutineStackPointer, ignoreSideEffects: true) == step.subroutineStack
        }
        return true
    }

    // MARK: ABASIC (the Geneve's own BASIC, an MDOS program)

    /// The task the BASIC Explorer last read, and where each task's page had the line loop
    private var abasicTask: Int?
    private var abasicLoops: [Int: ABasicLoop] = [:]

    /// The next instruction is one of ABASIC's line loop's hooks, in the task on the map. Under the lock.
    var abasicHook: (hook: ABasicLoop.Hook, task: Int)? {
        guard wp == 0xf000, pc >= 0x0400, pc < 0x2000, let board = memory.geneve, board.isNativeMode, !board.isUnmapped else { return nil }
        let task = Int(board.map[0])
        return ABasicLoop.hook(at: pc) { ABasicLoop.word($0, headerPage: task, board.physicalByte) }.map { ($0, task) }
    }

    /// Reads the ABASIC in `task`, nil if that's another program. Under the lock.
    func abasicReader(task: Int) -> ABasicReader? {
        guard let board = memory.geneve else { return nil }
        let isMapped = board.isNativeMode && !board.isUnmapped && Int(board.map[0]) == task
        // The running task's registers are in the on-chip RAM; MDOS keeps the others' in their header page
        let saved = task * GeneveBoard.pageSize + 0x0180
        func register(_ n: Int) -> UInt16 {
            isMapped || mdosTask.map(Int.init) == task ? peekWord(0xf000 + UInt16(n * 2))
                : UInt16(board.physicalByte(saved + n * 2)) << 8 | UInt16(board.physicalByte(saved + n * 2 + 1))
        }
        func reader(_ loop: ABasicLoop) -> ABasicReader? {
            ABasicReader(task: task, top: Int(board.physicalByte(task * GeneveBoard.pageSize + 0x011b)), loop: loop, stackTop: register(9),
                         programPointer: register(12), pc: isMapped && wp == 0xf000 ? pc : nil, byte: { board.physicalByte($0) })
        }
        if let loop = abasicLoops[task],
           ABasicLoop.hook(at: loop.lineDone, { ABasicLoop.word($0, headerPage: task, board.physicalByte) }) == .lineDone, let found = reader(loop) {
            return found
        }
        abasicLoops[task] = ABasicLoop(headerPage: task, board.physicalByte)
        return abasicLoops[task].flatMap(reader)
    }

    /// The ABASIC to show: the running task's, else the one shown last, else any. While the CPU runs, one
    /// running a program stays, so that two of them don't take turns. Nil in the Geneve's TI mode. Under the lock.
    func currentABasicReader() -> ABasicReader? {
        guard memory.geneve?.isNativeMode == true, let mdos = mdosReader else { return nil }
        let last = abasicTask.flatMap { task in mdos.tasks.contains { $0.page == task } ? abasicReader(task: task) : nil }
        if (isRunning && last?.isProgramRunning == true) {
            return last
        }
        let found = mdosTask.flatMap { abasicReader(task: Int($0)) } ?? last ?? mdos.tasks.lazy.compactMap { self.abasicReader(task: $0.page) }.first
        abasicTask = found?.task
        return found
    }

    enum ABasicStepKind { case line, over, statement }

    func stepABasic(_ kind: ABasicStepKind) {
        guard !isRunning else { return }
        let started: Bool = lock.withLock {
            guard let reader = currentABasicReader() else { return false }
            abasicStep = ABasicStep(kind: kind, task: reader.task, callDepth: reader.callDepth,
                                    line: reader.hook == .lineStart ? reader.currentLine : nil, hasLeft: reader.hook == nil)
            return true
        }
        if (started) {
            resume()
        }
    }

    /// Before the instruction at `pc` runs, under the lock. True when the ABASIC step is done.
    private func isABasicStepDone() -> Bool {
        guard let step = abasicStep else { return false }
        guard step.hasLeft else {
            abasicStep?.hasLeft = true
            return false
        }
        guard let (hook, task) = abasicHook, task == step.task, hook == (step.kind == .statement ? .statement : .lineStart),
              let reader = abasicReader(task: task), reader.isProgramRunning else { return false }
        // From a line's start, its first statement is the one already shown
        if (step.kind == .statement && step.line != nil) {
            abasicStep?.line = nil
            return reader.currentLine != step.line
        }
        return step.kind != .over || reader.callDepth <= step.callDepth
    }

    // MARK: BASIC

    /// Paused where the console ROM (or XB's) starts a BASIC program line.
    var isAtBasicLineStart: Bool {
        lock.withLock { BasicDialect.atHook(pc, readByteQuietly)?.lineStart == pc }
    }

    private func readByteQuietly(_ address: UInt16) -> UInt8 {
        memory.readByte(address, ignoreSideEffects: true)
    }

    /// Runs to the start of the next line of the BASIC in use. `over`: a GOSUB (or XB CALL of a
    /// SUB) on the line runs until it returns, a start with the value stack no deeper than now (a FOR
    /// leaves it deeper, so only those lines should step over).
    func stepBasicLine(over: Bool = false) {
        guard !isRunning else { return }
        let started: Bool = lock.withLock {
            let dialect = BasicDialect.atHook(pc, readByteQuietly) ?? BasicDialect.active(pc: pc)
            guard let lineStart = dialect.lineStart else { return false }
            basicStep = BasicStep(lineStart: lineStart,
                                  valueStackTop: over ? memory.readWord(dialect.valueStackTop, ignoreSideEffects: true) : nil,
                                  hasLeftLineStart: pc != lineStart)
            return true
        }
        if (started) {
            resume()
        }
    }

    /// Before the instruction at `pc` runs, under the lock. True when the BASIC step is done.
    private func isBasicStepDone() -> Bool {
        guard var step = basicStep else { return false }
        if (pc != step.lineStart) {
            if (!step.hasLeftLineStart) {
                step.hasLeftLineStart = true
                basicStep = step
            }
            return false
        }
        guard step.hasLeftLineStart else { return false }
        if let top = step.valueStackTop {
            let now = memory.readWord(BasicDialect.tiBasic.valueStackTop, ignoreSideEffects: true)     // the same in XB
            return memory.ti998 != nil ? now >= top : now <= top    // BASIC II's grows down
        }
        return true
    }

    func resume(skipPCBreakpoint: Bool = true)  {
        if (isRunning && stopRunning) {
            // A pause is still taking effect (for example the emulator window's
            // onDisappear then onAppear): starting nothing here left the CPU stopped
            // while the UI showed it running
            resumeAfterStop = true
            return
        }
        if (!isRunning && currentInstruction != nil) {
            stopRunning = false
            self.skipPCBreakpoint = skipPCBreakpoint
            Breakpoints.shared.clearLastHit()
            resumeCount &+= 1
            isRunning = true
            setAudioMuted(false)
            Task { @MainActor in AppModel.shared.startRefreshing() }

            // The VDP renders on its own thread so instructions keep executing while
            // scanlines are drawn; raster-timed software depends on that overlap.
            VDP.current.startRenderLoop()

            let runThread = Thread { [weak self] in
                guard let self = self else { return }

                Thread.setThreadPriority(1)
                let activity = ProcessInfo().beginActivity(options: ProcessInfo.ActivityOptions.userInitiated, reason: "Emulator Running")

                self.instructionDispatchTime = DispatchTime.now().uptimeNanoseconds

                while (!self.stopRunning) {
                    if (self.isIdling) {
                        self.executeIdleStep()
                    } else {
                        if (self.gplStep != nil && self.lock.withLock({ self.isGPLStepDone() })) {
                            self.hasGPLStepStopped = true
                            break
                        }
                        if (self.pcodeStep != nil && self.lock.withLock({ self.isPCodeStepDone() })) {
                            self.hasPCodeStepStopped = true
                            break
                        }
                        if (self.mdosStep != nil && self.lock.withLock({ self.isMDOSStepDone() })) {
                            self.hasMDOSStepStopped = true
                            break
                        }
                        if (self.basicStep != nil && self.lock.withLock({ self.isBasicStepDone() })) {
                            self.hasBasicStepStopped = true
                            break
                        }
                        if (self.abasicStep != nil && self.lock.withLock({ self.isABasicStepDone() })) {
                            self.hasBasicStepStopped = true
                            break
                        }
                        if (Breakpoints.shared.isArmed && !self.skipPCBreakpoint) {
                            if (self.lock.withLock({ Breakpoints.shared.checkPC(self.pc) })) {
                                break
                            }
                        }
                        self.skipPCBreakpoint = false
                        self.executeCurrentInstruction()
                    }
                }

                ProcessInfo().endActivity(activity)
                VDP.current.stopRenderLoop()
                // Paused (or stopped at a breakpoint): silent until resume; step() leaves it muted
                self.setAudioMuted(true)

                DispatchQueue.main.async { @MainActor in
                    self.isRunning = false
                    // A reset requested after the loop exited, but before isRunning cleared,
                    // would otherwise wait for the next resume
                    var isBreakpointHit = false
                    self.lock.withLock {
                        if (self.resetPending) {
                            // A reset outranks a hit in the same instruction
                            _ = Breakpoints.shared.takePendingHit()
                            self.resetInternal()
                            _ = self.decodeInstruction()
                        } else if (Breakpoints.shared.takePendingHit()) {
                            // Show the instruction about to run, with the one that hit as the previous
                            isBreakpointHit = true
                            _ = self.decodeInstruction()
                        } else if (self.returnTracker?.hasReturned == true || self.hasGPLStepStopped || self.hasPCodeStepStopped || self.hasBasicStepStopped || self.hasMBXStepStopped || self.hasMDOSStepStopped) {
                            // Step Over: show the return point as current, the returning instruction as previous
                            _ = self.decodeInstruction()
                        }
                        // Any stop (return, Pause, breakpoint, reset) ends a step-over
                        self.returnTracker = nil
                        self.gplStep = nil
                        self.hasGPLStepStopped = false
                        self.pcodeStep = nil
                        self.hasPCodeStepStopped = false
                        self.hasMBXStepStopped = false
                        self.mdosStep = nil
                        self.hasMDOSStepStopped = false
                        MBX.shared.board?.cancelStep()
                        self.basicStep = nil
                        self.abasicStep = nil
                        self.hasBasicStepStopped = false
                        self.runPendingActions()
                    }
                    AppModel.shared.stopRefreshing()
                    AppModel.shared.refreshAllModels(force: true)
                    if (isBreakpointHit) {
                        self.resumeAfterStop = false
                        AppModel.shared.showBreakpointHit()
                    }
                    if (self.resumeAfterStop) {
                        self.resumeAfterStop = false
                        // Not self.resume(): the refresh above told the view model the CPU is stopped, and
                        // a second file opened before the next refresh would then leave it paused
                        AppModel.shared.cpuViewModel.resume()
                    }
                }
            }
            runThread.qualityOfService = QualityOfService.userInteractive
            runThread.start()
        }
    }
    
    private func setAudioMuted(_ muted: Bool) {
        TMS9919Sound.shared.isMuted = muted
        TMS5220Speech.shared.isMuted = muted
        CassettePort.shared.isMuted = muted
        SIDMaster99.shared.isMuted = muted
    }

    /// `count` Steps, with the UI refreshed once at the end (the MCP server's `step`)
    func step(count: Int = 1) {
        if (!isRunning) {
            for _ in 0..<count {
                // Stepping always executes the next instruction, which leaves IDLE
                setIsIdling(false)
                instructionDispatchTime = DispatchTime.now().uptimeNanoseconds
                executeCurrentInstruction(isStepping: true)
                VDP.current.stepFrame()
            }
            refreshUI()
        }
    }

    // pause/resume/step/reset/loadInterrupt are UI entry points and always run on the
    // main thread, so the explorer windows can be refreshed synchronously.
    private func refreshUI() {
        MainActor.assumeIsolated {
            AppModel.shared.refreshAllModels(force: true)
        }
    }
    
    /// The Reset button: a full system reset, the same as inserting a module.
    func reset() {
        resetSystem()
    }
    
    /// System RESET, as when a cartridge is inserted: the cartridge port's RESET line resets
    /// the CPU, the 9901, the VDP and the sound chip together (MAME resets the whole machine).
    /// `prepare` (for example, swapping the module) runs just before the reset, under the CPU
    /// lock. While running, both happen on the CPU thread at the next instruction boundary, so
    /// the CPU never executes the new cartridge from the old program's state.
    func resetSystem(scramblingRAM: Bool = false, prepare: (() -> Void)? = nil) {
        lock.withLock {
            if (scramblingRAM) { scrambleRAMAtReset = true }
            // Keep any preparation still pending (a module swap followed by a quick Reset)
            if let prepare = prepare {
                let earlier = systemResetPreparation
                systemResetPreparation = {
                    earlier?()
                    prepare()
                }
            }
            systemResetPending = true
            if (isRunning) {
                resetPending = true
            } else {
                resetInternal()
                _ = decodeInstruction()
            }
        }
        if (!isRunning) {
            refreshUI()
        }
    }
    
    /// Runs `action` on the CPU thread at the next instruction boundary, or right away while
    /// paused, so it never runs in the middle of an instruction (for example, swapping a disk).
    func performAtInstructionBoundary(_ action: @escaping () -> Void) {
        lock.withLock {
            if (isRunning) {
                pendingActions.append(action)
                hasPendingActions = true
            } else {
                action()
            }
        }
    }
    
    /// Runs `body` while the CPU is between instructions.
    func synchronized<T>(_ body: () -> T) -> T {
        return lock.withLock(body)
    }
    
    private func runPendingActions() {
        let actions = pendingActions
        pendingActions = []
        hasPendingActions = false
        for action in actions {
            action()
        }
    }
    
    private func resetInternal() {
        UndoLog.shared.clear()
        resetPending = false
        singleStepRequested = false
        singleStepArmed = false
        gplPC = nil
        previousGPLPC = nil
        pcode = nil
        previousPCode = nil
        mdosTask = nil
        MDOSLog.shared.reset()
        Breakpoints.shared.resetHitCounts()
        let systemReset = systemResetPending
        if (systemResetPending) {
            systemResetPending = false
            let prepare = systemResetPreparation
            systemResetPreparation = nil
            prepare?()
            cru.reset()
            VDP.current.reset()
            memory.forgetVDPLatch()
            TMS9919Sound.shared.reset()
            SIDMaster99.shared.powerUp()
            MechatronicsMouse.shared.reset()
            GeneveMouse.shared.reset()
            MBX.shared.consoleReset()
            IRHandsets.shared.reset()
            CassettePort.shared.reset()
            GRAMKracker.shared.reset()
            if (scrambleRAMAtReset) {
                scrambleRAMAtReset = false
                memory.scrambleRAM()
            }
        }
        TMS5220Speech.shared.reset()
        memory.sams.reset()
        if (systemReset) {
            memory.resetDSRs()
            KeyboardMatrix.shared.lastSystemReset = DispatchTime.now().uptimeNanoseconds
        }
        setIsIdling(false)
        if (tms9995 != nil) {
            memory.board?.reset()
            st.setRawBits(0)
        }
        performBLWP(UInt16(0x0000))
        st.setRawBits(st.getRawBits() & UInt16(0xfff0))
    }
    
    func loadInterrupt() {
        if (isRunning) {
            loadInterruptPending = true
        } else {
            lock.withLock {
                loadInterruptInternal()
                _ = decodeInstruction()
            }
            refreshUI()
        }
    }
    
    private func loadInterruptInternal() {
        loadInterruptPending = false
        setIsIdling(false)
        tms9995?.willService(.nmi)
        performBLWP(UInt16(0xfffc))
        st.setRawBits(st.getRawBits() & UInt16(0xfff0))
    }
    
    
    /// Continues at a program just written to memory, with interrupts masked. Between
    /// instructions only (`performAtInstructionBoundary`).
    func startProgram(at address: UInt16, workspace: UInt16) {
        lock.withLock {
            loadInterruptPending = false
            singleStepRequested = false
            singleStepArmed = false
            setIsIdling(false)
            setWP(workspace)
            st.setRawBits(0)
            setPC(address)
            if (!isRunning) {
                _ = decodeInstruction()
            }
        }
    }

    // Called by the TMS9901 whenever INTREQ* changes. Like MAME, the request is a level: the
    // CPU keeps taking the interrupt while it is held and the status mask allows level 1.
    func setInterruptRequest(_ isRequested: Bool) {
        isInterruptRequested = isRequested
        tms9995?.setInt1(isRequested)
    }
    
    func setIsIdling(_ isIdling: Bool) {
        self.isIdling = isIdling
    }
    

    // Side effect: If running, advances PC as it decodes
    private func decodeInstruction(isStepping: Bool = false) -> TMS9900Instruction {
        lock.withLock {
            instrPC = pc
            let instruction = TMS9900Instruction(cpu: self)
            previousInstruction = currentInstruction
            currentInstruction = instruction
            if (!isRunning && !isStepping) {
                setPC(instrPC)
            }
            return instruction
        }
    }
    
    private func executeCurrentInstruction(isStepping: Bool = false) {
        if (turboMode) {
            instructionDispatchTime = DispatchTime.now().uptimeNanoseconds
        } else {
            Timing.delayUntil(instructionDispatchTime)
        }

        lock.withLock {
            tms9995?.beginInstruction(takesInterrupts: !isStepping)
            let undoLog = UndoLog.shared
            if (undoLog.isOn) { undoLog.begin(pc: pc, wp: wp, st: st.getRawBits(), skipsInterruptCheck: skipInterruptCheck) }
            let instruction = decodeInstruction(isStepping: isStepping)
            let counter = CycleCounter.shared
            if (counter.isOn) { counter.willRun(instruction.address) }
            if (instruction.address == GPL.fetchPC && memory.runsGPL) {
                if (undoLog.isOn) { undoLog.add(.gpl, 0, Self.packed(gplPC) | Self.packed(previousGPLPC) << 32) }
                previousGPLPC = gplPC
                gplPC = memory.gromReadAddress
            }
            if (instruction.address == PME.fetchPC && isPCodeInterpreter) {
                if (undoLog.isOn) { undoLog.add(.pcode, 0, Self.packed(pcode) | Self.packed(previousPCode) << 32) }
                previousPCode = pcode
                pcode = fetchedPCode
            }
            let isMDOSReturn = instruction.address == MDOS.returnPC && instruction.opcode == 0x0380 && isInMDOSHeader
            if (instruction.address == MDOS.callPC && isInMDOSHeader) { mdosCallStarted() }
            if (debugInstructions) {
                lastInstructions[lastInstructionIndex] = "\(instruction.address.hex()): \(instruction.description)"
                lastInstructionIndex = (lastInstructionIndex + 1) % lastInstructions.count
            }
            var interruptMask = st.getInterruptMask()
            let wpBefore = wp
            instruction.execute()
            let interrupt9995 = tms9995?.finish(instruction)
            checkInterruptMask(&interruptMask)
            if (singleStepBoard) {
                if (singleStepArmed) {
                    singleStepArmed = false
                    singleStepRequested = false
                    loadInterruptPending = true
                } else if (singleStepRequested && instruction.opcode == 0x0380) {
                    singleStepArmed = true
                }
            }
            var hasReturned = false
            if (isMDOSReturn && mdosReturned()) {
                hasReturned = true
                stopRunning = true
            }
            if (!isStepping), let tracker = returnTracker, tracker.checkReturn(instruction, wpBefore: wpBefore, cpu: self) {
                // Stop at the return point, not at an ISR entered after it; the interrupt is
                // still requested and is taken on the next resume
                hasReturned = true
                stopRunning = true
            }

            if let interrupt9995, !resetPending, !loadInterruptPending, !hasReturned {
                // The TMS9995 decided at its prefetch, and traps an undefined opcode even while stepping
                service(interrupt9995, &interruptMask)
            }
            else if (!isStepping) {
                if (skipInterruptCheck) {
                    skipInterruptCheck = false
                }
                else if (resetPending) {
                    instruction.cycles += 26
                    resetInternal()
                    checkInterruptMask(&interruptMask, cause: "reset")
                }
                else if (loadInterruptPending) {
                    instruction.cycles += 22
                    loadInterruptInternal()
                    checkInterruptMask(&interruptMask, cause: "LOAD interrupt")
                }
                else if (tms9995 == nil && isInterruptRequested && st.getInterruptMask() >= 1 && !hasReturned) {
                    setIsIdling(false)
                    instruction.cycles += 22
                    performBLWP(UInt16(0x0004), interruptMask: UInt16(0x0000))
                    checkInterruptMask(&interruptMask, cause: "interrupt")
                }
            }
            
            if let tms9995 {
                // Not the TMS9900's cycles: the TMS9995 counted its own
                instruction.cycles = tms9995.instructionCycles
            }
            cru.advanceTimer(cycles: instruction.cycles)
            memory.advancePeripherals(cycles: instruction.cycles)
            if (hasPendingActions) {
                // Slow work (writing back a disk image) holds the CPU like a wait state, so the
                // absolute schedule doesn't race to catch up
                let start = DispatchTime.now().uptimeNanoseconds
                runPendingActions()
                instruction.cycles += Int((DispatchTime.now().uptimeNanoseconds - start) / nanosecondsPerCycle)
            }

            if (counter.isOn) { counter.didRun(cycles: instruction.cycles) }
            let instructionCycleNS: dispatch_time_t = dispatch_time_t(instruction.cycles) * nanosecondsPerCycle
            let nextInstructionTime: dispatch_time_t = instructionDispatchTime + instructionCycleNS

            TimingStats.shared.addInstructionTimingStats(instruction: instruction,
                                                         instructionCycleNS: instructionCycleNS,
                                                         instructionDispatchTime: instructionDispatchTime,
                                                         nextInstructionTime: nextInstructionTime)
            
            instructionDispatchTime = nextInstructionTime
        }
    }
    

    // While IDLE, the CPU keeps clocking (as in MAME) instead of blocking the thread: each idle
    // step spends idleStepCycles on the absolute schedule and clocks the 9901 timer, so the
    // timer keeps counting and the CPU doesn't fall behind. IDLE ends only when a reset, a
    // LOAD, or an interrupt the status mask allows is taken.
    private static let idleStepCycles = 8

    /// The TMS9995's context switch for an interrupt.
    private func service(_ interrupt: TMS9995.Interrupt, _ interruptMask: inout Int) {
        setIsIdling(false)
        tms9995?.willService(interrupt)
        performBLWP(interrupt.vector)
        // ST7-ST11 are cleared with the new mask
        st.setRawBits((st.getRawBits() & 0xfe00) | interrupt.mask)
        skipInterruptCheck = false
        checkInterruptMask(&interruptMask, cause: interrupt.cause)
    }

    /// The interrupt-mask-change breakpoint: compares with `mask` and updates it.
    private func checkInterruptMask(_ mask: inout Int, cause: String? = nil) {
        let new = st.getInterruptMask()
        if (new != mask) {
            if (Breakpoints.shared.isArmed) {
                Breakpoints.shared.interruptMaskChanged(from: mask, to: new, cause: cause)
            }
            mask = new
        }
    }

    private func executeIdleStep() {
        if (turboMode) {
            instructionDispatchTime = DispatchTime.now().uptimeNanoseconds
        } else {
            Timing.delayUntil(instructionDispatchTime)
        }

        lock.withLock {
            var cycles = Self.idleStepCycles
            var interruptMask = st.getInterruptMask()
            if (resetPending) {
                cycles += 26
                resetInternal()
                checkInterruptMask(&interruptMask, cause: "reset")
            }
            else if (loadInterruptPending) {
                cycles += 22
                loadInterruptInternal()
                checkInterruptMask(&interruptMask, cause: "LOAD interrupt")
            }
            else if let tms9995 {
                tms9995.now += cycles
                if let interrupt = tms9995.interrupt(mask: st.getInterruptMask()) {
                    let start = tms9995.now
                    service(interrupt, &interruptMask)
                    cycles += tms9995.now - start
                }
            }
            else if (isInterruptRequested && st.getInterruptMask() >= 1) {
                setIsIdling(false)
                cycles += 22
                performBLWP(UInt16(0x0004), interruptMask: UInt16(0x0000))
                checkInterruptMask(&interruptMask, cause: "interrupt")
            }

            cru.advanceTimer(cycles: cycles)
            memory.advancePeripherals(cycles: cycles)
            if (hasPendingActions) {
                runPendingActions()
            }
            if (CycleCounter.shared.isOn) { CycleCounter.shared.didRun(cycles: cycles) }
            instructionDispatchTime += dispatch_time_t(cycles) * nanosecondsPerCycle
        }
    }
    

    // Updastes current PC if paused and decodes the instruction there without moving PC; returns the current instruction PC
    func setPCifPaused(_ addr: UInt16) -> UInt16 {
        lock.withLock {
            if (!isRunning && (addr != instrPC)) {
                setPC(addr)
                _ = decodeInstruction()
            }
            return instrPC
        }
    }
    
    internal func setPC(_ addr: UInt16, instruction: TMS9900Instruction? = nil) {
        pc = addr & UInt16(0xfffe)
    }
    
    // Returns word at PC and increments PC by 2
    internal func fetchAtPC(instruction: TMS9900Instruction? = nil) -> UInt16 {
        if let word = tms9995?.prefetchedWord(at: pc) {
            // Counted now rather than at the prefetch, since an interrupt may still drop it
            if (HeatMap.shared.isRecording) { memory.recordHeat(pc, isByte: false, .execute) }
            pc = pc &+ 2
            return word
        }
        memory.isFetching = true
        memory.isInstructionFetch = true
        let value = readWord(pc, instruction: instruction)
        memory.isInstructionFetch = false
        memory.isFetching = false
        pc = pc.addingReportingOverflow(2).partialValue
        return value
    }
    
    
    func setWP(_ addr: UInt16, instruction: TMS9900Instruction? = nil) {
        wp = addr & UInt16(0xfffe)
    }

    func setWPifPaused(_ addr: UInt16, instruction: TMS9900Instruction? = nil) -> UInt16 {
        lock.withLock {
            if (!isRunning && (addr != wp)) {
                setWP(addr, instruction: instruction)
            }
            return wp
        }
    }

    
    func setST(_ statusBits: UInt16) {
        self.st.setRawBits(statusBits)
    }
    
    func setSTifPaused(_ statusBits: UInt16) -> UInt16 {
        lock.withLock {
            if (!isRunning) {
                setST(statusBits)
            }
            return st.getRawBits()
        }
    }

    
    func setVDPAddressIfPaused(_ addr: UInt16) -> UInt16 {
        lock.withLock {
            if (!isRunning) {
                VDP.current.address = addr
            }
            return VDP.current.address
        }
    }
    
    /// The CRU Explorer's bit toggles: a write through the normal CRU path, as SBO or SBZ would.
    /// Returns false while running.
    @discardableResult
    func writeCRUBitIfPaused(_ cruAddress: UInt16, _ bit: Bool) -> Bool {
        lock.withLock {
            guard !isRunning else { return false }
            writeCRUBit(cruAddress & 0x0fff, bit)
            return true
        }
    }

    func setGromAddressIfPaused(_ addr: UInt16) -> UInt16 {
        lock.withLock {
            if (!isRunning) {
                memory.gromCounter = addr
            }
            return memory.gromCounter
        }
    }
    

    func readByte(_ addr: UInt16, instruction: TMS9900Instruction? = nil, ignoreSideEffects: Bool = false) -> UInt8 {
        return memory.readByte(addr, instruction: instruction, ignoreSideEffects: ignoreSideEffects)
    }

    func readWord(_ addr: UInt16, instruction: TMS9900Instruction? = nil, ignoreSideEffects: Bool = false) -> UInt16 {
        return memory.readWord(addr, instruction: instruction, ignoreSideEffects: ignoreSideEffects)
    }
    
    func writeByte(_ addr: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        returnTracker?.unmark(addr)
        return memory.writeByte(addr, value, instruction: instruction)
    }

    func writeWord(_ addr: UInt16, _ value: UInt16, instruction: TMS9900Instruction? = nil) {
        returnTracker?.unmark(addr)
        return memory.writeWord(addr, value, instruction: instruction)
    }
    

    // `InstructionCPU`'s forms of the functions that have more parameters
    var isDebugged: Bool { true }
    var isFetching: Bool {
        get { memory.isFetching }
        set { memory.isFetching = newValue }
    }
    func readByte(_ addr: UInt16, instruction: TMS9900Instruction?) -> UInt8 {
        return readByte(addr, instruction: instruction, ignoreSideEffects: false)
    }
    func readWord(_ addr: UInt16, instruction: TMS9900Instruction?) -> UInt16 {
        return readWord(addr, instruction: instruction, ignoreSideEffects: false)
    }
    func readRegister(_ reg: UInt, instruction: TMS9900Instruction?) -> UInt16 {
        return readRegister(reg, instruction: instruction, ignoreSideEffects: false)
    }
    func performBLWP(_ address: UInt16, xopArgumentAddress: UInt16?, instruction: TMS9900Instruction?) {
        performBLWP(address, xopArgumentAddress: xopArgumentAddress, interruptMask: nil, instruction: instruction)
    }

    func readRegister(_ reg: UInt, instruction: TMS9900Instruction? = nil, ignoreSideEffects: Bool = false) -> UInt16 {
        let r = UInt16(reg)
        return readWord(wp.addingReportingOverflow(r * 2).partialValue, instruction: instruction, ignoreSideEffects: ignoreSideEffects)
    }
    
    func writeRegister(_ reg: UInt, _ value: UInt16, instruction: TMS9900Instruction? = nil) {
        let r = UInt16(reg)
        let addr = wp.addingReportingOverflow(r * 2).partialValue
        returnTracker?.unmark(addr)
        memory.writeWord(addr, value, instruction: instruction)
    }
    
    
    func readCRUBit(_ cruAddress: UInt16, instruction: TMS9900Instruction? = nil) -> Bool {
        if let tms9995 { return tms9995.readCRUBit(cruAddress) }
        SIDMaster99.shared.cruAccess(cruAddress)
        return cru.readBit(cruAddress)
    }
    
    func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool, instruction: TMS9900Instruction? = nil) {
        if let tms9995 {
            tms9995.writeCRUBit(cruAddress, bit)
            return
        }
        if (singleStepBoard && cruAddress == TMS9900CPU.singleStepCRUBit) {
            singleStepRequested = bit
        }
        SIDMaster99.shared.cruAccess(cruAddress)
        cru.writeBit(cruAddress, bit)
    }
    

    internal func performBLWP(_ address: UInt16, xopArgumentAddress: UInt16? = nil, interruptMask: UInt16? = nil, instruction: TMS9900Instruction? = nil) {
        let addr: UInt16 = address & UInt16(0xfffe)
        tms9995?.forgetPrefetch()
        if (addr == 0x0000) {
            // Reset, or software's BLWP @>0000 soft reset
            Breakpoints.shared.softReset()
        }
        let oldWP = wp
        setWP(readWord(addr), instruction: instruction)
        writeRegister(15, st.getRawBits(), instruction: instruction)
        writeRegister(14, pc, instruction: instruction)
        writeRegister(13, oldWP, instruction: instruction)
        
        if let xopArgumentAddress: UInt16 = xopArgumentAddress {
            writeRegister(11, xopArgumentAddress, instruction: instruction)
            st.setBit(.X, true)
        }

        if let interruptMask = interruptMask {
            st.setInterruptMask(interruptMask)
        }
        setPC(readWord(addr.addingReportingOverflow(2).partialValue, instruction: instruction), instruction: instruction)
        
        // BLWP, XOP, Interrupts - always skip check for interrupts after these instructions
        skipInterruptCheck = true
    }
    
    
    func debugPrintLastInstructions() {
        for index in 0..<lastInstructions.count {
            let i = (index + lastInstructionIndex) % lastInstructions.count
            print(lastInstructions[i])
        }
    }
}


/// Step Over's return detection.
/// - BLWP/XOP: the RTWP run in the callee's workspace that restores the caller's WP. An
///   interrupt's RTWP restores the callee's WP instead, so interrupts need no tracking, and
///   DATA words read through R14 don't matter since PC isn't compared.
/// - BL: the word addresses holding the return address (R11 and its copies: other registers,
///   a stack, RAM) are marked. A word written from a marked word is marked, any other write
///   unmarks it (`TMS9900Instruction` and the CPU's write paths). The return is a B through a
///   marked register (B *R11, B *R12, B @2(R11)), or reaching the plain return address in the
///   caller's workspace.
final class ReturnTracker {
    let isBL: Bool
    let callerWP: UInt16
    let calleeWP: UInt16
    let returnPC: UInt16
    private var marked: Set<UInt16> = []
    private(set) var hasReturned = false

    init(isBL: Bool, callerWP: UInt16, calleeWP: UInt16, returnPC: UInt16) {
        self.isBL = isBL
        self.callerWP = callerWP
        self.calleeWP = calleeWP
        self.returnPC = returnPC
    }

    func isMarked(_ addr: UInt16) -> Bool {
        return !marked.isEmpty && marked.contains(addr & 0xfffe)
    }

    func mark(_ addr: UInt16) {
        marked.insert(addr & 0xfffe)
    }

    func unmark(_ addr: UInt16) {
        if (!marked.isEmpty) {
            marked.remove(addr & 0xfffe)
        }
    }

    /// After `instruction` ran: true when it returned from the call.
    func checkReturn(_ instruction: TMS9900Instruction, wpBefore: UInt16, cpu: TMS9900CPU) -> Bool {
        if (isBL) {
            if (instruction.opcodeName == "B"), let operand = instruction.operand1, let reg = operand.register,
               operand.mode == .registerIndirect || operand.mode == .indexed,
               isMarked(wpBefore &+ UInt16(reg * 2)) {
                hasReturned = true
            } else if (cpu.pc == returnPC && cpu.wp == callerWP) {
                hasReturned = true
            }
        } else if (instruction.opcodeName == "RTWP" && wpBefore == calleeWP && cpu.wp == callerWP) {
            hasReturned = true
        }
        return hasReturned
    }
}


// MARK: - Saved state

extension TMS9900CPU {
    struct SavedState: Codable {
        var pc: UInt16
        var wp: UInt16
        var st: UInt16
        var isIdling: Bool
        var isInterruptRequested: Bool
        var skipInterruptCheck: Bool
        // The GPL and p-code instructions in progress, for the explorers; absent in older states
        var gplPC: UInt16?
        var pcodeMemory: Int?
        var pcodeAddress: UInt16?
        /// Absent in states older than the MDOS Explorer
        var mdosFiles: [MDOSLog.OpenFile]?
        var mdosTask: UInt8?
    }

    /// The registers while paused, where PC is the next instruction's address.
    var savedState: SavedState {
        lock.withLock {
            SavedState(pc: pc, wp: wp, st: st.getRawBits(), isIdling: isIdling,
                       isInterruptRequested: isInterruptRequested, skipInterruptCheck: skipInterruptCheck,
                       gplPC: gplPC, pcodeMemory: pcode?.memory.rawValue, pcodeAddress: pcode?.address,
                       mdosFiles: memory.geneve == nil ? nil : MDOSLog.shared.openFiles,
                       mdosTask: mdosTask)
        }
    }

    /// Paused only. Decodes the instruction at the restored PC, as a reset does.
    func restore(_ state: SavedState) {
        lock.withLock {
            UndoLog.shared.clear()
            pc = state.pc
            wp = state.wp
            st.setRawBits(state.st)
            isIdling = state.isIdling
            isInterruptRequested = state.isInterruptRequested
            skipInterruptCheck = state.skipInterruptCheck
            gplPC = state.gplPC
            previousGPLPC = nil
            pcode = state.pcodeMemory.flatMap(PCodeLocation.Memory.init(rawValue:)).flatMap { memory in
                state.pcodeAddress.map { PCodeLocation(memory: memory, address: $0) } }
            previousPCode = nil
            mdosTask = state.mdosTask
            MDOSLog.shared.openFiles = state.mdosFiles ?? []
            resetPending = false
            systemResetPending = false
            systemResetPreparation = nil
            loadInterruptPending = false
            singleStepRequested = false
            singleStepArmed = false
            currentInstruction = nil
            // The saved time already has this fetch in it
            let time = tms9995?.now
            _ = decodeInstruction()
            if let time { tms9995?.now = time }
            previousInstruction = nil
        }
    }
}


// MARK: - Step Back

extension TMS9900CPU {
    /// An optional address as a word of the undo log: bit 16 says there is one
    private static func packed(_ address: UInt16?) -> UInt64 {
        address.map { UInt64($0) | 1 << 16 } ?? 0
    }

    private static func packed(_ pcode: PCodeLocation?) -> UInt64 {
        pcode.map { UInt64($0.address) | UInt64($0.memory.rawValue + 1) << 16 } ?? 0
    }

    private static func pcode(_ packed: UInt64) -> PCodeLocation? {
        PCodeLocation.Memory(rawValue: Int((packed >> 16) & 0xff) - 1).map { PCodeLocation(memory: $0, address: UInt16(truncatingIfNeeded: packed)) }
    }

    /// Puts the registers back as they were before `step`. Caller holds `lock`.
    func undo(to step: UndoLog.Step) {
        pc = step.pc
        wp = step.wp
        st.setRawBits(step.st)
        skipInterruptCheck = step.skipsInterruptCheck
        isIdling = false
    }

    /// The explorers' GPL and p-code instructions
    func undoExplorers(_ change: UndoLog.Change) {
        let word = { (value: UInt64) in (value & 0x10000) == 0 ? nil : UInt16(truncatingIfNeeded: value) }
        if (change.kind == .gpl) {
            (gplPC, previousGPLPC) = (word(change.value), word(change.value >> 32))
        } else {
            (pcode, previousPCode) = (Self.pcode(change.value & 0xffffffff), Self.pcode(change.value >> 32))
        }
    }

    /// Decodes the instruction at PC, as a restored state does. Caller holds `lock`.
    func decodeAfterUndo() {
        currentInstruction = nil
        _ = decodeInstruction()
        previousInstruction = nil
    }

    func refreshAfterStepBack() { refreshUI() }
}


/// The console ROM's GPL interpreter (99/4A, 99/4 and QI alike).
enum GPL {
    /// The interpreter fetches each GPL opcode here: `MOVB *R13,R9`, after its `LIMI 2`/`LIMI 0`
    /// interrupt window. The prefetched GROM byte's address is the GPL PC.
    static let fetchPC: UInt16 = 0x0078
    static let callOpcode: UInt8 = 0x06
    /// Status Block bytes (GPL Programmer's Guide, table 3.5)
    static let dataStackPointer: UInt16 = 0x8372
    static let subroutineStackPointer: UInt16 = 0x8373
    static let status: UInt16 = 0x837c
}


private struct BasicStep {
    /// The line start of the BASIC being stepped (TI BASIC's or Extended BASIC's)
    let lineStart: UInt16
    /// Step Over: the value stack top to get back to
    let valueStackTop: UInt16?
    var hasLeftLineStart: Bool
}

private struct ABasicStep {
    let kind: TMS9900CPU.ABasicStepKind
    let task: Int
    /// Step Over: the GOSUBs and CALLs open to get back to
    let callDepth: Int
    /// The line whose start it began at, until its first statement has gone by
    var line: Int?
    /// The CPU has left the hook it was at
    var hasLeft: Bool
}

private struct PCodeStep {
    /// Step Over a call: run until the activation record (R9) is back at `activationRecord`
    let call: PCodeLocation?
    let activationRecord: UInt16
    /// The CPU has left `PME.fetchPC`, so the next time it gets there is the next p-code instruction
    var hasLeftFetch: Bool
}

private struct MDOSStep {
    /// Step Over: stop when the call returns to this task (its header page), with this workspace. Nil: at the next call.
    let task: UInt8?
    let wp: UInt16
    let returnPC: UInt16
    /// The CPU has left the call it was at, so the next one is another
    var hasLeftCall: Bool
}

private struct GPLStep {
    /// Step Over a CALL: stop at this fetch, with the subroutine stack pointer at `subroutineStack`
    let returnAddress: UInt16?
    let subroutineStack: UInt8
    /// The CPU has left `GPL.fetchPC`, so the next time it gets there is the next GPL instruction
    var hasLeftFetch: Bool
}

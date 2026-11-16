//
//  TMS9900CPU.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import Foundation
import Logging


// Add @unchecked Sendable to explicitly declare this class as thread-safe by manual management.
final class TMS9900CPU: @unchecked Sendable {
    static let shared = TMS9900CPU(memory: MemoryBus.shared, cru: TMS9901CRU.shared)
    
    var isRunning: Bool = false
    var isIdling: Bool = false
    var turboMode: Bool = SettingsModel.getCPUTurboMode()

    var pc: UInt16 = 0
    var wp: UInt16 = 0
    var st: TMS9900Status = TMS9900Status()
    
    var instrPC: UInt16 = 0  // same as currentInstruction.address, but enables easy TextField binding...
    var currentInstruction: TMS9900Instruction?
    var previousInstruction: TMS9900Instruction?
    
    var debugInstructions: Bool = SettingsModel.getDebugInstructions() {
        didSet {
            if (oldValue && !debugInstructions) {
                memory.mainMemory.logAnnotations(to: TMS9900CPU.logger)
            }
        }
    }
    
    var memory: MemoryBus
    var cru: TMS9901CRU
    
    // NSRecursiveLock and NSCondition are not Sendable, so the class must be @unchecked Sendable.
    let lock = NSRecursiveLock() 

    private var resetPending: Bool = false
    private var loadInterruptPending: Bool = false
    private var interruptPending: Bool = false
    private var skipInterruptCheck: Bool = false
    private var stopRunning: Bool = false
    private let idlingCondition = NSCondition()
    
    private var instructionDispatchTime: dispatch_time_t = 0
    private var nextVdpFrameTime: dispatch_time_t = 0


    private var lastInstructions = [String](repeating: "", count: 100)
    private var lastInstructionIndex = 0
    
    private static let logger = Logger(label: "ti-cpu")

    
    private init(memory: MemoryBus, cru: TMS9901CRU) {
        self.memory = memory
        self.cru = cru
        self.instructionDispatchTime = DispatchTime.now().uptimeNanoseconds
        self.nextVdpFrameTime = DispatchTime.now().uptimeNanoseconds
    }
    
    
    func pause() {
        if (isRunning) {
            stopRunning = true
            setIsIdling(false)
        }
    }
    
    func resume()  {
        if (!isRunning && currentInstruction != nil) {
            stopRunning = false
            isRunning = true
            Task { @MainActor in AppModel.shared.startRefreshing() }
            
            let runThread = Thread { [weak self] in
                guard let self = self else { return }
                
                Thread.setThreadPriority(1)
                let activity = ProcessInfo().beginActivity(options: ProcessInfo.ActivityOptions.userInitiated, reason: "Emulator Running")
                
                self.instructionDispatchTime = DispatchTime.now().uptimeNanoseconds
                self.nextVdpFrameTime = DispatchTime.now().uptimeNanoseconds 

                while (!self.stopRunning) {
                    while (self.isIdling) {
                        self.idlingCondition.wait()
                    }
                    self.executeCurrentInstruction()
                    
                    let currentTime = DispatchTime.now().uptimeNanoseconds
                    if (currentTime >= self.nextVdpFrameTime) {
                        TMS9918AVDP.shared.refresh() // Removed '_ ='
                        self.nextVdpFrameTime += TMS9918AVDP.shared.frameRenderTime
                        if (self.nextVdpFrameTime < currentTime) {
                            self.nextVdpFrameTime = currentTime + TMS9918AVDP.shared.frameRenderTime
                        }
                    }
                }
            
                ProcessInfo().endActivity(activity)

                DispatchQueue.main.async { @MainActor in
                    self.isRunning = false
                    AppModel.shared.stopRefreshing()
                    AppModel.shared.refreshAllModels()
                }
            }
            runThread.qualityOfService = QualityOfService.userInteractive
            runThread.start()
        }
    }
    
    func step() {
        if (!isRunning) {
            instructionDispatchTime = DispatchTime.now().uptimeNanoseconds
            executeCurrentInstruction(isStepping: true)
            TMS9918AVDP.shared.refresh() // Removed '_ ='
            AppModel.shared.refreshAllModels()
        }
    }
    
    func reset() {
        if (isRunning) {
            resetPending = true
        } else {
            lock.withLock {
                resetInternal()
                TMS9918AVDP.shared.reset()
                _ = decodeInstruction()
            }
            AppModel.shared.refreshAllModels()
        }
    }
    
    private func resetInternal() {
        resetPending = false
        setIsIdling(false)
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
            AppModel.shared.refreshAllModels()
        }
    }
    
    private func loadInterruptInternal() {
        loadInterruptPending = false
        setIsIdling(false)
        performBLWP(UInt16(0xfffc))
        st.setRawBits(st.getRawBits() & UInt16(0xfff0))
    }
    
    
    func cruTimerInterrupt() {
        if (cru.readBit(UInt16(0x0001))) {
            cru.writeBit(UInt16(0x0001), false)
            interrupt()
        }
    }
    
    func interrupt() {
        if (isRunning) {
            interruptPending = true
            setIsIdling(false)
        }
    }
    
    func setIsIdling(_ isIdling: Bool) {
        if (self.isIdling != isIdling) {
            self.isIdling = isIdling
            if (!isIdling) {
                idlingCondition.signal()
            }
        }
    }
    

    // Side effect: If running, advances PC as it decodes
    private func decodeInstruction(isStepping: Bool = false) -> TMS9900Instruction {
        lock.withLock {
            instrPC = pc
            let instruction = TMS9900Instruction(cpu: self)
            previousInstruction = currentInstruction
            currentInstruction = instruction
            if (isRunning || isStepping) {
                // TODO: clean up ugliness
                if (debugInstructions) {
                    memory.mainMemory.getHeatmapEntry(instrPC).addRead(annotation: instruction.description)
                }
            }
            else {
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
            let instruction = decodeInstruction(isStepping: isStepping)
            if (debugInstructions) {
                lastInstructions[lastInstructionIndex] = "\(instruction.address.hex()): \(instruction.description)"
                lastInstructionIndex = (lastInstructionIndex + 1) % lastInstructions.count
            }
            instruction.execute()
            
            if (!isStepping) {
                if (skipInterruptCheck) {
                    skipInterruptCheck = false
                }
                else if (resetPending) {
                    instruction.cycles += 26
                    resetInternal()
                }
                else if (loadInterruptPending) {
                    instruction.cycles += 22
                    loadInterruptInternal()
                }
                else if (interruptPending && st.getInterruptMask() >= 1) {
                    interruptPending = false
                    setIsIdling(false)
                    instruction.cycles += 22
                    performBLWP(UInt16(0x0004), interruptMask: UInt16(0x0000))
                }
            }
            
            // 333ns per clock cycle
            let instructionCycleNS: dispatch_time_t = dispatch_time_t(instruction.cycles) * 333
            let nextInstructionTime: dispatch_time_t = instructionDispatchTime + instructionCycleNS

            TimingStats.shared.addInstructionTimingStats(instruction: instruction,
                                                         instructionCycleNS: instructionCycleNS,
                                                         instructionDispatchTime: instructionDispatchTime,
                                                         nextInstructionTime: nextInstructionTime)
            
            instructionDispatchTime = nextInstructionTime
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
        let value = readWord(pc, instruction: instruction)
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
                TMS9918AVDP.shared.address = addr
            }
            return TMS9918AVDP.shared.address
        }
    }
    
    func setGromAddressIfPaused(_ addr: UInt16) -> UInt16 {
        lock.withLock {
            if (!isRunning) {
                memory.gromAddress = addr
            }
            return memory.gromAddress
        }
    }
    

    func readByte(_ addr: UInt16, instruction: TMS9900Instruction? = nil, ignoreSideEffects: Bool = false) -> UInt8 {
        return memory.readByte(addr, instruction: instruction, ignoreSideEffects: ignoreSideEffects)
    }

    func readWord(_ addr: UInt16, instruction: TMS9900Instruction? = nil, ignoreSideEffects: Bool = false) -> UInt16 {
        return memory.readWord(addr, instruction: instruction, ignoreSideEffects: ignoreSideEffects)
    }
    
    func writeByte(_ addr: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        return memory.writeByte(addr, value, instruction: instruction)
    }

    func writeWord(_ addr: UInt16, _ value: UInt16, instruction: TMS9900Instruction? = nil) {
        return memory.writeWord(addr, value, instruction: instruction)
    }
    

    func readRegister(_ reg: UInt, instruction: TMS9900Instruction? = nil, ignoreSideEffects: Bool = false) -> UInt16 {
        let r = UInt16(reg)
        return readWord(wp.addingReportingOverflow(r * 2).partialValue, instruction: instruction, ignoreSideEffects: ignoreSideEffects)
    }
    
    func writeRegister(_ reg: UInt, _ value: UInt16, instruction: TMS9900Instruction? = nil) {
        let r = UInt16(reg)
        memory.writeWord(wp.addingReportingOverflow(r * 2).partialValue, value, instruction: instruction)
    }
    
    
    func readCRUBit(_ cruAddress: UInt16, instruction: TMS9900Instruction? = nil) -> Bool {
        return cru.readBit(cruAddress)
    }
    
    func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool, instruction: TMS9900Instruction? = nil) {
        cru.writeBit(cruAddress, bit)
    }
    

    internal func performBLWP(_ address: UInt16, xopArgumentAddress: UInt16? = nil, interruptMask: UInt16? = nil, instruction: TMS9900Instruction? = nil) {
        let addr: UInt16 = address & UInt16(0xfffe)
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

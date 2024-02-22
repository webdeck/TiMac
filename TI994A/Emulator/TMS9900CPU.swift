//
//  TMS9900CPU.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import Foundation


class TMS9900CPU {
    static let shared = TMS9900CPU(memory: MemoryBus.shared, cru: TMS9901CRU.shared)
    
    var isRunning: Bool = false
    
    var pc: UInt16 = 0
    var wp: UInt16 = 0
    var st: TMS9900Status = TMS9900Status()
    
    var instrPC: UInt16 = 0  // same as currentInstruction.address, but enables easy TextField binding...
    var currentInstruction: TMS9900Instruction?
    var previousInstruction: TMS9900Instruction?
    var debugInstructions: Bool = false
    
    var memory: MemoryBus
    var cru: TMS9901CRU
    
    let lock = NSRecursiveLock()

    private var resetPending: Bool = false
    private var loadInterruptPending: Bool = false
    private var interruptPending: Bool = false
    private var stopRunning: Bool = false
    private var lastInstructionDispatchTime: dispatch_time_t = DispatchTime.now().uptimeNanoseconds
    private var cumulativeLateNS: Int = 0
    private var cumulativeSleepDeltaNS: Int = 0 // Positive means slept too long, negative means slept too short
    private var cumulativeSleepDeltaCount: Int = 1
    private var timingStats = TMS9900TimingStats()
    
    var cumulativeSleepDeltaAverage: Int {
        return cumulativeSleepDeltaNS / cumulativeSleepDeltaCount
    }

    #if DEBUG
    private var lastInstructions = [String](repeating: "", count: 100)
    private var lastInstructionIndex = 0
    #endif
    
    
    private init(memory: MemoryBus, cru: TMS9901CRU) {
        self.memory = memory
        self.cru = cru
    }
    
    
    func pause() {
        if (isRunning) {
            stopRunning = true
        }
    }
    
    func resume()  {
        if (!isRunning && currentInstruction != nil) {
            stopRunning = false
            isRunning = true
            AppModel.shared.startRefreshing()
            cumulativeLateNS = 0
            
            let runThread = Thread {
                Thread.setThreadPriority(1)
                let activity = ProcessInfo().beginActivity(options: ProcessInfo.ActivityOptions.userInitiated, reason: "Emulator Running")

                while (!self.stopRunning) {
                    let sleepTime = self.executeCurrentInstruction()
                    self.sleepUntilNextInstruction(sleepTime: sleepTime)
                }
            
                ProcessInfo().endActivity(activity)

                DispatchQueue.main.async {
                    self.isRunning = false
                    AppModel.shared.stopRefreshing()
                    AppModel.shared.refreshAllModels()
                }
            }
            runThread.qualityOfService = .userInteractive
            runThread.start()
        }
    }
    
    // Note: Does not check for interrupts pending
    func step() {
        if (!isRunning) {
            _ = executeCurrentInstruction(isStepping: true)
            AppModel.shared.refreshAllModels()
        }
    }
    
    func reset() {
        if (isRunning) {
            resetPending = true
        } else {
            lock.withLock {
                resetInternal()
                _ = decodeInstruction()
            }
            AppModel.shared.refreshAllModels()
        }
    }
    
    private func resetInternal() {
        resetPending = false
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
        performBLWP(UInt16(0xfffc))
        st.setRawBits(st.getRawBits() & UInt16(0xfff0))
    }
    
    
    func peripheralInterrupt() {
        interrupt()
    }
    
    func cruTimerInterrupt() {
        if (cru.readBit(UInt16(0x0001))) {
            cru.writeBit(UInt16(0x0001), false)
            interrupt()
        }
    }
    
    func vdpInterrupt() {
        if (cru.readBit(UInt16(0x0002))) {
            cru.writeBit(UInt16(0x0002), false)
            interrupt()
        }
    }
    
    private func interrupt() {
        if (isRunning) {
            interruptPending = true
        }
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
    
    // Returns time to sleep in ns before executing next instruction
    private func executeCurrentInstruction(isStepping: Bool = false) -> Int {
        lock.withLock {
            lastInstructionDispatchTime = DispatchTime.now().uptimeNanoseconds
            let instruction = decodeInstruction(isStepping: isStepping)
            #if DEBUG
            lastInstructions[lastInstructionIndex] = "\(instruction.address.hex()): \(instruction.description)"
            lastInstructionIndex = (lastInstructionIndex + 1) % lastInstructions.count
            #endif
            instruction.execute()
            
            if (!isStepping) {
                if (resetPending) {
                    instruction.cycles += 26
                    resetInternal()
                }
                else if (loadInterruptPending) {
                    instruction.cycles += 22
                    loadInterruptInternal()
                }
                else if (interruptPending && st.getInterruptMask() >= 1) {
                    interruptPending = false
                    instruction.cycles += 22
                    // All CRU interrupts on the TI come in at level 1 - timer, vdp, and peripheral, so mask gets set to zero
                    performBLWP(UInt16(0x0004), interruptMask: UInt16(0x0000))
                }
            }
            
            // 333 1/3 ns per clock cycle at 3Mhz
            let cycles = instruction.cycles
            let instructionCycleNS = (dispatch_time_t(cycles) * 333) + (dispatch_time_t(cycles) / 3)

            let now = DispatchTime.now()
            let elapsedInstructionNS = now.uptimeNanoseconds - lastInstructionDispatchTime
            timingStats.instructionCount += 1
            timingStats.totalInstructionTime += Int(elapsedInstructionNS)
            if (elapsedInstructionNS > instructionCycleNS) {
                // We took too long executing this instruction - no sleeping
                let lateNS = elapsedInstructionNS - instructionCycleNS
                cumulativeLateNS += Int(lateNS)
                timingStats.slowInstructions += 1
                timingStats.totalInstructionDelta += Int(lateNS)
                timingStats.totalLateTime += Int(lateNS)
                timingStats.currentCumulativeLateTime = cumulativeLateNS
                if (debugInstructions) {
                    print("Instruction took \(lateNS)ns too long: \(instruction.debugDescription)")
                }
                return 0
            }

            var sleepTime: Int = Int(instructionCycleNS - elapsedInstructionNS)
            // If we have prior instructions that were late, then shorten the sleep time
            if (sleepTime > cumulativeLateNS) {
                // We have caught up
                sleepTime -= cumulativeLateNS
                cumulativeLateNS = 0
            } else {
                // We are still behind - don't sleep
                cumulativeLateNS -= sleepTime
                return 0
            }
            
            timingStats.totalInstructionDelta -= sleepTime
            timingStats.totalSleepTime += sleepTime
            return sleepTime
        }
    }
    
    private func sleepUntilNextInstruction(sleepTime: Int) {
        if (sleepTime > 0) {
            // Sleeping is not precise, so we adjust by the average delta of sleep time asked for vs actual
            let newSleepTime: Int = Int(sleepTime) - self.cumulativeSleepDeltaAverage
            
            if (newSleepTime > 0) {
                let beforeSleepTime = DispatchTime.now().uptimeNanoseconds
                Thread.sleep(forTimeInterval: Double(newSleepTime) / Double(NSEC_PER_SEC))
                let afterSleepTime = DispatchTime.now().uptimeNanoseconds
                let sleepDelta: Int = Int(afterSleepTime - beforeSleepTime) - sleepTime // positive means slept too long
                updateCumulativeSleepDelta(sleepDelta: sleepDelta)
            }
        }

    }
    
    private func updateCumulativeSleepDelta(sleepDelta: Int) {
        timingStats.totalSleepDelta += sleepDelta
        cumulativeSleepDeltaNS += sleepDelta
        cumulativeSleepDeltaCount += 1
        
        // Don't go past max int
        if (cumulativeSleepDeltaCount == Int.max) {
            cumulativeSleepDeltaNS = cumulativeSleepDeltaAverage
            cumulativeSleepDeltaCount = 1
        }
    }
    
    
    func getAndResetTimingStats() -> TMS9900TimingStats {
        lock.withLock {
            let stats = self.timingStats
            timingStats = TMS9900TimingStats(currentCumulativeLateTime: stats.currentCumulativeLateTime)
            return stats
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
    

    func readByte(_ addr: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        return memory.readByte(addr, instruction: instruction)
    }

    func readWord(_ addr: UInt16, instruction: TMS9900Instruction? = nil) -> UInt16 {
        return memory.readWord(addr, instruction: instruction)
    }
    
    func writeByte(_ addr: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        return memory.writeByte(addr, value, instruction: instruction)
    }

    func writeWord(_ addr: UInt16, _ value: UInt16, instruction: TMS9900Instruction? = nil) {
        return memory.writeWord(addr, value, instruction: instruction)
    }
    

    func readRegister(_ reg: UInt, instruction: TMS9900Instruction? = nil) -> UInt16 {
        let r = UInt16(reg & UInt(0x000f))
        return readWord(wp.addingReportingOverflow(r * 2).partialValue, instruction: instruction)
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
    }
    
    
    #if DEBUG
    func debugPrintLastInstructions() {
        for index in 0..<lastInstructions.count {
            let i = (index + lastInstructionIndex) % lastInstructions.count
            print(lastInstructions[i])
        }
    }
    #endif
}

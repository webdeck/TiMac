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
    var debugInstructions: Bool = false

    var memory: MemoryBus
    var cru: TMS9901CRU
    
    let lock = NSRecursiveLock()

    private var resetPending: Bool = false
    private var loadInterruptPending: Bool = false
    private var interruptPending: Bool = false
    private var stopRunning: Bool = false
    private var lastInstructionDispatchTime: DispatchTime = DispatchTime.now()
    private var cumulativeLateNS: dispatch_time_t = 0
    private var timingStats = TMS9900TimingStats()

    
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
                while (!self.stopRunning) {
                    self.lastInstructionDispatchTime = DispatchTime.now()
                    let sleepTime = self.executeCurrentInstruction(withInterrupts: true)
                    if (sleepTime > 0) {
                        Thread.sleep(forTimeInterval: Double(sleepTime) / Double(NSEC_PER_SEC))
                    }
                }
            
                DispatchQueue.main.async {
                    self.isRunning = false
                    AppModel.shared.stopRefreshing()
                }
            }
            runThread.qualityOfService = .userInteractive
            runThread.threadPriority = 1
            runThread.start()
        }
    }
    
    // Note: Does not check for interrupts pending
    func step() {
        if (!isRunning) {
            _ = executeCurrentInstruction(withInterrupts: false)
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
        cru.writeBit(UInt16(0x0001), false)
        interrupt()
    }
    
    func vdpInterrupt() {
        cru.writeBit(UInt16(0x0002), false)
        interrupt()
    }
    
    private func interrupt() {
        if (isRunning) {
            interruptPending = true
        }
    }
    

    // Side effect: If running, advances PC as it decodes
    private func decodeInstruction() -> TMS9900Instruction {
        lock.withLock {
            instrPC = pc
            let instruction = TMS9900Instruction(cpu: self)
            currentInstruction = instruction
            if (!isRunning) {
                setPC(instrPC)
            }
            return instruction
        }
    }
    
    // Needs current decoded instruction
    // Returns time to sleep in ns before executing next instruction
    private func executeCurrentInstruction(withInterrupts: Bool) -> dispatch_time_t {
        lock.withLock {
            let instruction = decodeInstruction()
            instruction.execute()
            
            if (withInterrupts) {
                if (resetPending) {
                    instruction.cycles += 26
                    resetInternal()
                }
                else if (loadInterruptPending) {
                    instruction.cycles += 22
                    loadInterruptInternal()
                }
                else if (interruptPending && st.getInterruptMask() >= 2) {
                    interruptPending = false
                    instruction.cycles += 22
                    // All CRU interrupts on the TI come in at level 1 - timer, vdp, and peripheral
                    performBLWP(UInt16(0x0004), interruptMask: UInt16(0x0000))
                }
            }
            
            // 333 1/3 ns per clock cycle at 3Mhz
            let cycles = instruction.cycles
            let instructionCycleNS = (dispatch_time_t(cycles) * 333) + (dispatch_time_t(cycles) / 3)

            let now = DispatchTime.now()
            let elapsedInstructionNS = now.uptimeNanoseconds - lastInstructionDispatchTime.uptimeNanoseconds
            timingStats.instructionCount += 1
            timingStats.totalInstructionTime += Int(elapsedInstructionNS)
            if (elapsedInstructionNS > instructionCycleNS) {
                let lateNS = elapsedInstructionNS - instructionCycleNS
                cumulativeLateNS += lateNS
                if (debugInstructions) {
                    print("Instruction took \(lateNS)ns too long: \(instruction.debugDescription)")
                }
                timingStats.slowInstructions += 1
                timingStats.totalInstructionDelta += Int(lateNS)
                return 0
            }

            var sleepTime = instructionCycleNS - elapsedInstructionNS
            // if we have prior instructions that were late, then shorten the sleep time
            if (sleepTime > cumulativeLateNS) {
                sleepTime -= cumulativeLateNS
                cumulativeLateNS = 0
            } else {
                cumulativeLateNS -= sleepTime
                return 0
            }
            
            timingStats.totalInstructionDelta -= Int(sleepTime)
            timingStats.totalSleepTime += Int(sleepTime)
            return sleepTime
        }
    }
    
    
    func getAndResetTimingStats() -> TMS9900TimingStats {
        lock.withLock {
            let stats = self.timingStats
            timingStats = TMS9900TimingStats()
            return stats
        }
    }

    
    // Updastes current PC if paused and decode the instruction there without moving PC; returns the current instruction PC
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
                memory.vdpAddress = addr
            }
            return memory.vdpAddress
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
}

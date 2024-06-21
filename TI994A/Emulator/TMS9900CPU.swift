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
    
    var instructionTimeAverage = RollingAverage(windowSize: 1_000_000)
    var instructionsPerSecondAverage = RollingAverage(windowSize: 10)
    var instructionDeltaAverage = RollingAverage(windowSize: 1_000_000)
    var sleepTimeAverage = RollingAverage(windowSize: 1_000_000)
    var slowInstructionAverage = RollingAverage(windowSize: 1_000_000)
    var sleepDeltaAverage = RollingAverage(windowSize: 10_000)

    let lock = NSRecursiveLock()

    private var resetPending: Bool = false
    private var loadInterruptPending: Bool = false
    private var interruptPending: Bool = false
    private var stopRunning: Bool = false
    
    // TMS9900 runs at 3MHz, so 3,000,000 clock cycles per second, or 50,000 per NTSC field every 1/60 second
    // NTSC has 262 scan lines per field, so that means ~190 clock cycles per scan line
    private let scanLineClockCycles = 190
    private var scanLineCycleCount: Int = 0

    private let cumulativeSleepTimeThreshold = 50_000
    private let maxCumulativeSleepBehindTime = -10_000_000
    private var cumulativeSleepTime: Int = 0
    private var instructionCount: Int = 0
    private var instructionCountEndTime: dispatch_time_t = 0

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
            
            let runThread = Thread {
                Thread.setThreadPriority(1)
                let activity = ProcessInfo().beginActivity(options: ProcessInfo.ActivityOptions.userInitiated, reason: "Emulator Running")
                self.cumulativeSleepTime = 0
                self.instructionCountEndTime = DispatchTime.now().uptimeNanoseconds + NSEC_PER_SEC

                while (!self.stopRunning) {
                    let sleepTime = self.executeCurrentInstruction()
                    if (sleepTime > 0) {
                        self.sleepUntilNextInstruction(sleepTime: sleepTime)
                    }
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
        interrupt()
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
    
    // Returns time to sleep in ns before executing next instruction (0 = don't sleep)
    private func executeCurrentInstruction(isStepping: Bool = false) -> Int {
        lock.withLock {
            let lastInstructionDispatchTime = DispatchTime.now().uptimeNanoseconds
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
            let instructionCycleNS: dispatch_time_t = (dispatch_time_t(cycles) * 333) + (dispatch_time_t(cycles) / 3)
            scanLineCycleCount += cycles

            let now = DispatchTime.now().uptimeNanoseconds
            if (now < instructionCountEndTime) {
                instructionCount += 1
            } else {
                // A second has elapsed - update instructions per second
                instructionsPerSecondAverage.addValue(instructionCount)
                instructionCount = 1
                instructionCountEndTime = now + NSEC_PER_SEC
            }
            
            let elapsedInstructionNS = now - lastInstructionDispatchTime
            instructionTimeAverage.addValue(Int(elapsedInstructionNS))

            if (elapsedInstructionNS <= instructionCycleNS) {
                let sleepTime: Int = Int(instructionCycleNS - elapsedInstructionNS)
                instructionDeltaAverage.addValue(-sleepTime)
                slowInstructionAverage.addValue(0)
                cumulativeSleepTime += sleepTime
            }
            else {
                let slowTime: Int = Int(elapsedInstructionNS - instructionCycleNS)
                instructionDeltaAverage.addValue(slowTime)
                slowInstructionAverage.addValue(1)
                cumulativeSleepTime -= slowTime
                if (cumulativeSleepTime < maxCumulativeSleepBehindTime) {
                    // Prevent wrap-around...
                    cumulativeSleepTime = 0
                }
            }
            
            //if (cumulativeSleepTime < cumulativeSleepTimeThreshold) {
            //    return 0
            //}
            /*
            if (scanLineCycleCount < scanLineClockCycles) {
                return 0
            } else {
                scanLineCycleCount -= scanLineClockCycles
            }
            */
            if (cumulativeSleepTime <= 0) {
                return 0
            }
            
            let result = cumulativeSleepTime
            cumulativeSleepTime = 0
            return result
        }
    }
    
    private func sleepUntilNextInstruction(sleepTime: Int) {
        self.sleepTimeAverage.addValue(sleepTime)
        if (sleepTime > 0) {
            //var adjustedSleepTime = sleepTime - Int(sleepDeltaAverage.getAverage().rounded())
            //if (adjustedSleepTime > 0) {
                let beforeSleepTime = DispatchTime.now().uptimeNanoseconds
                let targetAwakeTime = beforeSleepTime + dispatch_time_t(sleepTime)
                //let adjustedAwakeTime = beforeSleepTime + dispatch_time_t(adjustedSleepTime)
                var now = beforeSleepTime
                //Thread.sleep(forTimeInterval: Double(sleepTime) / Double(NSEC_PER_SEC))
                /*while (now < adjustedAwakeTime) {
                    let sleepIncrement = min(adjustedSleepTime / 10, Int(targetAwakeTime - now))
                    var ts = timespec(tv_sec: 0, tv_nsec: sleepIncrement)
                    nanosleep(&ts, nil)
                    now = DispatchTime.now().uptimeNanoseconds
                }*/
                
                // the dreaded spin loop for the last bit
                while (now < targetAwakeTime) {
                    now = DispatchTime.now().uptimeNanoseconds
                }
                let sleepDelta: Int = Int(now - beforeSleepTime) - sleepTime  // positive means slept too long
                sleepDeltaAverage.addValue(sleepDelta)
                cumulativeSleepTime -= sleepDelta
            //}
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

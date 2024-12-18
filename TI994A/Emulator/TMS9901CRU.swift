//
//  TMS9901CRU.swift
//  TI994A
//
//  Created by Mike Riccio on 1/31/24.
//

import Foundation

enum ConsoleCRUBit: UInt16 {
    case timer = 0
    case peripheralInterrupt
    case vdpInterrupt
    case keyboardRow0
    case keyboardRow1
    case keyboardRow2
    case keyboardRow3
    case keyboardRow4
    case keyboardRow5
    case keyboardRow6
    case keyboardRow7
    case remapTo27
    case pullUp10kTo5v
    case remapTo25
    case remapTo24
    case remapTo23
    case notConnected16
    case notConnected17
    case keyboardColumnBit3
    case keyboardColumnBit2
    case keyboardColumnBit1
    case keyboardColumnBit0 // only used for alpha lock
    case cs1Motor
    case cs2Motor
    case audioGate
    case csMicrophoneOutput
    case remapTo18
    case csMicrophontInput
    case remapTo10
    case remapTo9
    case remapTo8
    case remapTo7
    case count
}

enum CRUBitMode {
    case input
    case output
    case inputOutput
    case interrupt
    case mirrored
    case notConnected
}

class TMS9901CRU {
    static let shared = TMS9901CRU(keyboard: KeyboardMatrix.shared)
    static let cruBitsSize: Int = 0x1000
    
    private static let cruBitsToInitializeToZero: [UInt16] = [0,1,2,3,4,5,6,7,8,9,10,25,27]
    private static let cruConsoleBitRemapper: [UInt16: UInt16] = [
        ConsoleCRUBit.remapTo27.rawValue:   27,
        ConsoleCRUBit.remapTo25.rawValue:   25,
        ConsoleCRUBit.remapTo24.rawValue:   24,
        ConsoleCRUBit.remapTo23.rawValue:   23,
        ConsoleCRUBit.remapTo18.rawValue:   18,
        ConsoleCRUBit.remapTo9.rawValue:    9,
        ConsoleCRUBit.remapTo8.rawValue:    8,
        ConsoleCRUBit.remapTo7.rawValue:    7
    ]
    private static let cruConsoleBitMode: [UInt16: CRUBitMode] = [
        ConsoleCRUBit.timer.rawValue:               .inputOutput,
        ConsoleCRUBit.peripheralInterrupt.rawValue: .interrupt,
        ConsoleCRUBit.vdpInterrupt.rawValue:        .interrupt,
        ConsoleCRUBit.keyboardRow0.rawValue:        .input,
        ConsoleCRUBit.keyboardRow1.rawValue:        .input,
        ConsoleCRUBit.keyboardRow2.rawValue:        .input,
        ConsoleCRUBit.keyboardRow3.rawValue:        .input,
        ConsoleCRUBit.keyboardRow4.rawValue:        .input,
        ConsoleCRUBit.keyboardRow5.rawValue:        .input,
        ConsoleCRUBit.keyboardRow6.rawValue:        .input,
        ConsoleCRUBit.keyboardRow7.rawValue:        .input,
        ConsoleCRUBit.remapTo27.rawValue:           .mirrored,
        ConsoleCRUBit.pullUp10kTo5v.rawValue:       .input,
        ConsoleCRUBit.remapTo25.rawValue:           .mirrored,
        ConsoleCRUBit.remapTo24.rawValue:           .mirrored,
        ConsoleCRUBit.remapTo23.rawValue:           .mirrored,
        ConsoleCRUBit.notConnected16.rawValue:      .notConnected,
        ConsoleCRUBit.notConnected17.rawValue:      .notConnected,
        ConsoleCRUBit.keyboardColumnBit3.rawValue:  .output,
        ConsoleCRUBit.keyboardColumnBit2.rawValue:  .output,
        ConsoleCRUBit.keyboardColumnBit1.rawValue:  .output,
        ConsoleCRUBit.keyboardColumnBit0.rawValue:  .output,
        ConsoleCRUBit.cs1Motor.rawValue:            .output,
        ConsoleCRUBit.cs2Motor.rawValue:            .output,
        ConsoleCRUBit.audioGate.rawValue:           .output,
        ConsoleCRUBit.csMicrophoneOutput.rawValue:  .output,
        ConsoleCRUBit.remapTo18.rawValue:           .mirrored,
        ConsoleCRUBit.csMicrophontInput.rawValue:   .input,
        ConsoleCRUBit.remapTo10.rawValue:           .mirrored,
        ConsoleCRUBit.remapTo9.rawValue:            .mirrored,
        ConsoleCRUBit.remapTo8.rawValue:            .mirrored,
        ConsoleCRUBit.remapTo7.rawValue:            .mirrored
    ]

    private(set) var cruBits: MemoryPool
    private(set) var interruptMask: [Bool] = Array(repeating: false, count: 16)
    private(set) var interruptPending: [Bool] = Array(repeating: false, count: 16)
    private(set) var isTimerMode = false

    var keyboard: KeyboardMatrix
    
    var isDebug = SettingsModel.getDebugCRU()
    
    private var memoryBus = MemoryBus.shared
    

    private init(keyboard: KeyboardMatrix) {
        self.keyboard = keyboard
        self.cruBits = MemoryPool(capacity: Self.cruBitsSize, readOnly: false, initialValue: UInt8(0x01))
        reset()
    }
    
    func reset() {
        cruBits.reset(toValue: UInt8(0x01))
        for bit in Self.cruBitsToInitializeToZero {
            cruBits.setByte(bit, UInt8(0x00))
        }
    }
    
    
    // MARK: Bit I/O
    
    func readBit(_ cruAddress: UInt16) -> Bool {
        let cruAddr = getEffectiveAddress(cruAddress)
        if (isConsoleBit(cruAddr)) {
            return readConsoleBit(cruAddr)
        } else {
            if let result = memoryBus.readDeviceCRUBit(cruAddress: cruAddr) {
                return result
            }
            return getRawBit(cruAddr)
        }
    }
    
    func writeBit(_ cruAddress: UInt16, _ bit: Bool) {
        let cruAddr = getEffectiveAddress(cruAddress)
        if (isConsoleBit(cruAddr)) {
            writeConsoleBit(cruAddr, bit)
        } else if ((cruAddr & 0x007f) == UInt16(0x0000)) {
            memoryBus.updateActiveDSR(cruAddress: cruAddr, cruBit: bit)
        }
        
        setRawBit(cruAddr, bit)
        memoryBus.writeDeviceCRUBit(cruAddress: cruAddr, cruBit: bit)
    }
    
    
    // MARK: Interrupts
    
    func triggerInterrupt(level: UInt16) {
        guard ((level >= 1) && (level <= 15)) else {
            fatalError("CRU: triggerInterrupt: invalid level \(level)")
        }
        
        if (interruptMask[Int(level)]) {
            setRawBit(level, false)
            interruptPending[Int(level)] = false
            TMS9900CPU.shared.interrupt()
        }
        else {
            interruptPending[Int(level)] = true
        }
    }
    
    
    // MARK: Address mapping
    
    private func getEffectiveAddress(_ cruAddress: UInt16) -> UInt16 {
        let addr: UInt16 = UInt16(cruAddress & UInt16(0x0fff))
        if (isDebug && addr != cruAddress) {
            print("CRU: invalid address mapped into address space: \(cruAddress.hex()) -> \(addr.hex())")
        }
        // Fitst 32 bits repeat throughout the first >400 bits
        if (addr < UInt16(0x0400)) {
            let consoleAddr = UInt16(addr & UInt16(0x001f))
            if (isDebug && consoleAddr != addr) {
                print("CRU: remapped console cru bit to first 32 bits: \(addr.hex()) -> \(consoleAddr.hex())")
            }
            // Worse, some bits mirror others among these 32...
            if let remappedAddr = Self.cruConsoleBitRemapper[consoleAddr] {
                if (isDebug) {
                    print("CRU: remapped mirrored console cru bit: \(addr.hex()) -> \(remappedAddr.hex())")
                }
                return remappedAddr
            }
            return consoleAddr
        }

        return addr
    }
    

    //
    // IMPORTANT NOTE: Every function below here takes an effective address, not the raw address
    //
    
    // MARK: Underlying Raw Bit I/O
    
    private func getRawBit(_ effectiveCruAddress: UInt16, logging: Bool = false) -> Bool {
        let result: Bool = (cruBits.getByte(effectiveCruAddress) != UInt8(0x00))
        if (logging) {
            print("CRU: getRawBit(\(effectiveCruAddress.hex()) (\(effectiveCruAddress)) -> \(result)")
        }
        return (result)
    }
    
    private func setRawBit(_ effectiveCruAddress: UInt16, _ bit: Bool, logging: Bool = false) {
        if (logging) {
            print("CRU: setRawBit(\(effectiveCruAddress.hex()) (\(effectiveCruAddress)), \(bit))")
        }
        cruBits.setByte(effectiveCruAddress, bit ? UInt8(0x01) : UInt8(0x00))
    }
    
    
    // MARK: Console Bit I/O
    
    private func isConsoleBit(_ effectiveCruAddress: UInt16) -> Bool {
        return (effectiveCruAddress < ConsoleCRUBit.count.rawValue)
    }
    
    private func readConsoleBit(_ effectiveCruAddress: UInt16) -> Bool {
        if let mode = Self.cruConsoleBitMode[effectiveCruAddress] {
            if ((mode != .input) && (mode != .inputOutput) && (mode != .interrupt)) {
                if (isDebug) {
                    print("CRU: Ignoring read of non-input bit \(effectiveCruAddress.hex())")
                }
                return false
            }
        }
        
        if (isKeyboardRow(effectiveCruAddress)) {
            return readKeyboardRow(Int(effectiveCruAddress - ConsoleCRUBit.keyboardRow0.rawValue))
        }
        
        return getRawBit(effectiveCruAddress)
    }
    
    private func writeConsoleBit(_ effectiveCruAddress: UInt16, _ bit: Bool) {
        if (effectiveCruAddress == ConsoleCRUBit.timer.rawValue) {
            // TODO: Implement CRU Timer
            isTimerMode = bit
            print("CRU: TIMER BIT SET TO \(bit)")
        }
        else if (effectiveCruAddress <= 15) {
            if (isTimerMode) {
                writeTimerBit(effectiveCruAddress, bit)
                return
            }
            else {
                interruptMask[Int(effectiveCruAddress)] = bit
                if (bit && interruptPending[Int(effectiveCruAddress)]) {
                    triggerInterrupt(level: effectiveCruAddress)
                }
            }
        }
        
        if let mode = Self.cruConsoleBitMode[effectiveCruAddress] {
            if ((mode != .output) && (mode != .inputOutput) && (mode != .interrupt)) {
                if (isDebug) {
                    print("CRU: Ignoring write of non-output bit \(effectiveCruAddress.hex()) value=\(bit)")
                }
                return
            }
        }
        
        setRawBit(effectiveCruAddress, bit)
    }
    
    
    // MARK: Timer Mode
    
    private func writeTimerBit(_ effectiveCruAddress: UInt16, _ bit: Bool) {
        if ((effectiveCruAddress == 15) && !bit) {
            if (isDebug) {
                print("CRU: Soft Reset")
            }
            reset()
        }
        else {
            // TODO: Implement CRU Timer
        }
    }

    
    // MARK: Keyboard Emulation
    
    private func isKeyboardRow(_ effectiveCruAddress: UInt16) -> Bool {
        return (effectiveCruAddress >= ConsoleCRUBit.keyboardRow0.rawValue &&
                effectiveCruAddress <= ConsoleCRUBit.keyboardRow7.rawValue)
    }
    
    private func readKeyboardRow(_ row: Int) -> Bool {
        var col: Int = 0
        if (!getRawBit(ConsoleCRUBit.keyboardColumnBit0.rawValue, logging: false)) {
            col = 8
        }
        else {
            if (getRawBit(ConsoleCRUBit.keyboardColumnBit1.rawValue, logging: false)) {
                col = col | 4
            }
            if (getRawBit(ConsoleCRUBit.keyboardColumnBit2.rawValue, logging: false)) {
                col = col | 2
            }
            if (getRawBit(ConsoleCRUBit.keyboardColumnBit3.rawValue, logging: false)) {
                col = col | 1
            }
        }
        let result = !keyboard.isKeyPressed(row: row, col: col)
        return result
    }
}

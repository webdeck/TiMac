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

    var keyboard: KeyboardMatrix
    
    var isDebug = false
    

    private init(keyboard: KeyboardMatrix) {
        self.keyboard = keyboard
        self.cruBits = MemoryPool(capacity: Self.cruBitsSize, readOnly: false, initialValue: UInt8(0x01))
        
        for bit in Self.cruBitsToInitializeToZero {
            cruBits.setByte(bit, UInt8(0x00))
        }
    }
    
    
    func readBit(_ cruAddress: UInt16) -> Bool {
        let cruAddr = getEffectiveAddress(cruAddress)
        if (isConsoleBit(cruAddr)) {
            return readConsoleBit(cruAddr)
        } else {
            // TODO: Handle non-console bits...
            return getRawBit(cruAddr)
        }
    }
    
    func writeBit(_ cruAddress: UInt16, _ bit: Bool) {
        let cruAddr = getEffectiveAddress(cruAddress)
        if (isConsoleBit(cruAddr)) {
            writeConsoleBit(cruAddr, bit)
        } else {
            // TODO: Handle non-console bits...
            setRawBit(cruAddr, bit)
        }
    }
    
        
    private func getEffectiveAddress(_ cruAddress: UInt16) -> UInt16 {
        let addr: UInt16 = UInt16(cruAddress & UInt16(0x0fff))
        if (isDebug && addr != cruAddress) {
            print("CRU: invalid address mapped into address space: \(cruAddress.hex()) -> \(addr.hex())")
        }
        // Fitst 32 bits repeat throughout the first >800 bits
        if (addr < UInt16(0x0800)) {
            let consoleAddr = UInt16(addr & UInt16(0x003f))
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
        else if (isDebug) {
            print("CRU: address outside console range: \(addr.hex())")
        }
        return addr
    }
    

    // IMPORTANT NOTE: Every function below here takes an effective address, not the raw address
    
    private func getRawBit(_ cruAddress: UInt16, logging: Bool = false) -> Bool {
        let result: Bool = (cruBits.getByte(cruAddress) != UInt8(0x00))
        if (logging) {
            print("CRU: getRawBit(\(cruAddress.hex()) (\(cruAddress)) -> \(result)")
        }
        return (result)
    }
    
    private func setRawBit(_ cruAddress: UInt16, _ bit: Bool, logging: Bool = false) {
        if (logging) {
            print("CRU: setRawBit(\(cruAddress.hex()) (\(cruAddress)), \(bit))")
        }
        cruBits.setByte(cruAddress, bit ? UInt8(0x01) : UInt8(0x00))
    }
    
    
    private func isConsoleBit(_ cruAddress: UInt16) -> Bool {
        return (cruAddress < ConsoleCRUBit.count.rawValue)
    }
    
    private func readConsoleBit(_ cruAddress: UInt16) -> Bool {
        if let mode = Self.cruConsoleBitMode[cruAddress] {
            if ((mode != .input) && (mode != .inputOutput) && (mode != .interrupt)) {
                if (isDebug) {
                    print("CRU: Ignoring read of non-input bit \(cruAddress.hex())")
                }
                return false
            }
        }
        
        if (isKeyboardRow(cruAddress)) {
            return readKeyboardRow(Int(cruAddress - ConsoleCRUBit.keyboardRow0.rawValue))
        }
        
        return getRawBit(cruAddress)
    }
    
    private func writeConsoleBit(_ cruAddress: UInt16, _ bit: Bool) {
        if let mode = Self.cruConsoleBitMode[cruAddress] {
            if ((mode != .output) && (mode != .inputOutput) && (mode != .interrupt)) {
                if (isDebug) {
                    print("CRU: Ignoring write of non-output bit \(cruAddress.hex()) value=\(bit)")
                }
                return
            }
        }
        
        if ((cruAddress == 0) && bit) {
            print("CRU: TIMER BIT BEING SET TO TRUE")
        }

        setRawBit(cruAddress, bit)
        
        if (cruAddress == ConsoleCRUBit.audioGate.rawValue) {
            TMS9919Sound.shared.setAudioGateOn(!bit)
        }
    }
    
    private func isKeyboardRow(_ cruAddress: UInt16) -> Bool {
        return (cruAddress >= ConsoleCRUBit.keyboardRow0.rawValue &&
                cruAddress <= ConsoleCRUBit.keyboardRow7.rawValue)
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
        //if (!result) {
        //    print("readKeyboardRow: row=\(row) col=\(col) is pressed")
        //}
        return result
    }
}


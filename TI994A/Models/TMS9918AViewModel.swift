//
//  TMS9918AViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/11/24.
//

import Foundation


class TMS9918AViewModel: MemoryPoolViewModel {
    private var vdp = TMS9918AVDP.shared
    private var cpu = TMS9900CPU.shared
    
    @Published var vdpAddress: UInt16 = 0 {
        didSet {
            if (!cpu.isRunning && (oldValue != vdpAddress)) {
                vdp.address = vdpAddress
            }
        }
    }
    
    @Published var reg0: UInt8 = 0 {
        didSet {
            if (!cpu.isRunning && (oldValue != reg0)) {
                vdp.setRegister(0, reg0)
            }
        }
    }

    @Published var reg1: UInt8 = 0 {
        didSet {
            if (!cpu.isRunning && (oldValue != reg1)) {
                vdp.setRegister(1, reg1)
            }
        }
    }

    @Published var reg2: UInt8 = 0 {
        didSet {
            if (!cpu.isRunning && (oldValue != reg2)) {
                vdp.setRegister(2, reg2)
            }
        }
    }

    @Published var reg3: UInt8 = 0 {
        didSet {
            if (!cpu.isRunning && (oldValue != reg3)) {
                vdp.setRegister(3, reg3)
            }
        }
    }

    @Published var reg4: UInt8 = 0 {
        didSet {
            if (!cpu.isRunning && (oldValue != reg4)) {
                vdp.setRegister(4, reg4)
            }
        }
    }

    @Published var reg5: UInt8 = 0 {
        didSet {
            if (!cpu.isRunning && (oldValue != reg5)) {
                vdp.setRegister(5, reg5)
            }
        }
    }

    @Published var reg6: UInt8 = 0 {
        didSet {
            if (!cpu.isRunning && (oldValue != reg6)) {
                vdp.setRegister(6, reg6)
            }
        }
    }

    @Published var reg7: UInt8 = 0 {
        didSet {
            if (!cpu.isRunning && (oldValue != reg7)) {
                vdp.setRegister(7, reg7)
            }
        }
    }

    @Published var statusReg: UInt8 = 0 {
        didSet {
            if (!cpu.isRunning && (oldValue != statusReg)) {
                vdp.statusRegister = statusReg
            }
        }
    }
    
    @Published var debug: Bool = SettingsModel.getDebugVDP() {
        didSet {
            vdp.debug = debug
        }
    }

    @Published private(set) var mode: TMS9918AVDPMode = .graphics1
    
    @Published private(set) var screenBaseAddr: UInt16 = 0
    @Published private(set) var screenLastAddr: UInt16 = 0
    @Published private(set) var colorBaseAddr: UInt16 = 0
    @Published private(set) var colorLastAddr: UInt16 = 0
    @Published private(set) var characterPatternBaseAddr: UInt16 = 0
    @Published private(set) var characterPatternLastAddr: UInt16 = 0
    @Published private(set) var spriteAttributeBaseAddr: UInt16 = 0
    @Published private(set) var spriteAttributeLastAddr: UInt16 = 0
    @Published private(set) var spritePatternBaseAddr: UInt16 = 0
    @Published private(set) var spritePatternLastAddr: UInt16 = 0
    
    @Published private(set) var numActiveSprites = 0
    @Published private(set) var fifthSpriteNumber: String = "  "
    

    init(windowId: AppWindowId) {
        super.init(pool: TMS9918AVDP.shared.memory, size: UInt16(0x0100), windowId: windowId)
    }
    
    override func refresh() async { // Make refresh async
        await super.refresh() // Await super's async refresh to update inherited properties first
        
        let (newVdpAddress, newReg0, newReg1, newReg2, newReg3, newReg4, newReg5, newReg6, newReg7, newStatusReg, newMode, newScreenBaseAddr, newScreenLastAddr, newColorBaseAddr, newColorLastAddr, newCharacterPatternBaseAddr, newCharacterPatternLastAddr, newSpriteAttributeBaseAddr, newSpriteAttributeLastAddr, newSpritePatternBaseAddr, newSpritePatternLastAddr, newNumActiveSprites, newFifthSpriteNumber, newDebug) = await Task.detached(priority: .userInitiated) { () -> (UInt16, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, TMS9918AVDPMode, UInt16, UInt16, UInt16, UInt16, UInt16, UInt16, UInt16, UInt16, UInt16, UInt16, Int, String, Bool) in
            
            // Read all VDP state from the background thread.
            let tempVdpAddress = self.vdp.address
            let tempReg0 = self.vdp.registers[0]
            let tempReg1 = self.vdp.registers[1]
            let tempReg2 = self.vdp.registers[2]
            let tempReg3 = self.vdp.registers[3]
            let tempReg4 = self.vdp.registers[4]
            let tempReg5 = self.vdp.registers[5]
            let tempReg6 = self.vdp.registers[6]
            let tempReg7 = self.vdp.registers[7]
            let tempStatusReg = self.vdp.statusRegister
            let tempMode = self.vdp.mode
            let tempScreenBaseAddr = self.vdp.screenBaseAddr
            let tempScreenLastAddr = self.vdp.screenLastAddr
            let tempColorBaseAddr = self.vdp.colorBaseAddr
            let tempColorLastAddr = self.vdp.colorLastAddr
            let tempCharacterPatternBaseAddr = self.vdp.characterPatternBaseAddr
            let tempCharacterPatternLastAddr = self.vdp.characterPatternLastAddr
            let tempSpriteAttributeBaseAddr = self.vdp.spriteAttributeBaseAddr
            let tempSpriteAttributeLastAddr = self.vdp.spriteAttributeLastAddr
            let tempSpritePatternBaseAddr = self.vdp.spritePatternBaseAddr
            let tempSpritePatternLastAddr = self.vdp.spritePatternLastAddr
            let tempNumActiveSprites = self.vdp.numActiveSprites
            let tempFifthSpriteNumber = String(tempStatusReg & 0x1f).leftPad(toLength: 2)
            let tempDebug = self.vdp.debug
            
            return (tempVdpAddress, tempReg0, tempReg1, tempReg2, tempReg3, tempReg4, tempReg5, tempReg6, tempReg7, tempStatusReg, tempMode, tempScreenBaseAddr, tempScreenLastAddr, tempColorBaseAddr, tempColorLastAddr, tempCharacterPatternBaseAddr, tempCharacterPatternLastAddr, tempSpriteAttributeBaseAddr, tempSpriteAttributeLastAddr, tempSpritePatternBaseAddr, tempSpritePatternLastAddr, tempNumActiveSprites, tempFifthSpriteNumber, tempDebug)
        }.value

        // Update on the MainActor.
        await MainActor.run {
            self.vdpAddress = newVdpAddress
            self.reg0 = newReg0
            self.reg1 = newReg1
            self.reg2 = newReg2
            self.reg3 = newReg3
            self.reg4 = newReg4
            self.reg5 = newReg5
            self.reg6 = newReg6
            self.reg7 = newReg7
            self.statusReg = newStatusReg
            self.mode = newMode
            self.screenBaseAddr = newScreenBaseAddr
            self.screenLastAddr = newScreenLastAddr
            self.colorBaseAddr = newColorBaseAddr
            self.colorLastAddr = newColorLastAddr
            self.characterPatternBaseAddr = newCharacterPatternBaseAddr
            self.characterPatternLastAddr = newCharacterPatternLastAddr
            self.spriteAttributeBaseAddr = newSpriteAttributeBaseAddr
            self.spriteAttributeLastAddr = newSpriteAttributeLastAddr
            self.spritePatternBaseAddr = newSpritePatternBaseAddr
            self.spritePatternLastAddr = newSpritePatternLastAddr
            self.numActiveSprites = newNumActiveSprites
            self.fifthSpriteNumber = newFifthSpriteNumber
            self.debug = newDebug
        }
    }
}

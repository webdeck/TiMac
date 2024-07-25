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
    
    override func refresh() {
        super.refresh()
        
        vdpAddress = vdp.address
        reg0 = vdp.registers[0]
        reg1 = vdp.registers[1]
        reg2 = vdp.registers[2]
        reg3 = vdp.registers[3]
        reg4 = vdp.registers[4]
        reg5 = vdp.registers[5]
        reg6 = vdp.registers[6]
        reg7 = vdp.registers[7]
        statusReg = vdp.statusRegister
        mode = vdp.mode
        screenBaseAddr = vdp.screenBaseAddr
        screenLastAddr = vdp.screenLastAddr
        colorBaseAddr = vdp.colorBaseAddr
        colorLastAddr = vdp.colorLastAddr
        characterPatternBaseAddr = vdp.characterPatternBaseAddr
        characterPatternLastAddr = vdp.characterPatternLastAddr
        spriteAttributeBaseAddr = vdp.spriteAttributeBaseAddr
        spriteAttributeLastAddr = vdp.spriteAttributeLastAddr
        spritePatternBaseAddr = vdp.spritePatternBaseAddr
        spritePatternLastAddr = vdp.spritePatternLastAddr
        numActiveSprites = vdp.numActiveSprites
        fifthSpriteNumber = String(statusReg & 0x1f).leftPad(toLength: 2)
        debug = vdp.debug
    }
}

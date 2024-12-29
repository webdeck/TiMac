//
//  TMS9900ViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import Foundation

class TMS9900ViewModel: RefreshableViewModel {
    static let shared = TMS9900ViewModel(windowId: .cpuExplorer)
    
    private var cpu = TMS9900CPU.shared
    
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var isIdling: Bool = false

    @Published var pc: UInt16 = 0 {
        didSet {
            if (oldValue != pc) {
                pc = cpu.setPCifPaused(pc)
            }
        }
    }
    
    @Published var wp: UInt16 = 0 {
        didSet {
            if (oldValue != wp) {
                wp = cpu.setWPifPaused(wp)
            }
        }
    }
    
    @Published var st: UInt16 = 0 {
        didSet {
            if (oldValue != st) {
                st = cpu.setSTifPaused(st)
            }
        }
    }
    
    @Published var instrPC: UInt16 = 0 {
        didSet {
            if (oldValue != instrPC) {
                instrPC = cpu.setPCifPaused(instrPC)
            }
        }
    }
    
    @Published private(set) var currentInstruction: TMS9900Instruction?
    @Published private(set) var previousInstruction: TMS9900Instruction?

    @Published var debugInstructions: Bool = SettingsModel.getDebugInstructions() {
        didSet { cpu.debugInstructions = debugInstructions }
    }
    
    @Published var registers: [UInt16] = [ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 ]
    
    @Published var vdpAddress: UInt16 = 0 {
        didSet {
            if (oldValue != vdpAddress) {
                vdpAddress = cpu.setVDPAddressIfPaused(vdpAddress)
            }
        }
    }
    
    @Published var gromAddress: UInt16 = 0 {
        didSet {
            if (oldValue != gromAddress) {
                gromAddress = cpu.setGromAddressIfPaused(gromAddress)
            }
        }
    }
    
    
    func pause() {
        cpu.pause()
        isRunning = false
    }
    
    func resume() {
        cpu.resume()
        isRunning = true
    }
    
    func step() {
        cpu.step()
    }
    
    func reset() {
        cpu.reset()
    }
    
    func loadInterrupt() {
        cpu.loadInterrupt()
    }
    
    
    func readRegister(_ register: UInt) -> UInt16 {
        return cpu.readRegister(register, instruction: nil, ignoreSideEffects: true)
    }
    
        
    override func refresh() {
        cpu.lock.withLock {
            isRunning = cpu.isRunning
            isIdling = cpu.isIdling
            
            pc = cpu.pc
            wp = cpu.wp
            st = cpu.st.getRawBits()
            
            instrPC = cpu.instrPC
            if let ins = cpu.currentInstruction {
                currentInstruction = ins.copy() as! TMS9900Instruction?
            } else {
                currentInstruction = nil
            }

            if let ins = cpu.previousInstruction {
                previousInstruction = ins.copy() as! TMS9900Instruction?
            } else {
                previousInstruction = nil
            }

            debugInstructions = cpu.debugInstructions

            for register in 0..<16 {
                registers[register] = cpu.readRegister(UInt(register), instruction: nil, ignoreSideEffects: true)
            }
            
            vdpAddress = TMS9918AVDP.shared.address
            gromAddress = cpu.memory.gromAddress
        }
    }
}

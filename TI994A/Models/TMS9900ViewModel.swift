//
//  TMS9900ViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import Foundation
import Observation // Import Observation framework

@Observable
class TMS9900ViewModel: RefreshableViewModel {
    static let shared = TMS9900ViewModel(windowId: .cpuExplorer)
    
    private var cpu = TMS9900CPU.shared
    
    private(set) var isRunning: Bool = false
    private(set) var isIdling: Bool = false

    var pc: UInt16 = 0 {
        didSet {
            if (oldValue != pc) {
                pc = cpu.setPCifPaused(pc)
            }
        }
    }
    
    var wp: UInt16 = 0 {
        didSet {
            if (oldValue != wp) {
                wp = cpu.setWPifPaused(wp)
            }
        }
    }
    
    var st: UInt16 = 0 {
        didSet {
            if (oldValue != st) {
                st = cpu.setSTifPaused(st)
            }
        }
    }
    
    var instrPC: UInt16 = 0 {
        didSet {
            if (oldValue != instrPC) {
                instrPC = cpu.setPCifPaused(instrPC)
            }
        }
    }
    
    private(set) var currentInstruction: TMS9900Instruction?
    private(set) var previousInstruction: TMS9900Instruction?

    var debugInstructions: Bool = SettingsModel.getDebugInstructions() {
        didSet { cpu.debugInstructions = debugInstructions }
    }
    
    var registers: [UInt16] = [ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 ]
    
    var vdpAddress: UInt16 = 0 {
        didSet {
            if (oldValue != vdpAddress) {
                vdpAddress = cpu.setVDPAddressIfPaused(vdpAddress)
            }
        }
    }
    
    var gromAddress: UInt16 = 0 {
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
    
    override func refresh() async { // Make refresh async
        // Use a detached task for potentially blocking CPU lock access and data fetching.
        let (newIsRunning, newIsIdling, newPc, newWp, newSt, newInstrPC, newCurrentInstruction, newPreviousInstruction, newDebugInstructions, newRegisters, newVdpAddress, newGromAddress) = await Task.detached(priority: .userInitiated) { () -> (Bool, Bool, UInt16, UInt16, UInt16, UInt16, TMS9900Instruction?, TMS9900Instruction?, Bool, [UInt16], UInt16, UInt16) in
            
            var tempIsRunning: Bool = false
            var tempIsIdling: Bool = false
            var tempPc: UInt16 = 0
            var tempWp: UInt16 = 0
            var tempSt: UInt16 = 0
            var tempInstrPC: UInt16 = 0
            var tempCurrentInstruction: TMS9900Instruction?
            var tempPreviousInstruction: TMS9900Instruction?
            var tempDebugInstructions: Bool = false
            var tempRegisters: [UInt16] = Array(repeating: 0, count: 16)
            var tempVdpAddress: UInt16 = 0
            var tempGromAddress: UInt16 = 0

            self.cpu.lock.withLock {
                tempIsRunning = self.cpu.isRunning
                tempIsIdling = self.cpu.isIdling
                
                tempPc = self.cpu.pc
                tempWp = self.cpu.wp
                tempSt = self.cpu.st.getRawBits()
                
                tempInstrPC = self.cpu.instrPC
                if let ins = self.cpu.currentInstruction {
                    tempCurrentInstruction = ins.copy() as? TMS9900Instruction
                } else {
                    tempCurrentInstruction = nil
                }

                if let ins = self.cpu.previousInstruction {
                    tempPreviousInstruction = ins.copy() as? TMS9900Instruction
                } else {
                    tempPreviousInstruction = nil
                }

                tempDebugInstructions = self.cpu.debugInstructions

                for register in 0..<16 {
                    tempRegisters[register] = self.cpu.readRegister(UInt(register), instruction: nil, ignoreSideEffects: true)
                }
                
                tempVdpAddress = TMS9918AVDP.shared.address
                tempGromAddress = self.cpu.memory.gromAddress
            }
            return (tempIsRunning, tempIsIdling, tempPc, tempWp, tempSt, tempInstrPC, tempCurrentInstruction, tempPreviousInstruction, tempDebugInstructions, tempRegisters, tempVdpAddress, tempGromAddress)
        }.value // Await the result of the detached task

        // Dispatch back to the main actor to update the observable properties.
        await MainActor.run {
            self.isRunning = newIsRunning
            self.isIdling = newIsIdling
            
            self.pc = newPc
            self.wp = newWp
            self.st = newSt
            
            self.instrPC = newInstrPC
            self.currentInstruction = newCurrentInstruction
            self.previousInstruction = newPreviousInstruction
            
            self.debugInstructions = newDebugInstructions

            self.registers = newRegisters
            
            self.vdpAddress = newVdpAddress
            self.gromAddress = newGromAddress
        }
    }
}

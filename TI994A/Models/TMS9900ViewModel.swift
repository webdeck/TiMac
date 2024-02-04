//
//  TMS9900ViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import Foundation

class TMS9900ViewModel: RefreshableViewModel {
    private var cpu = TMS9900CPU.shared
    
    @Published private(set) var isRunning: Bool = false
    
    @Published var pc: UInt16 = 0 {
        didSet { if (!cpu.isRunning) { cpu.pc = pc } }
    }
    @Published var wp: UInt16 = 0 {
        didSet { if (!cpu.isRunning) { cpu.wp = wp } }
    }
    @Published var st: UInt16 = 0 {
        didSet { if (!cpu.isRunning) { cpu.st.setRawBits(st) } }
    }
    
    @Published var instrPC: UInt16 = 0 {
        didSet {
            // Need to update the PC and decode the new instruction
            if (!cpu.isRunning) {
                cpu.setPC(instrPC)
                cpu.decodeInstruction()
            }
        }
    }
    
    @Published private(set) var currentInstruction: TMS9900Instruction?
    
    @Published var debugInstructions: Bool = false {
        didSet { cpu.debugInstructions = debugInstructions }
    }
    
    @Published var registers: [UInt16] = [ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 ]
    
    @Published var vdpAddress: UInt16 = 0 {
        didSet { if (!cpu.isRunning) { cpu.memory.vdpAddress = vdpAddress } }
    }
    @Published var gromAddress: UInt16 = 0 {
        didSet { if (!cpu.isRunning) { cpu.memory.gromAddress = gromAddress } }
    }
    
    
    @Published private(set) var instructionCount: dispatch_time_t = 0
    @Published private(set) var averageInstructionTime: dispatch_time_t = 0

        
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
        return cpu.readRegister(register)
    }
    
        
    override func refresh() {
        isRunning = cpu.isRunning
        
        pc = cpu.pc
        wp = cpu.wp
        st = cpu.st.getRawBits()
        
        instrPC = cpu.instrPC
        currentInstruction = cpu.currentInstruction
        debugInstructions = cpu.debugInstructions

        for register in 0..<16 {
            registers[register] = cpu.readRegister(UInt(register))
        }
        
        vdpAddress = cpu.memory.vdpAddress
        gromAddress = cpu.memory.gromAddress
        
        instructionCount = cpu.getInstructionCount()
        averageInstructionTime = cpu.getAverageInstructionTime()
    }
}

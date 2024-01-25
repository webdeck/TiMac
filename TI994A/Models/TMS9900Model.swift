//
//  TMS9900Model.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import Foundation

class TMS9900Status {
    static let L: UInt16 =    0x8000  // Logical Greater Than
    static let A: UInt16 =    0x4000  // Arithmetic Greater Than
    static let EQ: UInt16 =   0x2000  // Equal
    static let C: UInt16 =    0x1000  // Carry
    static let OV: UInt16 =   0x0800  // Overflow
    static let OP: UInt16 =   0x0400  // Odd Parity
    static let X: UInt16 =    0x0200  // Extended Operation
    static let RES: UInt16 =  0x01f0  // Reserved
    static let INT: UInt16 =  0x000f  // Interrupt Mask
    
    static let OddParityLookupTable: [UInt16] = [
         0, OP, OP,  0, OP,  0,  0, OP, OP,  0,  0, OP,  0, OP, OP,  0,
        OP,  0,  0, OP,  0, OP, OP,  0,  0, OP, OP,  0, OP,  0,  0, OP,
        OP,  0,  0, OP,  0, OP, OP,  0,  0, OP, OP,  0, OP,  0,  0, OP,
         0, OP, OP,  0, OP,  0,  0, OP, OP,  0,  0, OP,  0, OP, OP,  0,
        OP,  0,  0, OP,  0, OP, OP,  0,  0, OP, OP,  0, OP,  0,  0, OP,
         0, OP, OP,  0, OP,  0,  0, OP, OP,  0,  0, OP,  0, OP, OP,  0,
         0, OP, OP,  0, OP,  0,  0, OP, OP,  0,  0, OP,  0, OP, OP,  0,
        OP,  0,  0, OP,  0, OP, OP,  0,  0, OP, OP,  0, OP,  0,  0, OP,
        OP,  0,  0, OP,  0, OP, OP,  0,  0, OP, OP,  0, OP,  0,  0, OP,
         0, OP, OP,  0, OP,  0,  0, OP, OP,  0,  0, OP,  0, OP, OP,  0,
         0, OP, OP,  0, OP,  0,  0, OP, OP,  0,  0, OP,  0, OP, OP,  0,
        OP,  0,  0, OP,  0, OP, OP,  0,  0, OP, OP,  0, OP,  0,  0, OP,
         0, OP, OP,  0, OP,  0,  0, OP, OP,  0,  0, OP,  0, OP, OP,  0,
        OP,  0,  0, OP,  0, OP, OP,  0,  0, OP, OP,  0, OP,  0,  0, OP,
        OP,  0,  0, OP,  0, OP, OP,  0,  0, OP, OP,  0, OP,  0,  0, OP,
         0, OP, OP,  0, OP,  0,  0, OP, OP,  0,  0, OP,  0, OP, OP,  0
    ]
}


struct TMS9900Instruction {
    var addr: UInt16
    var words: [UInt16]
}


class TMS9900Model: ObservableObject {
    static let shared = TMS9900Model(MemoryModel.shared)
    
    @Published private(set) var isRunning: Bool = false
    
    @Published private(set) var pc: UInt16 = 0
    @Published private(set) var wp: UInt16 = 0
    @Published private(set) var st: UInt16 = 0
    
    @Published private(set) var instrPC: UInt16 = 0
    
    private var memory: MemoryModel
    private var resetPending: Bool = false
    private var loadInterruptPending: Bool = false
    private var interruptPending: Bool = false
    
    
    private init(_ memory: MemoryModel) {
        self.memory = memory
        reset()
    }
    
    
    func reset() {
        if (isRunning) {
            resetPending = true
        } else {
            resetInternal()
        }
    }
    
    func resetInternal() {
        resetPending = false
        performBLWP(UInt16(0x0000))
        st = st & UInt16(0xfff0)
    }
    
    func loadInterrupt() {
        if (isRunning) {
            loadInterruptPending = true
        } else {
            loadInterruptInternal()
        }
    }
    
    func loadInterruptInternal() {
        loadInterruptPending = false
        performBLWP(UInt16(0xfffc))
        st = st & UInt16(0xfff0)
    }
    

    func decodeInstruction() -> TMS9900Instruction {
        return decodeInstruction(at: pc)
    }
    
    func decodeInstruction(at: UInt16) -> TMS9900Instruction {
        var addr = at
        // TODO: let opcode = memory.readWord(addr)
        addr = addr.addingReportingOverflow(2).partialValue
        
        // TODO: Decode opcode
        
        let numWords = (addr - at) / 2 // this will fail if we execute an instruction past 0xfffe
        var words: [UInt16] = Array()
        for index in 0..<numWords {
            words.append(memory.readWord(at.addingReportingOverflow(index * 2).partialValue))
        }
        return TMS9900Instruction(addr: at, words: words)
    }
    
    func disassembleInstruction() -> String {
        return disassembleInstruction(at: pc)
    }
    
    func disassembleInstruction(at: UInt16) -> String {
        // TODO: Actually disassemble
        let ins = decodeInstruction(at: at)
        var s = "DATA "
        for index in 0..<ins.words.count {
            if (index > 0) {
                s = s + ", "
            }
            s = s + ">" + ins.words[index].hex()
        }
        return s
    }
    
    
    func setPC(_ addr: UInt16) {
        pc = addr & UInt16(0xfffe)
    }
    
    func incrementPC(by: UInt16 = 2) {
        setPC(pc.addingReportingOverflow(by).partialValue)
    }
    
    func setWP(_ addr: UInt16) {
        wp = addr & UInt16(0xfffe)
    }
    
    func setST(_ st: UInt16) {
        self.st = st
    }
    
    private func setStatusBits(_ bits: UInt16) {
        st = st | bits
    }
    
    private func resetStatusBits(_ bits: UInt16) {
        st = st & ~bits
    }
    
    
    func readRegister(_ reg: UInt) -> UInt16 {
        let r = UInt16(reg & UInt(0x000f))
        return memory.readWord(wp.addingReportingOverflow(r * 2).partialValue)
    }
    
    func writeRegister(_ reg: UInt, _ value: UInt16) {
        let r = UInt16(reg & UInt(0x000f))
        memory.writeWord(wp.addingReportingOverflow(r * 2).partialValue, value)
    }
    
    
    private func performBLWP(_ address: UInt16) {
        let addr: UInt16 = address & UInt16(0xfffe)
        let oldWP = wp
        setWP(memory.readWord(addr))
        writeRegister(15, st)
        writeRegister(14, addr.addingReportingOverflow(2).partialValue)
        writeRegister(13, oldWP)

        setPC(memory.readWord(UInt16(0xFFFE)))
    }
}

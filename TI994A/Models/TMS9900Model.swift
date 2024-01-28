//
//  TMS9900Model.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import Foundation

class TMS9900Status : ObservableObject {
    @Published var value: UInt16 = 0
    
    static let L: UInt16 =    0x8000  // Logical Greater Than
    static let A: UInt16 =    0x4000  // Arithmetic Greater Than
    static let EQ: UInt16 =   0x2000  // Equal
    static let C: UInt16 =    0x1000  // Carry
    static let OV: UInt16 =   0x0800  // Overflow
    static let OP: UInt16 =   0x0400  // Odd Parity
    static let X: UInt16 =    0x0200  // Extended Operation
    static let RES: UInt16 =  0x01f0  // Reserved
    static let INT: UInt16 =  0x000f  // Interrupt Mask
    
    static let L_A_EQ: UInt16 = (L | A | EQ)
    
    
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
    
    func setBits(_ bits: UInt16) {
        value = value | bits
    }
    
    func setBit(_ bit: UInt16, _ bool: Bool) {
        if (bool) {
            value = value | bit
        } else {
            value = value & ~bit
        }
    }

    func resetBits(_ bits: UInt16) {
        value = value & ~bits
    }
    
    func setInterruptMask(_ mask: UInt16) {
        value = (value & UInt16(0xfff0)) | UInt16(mask & TMS9900Status.INT)
    }
    
    func compareWordToZero(_ word: UInt16) {
        resetBits(TMS9900Status.L_A_EQ)
        if (word == 0) {
            setBits(TMS9900Status.EQ)
        } else {
            setBits(TMS9900Status.L)
            if ((word & UInt16(0x8000)) != 0) {
                setBits(TMS9900Status.A)
            }
        }
    }
}


class TMS9900Model: ObservableObject {
    static let shared = TMS9900Model(MemoryModel.shared)
    
    @Published private(set) var isRunning: Bool = false
    
    @Published private(set) var pc: UInt16 = 0
    @Published private(set) var wp: UInt16 = 0
    @Published private(set) var st: TMS9900Status = TMS9900Status()
    
    @Published private(set) var instrPC: UInt16 = 0
    @Published private(set) var currentOpcode: UInt16 = 0
    @Published private(set) var currentInstruction = TMS9900Instruction(address: UInt16(0), words: [])
    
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
        st.value = st.value & UInt16(0xfff0)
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
        st.value = st.value & UInt16(0xfff0)
    }
    

    func decodeInstruction() {
        instrPC = pc
        currentOpcode = fetchAtPC()
        currentInstruction = TMS9900Instruction(address: instrPC, words: [currentOpcode])
        
        if ((currentOpcode & UInt16(0xff00)) == UInt16(0x0200)) {
            decodeFormat8Instruction()
        }
    }
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    //  0  0  0  0  0  0  1 OP OP OP OP  0  W  W  W  W
    // Immediate register:      0=LI, 1=AI, 2=ANDI, 3=ORI, 4=CI
    // Internal register store: 5=STWP, 6=STST
    // Internal register load:  7=LWPI, 8=LIMI
    // Other:                   12=RTWP
    // External (Invalid):      10=IDLE, 11=RSET, 13=CKON, 14=CKOF, 15=LREX
    // Invalid:                 9
    func decodeFormat8Instruction() {
        let opcode = (currentOpcode & UInt16(0x01e0)) >> 5
        let register = UInt(currentOpcode & UInt16(0x000f))
        if (opcode <= 4 ) {
            // operand1=RegisterW, operand2=IMM
            currentInstruction.operand1 = TMS9900Operand(mode: .register, register: register)
            currentInstruction.operand2 = TMS9900Operand(mode: .immediate, address: pc, value: fetchImmediateValueFromPC())
            switch opcode {
            case 0:
                currentInstruction.opcodeName = "LI"
                currentInstruction.executor = { (model, instr) in
                    let value = instr.operand2!.value!
                    model.writeRegister(instr.operand1!.register!, value)
                    model.st.compareWordToZero(value)
                }
            case 1:
                currentInstruction.opcodeName = "AI"
                currentInstruction.executor = { (model, instr) in
                    let op1 = model.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let sum = op1.addingReportingOverflow(op2)
                    model.writeRegister(instr.operand1!.register!, sum.partialValue)
                    model.st.compareWordToZero(sum.partialValue)
                    model.st.setBit(TMS9900Status.C, sum.overflow)
                    // OV: If MSB(W) = MSB of IOP and MSB of result g MSB(W)
                    model.st.setBit(TMS9900Status.OV, (((op1 & UInt16(0x8000)) == (op2 & UInt16(0x8000))) && ((op1 & UInt16(0x8000)) != (sum.partialValue & UInt16(0x8000)))))
                }
            case 2:
                currentInstruction.opcodeName = "ANDI"
                currentInstruction.executor = { (model, instr) in
                    let op1 = model.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let result = op1 & op2
                    model.writeRegister(instr.operand1!.register!, result)
                    model.st.compareWordToZero(result)
                }
            case 3:
                currentInstruction.opcodeName = "ORI"
                currentInstruction.executor = { (model, instr) in
                    let op1 = model.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let result = op1 | op2
                    model.writeRegister(instr.operand1!.register!, result)
                    model.st.compareWordToZero(result)
                }
            case 4:
                currentInstruction.opcodeName = "CI"
                currentInstruction.executor = { (model, instr) in
                    let op1 = model.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    model.st.setBit(TMS9900Status.EQ, op1 == op2)
                    model.st.setBit(TMS9900Status.L, op1 > op2)
                    model.st.setBit(TMS9900Status.A, Int16(bitPattern: op1) > Int16(bitPattern: op2))
                }
            default:
                fatalError("Not reached")
            }
        }
        else if (opcode <= 6) {
            // operand1=RegisterW
            currentInstruction.operand1 = TMS9900Operand(mode: .register, register: register)
            if (opcode == 5) {
                currentInstruction.opcodeName = "STWP"
                currentInstruction.executor = { (model, instr) in
                    model.writeRegister(instr.operand1!.register!, model.wp)
                }
            }
            else { // opcode == 6
                currentInstruction.opcodeName = "STST"
                currentInstruction.executor = { (model, instr) in
                    model.writeRegister(instr.operand1!.register!, model.st.value)
                }
            }
        }
        else if (opcode <= 8) {
            // operand1=IMM
            currentInstruction.operand1 = TMS9900Operand(mode: .immediate, address: pc, value: fetchImmediateValueFromPC())
            if (opcode == 7) {
                currentInstruction.opcodeName = "LWPI"
                currentInstruction.executor = { (model, instr) in
                    model.setWP(instr.operand1!.value!)
                }
            }
            else { // opcode == 8
                currentInstruction.opcodeName = "LIMI"
                currentInstruction.executor = { (model, instr) in
                    model.st.setInterruptMask(instr.operand1!.value!)
                }
            }
        }
        else if (opcode == 10) {
            currentInstruction.opcodeName = "IDLE"
        }
        else if (opcode == 11) {
            currentInstruction.opcodeName = "RSET"
        }
        else if (opcode == 12) {
            currentInstruction.opcodeName = "RTWP"
            currentInstruction.executor = { (model, instr) in
                let newWP = model.readRegister(13)
                let newPC = model.readRegister(14)
                let newST = model.readRegister(15)
                model.setWP(newWP)
                model.setST(newST)
                model.setPC(newPC)
            }
        }
        else if (opcode == 13) {
            currentInstruction.opcodeName = "CKON"
        }
        else if (opcode == 14) {
            currentInstruction.opcodeName = "CKOF"
        }
        else if (opcode == 15) {
            currentInstruction.opcodeName = "LREX"
        }
    }
    
    // bits = least significant 6 bits
    // T T D D D D
    func decodeOperand(bits: UInt16) -> TMS9900Operand {
        let disp = UInt(bits & 0x000f)
        switch UInt16(bits & 0x0030) {
        case UInt16(0x0000):
            return TMS9900Operand(mode: .register, register: disp)
        case UInt16(0x0010):
            return TMS9900Operand(mode: .registerIndirect, register: disp)
        case UInt16(0x0020):
            let addr = fetchImmediateValueFromPC()
            if (disp == 0) {
                return TMS9900Operand(mode: .direct, address: addr)
            } else {
                return TMS9900Operand(mode: .indexed, register: disp, address: addr)
            }
        case UInt16(0x0030):
            return TMS9900Operand(mode: .registerIndirectIncrement, register: disp)
        default:
            fatalError("decodeOperand: switch fallthrough")
        }
    }
    
    func fetchImmediateValueFromPC() -> UInt16 {
        let value = fetchAtPC()
        currentInstruction.words.append(value)
        return value
    }
    
    // SIDE EFFECT: Auto-increment mode will increment the register
    func getEffectiveAddress(operand: TMS9900Operand) -> UInt16 {
        switch operand.mode {
        case .register:
            return wp.addingReportingOverflow(UInt16(operand.register! * 2)).partialValue
        case .registerIndirect:
            return readRegister(UInt(operand.register!))
        case .registerIndirectIncrement:
            let value = readRegister(UInt(operand.register!))
            let increment = currentInstruction.isByte ? UInt16(1) : UInt16(2)
            writeRegister(UInt(operand.register!), value.addingReportingOverflow(increment).partialValue)
            return value
        case .direct:
            return operand.address!
        case .indexed:
            return operand.address!.addingReportingOverflow(readRegister(UInt(operand.register!))).partialValue
        case .immediate:
            return operand.value!
        case .pcRelative:
            let offset = Int16(bitPattern: operand.value!)
            if (offset < 0) {
                return pc.subtractingReportingOverflow(UInt16(-offset * 2)).partialValue
            } else {
                return pc.addingReportingOverflow(UInt16(offset * 2)).partialValue
            }
        case .cruRelative:
            let cruBase: UInt16 = (readRegister(12) >> 1) & UInt16(0x0fff)
            return cruBase.addingReportingOverflow(operand.value!).partialValue
        }
    }

    
    func setPC(_ addr: UInt16) {
        pc = addr & UInt16(0xfffe)
        decodeInstruction()
    }
    
    func jumpPC(offset: UInt16) {
        setPC(pc.addingReportingOverflow(offset).partialValue)
    }
    
    func fetchAtPC() -> UInt16 {
        let value = memory.readWord(pc)
        pc = pc.addingReportingOverflow(2).partialValue
        return value
    }
    
    func setWP(_ addr: UInt16) {
        wp = addr & UInt16(0xfffe)
    }
    
    func setST(_ statusBits: UInt16) {
        self.st.value = statusBits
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
        writeRegister(15, st.value)
        writeRegister(14, pc.addingReportingOverflow(2).partialValue)
        writeRegister(13, oldWP)

        setPC(memory.readWord(addr.addingReportingOverflow(2).partialValue))
    }
}

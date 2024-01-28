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
    
    func testBits(_ bits: UInt16) -> Bool {
        return ((value & bits) != 0)
    }
    
    func setInterruptMask(_ mask: UInt16) {
        value = (value & UInt16(0xfff0)) | UInt16(mask & TMS9900Status.INT)
    }
    
    func compareWordToZero(_ word: UInt16) {
        setBit(TMS9900Status.EQ, (word == 0))
        setBit(TMS9900Status.L, (word != 0))
        setBit(TMS9900Status.A, (!word.msb()))
    }
    
    func compareByteToZero(_ byte: UInt8) {
        setBit(TMS9900Status.EQ, (byte == 0))
        setBit(TMS9900Status.L, (byte != 0))
        setBit(TMS9900Status.A, (!byte.msb()))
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
    
    
    func step() {
        if (!isRunning) {
            currentInstruction.execute(model: self)
            decodeInstruction()
        }
    }
    
    func reset() {
        if (isRunning) {
            resetPending = true
        } else {
            resetInternal()
            decodeInstruction()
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
            decodeInstruction()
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
        
        let opcodeFirstNybble: UInt16 = currentOpcode & UInt16(0xf000)
        if (opcodeFirstNybble >= UInt16(0x4000)) {
            decodeFormat1Instruction()
        }
        else if (opcodeFirstNybble == UInt16(0x1000)) {
            decodeFormat2Instruction()
        }
        else if ((currentOpcode & UInt16(0xff00)) == UInt16(0x0200)) {
            decodeFormat8Instruction()
        }
    }
    
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    // OP OP OP  B Td Td  D  D  D  D Ts Ts  S  S  S  S
    func decodeFormat1Instruction() {
        currentInstruction.isByte = (currentOpcode & UInt16(0x1000)) != 0
        currentInstruction.operand1 = decodeOperand(bits: currentOpcode & UInt16(0x003f))
        currentInstruction.operand2 = decodeOperand(bits: (currentOpcode >> 6) & UInt16(0x003f))
        
        if (currentInstruction.isByte) {
            decodeFormat1ByteInstruction()
        } else {
            decodeFormat1WordInstruction()
        }
    }
    
    func decodeFormat1ByteInstruction() {
        let opcode = (currentOpcode & UInt16(0xe000)) >> 13
        
        switch opcode {
        case 0x02:
            currentInstruction.opcodeName = "SZCB"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readByte(op2Address)
                let result: UInt8 = ~op1 & op2
                model.writeByte(op2Address, result)
                model.st.compareByteToZero(result)
            }
        case 0x03:
            currentInstruction.opcodeName = "S"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readByte(op2Address)
                let result = op2.subtractingReportingOverflow(op1)
                model.writeByte(op2Address, result.partialValue)
                model.st.compareByteToZero(result.partialValue)
                model.st.setBit(TMS9900Status.C, result.overflow)
                // OV: If MSB(op1) != MSB(op2) and MSB(result) != MSB(op2)
                model.st.setBit(TMS9900Status.OV, (op1.msb() != op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x04:
            currentInstruction.opcodeName = "C"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readByte(op2Address)
                model.st.setBit(TMS9900Status.L, (op1 > op2))
                model.st.setBit(TMS9900Status.A, (Int8(bitPattern: op1) > Int8(bitPattern: op2)))
                model.st.setBit(TMS9900Status.EQ, (op1 == op2))
            }
        case 0x05:
            currentInstruction.opcodeName = "A"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readByte(op2Address)
                let result = op2.addingReportingOverflow(op1)
                model.writeByte(op2Address, result.partialValue)
                model.st.compareByteToZero(result.partialValue)
                model.st.setBit(TMS9900Status.C, result.overflow)
                // OV: If MSB(op1) == MSB(op2) and MSB(result) != MSB(op2)
                model.st.setBit(TMS9900Status.OV, (op1.msb() == op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x06:
            currentInstruction.opcodeName = "MOV"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                // op2 is explicitly fetched and not used by the TMS9900 according to the docs
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let _ = model.readByte(op2Address)
                model.writeByte(op2Address, op1)
                model.st.compareByteToZero(op1)
            }
        case 0x07:
            currentInstruction.opcodeName = "SOC"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readByte(op2Address)
                let result: UInt8 = op1 | op2
                model.writeByte(op2Address, result)
                model.st.compareByteToZero(result)
            }
       default:
            fatalError("Not reached")
        }
    }
    
    func decodeFormat1WordInstruction() {
        let opcode = (currentOpcode & UInt16(0xe000)) >> 13
        
        switch opcode {
        case 0x02:
            currentInstruction.opcodeName = "SZC"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readWord(op2Address)
                let result: UInt16 = ~op1 & op2
                model.writeWord(op2Address, result)
                model.st.compareWordToZero(result)
            }
        case 0x03:
            currentInstruction.opcodeName = "S"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readWord(op2Address)
                let result = op2.subtractingReportingOverflow(op1)
                model.writeWord(op2Address, result.partialValue)
                model.st.compareWordToZero(result.partialValue)
                model.st.setBit(TMS9900Status.C, result.overflow)
                // OV: If MSB(op1) != MSB(op2) and MSB(result) != MSB(op2)
                model.st.setBit(TMS9900Status.OV, (op1.msb() != op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x04:
            currentInstruction.opcodeName = "C"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readWord(op2Address)
                model.st.setBit(TMS9900Status.L, (op1 > op2))
                model.st.setBit(TMS9900Status.A, (Int16(bitPattern: op1) > Int16(bitPattern: op2)))
                model.st.setBit(TMS9900Status.EQ, (op1 == op2))
            }
        case 0x05:
            currentInstruction.opcodeName = "A"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readWord(op2Address)
                let result = op2.addingReportingOverflow(op1)
                model.writeWord(op2Address, result.partialValue)
                model.st.compareWordToZero(result.partialValue)
                model.st.setBit(TMS9900Status.C, result.overflow)
                // OV: If MSB(op1) == MSB(op2) and MSB(result) != MSB(op2)
                model.st.setBit(TMS9900Status.OV, (op1.msb() == op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x06:
            currentInstruction.opcodeName = "MOV"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                // op2 is explicitly fetched and not used by the TMS9900 according to the docs
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let _ = model.readWord(op2Address)
                model.writeWord(op2Address, op1)
                model.st.compareWordToZero(op1)
            }
        case 0x07:
            currentInstruction.opcodeName = "SOC"
            currentInstruction.executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readWord(op2Address)
                let result: UInt16 = op1 | op2
                model.writeWord(op2Address, result)
                model.st.compareWordToZero(result)
            }
       default:
            fatalError("Not reached")
        }
    }
    
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    //  0  0  0  1 OP OP OP OP <-signed displacement->
    func decodeFormat2Instruction() {
        let opcode = (currentOpcode & UInt16(0x0f00)) >> 8
        let offset = Int(currentOpcode & UInt16(0x00ff))
        if (opcode <= 0x0c) {
            // Jump instructions
            var address: UInt16
            if (offset >= 0x0080) {
                address = pc.subtractingReportingOverflow(UInt16(abs(offset - 0x0100) * 2)).partialValue
            } else {
                address = pc.addingReportingOverflow(UInt16(offset * 2)).partialValue
            }
            currentInstruction.operand1 = TMS9900Operand(mode: .pcRelative, address: address, offset: offset)
        }
        else {
            // CRU instructions
            var cruOffset: Int = offset
            if (cruOffset >= 0x0080) {
                // Convert to negative integer
                cruOffset = offset - 0x0100
            }
            currentInstruction.operand1 = TMS9900Operand(mode: .cruRelative, offset: cruOffset)
        }

        switch opcode {
        case 0x00:
            currentInstruction.opcodeName = "JMP"
            currentInstruction.executor = { (model, instr) in
                model.setPC(instr.operand1!.address!)
            }
        case 0x01:
            currentInstruction.opcodeName = "JLT"
            currentInstruction.executor = { (model, instr) in
                if (!model.st.testBits(TMS9900Status.A | TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x02:
            currentInstruction.opcodeName = "JLE"
            currentInstruction.executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.EQ) || !model.st.testBits(TMS9900Status.L)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x03:
            currentInstruction.opcodeName = "JEQ"
            currentInstruction.executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x04:
            currentInstruction.opcodeName = "JHE"
            currentInstruction.executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.L | TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x05:
            currentInstruction.opcodeName = "JGT"
            currentInstruction.executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.A)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x06:
            currentInstruction.opcodeName = "JNE"
            currentInstruction.executor = { (model, instr) in
                if (!model.st.testBits(TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x07:
            currentInstruction.opcodeName = "JNC"
            currentInstruction.executor = { (model, instr) in
                if (!model.st.testBits(TMS9900Status.C)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x08:
            currentInstruction.opcodeName = "JOC"
            currentInstruction.executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.C)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x09:
            currentInstruction.opcodeName = "JNO"
            currentInstruction.executor = { (model, instr) in
                if (!model.st.testBits(TMS9900Status.OV)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x0a:
            currentInstruction.opcodeName = "JL"
            currentInstruction.executor = { (model, instr) in
                if (!model.st.testBits(TMS9900Status.L | TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x0b:
            currentInstruction.opcodeName = "JH"
            currentInstruction.executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.L) && !model.st.testBits(TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x0c:
            currentInstruction.opcodeName = "JOP"
            currentInstruction.executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.OP)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x0d:
            currentInstruction.opcodeName = "SBO"
            // TODO: executor
        case 0x0e:
            currentInstruction.opcodeName = "SBZ"
            // TODO: executor
        case 0x0f:
            currentInstruction.opcodeName = "TB"
            // TODO: executor
        default:
            fatalError("Not reached")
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
                    // OV: If MSB(W) == MSB(IOP) and MSB(result) != MSB(W)
                    model.st.setBit(TMS9900Status.OV, (op1.msb() == op2.msb() && (op1.msb() != sum.partialValue.msb())))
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
            fatalError("Not reached")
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
            return operand.address!
        case .cruRelative:
            let cruBase: UInt16 = (readRegister(12) >> 1) & UInt16(0x0fff)
            if (operand.offset! < 0) {
                return cruBase.subtractingReportingOverflow(UInt16(-operand.offset!)).partialValue
            } else {
                return cruBase.addingReportingOverflow(UInt16(operand.offset!)).partialValue
            }
        }
    }

    
    func setPC(_ addr: UInt16) {
        pc = addr & UInt16(0xfffe)
    }
    
    func fetchAtPC() -> UInt16 {
        let value = readWord(pc)
        pc = pc.addingReportingOverflow(2).partialValue
        return value
    }
    
    func setWP(_ addr: UInt16) {
        wp = addr & UInt16(0xfffe)
    }
    
    func setST(_ statusBits: UInt16) {
        self.st.value = statusBits
    }
    

    func readByte(_ addr: UInt16) -> UInt8 {
        return memory.readByte(addr)
    }

    func readWord(_ addr: UInt16) -> UInt16 {
        return memory.readWord(addr)
    }
    
    func writeByte(_ addr: UInt16, _ value: UInt8) {
        return memory.writeByte(addr, value)
    }

    func writeWord(_ addr: UInt16, _ value: UInt16) {
        return memory.writeWord(addr, value)
    }
    

    func readRegister(_ reg: UInt) -> UInt16 {
        let r = UInt16(reg & UInt(0x000f))
        return readWord(wp.addingReportingOverflow(r * 2).partialValue)
    }
    
    func writeRegister(_ reg: UInt, _ value: UInt16) {
        let r = UInt16(reg & UInt(0x000f))
        memory.writeWord(wp.addingReportingOverflow(r * 2).partialValue, value)
    }
    
    
    private func performBLWP(_ address: UInt16) {
        let addr: UInt16 = address & UInt16(0xfffe)
        let oldWP = wp
        setWP(readWord(addr))
        writeRegister(15, st.value)
        writeRegister(14, pc.addingReportingOverflow(2).partialValue)
        writeRegister(13, oldWP)

        setPC(readWord(addr.addingReportingOverflow(2).partialValue))
    }
}

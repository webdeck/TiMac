//
//  TMS9900Instructions.swift
//  TI994A
//
//  Created by Mike Riccio on 1/25/24.
//

import Foundation

enum TMS9900AddressingMode {
    case register
    case registerIndirect
    case registerIndirectIncrement
    case direct
    case indexed
    case immediate
    case pcRelative
    case cruRelative
    case cruBitCount
    case xop
    case shiftCount
}

struct TMS9900Operand: CustomStringConvertible {
    var mode: TMS9900AddressingMode
    var register: UInt?
    var address: UInt16?
    var value: UInt16?
    var offset: Int?
    
    var description: String {
        switch mode {
        case .register:
            return "R\(register!)"
        case .registerIndirect:
            return "*R\(register!)"
        case .registerIndirectIncrement:
            return "*R\(register!)+"
        case .direct:
            return "@>\(address!.hex())"
        case .indexed:
            return "@>\(address!.hex())(R\(register!))"
        case .immediate:
            return ">\(value!.hex())"
        case .pcRelative:
            return ">\(address!.hex())"
        case .cruRelative:
            return "\(offset!)"
        case .cruBitCount:
            return "\(value!)"
        case .xop:
            return "\(value!)"
        case .shiftCount:
            return "\(value!)"
        }
    }
}


class TMS9900Instruction: CustomStringConvertible {
    var cpu: TMS9900CPU
    var address: UInt16
    var words: [UInt16]
    var opcodeName: String?
    var cycles: Int = 0
    var isByte: Bool = false
    var operand1: TMS9900Operand?
    var operand2: TMS9900Operand?
    var executor: (TMS9900CPU, TMS9900Instruction) -> Void = { _,_  in fatalError("TMS9900Instruction: Undefined instruction executor") }
    
    
    init(cpu: TMS9900CPU) {
        self.cpu = cpu
        self.address = cpu.pc
        self.words = [ cpu.fetchAtPC() ]
        decode()
    }
    
    var description: String {
        let opName = opcodeName ?? "DATA"
        var s = opName.padding(toLength: 5, withPad: " ", startingAt: 0)
        if let op1 = operand1 {
            s = s + op1.description
            if let op2 = operand2 {
                s = s + "," + op2.description
            }
        }
        else if let op2 = operand2 {
            s = s + op2.description
        }
        
        return s
    }
    
    var wordsAsString: String {
        // max is 3 words per instruction, always 14 characters long
        var s = String()
        for word in words {
            s = s + word.hex() + " "
        }
        return s.padding(toLength: 14, withPad: " ", startingAt: 0)
    }
    
    func execute() {
        print(description)
        executor(cpu, self)
    }
    

    private func decode() {
        let currentOpcode = words[0]
        let opcodeFirstNybble: UInt16 = currentOpcode & UInt16(0xf000)
        let opcodeSecondNybble: UInt16 = currentOpcode & UInt16(0x0f00)
        if (opcodeFirstNybble >= UInt16(0x4000)) {
            // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
            // OP OP OP  B Td Td  D  D  D  D Ts Ts  S  S  S  S
            decodeFormat1Instruction()
        }
        else if (opcodeFirstNybble >= UInt16(0x2000)) {
            //           00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
            // Format 3:  0  0  1  0 OP OP  W  W  W  W Ts Ts  S  S  S  S
            // Format 4:  0  0  1  1  0 OP  C  C  C  C Ts Ts  S  S  S  S
            // Format 9:  0  0  1 OP  1 OP  D  D  D  D Ts Ts  S  S  S  S
            decodeFormat3or4or9Instruction()
        }
        else if (opcodeFirstNybble == UInt16(0x1000)) {
            // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
            //  0  0  0  1 OP OP OP OP <-signed displacement->
            decodeFormat2Instruction()
        }
        else if (opcodeSecondNybble >= UInt16(0x0800)) {
            // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
            //  0  0  0  0  1  0 OP OP  C  C  C  C  W  W  W  W
            decodeFormat5Instruction()
        }
        else if (opcodeSecondNybble >= UInt16(0x0200)) {
            // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
            //  0  0  0  0  0  0  1 OP OP OP OP  0  W  W  W  W
            decodeFormat7or8Instruction()
        }
    }
    
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    // OP OP OP  B Td Td  D  D  D  D Ts Ts  S  S  S  S
    private func decodeFormat1Instruction() {
        let currentOpcode = words[0]
        isByte = (currentOpcode & UInt16(0x1000)) != 0
        operand1 = decodeOperand(bits: currentOpcode & UInt16(0x003f))
        operand2 = decodeOperand(bits: (currentOpcode >> 6) & UInt16(0x003f))
        
        if (isByte) {
            decodeFormat1ByteInstruction()
        } else {
            decodeFormat1WordInstruction()
        }
    }
    
    private func decodeFormat1ByteInstruction() {
        let currentOpcode = words[0]
        let opcode = (currentOpcode & UInt16(0xe000)) >> 13
        
        switch opcode {
        case 0x02:
            opcodeName = "SZCB"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readByte(op2Address)
                let result: UInt8 = ~op1 & op2
                model.writeByte(op2Address, result)
                model.st.compareByteToZero(result)
                model.st.compareOddParity(result)
            }
        case 0x03:
            opcodeName = "SB"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readByte(op2Address)
                let result = op2.subtractingReportingOverflow(op1)
                model.writeByte(op2Address, result.partialValue)
                model.st.compareByteToZero(result.partialValue)
                model.st.compareOddParity(result.partialValue)
                model.st.setBit(TMS9900Status.C, result.overflow)
                // OV: If MSB(op1) != MSB(op2) and MSB(result) != MSB(op2)
                model.st.setBit(TMS9900Status.OV, (op1.msb() != op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x04:
            opcodeName = "CB"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readByte(op2Address)
                model.st.setBit(TMS9900Status.L, (op1 > op2))
                model.st.setBit(TMS9900Status.A, (Int8(bitPattern: op1) > Int8(bitPattern: op2)))
                model.st.setBit(TMS9900Status.EQ, (op1 == op2))
                model.st.compareOddParity(op1)
            }
        case 0x05:
            opcodeName = "AB"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readByte(op2Address)
                let result = op2.addingReportingOverflow(op1)
                model.writeByte(op2Address, result.partialValue)
                model.st.compareByteToZero(result.partialValue)
                model.st.compareOddParity(result.partialValue)
                model.st.setBit(TMS9900Status.C, result.overflow)
                // OV: If MSB(op1) == MSB(op2) and MSB(result) != MSB(op2)
                model.st.setBit(TMS9900Status.OV, (op1.msb() == op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x06:
            opcodeName = "MOVB"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                // op2 is explicitly fetched and not used by the TMS9900 according to the docs
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let _ = model.readByte(op2Address)
                model.writeByte(op2Address, op1)
                model.st.compareByteToZero(op1)
                model.st.compareOddParity(op1)
            }
        case 0x07:
            opcodeName = "SOCB"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readByte(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readByte(op2Address)
                let result: UInt8 = op1 | op2
                model.writeByte(op2Address, result)
                model.st.compareByteToZero(result)
                model.st.compareOddParity(result)
            }
       default:
            fatalError("Not reached")
        }
    }
    
    private func decodeFormat1WordInstruction() {
        let currentOpcode = words[0]
        let opcode = (currentOpcode & UInt16(0xe000)) >> 13
        
        switch opcode {
        case 0x02:
            opcodeName = "SZC"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readWord(op2Address)
                let result: UInt16 = ~op1 & op2
                model.writeWord(op2Address, result)
                model.st.compareWordToZero(result)
            }
        case 0x03:
            opcodeName = "S"
            executor = { (model, instr) in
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
            opcodeName = "C"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let op2 = model.readWord(op2Address)
                model.st.setBit(TMS9900Status.L, (op1 > op2))
                model.st.setBit(TMS9900Status.A, (Int16(bitPattern: op1) > Int16(bitPattern: op2)))
                model.st.setBit(TMS9900Status.EQ, (op1 == op2))
            }
        case 0x05:
            opcodeName = "A"
            executor = { (model, instr) in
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
            opcodeName = "MOV"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                // op2 is explicitly fetched and not used by the TMS9900 according to the docs
                let op2Address = model.getEffectiveAddress(operand: instr.operand2!)
                let _ = model.readWord(op2Address)
                model.writeWord(op2Address, op1)
                model.st.compareWordToZero(op1)
            }
        case 0x07:
            opcodeName = "SOC"
            executor = { (model, instr) in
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
    private func decodeFormat2Instruction() {
        let currentOpcode = words[0]
        let opcode = (currentOpcode & UInt16(0x0f00)) >> 8
        let offset = Int(currentOpcode & UInt16(0x00ff))
        if (opcode <= 0x0c) {
            // Jump instructions
            var address: UInt16
            if (offset >= 0x0080) {
                address = cpu.pc.subtractingReportingOverflow(UInt16(abs(offset - 0x0100) * 2)).partialValue
            } else {
                address = cpu.pc.addingReportingOverflow(UInt16(offset * 2)).partialValue
            }
            operand1 = TMS9900Operand(mode: .pcRelative, address: address, offset: offset)
        }
        else {
            // CRU instructions
            var cruOffset: Int = offset
            if (cruOffset >= 0x0080) {
                // Convert to negative integer
                cruOffset = offset - 0x0100
            }
            operand1 = TMS9900Operand(mode: .cruRelative, offset: cruOffset)
        }

        switch opcode {
        case 0x00:
            opcodeName = "JMP"
            executor = { (model, instr) in
                model.setPC(instr.operand1!.address!)
            }
        case 0x01:
            opcodeName = "JLT"
            executor = { (model, instr) in
                if (!model.st.testBits(TMS9900Status.A | TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x02:
            opcodeName = "JLE"
            executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.EQ) || !model.st.testBits(TMS9900Status.L)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x03:
            opcodeName = "JEQ"
            executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x04:
            opcodeName = "JHE"
            executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.L | TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x05:
            opcodeName = "JGT"
            executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.A)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x06:
            opcodeName = "JNE"
            executor = { (model, instr) in
                if (!model.st.testBits(TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x07:
            opcodeName = "JNC"
            executor = { (model, instr) in
                if (!model.st.testBits(TMS9900Status.C)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x08:
            opcodeName = "JOC"
            executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.C)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x09:
            opcodeName = "JNO"
            executor = { (model, instr) in
                if (!model.st.testBits(TMS9900Status.OV)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x0a:
            opcodeName = "JL"
            executor = { (model, instr) in
                if (!model.st.testBits(TMS9900Status.L | TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x0b:
            opcodeName = "JH"
            executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.L) && !model.st.testBits(TMS9900Status.EQ)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x0c:
            opcodeName = "JOP"
            executor = { (model, instr) in
                if (model.st.testBits(TMS9900Status.OP)) {
                    model.setPC(instr.operand1!.address!)
                }
            }
        case 0x0d:
            opcodeName = "SBO"
            // TODO: executor
        case 0x0e:
            opcodeName = "SBZ"
            // TODO: executor
        case 0x0f:
            opcodeName = "TB"
            // TODO: executor
        default:
            fatalError("Not reached")
        }
    }

    
    //           00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    // Format 3:  0  0  1  0 OP OP  W  W  W  W Ts Ts  S  S  S  S
    // Format 4:  0  0  1  1  0 OP  C  C  C  C Ts Ts  S  S  S  S
    // Format 9:  0  0  1 OP  1 OP  D  D  D  D Ts Ts  S  S  S  S
    private func decodeFormat3or4or9Instruction() {
        let currentOpcode = words[0]
        let opcode = (currentOpcode & UInt16(0x1c00)) >> 10
        let dest = UInt16((currentOpcode & 0x03c0) >> 6)
        operand1 = decodeOperand(bits: currentOpcode & UInt16(0x003f))
        if (opcode == 0x03) {
            // XOP (Format 9)
            operand2 = TMS9900Operand(mode: .xop, value: UInt16(dest))
        }
        else if (opcode == 0x04 || opcode == 0x05) {
            // Format 4
            let count: UInt16 = (dest > 0) ? dest : UInt16(16)
            operand2 = TMS9900Operand(mode: .cruBitCount, value: count)
            isByte = (count <= 8)
        } else {
            // Format 3 or 9
            operand2 = TMS9900Operand(mode: .register, register: UInt(dest))
        }
        
        switch opcode {
        case 0x00:
            opcodeName = "COC"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                let op2 = model.readRegister(instr.operand2!.register!)
                model.st.setBit(TMS9900Status.EQ, ((op1 & ~op2) == 0))
            }
        case 0x01:
            opcodeName = "CZC"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                let op2 = model.readRegister(instr.operand2!.register!)
                model.st.setBit(TMS9900Status.EQ, ((op1 & op2) == 0))
            }
        case 0x02:
            opcodeName = "XOR"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = model.readWord(op1Address)
                let op2 = model.readRegister(instr.operand2!.register!)
                let result = UInt16(op1 ^ op2)
                model.writeRegister(instr.operand2!.register!, result)
                model.st.compareWordToZero(result)
            }
        case 0x03:
            opcodeName = "XOP"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let blwpAddress = model.getEffectiveAddress(operand: instr.operand2!)
                model.performBLWP(blwpAddress, xopArgumentAddress: op1Address)
            }
        case 0x04:
            opcodeName = "LDCR"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let count: UInt16 = instr.operand2!.value!
                let cruBaseAddress: UInt16 = (model.readRegister(12) >> 1) & UInt16(0x0fff)
                if (instr.isByte) {
                    var op1 = model.readByte(op1Address)
                    model.st.compareByteToZero(op1)
                    model.st.compareOddParity(op1)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        let bit: Bool = ((op1 & 0x01) != 0)
                        model.writeCRUBit(cruAddress, bit)
                        op1 = UInt8(op1 >> 1)
                    }
                }
                else { // word
                    var op1 = model.readWord(op1Address)
                    model.st.compareWordToZero(op1)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        let bit: Bool = ((op1 & 0x0001) != 0)
                        model.writeCRUBit(cruAddress, bit)
                        op1 = UInt16(op1 >> 1)
                    }
                }
            }
        case 0x05:
            opcodeName = "STCR"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let count: UInt16 = instr.operand2!.value!
                let cruBaseAddress: UInt16 = (model.readRegister(12) >> 1) & UInt16(0x0fff)
                if (instr.isByte) {
                    var op1 = model.readByte(op1Address)
                    var bitMask: UInt8 = UInt8(0x01)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        if (model.readCRUBit(cruAddress)) {
                            op1 = op1 | bitMask
                        } else {
                            op1 = op1 & ~bitMask
                        }
                        bitMask = bitMask << 1
                    }
                    model.writeByte(op1Address, op1)
                    model.st.compareByteToZero(op1)
                    model.st.compareOddParity(op1)
                }
                else { // word
                    var op1 = model.readWord(op1Address)
                    var bitMask: UInt16 = UInt16(0x0001)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        if (model.readCRUBit(cruAddress)) {
                            op1 = op1 | bitMask
                        } else {
                            op1 = op1 & ~bitMask
                        }
                        bitMask = bitMask << 1
                    }
                    model.writeWord(op1Address, op1)
                    model.st.compareWordToZero(op1)
                }
            }
        case 0x06:
            opcodeName = "MPY"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = UInt32(model.readWord(op1Address))
                let register: UInt = instr.operand2!.register!
                let op2 = UInt32(model.readRegister(register))
                let result: UInt32 = UInt32(op1 * op2)
                let resultHighWord: UInt16 = UInt16((result >> 16) & UInt32(0xffff))
                let resultLowWord: UInt16 = UInt16(result & UInt32(0xffff))
                model.writeRegister(register, resultHighWord)
                model.writeRegister(register + 1, resultLowWord)
            }
        case 0x07:
            opcodeName = "DIV"
            executor = { (model, instr) in
                let op1Address = model.getEffectiveAddress(operand: instr.operand1!)
                let op1 = UInt32(model.readWord(op1Address))
                let register: UInt = instr.operand2!.register!
                let op2HighWord = model.readRegister(register)
                if (op1 > op2HighWord) {
                    let op2LowWord = model.readRegister(register + 1)
                    let op2: UInt32 = (UInt32(op2HighWord) << 16) | UInt32(op2LowWord)
                    let quotient: UInt16 = UInt16(op2 / op1)
                    let remainder: UInt16 = UInt16(op2 % op1)
                    model.writeRegister(register, quotient)
                    model.writeRegister(register + 1, remainder)
                    model.st.setBit(TMS9900Status.OV, false)
                }
                else { // Overflow
                    model.st.setBit(TMS9900Status.OV, true)
                }
            }
        default:
            fatalError("Not reached")
        }
    }
    
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    //  0  0  0  0  1  0 OP OP  C  C  C  C  W  W  W  W
    private func decodeFormat5Instruction() {
        let currentOpcode = words[0]
        let opcode: UInt16 = UInt16((currentOpcode & UInt16(0x0300)) >> 8)
        let count: Int = Int((currentOpcode & UInt16(0x00f0)) >> 4)
        let register = UInt(currentOpcode & UInt16(0x000f))
        operand1 = TMS9900Operand(mode: .register, register: register)
        operand2 = TMS9900Operand(mode: .shiftCount, value: UInt16(count))
        switch opcode {
        case 0x00:
            opcodeName = "SRA"
            executor = { (model, instr) in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = model.readRegister(instr.operand1!.register!)
                let signBit: UInt16 = UInt16(value & UInt16(0x8000))
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = (value >> 1) | signBit
                }
                model.writeRegister(instr.operand1!.register!, value)
                model.st.compareWordToZero(value)
                model.st.setBit(TMS9900Status.C, carryBit)
            }
        case 0x01:
            opcodeName = "SRL"
            executor = { (model, instr) in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = model.readRegister(instr.operand1!.register!)
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = value >> 1
                }
                model.writeRegister(instr.operand1!.register!, value)
                model.st.compareWordToZero(value)
                model.st.setBit(TMS9900Status.C, carryBit)
            }
        case 0x02:
            opcodeName = "SLA"
            executor = { (model, instr) in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = model.readRegister(instr.operand1!.register!)
                let signBit = value.msb()
                var carryBit: Bool = false
                var overflow: Bool = false
                for _ in 0..<count {
                    carryBit = value.msb()
                    if (carryBit != signBit) {
                        overflow = true
                    }
                    value = value << 1
                }
                model.writeRegister(instr.operand1!.register!, value)
                model.st.compareWordToZero(value)
                model.st.setBit(TMS9900Status.C, carryBit)
                model.st.setBit(TMS9900Status.OV, overflow)
            }
        case 0x03:
            opcodeName = "SRC"
            executor = { (model, instr) in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = model.readRegister(instr.operand1!.register!)
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = (value >> 1)
                    if (carryBit) {
                        value = value | UInt16(0x8000)
                    }
                }
                model.writeRegister(instr.operand1!.register!, value)
                model.st.compareWordToZero(value)
                model.st.setBit(TMS9900Status.C, carryBit)
            }
        default:
            fatalError("Not reached")
        }
    }
    
    // Helper function - if shift count is 0, fetch R0 and use lowest 4 bits; if still 0, then set to 16
    private func getFormat5ShiftCount(operand: TMS9900Operand) -> Int {
        var count = Int(operand.value!)
        if (count == 0) {
            count = Int(cpu.readRegister(0) & UInt16(0x000f))
            if (count == 0) {
                count = 16
            }
        }
        return count
    }
    
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    //  0  0  0  0  0  0  1 OP OP OP OP  0  W  W  W  W
    // Immediate register:      0=LI, 1=AI, 2=ANDI, 3=ORI, 4=CI
    // Internal register store: 5=STWP, 6=STST
    // Internal register load:  7=LWPI, 8=LIMI
    // Other:                   12=RTWP
    // External (Invalid):      10=IDLE, 11=RSET, 13=CKON, 14=CKOF, 15=LREX
    // Invalid:                 9
    private func decodeFormat7or8Instruction() {
        let currentOpcode = words[0]
        let opcode: UInt16 = UInt16(currentOpcode & UInt16(0x01e0)) >> 5
        let register = UInt(currentOpcode & UInt16(0x000f))
        if (opcode <= 0x04 ) {
            // operand1=RegisterW, operand2=IMM
            operand1 = TMS9900Operand(mode: .register, register: register)
            let immediateValueAddress = cpu.pc
            operand2 = TMS9900Operand(mode: .immediate, address: immediateValueAddress, value: fetchImmediateValueFromPC())
            switch opcode {
            case 0x00:
                opcodeName = "LI"
                executor = { (model, instr) in
                    let value = instr.operand2!.value!
                    model.writeRegister(instr.operand1!.register!, value)
                    model.st.compareWordToZero(value)
                }
            case 0x01:
                opcodeName = "AI"
                executor = { (model, instr) in
                    let op1 = model.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let sum = op1.addingReportingOverflow(op2)
                    model.writeRegister(instr.operand1!.register!, sum.partialValue)
                    model.st.compareWordToZero(sum.partialValue)
                    model.st.setBit(TMS9900Status.C, sum.overflow)
                    // OV: If MSB(W) == MSB(IOP) and MSB(result) != MSB(W)
                    model.st.setBit(TMS9900Status.OV, (op1.msb() == op2.msb() && (op1.msb() != sum.partialValue.msb())))
                }
            case 0x02:
                opcodeName = "ANDI"
                executor = { (model, instr) in
                    let op1 = model.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let result = op1 & op2
                    model.writeRegister(instr.operand1!.register!, result)
                    model.st.compareWordToZero(result)
                }
            case 0x03:
                opcodeName = "ORI"
                executor = { (model, instr) in
                    let op1 = model.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let result = op1 | op2
                    model.writeRegister(instr.operand1!.register!, result)
                    model.st.compareWordToZero(result)
                }
            case 0x04:
                opcodeName = "CI"
                executor = { (model, instr) in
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
        else if (opcode <= 0x06) {
            // operand1=RegisterW
            operand1 = TMS9900Operand(mode: .register, register: register)
            if (opcode == 0x05) {
                opcodeName = "STWP"
                executor = { (model, instr) in
                    model.writeRegister(instr.operand1!.register!, model.wp)
                }
            }
            else { // opcode == 0x06
                opcodeName = "STST"
                executor = { (model, instr) in
                    model.writeRegister(instr.operand1!.register!, model.st.value)
                }
            }
        }
        else if (opcode <= 0x08) {
            // operand1=IMM
            let immediateValueAddress = cpu.pc
            operand1 = TMS9900Operand(mode: .immediate, address: immediateValueAddress, value: fetchImmediateValueFromPC())
            if (opcode == 0x07) {
                opcodeName = "LWPI"
                executor = { (model, instr) in
                    model.setWP(instr.operand1!.value!)
                }
            }
            else { // opcode == 0x08
                opcodeName = "LIMI"
                executor = { (model, instr) in
                    model.st.setInterruptMask(instr.operand1!.value!)
                }
            }
        }
        else if (opcode == 0x0a) {
            opcodeName = "IDLE"
        }
        else if (opcode == 0x0b) {
            opcodeName = "RSET"
        }
        else if (opcode == 0x0c) {
            opcodeName = "RTWP"
            executor = { (model, instr) in
                let newWP = model.readRegister(13)
                let newPC = model.readRegister(14)
                let newST = model.readRegister(15)
                model.setWP(newWP)
                model.setST(newST)
                model.setPC(newPC)
            }
        }
        else if (opcode == 0x0d) {
            opcodeName = "CKON"
        }
        else if (opcode == 0x0e) {
            opcodeName = "CKOF"
        }
        else if (opcode == 0x0f) {
            opcodeName = "LREX"
        }
    }
    
    // bits = least significant 6 bits
    // T T D D D D
    private func decodeOperand(bits: UInt16) -> TMS9900Operand {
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
    
    private func fetchImmediateValueFromPC() -> UInt16 {
        let value = cpu.fetchAtPC()
        words.append(value)
        return value
    }
}

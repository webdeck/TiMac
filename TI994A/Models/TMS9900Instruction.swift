//
//  TMS9900Instruction.swift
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
    var words: [UInt16] = []
    var opcode: UInt16 = UInt16(0x0000)
    var opcodeName: String?
    var cycles: Int = 0
    var isByte: Bool = false
    var operand1: TMS9900Operand?
    var operand2: TMS9900Operand?
    var st: TMS9900Status
    var executor: (TMS9900Instruction) -> Void = { _  in fatalError("TMS9900Instruction: Undefined instruction executor") }
    
    
    init(cpu: TMS9900CPU) {
        self.cpu = cpu
        self.address = cpu.pc
        self.st = TMS9900Status(bits: cpu.st.getRawBits())
        
        self.opcode = fetchAtPC()
        decode()
    }
    
    // Used for the X instruction
    private init(cpu: TMS9900CPU, address: UInt16, opcode: UInt16) {
        self.cpu = cpu
        self.address = address
        self.st = TMS9900Status(bits: cpu.st.getRawBits())

        self.opcode = opcode
        self.words.append(opcode)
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
        // print(">\(address.hex())   \(String(describing: self))")
        // let oldSTBits = st.getRawBits()
        executor(self)
        cpu.setST(st.getRawBits())
        // print("ST: before=\(oldSTBits.hex()) after=\(st.getRawBits().hex())")
    }
    
    
    private func decode() {
        let opcodeFirstNybble: UInt16 = opcode & UInt16(0xf000)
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
        else {
            let opcodeSecondNybble: UInt16 = opcode & UInt16(0x0f00)
            
            if (opcodeSecondNybble >= UInt16(0x0800)) {
                // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
                //  0  0  0  0  1  0 OP OP  C  C  C  C  W  W  W  W
                decodeFormat5Instruction()
            }
            else if (opcodeSecondNybble >= UInt16(0x0400)) {
                // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
                //  0  0  0  0  0  1 OP OP OP OP Ts Ts  S  S  S  S
                decodeFormat6Instruction()
            }
            else if (opcodeSecondNybble >= UInt16(0x0200)) {
                // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
                //  0  0  0  0  0  0  1 OP OP OP OP  0  W  W  W  W
                decodeFormat7or8Instruction()
            }
        }
    }
    
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    // OP OP OP  B Td Td  D  D  D  D Ts Ts  S  S  S  S
    private func decodeFormat1Instruction() {
        isByte = (opcode & UInt16(0x1000)) != 0
        operand1 = decodeOperand(bits: opcode & UInt16(0x003f))
        operand2 = decodeOperand(bits: (opcode >> 6) & UInt16(0x003f))
        
        if (isByte) {
            decodeFormat1ByteInstruction()
        } else {
            decodeFormat1WordInstruction()
        }
    }
    
    private func decodeFormat1ByteInstruction() {
        let op = (opcode & UInt16(0xe000)) >> 13
        
        switch op {
        case 0x02:
            opcodeName = "SZCB"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readByte(op1Address)
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let op2 = instr.readByte(op2Address)
                let result: UInt8 = ~op1 & op2
                instr.writeByte(op2Address, result)
                instr.st.compareByteToZero(result)
                instr.st.compareByteOddParity(result)
            }
        case 0x03:
            opcodeName = "SB"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readByte(op1Address)
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let op2 = instr.readByte(op2Address)
                let result = op2.subtractingReportingOverflow(op1)
                instr.writeByte(op2Address, result.partialValue)
                instr.st.compareByteToZero(result.partialValue)
                instr.st.compareByteOddParity(result.partialValue)
                instr.st.setBit(.C, result.overflow)
                // OV: If MSB(op1) != MSB(op2) and MSB(result) != MSB(op2)
                instr.st.setBit(.OV, (op1.msb() != op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x04:
            opcodeName = "CB"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readByte(op1Address)
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let op2 = instr.readByte(op2Address)
                instr.st.setBit(.L, (op1 > op2))
                instr.st.setBit(.A, (Int8(bitPattern: op1) > Int8(bitPattern: op2)))
                instr.st.setBit(.EQ, (op1 == op2))
                instr.st.compareByteOddParity(op1)
            }
        case 0x05:
            opcodeName = "AB"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readByte(op1Address)
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let op2 = instr.readByte(op2Address)
                let result = op2.addingReportingOverflow(op1)
                instr.writeByte(op2Address, result.partialValue)
                instr.st.compareByteToZero(result.partialValue)
                instr.st.compareByteOddParity(result.partialValue)
                instr.st.setBit(.C, result.overflow)
                // OV: If MSB(op1) == MSB(op2) and MSB(result) != MSB(op2)
                instr.st.setBit(.OV, (op1.msb() == op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x06:
            opcodeName = "MOVB"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readByte(op1Address)
                // op2 is explicitly fetched and not used by the TMS9900 according to the docs
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let _ = instr.readByte(op2Address)
                instr.writeByte(op2Address, op1)
                instr.st.compareByteToZero(op1)
                instr.st.compareByteOddParity(op1)
            }
        case 0x07:
            opcodeName = "SOCB"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readByte(op1Address)
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let op2 = instr.readByte(op2Address)
                let result: UInt8 = op1 | op2
                instr.writeByte(op2Address, result)
                instr.st.compareByteToZero(result)
                instr.st.compareByteOddParity(result)
            }
        default:
            fatalError("Not reached")
        }
    }
    
    private func decodeFormat1WordInstruction() {
        let op = (opcode & UInt16(0xe000)) >> 13
        
        switch op {
        case 0x02:
            opcodeName = "SZC"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let op2 = instr.readWord(op2Address)
                let result: UInt16 = ~op1 & op2
                instr.writeWord(op2Address, result)
                instr.st.compareWordToZero(result)
            }
        case 0x03:
            opcodeName = "S"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let op2 = instr.readWord(op2Address)
                let result = op2.subtractingReportingOverflow(op1)
                instr.writeWord(op2Address, result.partialValue)
                instr.st.compareWordToZero(result.partialValue)
                instr.st.setBit(.C, result.overflow)
                // OV: If MSB(op1) != MSB(op2) and MSB(result) != MSB(op2)
                instr.st.setBit(.OV, (op1.msb() != op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x04:
            opcodeName = "C"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let op2 = instr.readWord(op2Address)
                instr.st.setBit(.L, (op1 > op2))
                instr.st.setBit(.A, (Int16(bitPattern: op1) > Int16(bitPattern: op2)))
                instr.st.setBit(.EQ, (op1 == op2))
            }
        case 0x05:
            opcodeName = "A"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let op2 = instr.readWord(op2Address)
                let result = op2.addingReportingOverflow(op1)
                instr.writeWord(op2Address, result.partialValue)
                instr.st.compareWordToZero(result.partialValue)
                instr.st.setBit(.C, result.overflow)
                // OV: If MSB(op1) == MSB(op2) and MSB(result) != MSB(op2)
                instr.st.setBit(.OV, (op1.msb() == op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x06:
            opcodeName = "MOV"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                // op2 is explicitly fetched and not used by the TMS9900 according to the docs
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let _ = instr.readWord(op2Address)
                instr.writeWord(op2Address, op1)
                instr.st.compareWordToZero(op1)
            }
        case 0x07:
            opcodeName = "SOC"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let op2Address = instr.getEffectiveAddress(operand: instr.operand2!)
                let op2 = instr.readWord(op2Address)
                let result: UInt16 = op1 | op2
                instr.writeWord(op2Address, result)
                instr.st.compareWordToZero(result)
            }
        default:
            fatalError("Not reached")
        }
    }
    
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    //  0  0  0  1 OP OP OP OP <-signed displacement->
    private func decodeFormat2Instruction() {
        let op = (opcode & UInt16(0x0f00)) >> 8
        let offset = Int(opcode & UInt16(0x00ff))
        if (op <= 0x0c) {
            // Jump instructions
            var address: UInt16
            if (offset >= 0x0080) {
                address = getPC().subtractingReportingOverflow(UInt16(abs(offset - 0x0100) * 2)).partialValue
            } else {
                address = getPC().addingReportingOverflow(UInt16(offset * 2)).partialValue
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
        
        switch op {
        case 0x00:
            opcodeName = "JMP"
            executor = { instr in
                instr.setPC(instr.operand1!.address!)
            }
        case 0x01:
            opcodeName = "JLT"
            executor = { instr in
                if (!instr.st.testBit(.A) && !instr.st.testBit(.EQ)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x02:
            opcodeName = "JLE"
            executor = { instr in
                if (!instr.st.testBit(.L) || instr.st.testBit(.EQ)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x03:
            opcodeName = "JEQ"
            executor = { instr in
                if (instr.st.testBit(.EQ)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x04:
            opcodeName = "JHE"
            executor = { instr in
                if (instr.st.testBit(.L) || instr.st.testBit(.EQ)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x05:
            opcodeName = "JGT"
            executor = { instr in
                if (instr.st.testBit(.A)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x06:
            opcodeName = "JNE"
            executor = { instr in
                if (!instr.st.testBit(.EQ)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x07:
            opcodeName = "JNC"
            executor = { instr in
                if (!instr.st.testBit(.C)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x08:
            opcodeName = "JOC"
            executor = { instr in
                if (instr.st.testBit(.C)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x09:
            opcodeName = "JNO"
            executor = { instr in
                if (!instr.st.testBit(.OV)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x0a:
            opcodeName = "JL"
            executor = { instr in
                if (!instr.st.testBit(.L) && !instr.st.testBit(.EQ)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x0b:
            opcodeName = "JH"
            executor = { instr in
                if (instr.st.testBit(.L) && !instr.st.testBit(.EQ)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x0c:
            opcodeName = "JOP"
            executor = { instr in
                if (instr.st.testBit(.OP)) {
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x0d:
            opcodeName = "SBO"
            executor = { instr in
                var cruAddress: UInt16 = (instr.readRegister(12) >> 1) & UInt16(0x0fff)
                let cruOffset = instr.operand1!.offset!
                if (cruOffset >= 0) {
                    cruAddress = cruAddress.addingReportingOverflow(UInt16(cruOffset)).partialValue & UInt16(0x0fff)
                } else {
                    cruAddress = cruAddress.subtractingReportingOverflow(UInt16(-cruOffset)).partialValue & UInt16(0x0fff)
                }
                instr.writeCRUBit(cruAddress, true)
            }
        case 0x0e:
            opcodeName = "SBZ"
            executor = { instr in
                var cruAddress: UInt16 = (instr.readRegister(12) >> 1) & UInt16(0x0fff)
                let cruOffset = instr.operand1!.offset!
                if (cruOffset >= 0) {
                    cruAddress = cruAddress.addingReportingOverflow(UInt16(cruOffset)).partialValue & UInt16(0x0fff)
                } else {
                    cruAddress = cruAddress.subtractingReportingOverflow(UInt16(-cruOffset)).partialValue & UInt16(0x0fff)
                }
                instr.writeCRUBit(cruAddress, false)
            }
        case 0x0f:
            opcodeName = "TB"
            executor = { instr in
                var cruAddress: UInt16 = (instr.readRegister(12) >> 1) & UInt16(0x0fff)
                let cruOffset = instr.operand1!.offset!
                if (cruOffset >= 0) {
                    cruAddress = cruAddress.addingReportingOverflow(UInt16(cruOffset)).partialValue & UInt16(0x0fff)
                } else {
                    cruAddress = cruAddress.subtractingReportingOverflow(UInt16(-cruOffset)).partialValue & UInt16(0x0fff)
                }
                instr.st.setBit(.EQ, instr.readCRUBit(cruAddress))
            }
        default:
            fatalError("Not reached")
        }
    }
    
    
    //           00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    // Format 3:  0  0  1  0 OP OP  W  W  W  W Ts Ts  S  S  S  S
    // Format 4:  0  0  1  1  0 OP  C  C  C  C Ts Ts  S  S  S  S
    // Format 9:  0  0  1 OP  1 OP  D  D  D  D Ts Ts  S  S  S  S
    private func decodeFormat3or4or9Instruction() {
        let op = (opcode & UInt16(0x1c00)) >> 10
        let dest = UInt16((opcode & 0x03c0) >> 6)
        operand1 = decodeOperand(bits: opcode & UInt16(0x003f))
        if (op == 0x03) {
            // XOP (Format 9)
            operand2 = TMS9900Operand(mode: .xop, value: UInt16(dest))
        }
        else if (op == 0x04 || op == 0x05) {
            // Format 4
            let count: UInt16 = (dest > 0) ? dest : UInt16(16)
            operand2 = TMS9900Operand(mode: .cruBitCount, value: count)
            isByte = (count <= 8)
        } else {
            // Format 3 or 9
            operand2 = TMS9900Operand(mode: .register, register: UInt(dest))
        }
        
        switch op {
        case 0x00:
            opcodeName = "COC"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let op2 = instr.readRegister(instr.operand2!.register!)
                instr.st.setBit(.EQ, ((op1 & ~op2) == 0))
            }
        case 0x01:
            opcodeName = "CZC"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let op2 = instr.readRegister(instr.operand2!.register!)
                instr.st.setBit(.EQ, ((op1 & op2) == 0))
            }
        case 0x02:
            opcodeName = "XOR"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let op2 = instr.readRegister(instr.operand2!.register!)
                let result = UInt16(op1 ^ op2)
                instr.writeRegister(instr.operand2!.register!, result)
                instr.st.compareWordToZero(result)
            }
        case 0x03:
            opcodeName = "XOP"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let blwpAddress = instr.getEffectiveAddress(operand: instr.operand2!)
                instr.performBLWP(blwpAddress, xopArgumentAddress: op1Address)
            }
        case 0x04:
            opcodeName = "LDCR"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let count: UInt16 = instr.operand2!.value!
                let cruBaseAddress: UInt16 = (instr.readRegister(12) >> 1) & UInt16(0x0fff)
                if (instr.isByte) {
                    var op1 = instr.readByte(op1Address)
                    instr.st.compareByteToZero(op1)
                    instr.st.compareByteOddParity(op1)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        let bit: Bool = ((op1 & 0x01) != 0)
                        instr.writeCRUBit(cruAddress, bit)
                        op1 = UInt8(op1 >> 1)
                    }
                }
                else { // word
                    var op1 = instr.readWord(op1Address)
                    instr.st.compareWordToZero(op1)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        let bit: Bool = ((op1 & 0x0001) != 0)
                        instr.writeCRUBit(cruAddress, bit)
                        op1 = UInt16(op1 >> 1)
                    }
                }
            }
        case 0x05:
            opcodeName = "STCR"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let count: UInt16 = instr.operand2!.value!
                let cruBaseAddress: UInt16 = (instr.readRegister(12) >> 1) & UInt16(0x0fff)
                if (instr.isByte) {
                    var op1 = instr.readByte(op1Address)
                    var bitMask: UInt8 = UInt8(0x01)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        if (instr.readCRUBit(cruAddress)) {
                            op1 = op1 | bitMask
                        } else {
                            op1 = op1 & ~bitMask
                        }
                        bitMask = bitMask << 1
                    }
                    instr.writeByte(op1Address, op1)
                    instr.st.compareByteToZero(op1)
                    instr.st.compareByteOddParity(op1)
                }
                else { // word
                    var op1 = instr.readWord(op1Address)
                    var bitMask: UInt16 = UInt16(0x0001)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        if (instr.readCRUBit(cruAddress)) {
                            op1 = op1 | bitMask
                        } else {
                            op1 = op1 & ~bitMask
                        }
                        bitMask = bitMask << 1
                    }
                    instr.writeWord(op1Address, op1)
                    instr.st.compareWordToZero(op1)
                }
            }
        case 0x06:
            opcodeName = "MPY"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = UInt32(instr.readWord(op1Address))
                let register: UInt = instr.operand2!.register!
                let op2 = UInt32(instr.readRegister(register))
                let result: UInt32 = UInt32(op1 * op2)
                let resultHighWord: UInt16 = UInt16((result >> 16) & UInt32(0xffff))
                let resultLowWord: UInt16 = UInt16(result & UInt32(0xffff))
                instr.writeRegister(register, resultHighWord)
                instr.writeRegister(register + 1, resultLowWord)
            }
        case 0x07:
            opcodeName = "DIV"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = UInt32(instr.readWord(op1Address))
                let register: UInt = instr.operand2!.register!
                let op2HighWord = instr.readRegister(register)
                if (op1 > op2HighWord) {
                    let op2LowWord = instr.readRegister(register + 1)
                    let op2: UInt32 = (UInt32(op2HighWord) << 16) | UInt32(op2LowWord)
                    let quotient: UInt16 = UInt16(op2 / op1)
                    let remainder: UInt16 = UInt16(op2 % op1)
                    instr.writeRegister(register, quotient)
                    instr.writeRegister(register + 1, remainder)
                    instr.st.setBit(.OV, false)
                }
                else { // Overflow
                    instr.st.setBit(.OV, true)
                }
            }
        default:
            fatalError("Not reached")
        }
    }
    
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    //  0  0  0  0  1  0 OP OP  C  C  C  C  W  W  W  W
    private func decodeFormat5Instruction() {
        let op: UInt16 = UInt16((opcode & UInt16(0x0300)) >> 8)
        let count: Int = Int((opcode & UInt16(0x00f0)) >> 4)
        let register = UInt(opcode & UInt16(0x000f))
        operand1 = TMS9900Operand(mode: .register, register: register)
        operand2 = TMS9900Operand(mode: .shiftCount, value: UInt16(count))
        switch op {
        case 0x00:
            opcodeName = "SRA"
            executor = { instr in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = instr.readRegister(instr.operand1!.register!)
                let signBit: UInt16 = UInt16(value & UInt16(0x8000))
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = (value >> 1) | signBit
                }
                instr.writeRegister(instr.operand1!.register!, value)
                instr.st.compareWordToZero(value)
                instr.st.setBit(.C, carryBit)
            }
        case 0x01:
            opcodeName = "SRL"
            executor = { instr in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = instr.readRegister(instr.operand1!.register!)
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = value >> 1
                }
                instr.writeRegister(instr.operand1!.register!, value)
                instr.st.compareWordToZero(value)
                instr.st.setBit(.C, carryBit)
            }
        case 0x02:
            opcodeName = "SLA"
            executor = { instr in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = instr.readRegister(instr.operand1!.register!)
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
                instr.writeRegister(instr.operand1!.register!, value)
                instr.st.compareWordToZero(value)
                instr.st.setBit(.C, carryBit)
                instr.st.setBit(.OV, overflow)
            }
        case 0x03:
            opcodeName = "SRC"
            executor = { instr in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = instr.readRegister(instr.operand1!.register!)
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = (value >> 1)
                    if (carryBit) {
                        value = value | UInt16(0x8000)
                    }
                }
                instr.writeRegister(instr.operand1!.register!, value)
                instr.st.compareWordToZero(value)
                instr.st.setBit(.C, carryBit)
            }
        default:
            fatalError("Not reached")
        }
    }
    
    // Helper function - if shift count is 0, fetch R0 and use lowest 4 bits; if still 0, then set to 16
    private func getFormat5ShiftCount(operand: TMS9900Operand) -> Int {
        var count = Int(operand.value!)
        if (count == 0) {
            count = Int(readRegister(0) & UInt16(0x000f))
            if (count == 0) {
                count = 16
            }
        }
        return count
    }
    
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    //  0  0  0  0  0  1 OP OP OP OP Ts Ts  S  S  S  S
    private func decodeFormat6Instruction() {
        let op: UInt16 = UInt16((opcode & UInt16(0x03c0)) >> 6)
        operand1 = decodeOperand(bits: opcode & UInt16(0x003f))
        switch op {
        case 0x00:
            opcodeName = "BLWP"
            executor = { instr in
                instr.performBLWP(instr.getEffectiveAddress(operand: instr.operand1!))
            }
        case 0x01:
            opcodeName = "B"
            executor = { instr in
                instr.setPC(instr.getEffectiveAddress(operand: instr.operand1!))
            }
        case 0x02:
            opcodeName = "X"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let newInstruction = TMS9900Instruction(cpu: instr.cpu, address: op1Address, opcode: op1)
                newInstruction.execute()
            }
        case 0x03:
            opcodeName = "CLR"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                _ = instr.readWord(op1Address) // operand is fetched and not used
                instr.writeWord(op1Address, UInt16(0x0000))
            }
        case 0x04:
            opcodeName = "NEG"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let result = (~op1).addingReportingOverflow(UInt16(0x0001))
                instr.writeWord(op1Address, result.partialValue)
                instr.st.compareWordToZero(result.partialValue)
                instr.st.setBit(.C, result.overflow)
                instr.st.setBit(.OV, (op1 == UInt16(0x8000)))
            }
        case 0x05:
            opcodeName = "INV"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let result: UInt16 = ~op1
                instr.writeWord(op1Address, result)
                instr.st.compareWordToZero(result)
            }
        case 0x06:
            opcodeName = "INC"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let result = op1.addingReportingOverflow(UInt16(0x0001))
                instr.writeWord(op1Address, result.partialValue)
                instr.st.compareWordToZero(result.partialValue)
                instr.st.setBit(.C, result.overflow)
                instr.st.setBit(.OV, (!op1.msb() && result.partialValue.msb()))
            }
        case 0x07:
            opcodeName = "INCT"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let result = op1.addingReportingOverflow(UInt16(0x0002))
                instr.writeWord(op1Address, result.partialValue)
                instr.st.compareWordToZero(result.partialValue)
                instr.st.setBit(.C, result.overflow)
                instr.st.setBit(.OV, (!op1.msb() && result.partialValue.msb()))
            }
        case 0x08:
            opcodeName = "DEC"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let result = op1.subtractingReportingOverflow(UInt16(0x0001))
                instr.writeWord(op1Address, result.partialValue)
                instr.st.compareWordToZero(result.partialValue)
                instr.st.setBit(.C, result.overflow)
                instr.st.setBit(.OV, (op1.msb() && !result.partialValue.msb()))
            }
        case 0x09:
            opcodeName = "DECT"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let result = op1.subtractingReportingOverflow(UInt16(0x0002))
                instr.writeWord(op1Address, result.partialValue)
                instr.st.compareWordToZero(result.partialValue)
                instr.st.setBit(.C, result.overflow)
                instr.st.setBit(.OV, (op1.msb() && !result.partialValue.msb()))
            }
        case 0x0a:
            opcodeName = "BL"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                instr.writeRegister(11, instr.getPC())
                instr.setPC(op1Address)
            }
        case 0x0b:
            opcodeName = "SWPB"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                let result = op1.byteSwapped
                instr.writeWord(op1Address, result)
            }
        case 0x0c:
            opcodeName = "SETO"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                _ = instr.readWord(op1Address) // operand is fetched and not used
                instr.writeWord(op1Address, UInt16(0xffff))
            }
        case 0x0d:
            opcodeName = "ABS"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let op1 = instr.readWord(op1Address)
                if (op1.msb()) {
                    // Negative -> Positive - write and set status
                    let result = (~op1).addingReportingOverflow(UInt16(0x0001))
                    instr.writeWord(op1Address, result.partialValue)
                    instr.st.compareWordToZero(result.partialValue)
                    instr.st.setBit(.C, result.overflow)
                    instr.st.setBit(.OV, (op1 == UInt16(0x8000)))
                }
                else {
                    // Positive remains unchanged - no write, reset C and OV
                    instr.st.compareWordToZero(op1)
                    instr.st.setBit(.C, false)
                    instr.st.setBit(.OV, false)
                }
            }
        default:
            fatalError("Not reached")
        }
    }
    
    
    
    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    //  0  0  0  0  0  0  1 OP OP OP OP  0  W  W  W  W
    // Immediate register:      0=LI, 1=AI, 2=ANDI, 3=ORI, 4=CI
    // Internal register store: 5=STWP, 6=STST
    // Internal register load:  7=LWPI, 8=LIMI
    // Control:                 12=RTWP
    // External (Invalid):      10=IDLE, 11=RSET, 13=CKON, 14=CKOF, 15=LREX
    // Invalid:                 9
    private func decodeFormat7or8Instruction() {
        let op: UInt16 = UInt16(opcode & UInt16(0x01e0)) >> 5
        let register = UInt(opcode & UInt16(0x000f))
        if (op <= 0x04 ) {
            // operand1=RegisterW, operand2=IMM
            operand1 = TMS9900Operand(mode: .register, register: register)
            let immediateValueAddress = getPC()
            operand2 = TMS9900Operand(mode: .immediate, address: immediateValueAddress, value: fetchAtPC())
            switch op {
            case 0x00:
                opcodeName = "LI"
                executor = { instr in
                    let value = instr.operand2!.value!
                    instr.writeRegister(instr.operand1!.register!, value)
                    instr.st.compareWordToZero(value)
                }
            case 0x01:
                opcodeName = "AI"
                executor = { instr in
                    let op1 = instr.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let sum = op1.addingReportingOverflow(op2)
                    instr.writeRegister(instr.operand1!.register!, sum.partialValue)
                    instr.st.compareWordToZero(sum.partialValue)
                    instr.st.setBit(.C, sum.overflow)
                    // OV: If MSB(W) == MSB(IOP) and MSB(result) != MSB(W)
                    instr.st.setBit(.OV, (op1.msb() == op2.msb() && (op1.msb() != sum.partialValue.msb())))
                }
            case 0x02:
                opcodeName = "ANDI"
                executor = { instr in
                    let op1 = instr.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let result = op1 & op2
                    instr.writeRegister(instr.operand1!.register!, result)
                    instr.st.compareWordToZero(result)
                }
            case 0x03:
                opcodeName = "ORI"
                executor = { instr in
                    let op1 = instr.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let result = op1 | op2
                    instr.writeRegister(instr.operand1!.register!, result)
                    instr.st.compareWordToZero(result)
                }
            case 0x04:
                opcodeName = "CI"
                executor = { instr in
                    let op1 = instr.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    instr.st.setBit(.EQ, (op1 == op2))
                    instr.st.setBit(.L, (op1 > op2))
                    instr.st.setBit(.A, (Int16(bitPattern: op1) > Int16(bitPattern: op2)))
                }
            default:
                fatalError("Not reached")
            }
        }
        else if (op <= 0x06) {
            // operand1=RegisterW
            operand1 = TMS9900Operand(mode: .register, register: register)
            if (op == 0x05) {
                opcodeName = "STWP"
                executor = { instr in
                    instr.writeRegister(instr.operand1!.register!, instr.getWP())
                }
            }
            else { // opcode == 0x06
                opcodeName = "STST"
                executor = { instr in
                    instr.writeRegister(instr.operand1!.register!, instr.st.getRawBits())
                }
            }
        }
        else if (op <= 0x08) {
            // operand1=IMM
            let immediateValueAddress = getPC()
            operand1 = TMS9900Operand(mode: .immediate, address: immediateValueAddress, value: fetchAtPC())
            if (op == 0x07) {
                opcodeName = "LWPI"
                executor = { instr in
                    instr.setWP(instr.operand1!.value!)
                }
            }
            else { // opcode == 0x08
                opcodeName = "LIMI"
                executor = { instr in
                    instr.st.setInterruptMask(instr.operand1!.value!)
                }
            }
        }
        else if (op == 0x0a) {
            opcodeName = "IDLE"
        }
        else if (op == 0x0b) {
            opcodeName = "RSET"
        }
        else if (op == 0x0c) {
            opcodeName = "RTWP"
            executor = { instr in
                let newWP = instr.readRegister(13)
                let newPC = instr.readRegister(14)
                let newST = instr.readRegister(15)
                instr.setWP(newWP)
                instr.setPC(newPC)
                instr.st.setRawBits(newST)
            }
        }
        else if (op == 0x0d) {
            opcodeName = "CKON"
        }
        else if (op == 0x0e) {
            opcodeName = "CKOF"
        }
        else if (op == 0x0f) {
            opcodeName = "LREX"
        }
    }
    
    
    // bits = least significant 6 bits
    // T T D D D D
    // SIDE EFFECT: Will add to words array and move PC when needing additional instruction words
    private func decodeOperand(bits: UInt16) -> TMS9900Operand {
        let disp = UInt(bits & 0x000f)
        switch UInt16(bits & 0x0030) {
        case UInt16(0x0000):
            return TMS9900Operand(mode: .register, register: disp)
        case UInt16(0x0010):
            return TMS9900Operand(mode: .registerIndirect, register: disp)
        case UInt16(0x0020):
            let addr = fetchAtPC()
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
    
    
    // SIDE EFFECT: Auto-increment mode will increment the register
    private func getEffectiveAddress(operand: TMS9900Operand) -> UInt16 {
        switch operand.mode {
        case .register:
            return getWP().addingReportingOverflow(UInt16(operand.register! * 2)).partialValue
        case .registerIndirect:
            return readRegister(UInt(operand.register!))
        case .registerIndirectIncrement:
            let value = readRegister(UInt(operand.register!))
            let increment = isByte ? UInt16(1) : UInt16(2)
            writeRegister(UInt(operand.register!), value.addingReportingOverflow(increment).partialValue)
            return value
        case .direct:
            return operand.address!
        case .indexed:
            return operand.address!.addingReportingOverflow(readRegister(UInt(operand.register!))).partialValue
        case .immediate:
            return operand.address!
        case .pcRelative:
            return operand.address!
        case .cruRelative:
            let cruBase: UInt16 = (readRegister(12) >> 1) & UInt16(0x0fff)
            if (operand.offset! < 0) {
                return cruBase.subtractingReportingOverflow(UInt16(-operand.offset!)).partialValue
            } else {
                return cruBase.addingReportingOverflow(UInt16(operand.offset!)).partialValue
            }
        case .cruBitCount:
            fatalError("CRU Bit Count has no Effective Address")
        case .xop:
            let xopNumber = UInt16(operand.value!)
            return(UInt16(0x0040) + UInt16(xopNumber * 4))
        case .shiftCount:
            fatalError("Shift Count has no Effective Address")
        }
    }
    
    
    // All these CPU wrapped calls pass a reference to this instruction in order to update the number of cycles taken
    
    // SIDE EFFECT: Will add to words array and move PC forward
    private func fetchAtPC() -> UInt16 {
        let value = cpu.fetchAtPC(instruction: self)
        words.append(value)
        return value
    }
    
    private func getPC() -> UInt16 {
        return cpu.pc
    }
    
    private func setPC(_ addr: UInt16) {
        cpu.setPC(addr, instruction: self)
    }
    
    private func performBLWP(_ address: UInt16, xopArgumentAddress: UInt16? = nil) {
        cpu.performBLWP(address, xopArgumentAddress: xopArgumentAddress, instruction: self)
    }

    
    private func getWP() -> UInt16 {
        return cpu.wp
    }
    
    private func setWP(_ addr: UInt16) {
        cpu.setWP(addr, instruction: self)
    }
    
    
    private func readByte(_ addr: UInt16) -> UInt8 {
        return cpu.readByte(addr, instruction: self)
    }
    
    private func readWord(_ addr: UInt16) -> UInt16 {
        return cpu.readWord(addr, instruction: self)
    }
    
    private func writeByte(_ addr: UInt16, _ value: UInt8) {
        return cpu.writeByte(addr, value, instruction: self)
    }
    
    private func writeWord(_ addr: UInt16, _ value: UInt16) {
        return cpu.writeWord(addr, value, instruction: self)
    }
    
    
    private func readRegister(_ reg: UInt) -> UInt16 {
        return cpu.readRegister(reg, instruction: self)
    }
    
    private func writeRegister(_ reg: UInt, _ value: UInt16) {
        cpu.writeRegister(reg, value, instruction: self)
    }
    
    
    private func readCRUBit(_ cruAddress: UInt16) -> Bool {
        return cpu.readCRUBit(cruAddress, instruction: self)
    }
    
    func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        cpu.writeCRUBit(cruAddress, bit, instruction: self)
    }
}

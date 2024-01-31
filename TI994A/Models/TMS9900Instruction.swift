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
    
    // Used for the X instruction
    private init(cpu: TMS9900CPU, address: UInt16, opcode: UInt16) {
        self.cpu = cpu
        self.address = address
        self.words = [ opcode ]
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
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readByte(op1Address)
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let op2 = cpu.readByte(op2Address)
                let result: UInt8 = ~op1 & op2
                cpu.writeByte(op2Address, result)
                cpu.st.compareByteToZero(result)
                cpu.st.compareByteOddParity(result)
            }
        case 0x03:
            opcodeName = "SB"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readByte(op1Address)
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let op2 = cpu.readByte(op2Address)
                let result = op2.subtractingReportingOverflow(op1)
                cpu.writeByte(op2Address, result.partialValue)
                cpu.st.compareByteToZero(result.partialValue)
                cpu.st.compareByteOddParity(result.partialValue)
                cpu.st.setBit(.C, result.overflow)
                // OV: If MSB(op1) != MSB(op2) and MSB(result) != MSB(op2)
                cpu.st.setBit(.OV, (op1.msb() != op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x04:
            opcodeName = "CB"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readByte(op1Address)
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let op2 = cpu.readByte(op2Address)
                cpu.st.setBit(.L, (op1 > op2))
                cpu.st.setBit(.A, (Int8(bitPattern: op1) > Int8(bitPattern: op2)))
                cpu.st.setBit(.EQ, (op1 == op2))
                cpu.st.compareByteOddParity(op1)
            }
        case 0x05:
            opcodeName = "AB"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readByte(op1Address)
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let op2 = cpu.readByte(op2Address)
                let result = op2.addingReportingOverflow(op1)
                cpu.writeByte(op2Address, result.partialValue)
                cpu.st.compareByteToZero(result.partialValue)
                cpu.st.compareByteOddParity(result.partialValue)
                cpu.st.setBit(.C, result.overflow)
                // OV: If MSB(op1) == MSB(op2) and MSB(result) != MSB(op2)
                cpu.st.setBit(.OV, (op1.msb() == op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x06:
            opcodeName = "MOVB"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readByte(op1Address)
                // op2 is explicitly fetched and not used by the TMS9900 according to the docs
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let _ = cpu.readByte(op2Address)
                cpu.writeByte(op2Address, op1)
                cpu.st.compareByteToZero(op1)
                cpu.st.compareByteOddParity(op1)
            }
        case 0x07:
            opcodeName = "SOCB"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readByte(op1Address)
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let op2 = cpu.readByte(op2Address)
                let result: UInt8 = op1 | op2
                cpu.writeByte(op2Address, result)
                cpu.st.compareByteToZero(result)
                cpu.st.compareByteOddParity(result)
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
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let op2 = cpu.readWord(op2Address)
                let result: UInt16 = ~op1 & op2
                cpu.writeWord(op2Address, result)
                cpu.st.compareWordToZero(result)
            }
        case 0x03:
            opcodeName = "S"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let op2 = cpu.readWord(op2Address)
                let result = op2.subtractingReportingOverflow(op1)
                cpu.writeWord(op2Address, result.partialValue)
                cpu.st.compareWordToZero(result.partialValue)
                cpu.st.setBit(.C, result.overflow)
                // OV: If MSB(op1) != MSB(op2) and MSB(result) != MSB(op2)
                cpu.st.setBit(.OV, (op1.msb() != op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x04:
            opcodeName = "C"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let op2 = cpu.readWord(op2Address)
                cpu.st.setBit(.L, (op1 > op2))
                cpu.st.setBit(.A, (Int16(bitPattern: op1) > Int16(bitPattern: op2)))
                cpu.st.setBit(.EQ, (op1 == op2))
            }
        case 0x05:
            opcodeName = "A"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let op2 = cpu.readWord(op2Address)
                let result = op2.addingReportingOverflow(op1)
                cpu.writeWord(op2Address, result.partialValue)
                cpu.st.compareWordToZero(result.partialValue)
                cpu.st.setBit(.C, result.overflow)
                // OV: If MSB(op1) == MSB(op2) and MSB(result) != MSB(op2)
                cpu.st.setBit(.OV, (op1.msb() == op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x06:
            opcodeName = "MOV"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                // op2 is explicitly fetched and not used by the TMS9900 according to the docs
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let _ = cpu.readWord(op2Address)
                cpu.writeWord(op2Address, op1)
                cpu.st.compareWordToZero(op1)
            }
        case 0x07:
            opcodeName = "SOC"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let op2Address = cpu.getEffectiveAddress(operand: instr.operand2!)
                let op2 = cpu.readWord(op2Address)
                let result: UInt16 = op1 | op2
                cpu.writeWord(op2Address, result)
                cpu.st.compareWordToZero(result)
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
            executor = { (cpu, instr) in
                cpu.setPC(instr.operand1!.address!)
            }
        case 0x01:
            opcodeName = "JLT"
            executor = { (cpu, instr) in
                if (!cpu.st.testBit(.A) && !cpu.st.testBit(.EQ)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x02:
            opcodeName = "JLE"
            executor = { (cpu, instr) in
                if (!cpu.st.testBit(.L) || cpu.st.testBit(.EQ)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x03:
            opcodeName = "JEQ"
            executor = { (cpu, instr) in
                if (cpu.st.testBit(.EQ)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x04:
            opcodeName = "JHE"
            executor = { (cpu, instr) in
                if (cpu.st.testBit(.L) || cpu.st.testBit(.EQ)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x05:
            opcodeName = "JGT"
            executor = { (cpu, instr) in
                if (cpu.st.testBit(.A)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x06:
            opcodeName = "JNE"
            executor = { (cpu, instr) in
                if (!cpu.st.testBit(.EQ)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x07:
            opcodeName = "JNC"
            executor = { (cpu, instr) in
                if (!cpu.st.testBit(.C)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x08:
            opcodeName = "JOC"
            executor = { (cpu, instr) in
                if (cpu.st.testBit(.C)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x09:
            opcodeName = "JNO"
            executor = { (cpu, instr) in
                if (!cpu.st.testBit(.OV)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x0a:
            opcodeName = "JL"
            executor = { (cpu, instr) in
                if (!cpu.st.testBit(.L) && !cpu.st.testBit(.EQ)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x0b:
            opcodeName = "JH"
            executor = { (cpu, instr) in
                if (cpu.st.testBit(.L) && !cpu.st.testBit(.EQ)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x0c:
            opcodeName = "JOP"
            executor = { (cpu, instr) in
                if (cpu.st.testBit(.OP)) {
                    cpu.setPC(instr.operand1!.address!)
                }
            }
        case 0x0d:
            opcodeName = "SBO"
            executor = { (cpu, instr) in
                var cruAddress: UInt16 = (cpu.readRegister(12) >> 1) & UInt16(0x0fff)
                let cruOffset = instr.operand1!.offset!
                if (cruOffset >= 0) {
                    cruAddress = cruAddress.addingReportingOverflow(UInt16(cruOffset)).partialValue & UInt16(0x0fff)
                } else {
                    cruAddress = cruAddress.subtractingReportingOverflow(UInt16(-cruOffset)).partialValue & UInt16(0x0fff)
                }
                cpu.writeCRUBit(cruAddress, true)
            }
        case 0x0e:
            opcodeName = "SBZ"
            executor = { (cpu, instr) in
                var cruAddress: UInt16 = (cpu.readRegister(12) >> 1) & UInt16(0x0fff)
                let cruOffset = instr.operand1!.offset!
                if (cruOffset >= 0) {
                    cruAddress = cruAddress.addingReportingOverflow(UInt16(cruOffset)).partialValue & UInt16(0x0fff)
                } else {
                    cruAddress = cruAddress.subtractingReportingOverflow(UInt16(-cruOffset)).partialValue & UInt16(0x0fff)
                }
                cpu.writeCRUBit(cruAddress, false)
            }
        case 0x0f:
            opcodeName = "TB"
            executor = { (cpu, instr) in
                var cruAddress: UInt16 = (cpu.readRegister(12) >> 1) & UInt16(0x0fff)
                let cruOffset = instr.operand1!.offset!
                if (cruOffset >= 0) {
                    cruAddress = cruAddress.addingReportingOverflow(UInt16(cruOffset)).partialValue & UInt16(0x0fff)
                } else {
                    cruAddress = cruAddress.subtractingReportingOverflow(UInt16(-cruOffset)).partialValue & UInt16(0x0fff)
                }
                cpu.st.setBit(.EQ, cpu.readCRUBit(cruAddress))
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
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let op2 = cpu.readRegister(instr.operand2!.register!)
                cpu.st.setBit(.EQ, ((op1 & ~op2) == 0))
            }
        case 0x01:
            opcodeName = "CZC"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let op2 = cpu.readRegister(instr.operand2!.register!)
                cpu.st.setBit(.EQ, ((op1 & op2) == 0))
            }
        case 0x02:
            opcodeName = "XOR"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let op2 = cpu.readRegister(instr.operand2!.register!)
                let result = UInt16(op1 ^ op2)
                cpu.writeRegister(instr.operand2!.register!, result)
                cpu.st.compareWordToZero(result)
            }
        case 0x03:
            opcodeName = "XOP"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let blwpAddress = cpu.getEffectiveAddress(operand: instr.operand2!)
                cpu.performBLWP(blwpAddress, xopArgumentAddress: op1Address)
            }
        case 0x04:
            opcodeName = "LDCR"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let count: UInt16 = instr.operand2!.value!
                let cruBaseAddress: UInt16 = (cpu.readRegister(12) >> 1) & UInt16(0x0fff)
                if (instr.isByte) {
                    var op1 = cpu.readByte(op1Address)
                    cpu.st.compareByteToZero(op1)
                    cpu.st.compareByteOddParity(op1)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        let bit: Bool = ((op1 & 0x01) != 0)
                        cpu.writeCRUBit(cruAddress, bit)
                        op1 = UInt8(op1 >> 1)
                    }
                }
                else { // word
                    var op1 = cpu.readWord(op1Address)
                    cpu.st.compareWordToZero(op1)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        let bit: Bool = ((op1 & 0x0001) != 0)
                        cpu.writeCRUBit(cruAddress, bit)
                        op1 = UInt16(op1 >> 1)
                    }
                }
            }
        case 0x05:
            opcodeName = "STCR"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let count: UInt16 = instr.operand2!.value!
                let cruBaseAddress: UInt16 = (cpu.readRegister(12) >> 1) & UInt16(0x0fff)
                if (instr.isByte) {
                    var op1 = cpu.readByte(op1Address)
                    var bitMask: UInt8 = UInt8(0x01)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        if (cpu.readCRUBit(cruAddress)) {
                            op1 = op1 | bitMask
                        } else {
                            op1 = op1 & ~bitMask
                        }
                        bitMask = bitMask << 1
                    }
                    cpu.writeByte(op1Address, op1)
                    cpu.st.compareByteToZero(op1)
                    cpu.st.compareByteOddParity(op1)
                }
                else { // word
                    var op1 = cpu.readWord(op1Address)
                    var bitMask: UInt16 = UInt16(0x0001)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & UInt16(0x0fff)
                        if (cpu.readCRUBit(cruAddress)) {
                            op1 = op1 | bitMask
                        } else {
                            op1 = op1 & ~bitMask
                        }
                        bitMask = bitMask << 1
                    }
                    cpu.writeWord(op1Address, op1)
                    cpu.st.compareWordToZero(op1)
                }
            }
        case 0x06:
            opcodeName = "MPY"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = UInt32(cpu.readWord(op1Address))
                let register: UInt = instr.operand2!.register!
                let op2 = UInt32(cpu.readRegister(register))
                let result: UInt32 = UInt32(op1 * op2)
                let resultHighWord: UInt16 = UInt16((result >> 16) & UInt32(0xffff))
                let resultLowWord: UInt16 = UInt16(result & UInt32(0xffff))
                cpu.writeRegister(register, resultHighWord)
                cpu.writeRegister(register + 1, resultLowWord)
            }
        case 0x07:
            opcodeName = "DIV"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = UInt32(cpu.readWord(op1Address))
                let register: UInt = instr.operand2!.register!
                let op2HighWord = cpu.readRegister(register)
                if (op1 > op2HighWord) {
                    let op2LowWord = cpu.readRegister(register + 1)
                    let op2: UInt32 = (UInt32(op2HighWord) << 16) | UInt32(op2LowWord)
                    let quotient: UInt16 = UInt16(op2 / op1)
                    let remainder: UInt16 = UInt16(op2 % op1)
                    cpu.writeRegister(register, quotient)
                    cpu.writeRegister(register + 1, remainder)
                    cpu.st.setBit(.OV, false)
                }
                else { // Overflow
                    cpu.st.setBit(.OV, true)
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
            executor = { (cpu, instr) in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = cpu.readRegister(instr.operand1!.register!)
                let signBit: UInt16 = UInt16(value & UInt16(0x8000))
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = (value >> 1) | signBit
                }
                cpu.writeRegister(instr.operand1!.register!, value)
                cpu.st.compareWordToZero(value)
                cpu.st.setBit(.C, carryBit)
            }
        case 0x01:
            opcodeName = "SRL"
            executor = { (cpu, instr) in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = cpu.readRegister(instr.operand1!.register!)
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = value >> 1
                }
                cpu.writeRegister(instr.operand1!.register!, value)
                cpu.st.compareWordToZero(value)
                cpu.st.setBit(.C, carryBit)
            }
        case 0x02:
            opcodeName = "SLA"
            executor = { (cpu, instr) in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = cpu.readRegister(instr.operand1!.register!)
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
                cpu.writeRegister(instr.operand1!.register!, value)
                cpu.st.compareWordToZero(value)
                cpu.st.setBit(.C, carryBit)
                cpu.st.setBit(.OV, overflow)
            }
        case 0x03:
            opcodeName = "SRC"
            executor = { (cpu, instr) in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = cpu.readRegister(instr.operand1!.register!)
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = (value >> 1)
                    if (carryBit) {
                        value = value | UInt16(0x8000)
                    }
                }
                cpu.writeRegister(instr.operand1!.register!, value)
                cpu.st.compareWordToZero(value)
                cpu.st.setBit(.C, carryBit)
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
    //  0  0  0  0  0  1 OP OP OP OP Ts Ts  S  S  S  S
    private func decodeFormat6Instruction() {
        let currentOpcode = words[0]
        let opcode: UInt16 = UInt16((currentOpcode & UInt16(0x03c0)) >> 6)
        operand1 = decodeOperand(bits: currentOpcode & UInt16(0x003f))
        switch opcode {
        case 0x00:
            opcodeName = "BLWP"
            executor = { (cpu, instr) in
                cpu.performBLWP(cpu.getEffectiveAddress(operand: instr.operand1!))
            }
        case 0x01:
            opcodeName = "B"
            executor = { (cpu, instr) in
                cpu.setPC(cpu.getEffectiveAddress(operand: instr.operand1!))
            }
        case 0x02:
            opcodeName = "X"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let newInstruction = TMS9900Instruction(cpu: cpu, address: op1Address, opcode: op1)
                newInstruction.execute()
            }
        case 0x03:
            opcodeName = "CLR"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                _ = cpu.readWord(op1Address) // operand is fetched and not used
                cpu.writeWord(op1Address, UInt16(0x0000))
            }
        case 0x04:
            opcodeName = "NEG"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let result = (~op1).addingReportingOverflow(UInt16(0x0001))
                cpu.writeWord(op1Address, result.partialValue)
                cpu.st.compareWordToZero(result.partialValue)
                cpu.st.setBit(.C, result.overflow)
                cpu.st.setBit(.OV, (op1 == UInt16(0x8000)))
            }
        case 0x05:
            opcodeName = "INV"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let result: UInt16 = ~op1
                cpu.writeWord(op1Address, result)
                cpu.st.compareWordToZero(result)
            }
        case 0x06:
            opcodeName = "INC"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let result = op1.addingReportingOverflow(UInt16(0x0001))
                cpu.writeWord(op1Address, result.partialValue)
                cpu.st.compareWordToZero(result.partialValue)
                cpu.st.setBit(.C, result.overflow)
                cpu.st.setBit(.OV, (!op1.msb() && result.partialValue.msb()))
            }
        case 0x07:
            opcodeName = "INCT"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let result = op1.addingReportingOverflow(UInt16(0x0002))
                cpu.writeWord(op1Address, result.partialValue)
                cpu.st.compareWordToZero(result.partialValue)
                cpu.st.setBit(.C, result.overflow)
                cpu.st.setBit(.OV, (!op1.msb() && result.partialValue.msb()))
            }
        case 0x08:
            opcodeName = "DEC"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let result = op1.subtractingReportingOverflow(UInt16(0x0001))
                cpu.writeWord(op1Address, result.partialValue)
                cpu.st.compareWordToZero(result.partialValue)
                cpu.st.setBit(.C, result.overflow)
                cpu.st.setBit(.OV, (op1.msb() && !result.partialValue.msb()))
            }
        case 0x09:
            opcodeName = "DECT"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let result = op1.subtractingReportingOverflow(UInt16(0x0002))
                cpu.writeWord(op1Address, result.partialValue)
                cpu.st.compareWordToZero(result.partialValue)
                cpu.st.setBit(.C, result.overflow)
                cpu.st.setBit(.OV, (op1.msb() && !result.partialValue.msb()))
            }
        case 0x0a:
            opcodeName = "BL"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                cpu.writeRegister(11, cpu.pc)
                cpu.setPC(op1Address)
            }
        case 0x0b:
            opcodeName = "SWPB"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                let result = op1.byteSwapped
                cpu.writeWord(op1Address, result)
            }
        case 0x0c:
            opcodeName = "SETO"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                _ = cpu.readWord(op1Address) // operand is fetched and not used
                cpu.writeWord(op1Address, UInt16(0xffff))
            }
        case 0x0d:
            opcodeName = "ABS"
            executor = { (cpu, instr) in
                let op1Address = cpu.getEffectiveAddress(operand: instr.operand1!)
                let op1 = cpu.readWord(op1Address)
                if (op1.msb()) {
                    // Negative -> Positive - write and set status
                    let result = (~op1).addingReportingOverflow(UInt16(0x0001))
                    cpu.writeWord(op1Address, result.partialValue)
                    cpu.st.compareWordToZero(result.partialValue)
                    cpu.st.setBit(.C, result.overflow)
                    cpu.st.setBit(.OV, (op1 == UInt16(0x8000)))
                }
                else {
                    // Positive remains unchanged - no write, reset C and OV
                    cpu.st.compareWordToZero(op1)
                    cpu.st.setBit(.C, false)
                    cpu.st.setBit(.OV, false)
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
                executor = { (cpu, instr) in
                    let value = instr.operand2!.value!
                    cpu.writeRegister(instr.operand1!.register!, value)
                    cpu.st.compareWordToZero(value)
                }
            case 0x01:
                opcodeName = "AI"
                executor = { (cpu, instr) in
                    let op1 = cpu.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let sum = op1.addingReportingOverflow(op2)
                    cpu.writeRegister(instr.operand1!.register!, sum.partialValue)
                    cpu.st.compareWordToZero(sum.partialValue)
                    cpu.st.setBit(.C, sum.overflow)
                    // OV: If MSB(W) == MSB(IOP) and MSB(result) != MSB(W)
                    cpu.st.setBit(.OV, (op1.msb() == op2.msb() && (op1.msb() != sum.partialValue.msb())))
                }
            case 0x02:
                opcodeName = "ANDI"
                executor = { (cpu, instr) in
                    let op1 = cpu.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let result = op1 & op2
                    cpu.writeRegister(instr.operand1!.register!, result)
                    cpu.st.compareWordToZero(result)
                }
            case 0x03:
                opcodeName = "ORI"
                executor = { (cpu, instr) in
                    let op1 = cpu.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    let result = op1 | op2
                    cpu.writeRegister(instr.operand1!.register!, result)
                    cpu.st.compareWordToZero(result)
                }
            case 0x04:
                opcodeName = "CI"
                executor = { (cpu, instr) in
                    let op1 = cpu.readRegister(instr.operand1!.register!)
                    let op2 = instr.operand2!.value!
                    cpu.st.setBit(.EQ, (op1 == op2))
                    cpu.st.setBit(.L, (op1 > op2))
                    cpu.st.setBit(.A, (Int16(bitPattern: op1) > Int16(bitPattern: op2)))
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
                executor = { (cpu, instr) in
                    cpu.writeRegister(instr.operand1!.register!, cpu.wp)
                }
            }
            else { // opcode == 0x06
                opcodeName = "STST"
                executor = { (cpu, instr) in
                    cpu.writeRegister(instr.operand1!.register!, cpu.st.value)
                }
            }
        }
        else if (opcode <= 0x08) {
            // operand1=IMM
            let immediateValueAddress = cpu.pc
            operand1 = TMS9900Operand(mode: .immediate, address: immediateValueAddress, value: fetchImmediateValueFromPC())
            if (opcode == 0x07) {
                opcodeName = "LWPI"
                executor = { (cpu, instr) in
                    cpu.setWP(instr.operand1!.value!)
                }
            }
            else { // opcode == 0x08
                opcodeName = "LIMI"
                executor = { (cpu, instr) in
                    cpu.st.setInterruptMask(instr.operand1!.value!)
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
            executor = { (cpu, instr) in
                let newWP = cpu.readRegister(13)
                let newPC = cpu.readRegister(14)
                let newST = cpu.readRegister(15)
                cpu.setWP(newWP)
                cpu.setST(newST)
                cpu.setPC(newPC)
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

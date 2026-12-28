//
//  TMS9900Instruction.swift
//  TiMac
//
//  Created by Mike Riccio on 1/25/24.
//

import Foundation
import Logging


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

/// What running an instruction needs of a CPU: the computer's (`TMS9900CPU`), or the one inside a Hexbus drive (`DriveCPU`)
protocol InstructionCPU: AnyObject {
    var pc: UInt16 { get }
    var wp: UInt16 { get }
    var st: TMS9900Status { get }
    var tms9995: TMS9995? { get }
    /// Whether the debugger's breakpoints and logs follow this CPU
    var isDebugged: Bool { get }
    var debugInstructions: Bool { get }
    var returnTracker: ReturnTracker? { get }
    var isFetching: Bool { get set }

    func fetchAtPC(instruction: TMS9900Instruction?) -> UInt16
    func setPC(_ address: UInt16, instruction: TMS9900Instruction?)
    func setWP(_ address: UInt16, instruction: TMS9900Instruction?)
    func setST(_ bits: UInt16)
    func setIsIdling(_ isIdling: Bool)
    func readByte(_ address: UInt16, instruction: TMS9900Instruction?) -> UInt8
    func readWord(_ address: UInt16, instruction: TMS9900Instruction?) -> UInt16
    func writeByte(_ address: UInt16, _ value: UInt8, instruction: TMS9900Instruction?)
    func writeWord(_ address: UInt16, _ value: UInt16, instruction: TMS9900Instruction?)
    func readRegister(_ register: UInt, instruction: TMS9900Instruction?) -> UInt16
    func writeRegister(_ register: UInt, _ value: UInt16, instruction: TMS9900Instruction?)
    func readCRUBit(_ cruAddress: UInt16, instruction: TMS9900Instruction?) -> Bool
    func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool, instruction: TMS9900Instruction?)
    func performBLWP(_ address: UInt16, xopArgumentAddress: UInt16?, instruction: TMS9900Instruction?)
}

class TMS9900Operand: CustomStringConvertible, NSCopying {
    var mode: TMS9900AddressingMode
    var register: UInt?
    var address: UInt16?
    var value: UInt16?
    var offset: Int?
    var effectiveAddress: UInt16?
    var fetchedValue: UInt16?
    
    init(mode: TMS9900AddressingMode, register: UInt? = nil, address: UInt16? = nil, 
         value: UInt16? = nil, offset: Int? = nil, effectiveAddress: UInt16? = nil,
         fetchedValue: UInt16? = nil) {
        self.mode = mode
        self.register = register
        self.address = address
        self.value = value
        self.offset = offset
        self.effectiveAddress = effectiveAddress
        self.fetchedValue = fetchedValue
    }
    
    var description: String { description { _, _ in nil } }

    /// With names for addresses, as `TMS9900Disassembler` shows them
    func description(symbol: (UInt16, TMS9900Disassembler.OperandUse) -> String?) -> String {
        func name(_ value: UInt16, _ use: TMS9900Disassembler.OperandUse) -> String { symbol(value, use) ?? ">\(value.hex())" }
        switch mode {
        case .register:
            return "R\(register!)"
        case .registerIndirect:
            return "*R\(register!)"
        case .registerIndirectIncrement:
            return "*R\(register!)+"
        case .direct:
            return "@" + name(address!, .address)
        case .indexed:
            return "@\(name(address!, .number))(R\(register!))"
        case .immediate:
            return name(value!, .number)
        case .pcRelative:
            return name(address!, .address)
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
    
    var debugDescription: String {
        var s = "[\(description), mode=\(String(describing: mode))"
        if let addr = effectiveAddress {
            s = s + ", effectiveAddress=\(addr.hex())"
        }
        if let val = fetchedValue {
            s = s + ", fetchedValue=\(val.hex())"
        }
        return s + "]"
    }
    
    func copy(with zone: NSZone? = nil) -> Any {
        return TMS9900Operand(
            mode: mode,
            register: register,
            address: address,
            value: value,
            offset: offset,
            effectiveAddress: effectiveAddress,
            fetchedValue: fetchedValue)
    }
}


class TMS9900Instruction: CustomStringConvertible, NSCopying {
    var cpu: InstructionCPU
    var address: UInt16
    var words: [UInt16] = []
    var opcode: UInt16 = UInt16(0x0000)
    var opcodeName: String?
    var cycles: Int = 0
    var isByte: Bool = false
    var operand1: TMS9900Operand?
    var operand2: TMS9900Operand?
    var result: UInt16?
    /// Step Over: a data operand came from a word holding the BL's return address, so the result does too
    var readsReturnAddress = false
    var debugNotes: String = ""
    var stBefore: TMS9900Status
    var stAfter: TMS9900Status
    var decodeTime: dispatch_time_t = 0
    var executionTime: dispatch_time_t = 0
    var executor: (TMS9900Instruction) -> Void = { _  in fatalError("TMS9900Instruction: Undefined instruction executor") }
    
    static let logger = Logger(label: "ti-instructions")
    
    
    init(cpu: InstructionCPU) {
        let startDecode = DispatchTime.now().uptimeNanoseconds
        self.cpu = cpu
        self.address = cpu.pc
        self.stBefore = TMS9900Status(bits: cpu.st.getRawBits())
        self.stAfter = TMS9900Status(bits: cpu.st.getRawBits())
        
        self.opcode = fetchAtPC()
        decode()
        decodeTime = DispatchTime.now().uptimeNanoseconds - startDecode
    }
    
    // Only used for the X instruction
    private init(cpu: InstructionCPU, address: UInt16, opcode: UInt16) {
        let startDecode = DispatchTime.now().uptimeNanoseconds
        self.cpu = cpu
        self.address = address
        self.stBefore = TMS9900Status(bits: cpu.st.getRawBits())
        self.stAfter = TMS9900Status(bits: cpu.st.getRawBits())
        
        self.opcode = opcode
        self.words.append(opcode)
        decode()
        decodeTime = DispatchTime.now().uptimeNanoseconds - startDecode
    }
    
    // Only used for copying
    private init(instruction: TMS9900Instruction, with zone: NSZone? = nil) {
        self.cpu = instruction.cpu
        self.address = instruction.address
        self.words = instruction.words
        self.opcode = instruction.opcode
        self.opcodeName = instruction.opcodeName
        self.cycles = instruction.cycles
        self.isByte = instruction.isByte
        if let operand1 = instruction.operand1 {
            self.operand1 = operand1.copy(with: zone) as! TMS9900Operand?
        }
        if let operand2 = instruction.operand2 {
            self.operand2 = operand2.copy(with: zone) as! TMS9900Operand?
        }
        self.result = instruction.result
        self.stBefore = instruction.stBefore.copy(with: zone) as! TMS9900Status
        self.stAfter = instruction.stAfter.copy(with: zone) as! TMS9900Status
        self.decodeTime = instruction.decodeTime
        self.executionTime = instruction.executionTime
        self.executor = instruction.executor
    }
    
    
    var description: String { description { _, _ in nil } }

    /// With the loaded program's labels in place of addresses (docs/object-files.md)
    var symbolicDescription: String {
        let symbols = SymbolTable.current
        // Masks and an interrupt level, not addresses
        let hasNumber = ["ANDI", "ORI", "LIMI"].contains(opcodeName)
        return description { hasNumber ? nil : symbols.operand($0, $1, at: address) }
    }

    private func description(symbol: (UInt16, TMS9900Disassembler.OperandUse) -> String?) -> String {
        let opName = opcodeName ?? "DATA"
        var s = opName.padding(toLength: 5, withPad: " ", startingAt: 0)
        if let op1 = operand1 {
            s = s + op1.description(symbol: symbol)
            if let op2 = operand2 {
                s = s + "," + op2.description(symbol: symbol)
            }
        }
        else if let op2 = operand2 {
            s = s + op2.description(symbol: symbol)
        }
        if (opcodeName == nil) {
            if (words.count > 0) {
                s = s + ">" + words[0].hex()
            }
        }
        
        return s
    }
    
    var debugDescription: String {
        let cycleTime: dispatch_time_t = dispatch_time_t(cycles) * 333
        var s = ">\(address.hex())  \(wordsAsString.padding(toLength: 14, withPad: " ", startingAt: 0))  \(description.padding(toLength: 30, withPad: " ", startingAt: 0)) cycles=\(cycles), stBefore=\(stBefore.getRawBits().hex()), stAfter=\(stAfter.getRawBits().hex())"
        if let op1 = operand1 {
            s = s + ", op1=\(op1.debugDescription)"
        }
        if let op2 = operand2 {
            s = s + ", op2=\(op2.debugDescription)"
        }
        if let r = result {
            s = s + ", result=\(r.hex())"
        }
        if (debugNotes.count > 0) {
            s = s + ", \(debugNotes)"
        }
        return s + ", cycleTime=\(cycleTime), decodeTime=\(decodeTime), executionTime=\(executionTime)"
    }
    
    var wordsAsString: String {
        return words.map({"\($0.hex())"}).joined(separator: " ")
    }
    
    
    func copy(with zone: NSZone? = nil) -> Any {
        return TMS9900Instruction(instruction: self, with: zone)
    }
    
    
    func execute() {
        let startExecute = DispatchTime.now().uptimeNanoseconds
        executor(self)
        cpu.setST(stAfter.getRawBits())
        executionTime = DispatchTime.now().uptimeNanoseconds - startExecute

        if (cpu.debugInstructions) {
            // print(debugDescription)
            TMS9900Instruction.logger.info("\(self.debugDescription)")
        }
    }
    
    
    private func decode() {
        if (cpu.tms9995 != nil && decodeTMS9995Instruction()) { return }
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
            
            if (opcode >= UInt16(0x0c00) || (UInt16(0x0780)...UInt16(0x07ff)).contains(opcode)) {
                // Undefined, one word: don't decode (and fetch) operands
                invalidInstruction()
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
            else {
                invalidInstruction()
            }
        }
    }
    
    
    /// The four instructions the TMS9995 adds, and the opcodes it traps. Returns false for the rest.
    private func decodeTMS9995Instruction() -> Bool {
        guard TMS9995.isDefined(opcode) else {
            invalidInstruction()
            return true
        }
        switch opcode {
        case 0x0080...0x008f:
            opcodeName = "LST"
            operand1 = TMS9900Operand(mode: .register, register: UInt(opcode & 0x000f))
            executor = { instr in
                instr.stAfter.setRawBits(instr.readOperandWordValue(instr.operand1!))
            }
        case 0x0090...0x009f:
            opcodeName = "LWP"
            operand1 = TMS9900Operand(mode: .register, register: UInt(opcode & 0x000f))
            executor = { instr in
                instr.setWP(instr.readOperandWordValue(instr.operand1!))
            }
        case 0x01c0...0x01ff:
            opcodeName = "MPYS"
            operand1 = decodeOperand(bits: opcode & UInt16(0x003f))
            executor = { instr in
                let multiplier = Int32(Int16(bitPattern: instr.readOperandWordValue(instr.operand1!)))
                let product = multiplier * Int32(Int16(bitPattern: instr.readRegister(0)))
                instr.writeRegister(0, UInt16(truncatingIfNeeded: product >> 16))
                instr.cpu.tms9995?.prefetch(for: instr)
                instr.writeRegister(1, UInt16(truncatingIfNeeded: product))
                instr.compareSignedToZero(product)
            }
        case 0x0180...0x01bf:
            opcodeName = "DIVS"
            operand1 = decodeOperand(bits: opcode & UInt16(0x003f))
            executor = { instr in
                let divisor = Int32(Int16(bitPattern: instr.readOperandWordValue(instr.operand1!)))
                let dividend = Int32(bitPattern: UInt32(instr.readRegister(0)) << 16 | UInt32(instr.readRegister(1)))
                let (quotient, overflow) = dividend.dividedReportingOverflow(by: divisor)
                guard !overflow, let quotient = Int16(exactly: quotient) else {
                    instr.cpu.tms9995?.now += TMS9995.divideOverflowCycles(isSigned: true)
                    instr.stAfter.setBit(.OV, true)
                    return
                }
                let remainder = UInt16(truncatingIfNeeded: dividend % divisor)
                instr.cpu.tms9995?.now += TMS9995.divideCycles(remainder: remainder, isSigned: true)
                instr.writeRegister(0, UInt16(bitPattern: quotient))
                instr.cpu.tms9995?.prefetch(for: instr)
                instr.writeRegister(1, remainder)
                instr.compareSignedToZero(Int32(quotient))
                instr.stAfter.setBit(.OV, false)
            }
        default:
            return false
        }
        return true
    }

    private func compareSignedToZero(_ value: Int32) {
        stAfter.setBit(.L, value != 0)
        stAfter.setBit(.A, value > 0)
        stAfter.setBit(.EQ, value == 0)
    }


    // 00 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15
    // OP OP OP  B Td Td  D  D  D  D Ts Ts  S  S  S  S
    private func decodeFormat1Instruction() {
        isByte = (opcode & UInt16(0x1000)) != 0
        operand1 = decodeOperand(bits: opcode & UInt16(0x003f))
        operand2 = decodeOperand(bits: (opcode >> 6) & UInt16(0x003f))
        cycles += 14
        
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
                let op1 = instr.readOperandByteValue(instr.operand1!)
                let op2 = instr.readOperandByteValue(instr.operand2!)
                let result: UInt8 = ~op1 & op2
                instr.writeOperandByteResult(instr.operand2!, result)
                instr.stAfter.compareByteToZero(result)
                instr.stAfter.compareByteOddParity(result)
            }
        case 0x03:
            opcodeName = "SB"
            executor = { instr in
                let op1 = instr.readOperandByteValue(instr.operand1!)
                let op2 = instr.readOperandByteValue(instr.operand2!)
                let negop1 = (~op1).addingReportingOverflow(UInt8(0x01))
                let result = op2.addingReportingOverflow(negop1.partialValue)
                instr.writeOperandByteResult(instr.operand2!, result.partialValue)
                instr.stAfter.compareByteToZero(result.partialValue)
                instr.stAfter.compareByteOddParity(result.partialValue)
                instr.stAfter.setBit(.C, result.overflow || (op1 == UInt8(0x00)))
                // OV: If MSB(op1) != MSB(op2) and MSB(result) != MSB(op2)
                instr.stAfter.setBit(.OV, (op1.msb() != op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x04:
            opcodeName = "CB"
            executor = { instr in
                let op1 = instr.readOperandByteValue(instr.operand1!)
                let op2 = instr.readOperandByteValue(instr.operand2!)
                instr.stAfter.setBit(.L, (op1 > op2))
                instr.stAfter.setBit(.A, (Int8(bitPattern: op1) > Int8(bitPattern: op2)))
                instr.stAfter.setBit(.EQ, (op1 == op2))
                instr.stAfter.compareByteOddParity(op1)
            }
        case 0x05:
            opcodeName = "AB"
            executor = { instr in
                let op1 = instr.readOperandByteValue(instr.operand1!)
                let op2 = instr.readOperandByteValue(instr.operand2!)
                let result = op2.addingReportingOverflow(op1)
                instr.writeOperandByteResult(instr.operand2!, result.partialValue)
                instr.stAfter.compareByteToZero(result.partialValue)
                instr.stAfter.compareByteOddParity(result.partialValue)
                instr.stAfter.setBit(.C, result.overflow)
                // OV: If MSB(op1) == MSB(op2) and MSB(result) != MSB(op2)
                instr.stAfter.setBit(.OV, (op1.msb() == op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x06:
            opcodeName = "MOVB"
            executor = { instr in
                let op1 = instr.readOperandByteValue(instr.operand1!)
                // op2 is explicitly fetched and not used according to the TMS9900 docs
                instr.readUnusedOperand(instr.operand2!, byte: true)
                instr.writeOperandByteResult(instr.operand2!, op1)
                instr.stAfter.compareByteToZero(op1)
                instr.stAfter.compareByteOddParity(op1)
            }
        case 0x07:
            opcodeName = "SOCB"
            executor = { instr in
                let op1 = instr.readOperandByteValue(instr.operand1!)
                let op2 = instr.readOperandByteValue(instr.operand2!)
                let result: UInt8 = op1 | op2
                instr.writeOperandByteResult(instr.operand2!, result)
                instr.stAfter.compareByteToZero(result)
                instr.stAfter.compareByteOddParity(result)
            }
        default:
            invalidInstruction()
        }
    }
    
    private func decodeFormat1WordInstruction() {
        let op = (opcode & UInt16(0xe000)) >> 13
        
        switch op {
        case 0x02:
            opcodeName = "SZC"
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let op2 = instr.readOperandWordValue(instr.operand2!)
                let result: UInt16 = ~op1 & op2
                instr.writeOperandWordResult(instr.operand2!, result)
                instr.stAfter.compareWordToZero(result)
            }
        case 0x03:
            opcodeName = "S"
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let op2 = instr.readOperandWordValue(instr.operand2!)
                let negop1 = (~op1).addingReportingOverflow(UInt16(0x0001))
                let result = op2.addingReportingOverflow(negop1.partialValue)
                instr.writeOperandWordResult(instr.operand2!, result.partialValue)
                instr.stAfter.compareWordToZero(result.partialValue)
                instr.stAfter.setBit(.C, result.overflow || (op1 == UInt16(0x0000)))
                // OV: If MSB(op1) != MSB(op2) and MSB(result) != MSB(op2)
                instr.stAfter.setBit(.OV, (op1.msb() != op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x04:
            opcodeName = "C"
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let op2 = instr.readOperandWordValue(instr.operand2!)
                instr.stAfter.setBit(.L, (op1 > op2))
                instr.stAfter.setBit(.A, (Int16(bitPattern: op1) > Int16(bitPattern: op2)))
                instr.stAfter.setBit(.EQ, (op1 == op2))
            }
        case 0x05:
            opcodeName = "A"
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let op2 = instr.readOperandWordValue(instr.operand2!)
                let result = op2.addingReportingOverflow(op1)
                instr.writeOperandWordResult(instr.operand2!, result.partialValue)
                instr.stAfter.compareWordToZero(result.partialValue)
                instr.stAfter.setBit(.C, result.overflow)
                // OV: If MSB(op1) == MSB(op2) and MSB(result) != MSB(op2)
                instr.stAfter.setBit(.OV, (op1.msb() == op2.msb() && (result.partialValue.msb() != op2.msb())))
            }
        case 0x06:
            opcodeName = "MOV"
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                // op2 is explicitly fetched and not used according to the TMS9900 docs
                instr.readUnusedOperand(instr.operand2!)
                instr.writeOperandWordResult(instr.operand2!, op1)
                instr.stAfter.compareWordToZero(op1)
            }
        case 0x07:
            opcodeName = "SOC"
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let op2 = instr.readOperandWordValue(instr.operand2!)
                let result: UInt16 = op1 | op2
                instr.writeOperandWordResult(instr.operand2!, result)
                instr.stAfter.compareWordToZero(result)
            }
        default:
            invalidInstruction()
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
            cycles += 8 // add 2 if jump is taken
        }
        else {
            // CRU instructions
            var cruOffset: Int = offset
            if (cruOffset >= 0x0080) {
                // Convert to negative integer
                cruOffset = offset - 0x0100
            }
            operand1 = TMS9900Operand(mode: .cruRelative, offset: cruOffset)
            cycles += 12
        }
        
        switch op {
        case 0x00:
            opcodeName = "JMP"
            executor = { instr in
                instr.cycles += 2
                instr.setPC(instr.operand1!.address!)
            }
        case 0x01:
            opcodeName = "JLT"
            executor = { instr in
                if (!instr.stAfter.testBit(.A) && !instr.stAfter.testBit(.EQ)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x02:
            opcodeName = "JLE"
            executor = { instr in
                if (!instr.stAfter.testBit(.L) || instr.stAfter.testBit(.EQ)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x03:
            opcodeName = "JEQ"
            executor = { instr in
                if (instr.stAfter.testBit(.EQ)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x04:
            opcodeName = "JHE"
            executor = { instr in
                if (instr.stAfter.testBit(.L) || instr.stAfter.testBit(.EQ)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x05:
            opcodeName = "JGT"
            executor = { instr in
                if (instr.stAfter.testBit(.A)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x06:
            opcodeName = "JNE"
            executor = { instr in
                if (!instr.stAfter.testBit(.EQ)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x07:
            opcodeName = "JNC"
            executor = { instr in
                if (!instr.stAfter.testBit(.C)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x08:
            opcodeName = "JOC"
            executor = { instr in
                if (instr.stAfter.testBit(.C)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x09:
            opcodeName = "JNO"
            executor = { instr in
                if (!instr.stAfter.testBit(.OV)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x0a:
            opcodeName = "JL"
            executor = { instr in
                if (!instr.stAfter.testBit(.L) && !instr.stAfter.testBit(.EQ)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x0b:
            opcodeName = "JH"
            executor = { instr in
                if (instr.stAfter.testBit(.L) && !instr.stAfter.testBit(.EQ)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x0c:
            opcodeName = "JOP"
            executor = { instr in
                if (instr.stAfter.testBit(.OP)) {
                    instr.cycles += 2
                    instr.setPC(instr.operand1!.address!)
                }
            }
        case 0x0d:
            opcodeName = "SBO"
            executor = { instr in
                let cruAddress = instr.decodeFormat2InstructionCRUAddress()
                instr.writeCRUBit(cruAddress, true)
                instr.cruAccess(isWrite: true, cruAddress, 1, 1)
            }
        case 0x0e:
            opcodeName = "SBZ"
            executor = { instr in
                let cruAddress = instr.decodeFormat2InstructionCRUAddress()
                instr.writeCRUBit(cruAddress, false)
                instr.cruAccess(isWrite: true, cruAddress, 1, 0)
            }
        case 0x0f:
            opcodeName = "TB"
            executor = { instr in
                let cruAddress = instr.decodeFormat2InstructionCRUAddress()
                let bit = instr.readCRUBit(cruAddress)
                instr.stAfter.setBit(.EQ, bit)
                instr.cruAccess(isWrite: false, cruAddress, 1, bit ? 1 : 0)
            }
        default:
            invalidInstruction()
        }
    }
    
    /// CRU bit addresses have 12 bits on the TMS9900, 15 on the TMS9995.
    private var cruAddressMask: UInt16 { cpu.tms9995 == nil ? 0x0fff : 0x7fff }

    private func decodeFormat2InstructionCRUAddress() -> UInt16 {
        let cruAddress: UInt16 = (readRegister(12) >> 1) & cruAddressMask
        let cruOffset = operand1!.offset!
        var result: UInt16
        if (cruOffset >= 0) {
            result = cruAddress.addingReportingOverflow(UInt16(cruOffset)).partialValue & cruAddressMask
        } else {
            result = cruAddress.subtractingReportingOverflow(UInt16(-cruOffset)).partialValue & cruAddressMask
        }
        operand1!.effectiveAddress = result
        return result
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
            cycles += 36
        }
        else if (op == 0x04 || op == 0x05) {
            // Format 4
            let count: UInt16 = (dest > 0) ? dest : UInt16(16)
            operand2 = TMS9900Operand(mode: .cruBitCount, value: count)
            isByte = (count <= 8)
        } else {
            // Format 3 or 9
            operand2 = TMS9900Operand(mode: .register, register: UInt(dest))
            cycles += 14 // note: MPY and DIV will add more below
        }
        
        switch op {
        case 0x00:
            opcodeName = "COC"
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let op2 = instr.readOperandWordValue(instr.operand2!)
                instr.stAfter.setBit(.EQ, ((op1 & ~op2) == 0))
            }
        case 0x01:
            opcodeName = "CZC"
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let op2 = instr.readOperandWordValue(instr.operand2!)
                instr.stAfter.setBit(.EQ, ((op1 & op2) == 0))
            }
        case 0x02:
            opcodeName = "XOR"
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let op2 = instr.readOperandWordValue(instr.operand2!)
                let result = UInt16(op1 ^ op2)
                instr.writeOperandWordResult(instr.operand2!, result)
                instr.stAfter.compareWordToZero(result)
            }
        case 0x03:
            opcodeName = "XOP"
            executor = { instr in
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                let blwpAddress = instr.getEffectiveAddress(operand: instr.operand2!)
                instr.performBLWP(blwpAddress, xopArgumentAddress: op1Address)
                // Set after the old ST is saved; execute() writes stAfter to the CPU
                instr.stAfter.setBit(.X, true)
                if (instr.cpu.tms9995 != nil) {
                    // ST7-ST11 cleared
                    instr.stAfter.setRawBits(instr.stAfter.getRawBits() & 0xfe0f)
                }
            }
        case 0x04:
            opcodeName = "LDCR"
            let count = operand2!.value!
            cycles += 20 + (Int(count) * 2)
            executor = { instr in
                let count: UInt16 = instr.operand2!.value!
                let cruBaseAddress: UInt16 = (instr.readRegister(12) >> 1) & instr.cruAddressMask
                if (instr.isByte) {
                    var op1 = instr.readOperandByteValue(instr.operand1!)
                    instr.stAfter.compareByteToZero(op1)
                    instr.stAfter.compareByteOddParity(op1)
                    let bits = UInt16(op1)
                    defer { instr.cruAccess(isWrite: true, cruBaseAddress, count, bits) }
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & instr.cruAddressMask
                        let bit: Bool = ((op1 & 0x01) != 0)
                        instr.writeCRUBit(cruAddress, bit)
                        op1 = UInt8(op1 >> 1)
                    }
                }
                else { // word
                    var op1 = instr.readOperandWordValue(instr.operand1!)
                    instr.stAfter.compareWordToZero(op1)
                    let bits = op1
                    defer { instr.cruAccess(isWrite: true, cruBaseAddress, count, bits) }
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & instr.cruAddressMask
                        let bit: Bool = ((op1 & 0x0001) != 0)
                        instr.writeCRUBit(cruAddress, bit)
                        op1 = UInt16(op1 >> 1)
                    }
                }
            }
        case 0x05:
            opcodeName = "STCR"
            let count = operand2!.value!
            if (count < 8) {
                cycles += 42
            } else if (count == 8) {
                cycles += 44
            } else if (count < 16) {
                cycles += 58
            } else {
                cycles += 60
            }
            executor = { instr in
                instr.readUnusedOperand(instr.operand1!) // operand value is fetched and not used
                instr.cpu.tms9995?.spendRead(instr.operand1!.effectiveAddress!, isByte: instr.isByte)
                let count: UInt16 = instr.operand2!.value!
                let cruBaseAddress: UInt16 = (instr.readRegister(12) >> 1) & instr.cruAddressMask
                if (instr.isByte) {
                    var result = UInt8(0x00)
                    var bitMask: UInt8 = UInt8(0x01)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & instr.cruAddressMask
                        if (instr.readCRUBit(cruAddress)) {
                            result = result | bitMask
                        } else {
                            result = result & ~bitMask
                        }
                        bitMask = bitMask << 1
                    }
                    instr.cruAccess(isWrite: false, cruBaseAddress, count, UInt16(result))
                    instr.writeOperandByteResult(instr.operand1!, result)
                    instr.stAfter.compareByteToZero(result)
                    instr.stAfter.compareByteOddParity(result)
                }
                else { // word
                    var result = UInt16(0x0000)
                    var bitMask: UInt16 = UInt16(0x0001)
                    for index in 0..<count {
                        let cruAddress = cruBaseAddress.addingReportingOverflow(UInt16(index)).partialValue & instr.cruAddressMask
                        if (instr.readCRUBit(cruAddress)) {
                            result = result | bitMask
                        } else {
                            result = result & ~bitMask
                        }
                        bitMask = bitMask << 1
                    }
                    instr.cruAccess(isWrite: false, cruBaseAddress, count, result)
                    instr.writeOperandWordResult(instr.operand1!, result)
                    instr.stAfter.compareWordToZero(result)
                }
            }
        case 0x06:
            opcodeName = "MPY"
            cycles += (52 - 14)
            executor = { instr in
                let op1 = UInt32(instr.readOperandWordValue(instr.operand1!))
                let op2 = UInt32(instr.readOperandWordValue(instr.operand2!))
                let result: UInt32 = UInt32(op1 * op2)
                let resultHighWord: UInt16 = UInt16((result >> 16) & UInt32(0xffff))
                let resultLowWord: UInt16 = UInt16(result & UInt32(0xffff))
                let register: UInt = instr.operand2!.register!
                instr.writeRegister(register, resultHighWord)
                instr.cpu.tms9995?.prefetch(for: instr)
                instr.writeRegister(register + 1, resultLowWord)
                if (instr.cpu.debugInstructions) {
                    instr.debugNotes = "MPY: op1=\(op1) op2=\(op2) resultHighWord=\(resultHighWord.hex()) resultLowWord=\(resultLowWord.hex())"
                }
            }
        case 0x07:
            opcodeName = "DIV"
            executor = { instr in
                let op1 = UInt32(instr.readOperandWordValue(instr.operand1!))
                let op2HighWord = instr.readOperandWordValue(instr.operand2!)
                if (op1 > op2HighWord) {
                    let register: UInt = instr.operand2!.register!
                    let op2LowWord = instr.readRegister(register + 1)
                    let op2: UInt32 = (UInt32(op2HighWord) << 16) | UInt32(op2LowWord)
                    let quotient: UInt16 = UInt16(op2 / op1)
                    let remainder: UInt16 = UInt16(op2 % op1)
                    // 92 to 124 (data manual). That each 0 bit of the quotient takes 2 is inferred from one
                    // measurement on a console, 120 for a quotient of 3 (docs/interrupts.md)
                    instr.cycles += (124 - 2 * quotient.nonzeroBitCount) - 14
                    instr.cpu.tms9995?.now += TMS9995.divideCycles(remainder: remainder, isSigned: false)
                    instr.writeRegister(register, quotient)
                    instr.cpu.tms9995?.prefetch(for: instr)
                    instr.writeRegister(register + 1, remainder)
                    instr.stAfter.setBit(.OV, false)
                    if (instr.cpu.debugInstructions) {
                        instr.debugNotes = "DIV: op1=\(op1) op2=\(op2) op2HighWord=\(op2HighWord.hex()) op2LowWord=\(op2LowWord.hex()) quotient=\(quotient.hex()) remainder=\(remainder.hex())"
                    }
                }
                else { // Overflow
                    instr.cycles += (16 - 14)
                    instr.cpu.tms9995?.now += TMS9995.divideOverflowCycles(isSigned: false)
                    instr.stAfter.setBit(.OV, true)
                }
            }
        default:
            invalidInstruction()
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
        cycles += 12 // plus 8 if reading R0 and plus 2 * shift count

        switch op {
        case 0x00:
            opcodeName = "SRA"
            executor = { instr in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = instr.readOperandWordValue(instr.operand1!)
                let signBit: UInt16 = UInt16(value & UInt16(0x8000))
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = (value >> 1) | signBit
                }
                instr.writeOperandWordResult(instr.operand1!, value)
                instr.stAfter.compareWordToZero(value)
                instr.stAfter.setBit(.C, carryBit)
            }
        case 0x01:
            opcodeName = "SRL"
            executor = { instr in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = instr.readOperandWordValue(instr.operand1!)
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = value >> 1
                }
                instr.writeOperandWordResult(instr.operand1!, value)
                instr.stAfter.compareWordToZero(value)
                instr.stAfter.setBit(.C, carryBit)
            }
        case 0x02:
            opcodeName = "SLA"
            executor = { instr in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = instr.readOperandWordValue(instr.operand1!)
                let signBit = value.msb()
                var carryBit: Bool = false
                var overflow: Bool = false
                for _ in 0..<count {
                    carryBit = value.msb()
                    value = value << 1
                    if (value.msb() != signBit) {
                        overflow = true
                    }
                }
                instr.writeOperandWordResult(instr.operand1!, value)
                instr.stAfter.compareWordToZero(value)
                instr.stAfter.setBit(.C, carryBit)
                instr.stAfter.setBit(.OV, overflow)
            }
        case 0x03:
            opcodeName = "SRC"
            executor = { instr in
                let count = instr.getFormat5ShiftCount(operand: instr.operand2!)
                var value = instr.readOperandWordValue(instr.operand1!)
                var carryBit: Bool = false
                for _ in 0..<count {
                    carryBit = value.lsb()
                    value = (value >> 1)
                    if (carryBit) {
                        value = value | UInt16(0x8000)
                    }
                }
                instr.writeOperandWordResult(instr.operand1!, value)
                instr.stAfter.compareWordToZero(value)
                instr.stAfter.setBit(.C, carryBit)
            }
        default:
            invalidInstruction()
        }
    }
    
    // Helper function - if shift count is 0, fetch R0 and use lowest 4 bits; if still 0, then set to 16
    private func getFormat5ShiftCount(operand: TMS9900Operand) -> Int {
        var count = Int(operand.value!)
        let isFromR0 = (count == 0)
        if (count == 0) {
            cycles += 8
            count = Int(readRegister(0) & UInt16(0x000f))
            if (count == 0) {
                count = 16
            }
        }
        cycles += (2 * count)
        cpu.tms9995?.now += TMS9995.shiftCycles(count: count, isFromR0: isFromR0)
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
            cycles += 26
            executor = { instr in
                instr.performBLWP(instr.getEffectiveAddress(operand: instr.operand1!))
            }
        case 0x01:
            opcodeName = "B"
            cycles += 8
            executor = { instr in
                instr.readUnusedOperand(instr.operand1!) // operand value is fetched and not used
                instr.setPC(instr.getEffectiveAddress(operand: instr.operand1!))
            }
        case 0x02:
            opcodeName = "X"
            cycles += 4
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                instr.cpu.tms9995?.now += TMS9995.internalCycles(instr.opcode)
                let newInstruction = TMS9900Instruction(cpu: instr.cpu, address: instr.address, opcode: op1)
                newInstruction.execute()
                instr.cpu.tms9995?.prefetch(for: newInstruction)
                instr.cycles += newInstruction.cycles
                instr.stAfter = newInstruction.stAfter
                if (instr.cpu.debugInstructions) {
                    instr.debugNotes = "X: newInstruction=[\(newInstruction.debugDescription)]"
                }
            }
        case 0x03:
            opcodeName = "CLR"
            cycles += 10
            executor = { instr in
                instr.readUnusedOperand(instr.operand1!) // operand value is fetched and not used
                instr.writeOperandWordResult(instr.operand1!, UInt16(0x0000))
            }
        case 0x04:
            opcodeName = "NEG"
            cycles += 12
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let result = (~op1).addingReportingOverflow(UInt16(0x0001))
                instr.writeOperandWordResult(instr.operand1!, result.partialValue)
                instr.stAfter.compareWordToZero(result.partialValue)
                instr.stAfter.setBit(.C, result.overflow)
                instr.stAfter.setBit(.OV, (op1 == UInt16(0x8000)))
            }
        case 0x05:
            opcodeName = "INV"
            cycles += 10
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let result: UInt16 = ~op1
                instr.writeOperandWordResult(instr.operand1!, result)
                instr.stAfter.compareWordToZero(result)
            }
        case 0x06:
            opcodeName = "INC"
            cycles += 10
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let result = op1.addingReportingOverflow(UInt16(0x0001))
                instr.writeOperandWordResult(instr.operand1!, result.partialValue)
                instr.stAfter.compareWordToZero(result.partialValue)
                instr.stAfter.setBit(.C, (result.partialValue == UInt16(0x0000)))
                instr.stAfter.setBit(.OV, (!op1.msb() && result.partialValue.msb()))
            }
        case 0x07:
            opcodeName = "INCT"
            cycles += 10
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let result = op1.addingReportingOverflow(UInt16(0x0002))
                instr.writeOperandWordResult(instr.operand1!, result.partialValue)
                instr.stAfter.compareWordToZero(result.partialValue)
                instr.stAfter.setBit(.C, (result.partialValue <= UInt16(0x0001)))
                instr.stAfter.setBit(.OV, (!op1.msb() && result.partialValue.msb()))
            }
        case 0x08:
            opcodeName = "DEC"
            cycles += 10
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let result = op1.subtractingReportingOverflow(UInt16(0x0001))
                instr.writeOperandWordResult(instr.operand1!, result.partialValue)
                instr.stAfter.compareWordToZero(result.partialValue)
                instr.stAfter.setBit(.C, (result.partialValue != UInt16(0xffff)))
                instr.stAfter.setBit(.OV, (op1.msb() && !result.partialValue.msb()))
            }
        case 0x09:
            opcodeName = "DECT"
            cycles += 10
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let result = op1.subtractingReportingOverflow(UInt16(0x0002))
                instr.writeOperandWordResult(instr.operand1!, result.partialValue)
                instr.stAfter.compareWordToZero(result.partialValue)
                instr.stAfter.setBit(.C, (result.partialValue < UInt16(0xfffe)))
                instr.stAfter.setBit(.OV, (op1.msb() && !result.partialValue.msb()))
            }
        case 0x0a:
            opcodeName = "BL"
            cycles += 12
            executor = { instr in
                instr.readUnusedOperand(instr.operand1!) // operand value is fetched and not used
                let op1Address = instr.getEffectiveAddress(operand: instr.operand1!)
                instr.writeRegister(11, instr.getPC())
                instr.setPC(op1Address)
            }
        case 0x0b:
            opcodeName = "SWPB"
            cycles += 10
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                let result = op1.byteSwapped
                instr.writeOperandWordResult(instr.operand1!, result)
            }
        case 0x0c:
            opcodeName = "SETO"
            cycles += 10
            executor = { instr in
                instr.readUnusedOperand(instr.operand1!) // operand value is fetched and not used
                instr.writeOperandWordResult(instr.operand1!, UInt16(0xffff))
            }
        case 0x0d:
            opcodeName = "ABS"
            cycles += 12 // add 2 more if negative
            executor = { instr in
                let op1 = instr.readOperandWordValue(instr.operand1!)
                if (op1.msb()) {
                    // Negative -> Positive - write and set status
                    instr.cycles += 2
                    let result = (~op1).addingReportingOverflow(UInt16(0x0001))
                    instr.writeOperandWordResult(instr.operand1!, result.partialValue)
                    instr.stAfter.compareWordToZero(op1)
                    instr.stAfter.setBit(.C, result.overflow)
                    instr.stAfter.setBit(.OV, (op1 == UInt16(0x8000)))
                }
                else {
                    // Positive remains unchanged - no write, reset C and OV
                    if (instr.cpu.tms9995 != nil) { instr.writeOperandWordResult(instr.operand1!, op1) }  // but the TMS9995 writes it
                    instr.stAfter.compareWordToZero(op1)
                    instr.stAfter.setBit(.C, false)
                    instr.stAfter.setBit(.OV, false)
                }
            }
        default:
            invalidInstruction()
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
            cycles += 14
            
            switch op {
            case 0x00:
                opcodeName = "LI"
                cycles -= 2 // LI is 12, not 14
                executor = { instr in
                    let value = instr.operand2!.value!
                    instr.writeOperandWordResult(instr.operand1!, value)
                    instr.stAfter.compareWordToZero(value)
                }
            case 0x01:
                opcodeName = "AI"
                executor = { instr in
                    let op1 = instr.readOperandWordValue(instr.operand1!)
                    let op2 = instr.operand2!.value!
                    let sum = op1.addingReportingOverflow(op2)
                    instr.writeOperandWordResult(instr.operand1!, sum.partialValue)
                    instr.stAfter.compareWordToZero(sum.partialValue)
                    instr.stAfter.setBit(.C, sum.overflow)
                    // OV: If MSB(W) == MSB(IOP) and MSB(result) != MSB(W)
                    instr.stAfter.setBit(.OV, (op1.msb() == op2.msb() && (op1.msb() != sum.partialValue.msb())))
                }
            case 0x02:
                opcodeName = "ANDI"
                executor = { instr in
                    let op1 = instr.readOperandWordValue(instr.operand1!)
                    let op2 = instr.operand2!.value!
                    let result = op1 & op2
                    instr.writeOperandWordResult(instr.operand1!, result)
                    instr.stAfter.compareWordToZero(result)
                }
            case 0x03:
                opcodeName = "ORI"
                executor = { instr in
                    let op1 = instr.readOperandWordValue(instr.operand1!)
                    let op2 = instr.operand2!.value!
                    let result = op1 | op2
                    instr.writeOperandWordResult(instr.operand1!, result)
                    instr.stAfter.compareWordToZero(result)
                }
            case 0x04:
                opcodeName = "CI"
                executor = { instr in
                    let op1 = instr.readOperandWordValue(instr.operand1!)
                    let op2 = instr.operand2!.value!
                    instr.stAfter.setBit(.EQ, (op1 == op2))
                    instr.stAfter.setBit(.L, (op1 > op2))
                    instr.stAfter.setBit(.A, (Int16(bitPattern: op1) > Int16(bitPattern: op2)))
                }
            default:
                invalidInstruction()
            }
        }
        else if (op <= 0x06) {
            // operand1=RegisterW
            operand1 = TMS9900Operand(mode: .register, register: register)
            cycles += 8
            
            if (op == 0x05) {
                opcodeName = "STWP"
                executor = { instr in
                    instr.writeOperandWordResult(instr.operand1!, instr.getWP())
                }
            }
            else { // opcode == 0x06
                opcodeName = "STST"
                executor = { instr in
                    instr.writeOperandWordResult(instr.operand1!, instr.stAfter.getRawBits())
                }
            }
        }
        else if (op <= 0x08) {
            // operand1=IMM
            let immediateValueAddress = getPC()
            operand1 = TMS9900Operand(mode: .immediate, address: immediateValueAddress, value: fetchAtPC())
            
            if (op == 0x07) {
                opcodeName = "LWPI"
                cycles += 10
                executor = { instr in
                    instr.setWP(instr.operand1!.value!)
                }
            }
            else { // opcode == 0x08
                opcodeName = "LIMI"
                cycles += 16
                executor = { instr in
                    instr.stAfter.setInterruptMask(instr.operand1!.value!)
                }
            }
        }
        else if (op == 0x0a) {
            opcodeName = "IDLE"
            cycles += 12
            executor = { instr in
                if (instr.cpu.debugInstructions) {
                    TMS9900Instruction.logger.warning("IDLE instruction at 0x\(instr.address.hex())")
                }
                instr.cpu.setIsIdling(true)
            }
        }
        else if (op == 0x0b) {
            opcodeName = "RSET"
            cycles += 12
            executor = { instr in
                if (Breakpoints.shared.isArmed && instr.cpu.isDebugged) {
                    Breakpoints.shared.unsupportedInstruction()
                }
                // The CPU clears its mask itself (MAME's TMS9900 doesn't); the console ignores the signal it sends out
                instr.stAfter.setInterruptMask(0)
                if (instr.cpu.debugInstructions) {
                    TMS9900Instruction.logger.warning("RSET instruction clears only the interrupt mask at 0x\(instr.address.hex())")
                }
            }
        }
        else if (op == 0x0c) {
            opcodeName = "RTWP"
            cycles += 14
            executor = { instr in
                let newWP = instr.readRegister(13)
                let newPC = instr.readRegister(14)
                let newST = instr.readRegister(15)
                instr.setWP(newWP)
                instr.setPC(newPC)
                instr.stAfter.setRawBits(newST)
            }
        }
        else if (op == 0x0d) {
            opcodeName = "CKON"
            cycles += 12
            executor = { instr in
                if (Breakpoints.shared.isArmed && instr.cpu.isDebugged) {
                    Breakpoints.shared.unsupportedInstruction()
                }
                if (instr.cpu.debugInstructions) {
                    TMS9900Instruction.logger.warning("Ignoring illegal CKON instruction at 0x\(instr.address.hex())")
                }
            }
        }
        else if (op == 0x0e) {
            opcodeName = "CKOF"
            cycles += 12
            executor = { instr in
                if (Breakpoints.shared.isArmed && instr.cpu.isDebugged) {
                    Breakpoints.shared.unsupportedInstruction()
                }
                if (instr.cpu.debugInstructions) {
                    TMS9900Instruction.logger.warning("Ignoring illegal CKOF instruction at 0x\(instr.address.hex())")
                }
            }
        }
        else if (op == 0x0f) {
            opcodeName = "LREX"
            cycles += 12
            executor = { instr in
                if (Breakpoints.shared.isArmed && instr.cpu.isDebugged) {
                    Breakpoints.shared.unsupportedInstruction()
                }
                if (instr.cpu.debugInstructions) {
                    TMS9900Instruction.logger.warning("Ignoring illegal LREX instruction at 0x\(instr.address.hex())")
                }
            }
        }
        else {
            invalidInstruction()
        }
    }
    
    
    private func invalidInstruction() {
        cycles += 6
        if DebugOpcodes.shared.isOn, let cpu = cpu as? TMS9900CPU, let name = DebugOpcodes.name(opcode) {
            opcodeName = name
            executor = { instr in DebugOpcodes.shared.execute(instr.opcode, at: instr.address, cpu: cpu) }
            return
        }
        executor = { instr in
            instr.cpu.tms9995?.trapUndefinedOpcode()
            if (Breakpoints.shared.isArmed && instr.cpu.isDebugged) {
                Breakpoints.shared.invalidInstruction()
            }
            if (instr.cpu.debugInstructions) {
                TMS9900Instruction.logger.warning("Ignoring invalid instruction at 0x\(instr.address.hex()): \(instr.description)")
            }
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
    
    
    // SIDE EFFECT: Auto-increment mode will increment the register the first time this is called for an operand
    private func readOperandWordValue(_ operand: TMS9900Operand) -> UInt16 {
        let addr = getEffectiveAddress(operand: operand)
        if let tracker = cpu.returnTracker, !cpu.isFetching, tracker.isMarked(addr) {
            readsReturnAddress = true
        }
        let value: UInt16 = readWord(addr)
        operand.fetchedValue = value
        return value
    }
    
    /// The TMS9900 reads this operand but doesn't use the value (a MOV's destination, a branch
    /// target). Breakpoints don't count it as a data read.
    private func readUnusedOperand(_ operand: TMS9900Operand, byte: Bool = false) {
        if (cpu.tms9995 != nil) {
            // The TMS9995 doesn't: it only works out the address
            _ = getEffectiveAddress(operand: operand)
            return
        }
        cpu.isFetching = true
        if (byte) {
            _ = readOperandByteValue(operand)
        } else {
            _ = readOperandWordValue(operand)
        }
        cpu.isFetching = false
    }

    // SIDE EFFECT: Auto-increment mode will increment the register the first time this is called for an operand
    private func readOperandByteValue(_ operand: TMS9900Operand) -> UInt8 {
        let addr = getEffectiveAddress(operand: operand)
        let value: UInt8 = readByte(addr)
        operand.fetchedValue = UInt16(value)
        return value
    }
    
    private func writeOperandWordResult(_ operand: TMS9900Operand, _ value: UInt16) {
        let addr = getEffectiveAddress(operand: operand)
        cpu.tms9995?.prefetch(for: self)
        writeWord(addr, value)  // unmarks
        if (readsReturnAddress) {
            cpu.returnTracker?.mark(addr)
        }
        result = value
    }

    private func writeOperandByteResult(_ operand: TMS9900Operand, _ value: UInt8) {
        let addr = getEffectiveAddress(operand: operand)
        cpu.tms9995?.prefetch(for: self)
        writeByte(addr, value)
        result = UInt16(value)
    }

    // SIDE EFFECT: Auto-increment mode will increment the register the first time this is called for an operand
    private func getEffectiveAddress(operand: TMS9900Operand) -> UInt16 {
        if (operand.effectiveAddress != nil) {
            return operand.effectiveAddress!
        }
        
        switch operand.mode {
        case .register:
            operand.effectiveAddress = getWP().addingReportingOverflow(UInt16(operand.register! * 2)).partialValue
        case .registerIndirect:
            operand.effectiveAddress = readRegister(UInt(operand.register!))
            cycles += 4
        case .registerIndirectIncrement:
            let value = readRegister(UInt(operand.register!))
            let increment = isByte ? UInt16(1) : UInt16(2)
            // Step Over: *R11+ (reading DATA after a BL) still leaves R11 holding the return address
            let registerAddress = getWP() &+ UInt16(operand.register! * 2)
            let isMarked = cpu.returnTracker?.isMarked(registerAddress) ?? false
            writeRegister(UInt(operand.register!), value.addingReportingOverflow(increment).partialValue)
            if (isMarked) {
                cpu.returnTracker?.mark(registerAddress)
            }
            operand.effectiveAddress = value
            cpu.tms9995?.now += 1
            cycles += isByte ? 6 : 8
        case .direct:
            operand.effectiveAddress = operand.address!
            cycles += 8
        case .indexed:
            operand.effectiveAddress = operand.address!.addingReportingOverflow(readRegister(UInt(operand.register!))).partialValue
            cpu.tms9995?.now += 1
            cycles += 8
        case .immediate:
            operand.effectiveAddress = operand.address!
        case .pcRelative:
            operand.effectiveAddress = operand.address!
        case .cruRelative:
            let cruBase: UInt16 = (readRegister(12) >> 1) & cruAddressMask
            if (operand.offset! < 0) {
                operand.effectiveAddress = cruBase.subtractingReportingOverflow(UInt16(-operand.offset!)).partialValue
            } else {
                operand.effectiveAddress = cruBase.addingReportingOverflow(UInt16(operand.offset!)).partialValue
            }
        case .cruBitCount:
            fatalError("CRU Bit Count has no Effective Address")
        case .xop:
            let xopNumber = UInt16(operand.value!)
            operand.effectiveAddress = (UInt16(0x0040) + UInt16(xopNumber * 4))
        case .shiftCount:
            fatalError("Shift Count has no Effective Address")
        }
        
        return operand.effectiveAddress!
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

    /// CRU breakpoints and the CRU Explorer's log see a whole instruction's transfer, not each bit.
    func cruAccess(isWrite: Bool, _ cruAddress: UInt16, _ count: UInt16, _ bits: UInt16) {
        if (CRULog.shared.isRecording && cpu.isDebugged) {
            CRULog.shared.record(pc: address, opcode: opcodeName ?? "", isWrite: isWrite,
                                 bitAddress: cruAddress, count: count, bits: bits)
        }
        if (Breakpoints.shared.isArmed && cpu.isDebugged) {
            Breakpoints.shared.cruTransfer(isWrite: isWrite, bitAddress: cruAddress, count: Int(count), bits: bits)
        }
    }
}

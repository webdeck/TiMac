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
        
    
    static let OddParityLookupTable: [Bool] = [
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false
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
        setBit(TMS9900Status.A, ((word != 0) && !word.msb()))
    }
    
    func compareByteToZero(_ byte: UInt8) {
        setBit(TMS9900Status.EQ, (byte == 0))
        setBit(TMS9900Status.L, (byte != 0))
        setBit(TMS9900Status.A, ((byte != 0) && !byte.msb()))
    }
    
    func compareOddParity(_ byte: UInt8) {
        setBit(TMS9900Status.OP, TMS9900Status.OddParityLookupTable[Int(byte)])
    }
}


class TMS9900CPU: ObservableObject {
    static let shared = TMS9900CPU(MemoryModel.shared)
    
    @Published private(set) var isRunning: Bool = false
    
    @Published private(set) var pc: UInt16 = 0
    @Published private(set) var wp: UInt16 = 0
    @Published private(set) var st: TMS9900Status = TMS9900Status()
    
    @Published private(set) var instrPC: UInt16 = 0
    @Published private(set) var currentInstruction: TMS9900Instruction?
    
    private var memory: MemoryModel
    private var resetPending: Bool = false
    private var loadInterruptPending: Bool = false
    private var interruptPending: Bool = false
    
    
    private init(_ memory: MemoryModel) {
        self.memory = memory
    }
    
    
    func step() {
        if (!isRunning) {
            currentInstruction!.execute()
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
        currentInstruction = TMS9900Instruction(cpu: self)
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
            let increment = currentInstruction!.isByte ? UInt16(1) : UInt16(2)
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
        let r = UInt16(reg)
        memory.writeWord(wp.addingReportingOverflow(r * 2).partialValue, value)
    }
    
    
    func readCRUBit(_ cruAddress: UInt16) -> Bool {
        // TODO: implement readCRUBit
        // let cruAddr = UInt16(cruAddress & UInt16(0x0fff))
        fatalError("readCRUBit not implemented")
    }
    
    func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        // TODO: implement writeCRUBit
        // let cruAddr = UInt16(cruAddress & UInt16(0x0fff))
        fatalError("writeCRUBit not implemented")
    }
    

    func performBLWP(_ address: UInt16, xopArgumentAddress: UInt16? = nil) {
        let addr: UInt16 = address & UInt16(0xfffe)
        let oldWP = wp
        setWP(readWord(addr))
        writeRegister(15, st.value)
        writeRegister(14, pc)
        writeRegister(13, oldWP)
        
        if let xopArgumentAddress: UInt16 = xopArgumentAddress {
            writeRegister(11, xopArgumentAddress)
            st.setBits(TMS9900Status.X)
        }

        setPC(readWord(addr.addingReportingOverflow(2).partialValue))
    }
}

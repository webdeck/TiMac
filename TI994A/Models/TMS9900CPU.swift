//
//  TMS9900CPU.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import Foundation

enum TMS9900StatusBit: UInt16 {
    case L =    0x8000  // Logical Greater Than
    case A =    0x4000  // Arithmetic Greater Than
    case EQ =   0x2000  // Equal
    case C =    0x1000  // Carry
    case OV =   0x0800  // Overflow
    case OP =   0x0400  // Odd Parity
    case X =    0x0200  // Extended Operation
    case RES =  0x01f0  // Reserved
    case INT =  0x000f  // Interrupt Mask
}


class TMS9900Status : ObservableObject {
    @Published var value: UInt16 = 0

    private static let OddParityLookupTable: [Bool] = [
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
    

    func testBit(_ bit: TMS9900StatusBit) -> Bool {
        return ((value & bit.rawValue) != 0)
    }
    
    func setBit(_ bit: TMS9900StatusBit, _ bool: Bool) {
        if (bool) {
            value = value | bit.rawValue
        } else {
            value = value & ~(bit.rawValue)
        }
    }
    
    
    func setInterruptMask(_ mask: UInt16) {
        value = (value & UInt16(0xfff0)) | UInt16(mask & TMS9900StatusBit.INT.rawValue)
    }
    
    func compareWordToZero(_ word: UInt16) {
        setBit(.EQ, (word == 0))
        setBit(.L, (word != 0))
        setBit(.A, ((word != 0) && !word.msb()))
    }
    
    func compareByteToZero(_ byte: UInt8) {
        setBit(.EQ, (byte == 0))
        setBit(.L, (byte != 0))
        setBit(.A, ((byte != 0) && !byte.msb()))
    }
    
    func compareByteOddParity(_ byte: UInt8) {
        setBit(.OP, TMS9900Status.OddParityLookupTable[Int(byte)])
    }
    
    
    func setRawBits(_ bits: UInt16) {
        value = value | bits
    }
    
    func resetRawBits(_ bits: UInt16) {
        value = value & ~bits
    }
    
    func testRawBits(_ bits: UInt16) -> Bool {
        return ((value & bits) != 0)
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
    
    @Published private(set) var memory: MemoryModel
    
    private var resetPending: Bool = false
    private var loadInterruptPending: Bool = false
    private var interruptPending: Bool = false
    private var stopRunning: Bool = false
    
    
    private init(_ memory: MemoryModel) {
        self.memory = memory
    }
    
    
    func pause() {
        if (isRunning) {
            stopRunning = true
        }
    }
    
    func resume() {
        if (!isRunning && currentInstruction != nil) {
            stopRunning = false
            
            DispatchQueue.global(qos: .background).async {
                self.isRunning = true
                
                while (!self.stopRunning) {
                    DispatchQueue.main.async {
                        self.currentInstruction!.execute()
                        self.decodeInstruction()
                    }
                }
                
                self.isRunning = false
            }
        }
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
        print("readCRUBit not implemented addr=\(cruAddress)")
        return false
    }
    
    func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        // TODO: implement writeCRUBit
        // let cruAddr = UInt16(cruAddress & UInt16(0x0fff))
        print("writeCRUBit not implemented addr=\(cruAddress) bit=\(bit)")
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
            st.setBit(.X, true)
        }

        setPC(readWord(addr.addingReportingOverflow(2).partialValue))
    }
}

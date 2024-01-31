//
//  TMS9900CPU.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import Foundation


class TMS9900CPU: ObservableObject {
    static let shared = TMS9900CPU(MemoryModel.shared)
    
    @Published private(set) var isRunning: Bool = false
    
    @Published var pc: UInt16 = 0
    @Published var wp: UInt16 = 0
    @Published var st: TMS9900Status = TMS9900Status()
    
    @Published var instrPC: UInt16 = 0  // same as currentInstruction.address, but enables easy TextField binding...
    @Published private(set) var currentInstruction: TMS9900Instruction?
    
    @Published var memory: MemoryModel
    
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
            isRunning = true

            DispatchQueue.global(qos: .background).async {
                while (!self.stopRunning) {
                    DispatchQueue.main.async {
                        self.currentInstruction!.execute()
                        self.decodeInstruction()
                    }
                }
                
                DispatchQueue.main.async {
                    self.isRunning = false
                }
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
        st.setRawBits(st.getRawBits() & UInt16(0xfff0))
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
        st.setRawBits(st.getRawBits() & UInt16(0xfff0))
    }
    

    func decodeInstruction() {
        instrPC = pc
        currentInstruction = TMS9900Instruction(cpu: self)
    }

    
    func setPC(_ addr: UInt16, instruction: TMS9900Instruction? = nil) {
        pc = addr & UInt16(0xfffe)
    }
    
    func fetchAtPC(instruction: TMS9900Instruction? = nil) -> UInt16 {
        let value = readWord(pc, instruction: instruction)
        pc = pc.addingReportingOverflow(2).partialValue
        return value
    }
    
    func setWP(_ addr: UInt16, instruction: TMS9900Instruction? = nil) {
        wp = addr & UInt16(0xfffe)
    }
    
    func setST(_ statusBits: UInt16) {
        self.st.setRawBits(statusBits)
    }
    

    func readByte(_ addr: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        return memory.readByte(addr, instruction: instruction)
    }

    func readWord(_ addr: UInt16, instruction: TMS9900Instruction? = nil) -> UInt16 {
        return memory.readWord(addr, instruction: instruction)
    }
    
    func writeByte(_ addr: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        return memory.writeByte(addr, value, instruction: instruction)
    }

    func writeWord(_ addr: UInt16, _ value: UInt16, instruction: TMS9900Instruction? = nil) {
        return memory.writeWord(addr, value, instruction: instruction)
    }
    

    func readRegister(_ reg: UInt, instruction: TMS9900Instruction? = nil) -> UInt16 {
        let r = UInt16(reg & UInt(0x000f))
        return readWord(wp.addingReportingOverflow(r * 2).partialValue, instruction: instruction)
    }
    
    func writeRegister(_ reg: UInt, _ value: UInt16, instruction: TMS9900Instruction? = nil) {
        let r = UInt16(reg)
        memory.writeWord(wp.addingReportingOverflow(r * 2).partialValue, value, instruction: instruction)
    }
    
    
    func readCRUBit(_ cruAddress: UInt16, instruction: TMS9900Instruction? = nil) -> Bool {
        // TODO: implement readCRUBit
        // let cruAddr = UInt16(cruAddress & UInt16(0x0fff))
        print("readCRUBit not implemented addr=\(cruAddress)")
        return false
    }
    
    func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool, instruction: TMS9900Instruction? = nil) {
        // TODO: implement writeCRUBit
        // let cruAddr = UInt16(cruAddress & UInt16(0x0fff))
        print("writeCRUBit not implemented addr=\(cruAddress) bit=\(bit)")
    }
    

    func performBLWP(_ address: UInt16, xopArgumentAddress: UInt16? = nil, instruction: TMS9900Instruction? = nil) {
        let addr: UInt16 = address & UInt16(0xfffe)
        let oldWP = wp
        setWP(readWord(addr), instruction: instruction)
        writeRegister(15, st.getRawBits(), instruction: instruction)
        writeRegister(14, pc, instruction: instruction)
        writeRegister(13, oldWP, instruction: instruction)
        
        if let xopArgumentAddress: UInt16 = xopArgumentAddress {
            writeRegister(11, xopArgumentAddress, instruction: instruction)
            st.setBit(.X, true)
        }

        setPC(readWord(addr.addingReportingOverflow(2).partialValue, instruction: instruction), instruction: instruction)
    }
}

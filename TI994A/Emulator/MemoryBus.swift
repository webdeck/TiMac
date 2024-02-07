//
//  MemoryModel.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import Foundation

class MemoryPool  {
    private(set) var bytes: UnsafeMutableBufferPointer<UInt8>
    private(set) var readOnly: Bool
    
    private var buffer: UnsafeMutablePointer<UInt8>
    
    init(capacity: Int, readOnly: Bool, initialValue: UInt8 = UInt8(0x00)) {
        self.readOnly = readOnly
        buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        bytes = UnsafeMutableBufferPointer<UInt8>(start: buffer, count: capacity)
        bytes.initialize(repeating: initialValue)
    }
    
    func loadBIOSFile(name: String, start: Int = 0, count: Int) -> Bool {
        if let biosURL = Bundle.main.url(forResource: name, withExtension: "bin") {
            do {
                let data = try Data(contentsOf: biosURL)
                let buffer = UnsafeMutableBufferPointer<UInt8>(start: buffer + start, count: count)
                data.copyBytes(to: buffer, count: min(count, data.count))
            } catch {
                print("Unable to load BIOS file \(name).bin: \(error.localizedDescription)")
                return false
            }
        }
        else {
            print("Unable to locate BIOS file in resources: \(name).bin")
            return false
        }
        return true
    }
    
    func getByte(_ address: UInt16) -> UInt8 {
        return bytes[Int(address)]
    }
    
    func setByte(_ address: UInt16, _ value: UInt8) {
        if (readOnly) {
            print("MemoryPool: Ignoring write to read-only pool: address=\(address.hex()) value=\(value.hex())")
        } else {
            bytes[Int(address)] = value
        }
    }
    
    func getWord(_ address: UInt16) -> UInt16 {
        let addr = Int(address & UInt16(0xfffe))
        let lsb = UInt16(bytes[addr + 1])
        let msb = UInt16(bytes[addr])
        return (msb << 8) | lsb
    }
    
    func setWord(_ address: UInt16, _ value: UInt16) {
        if (readOnly) {
            print("MemoryPool: Ignoring write to read-only pool: address=\(address.hex()) value=\(value.hex())")
        } else {
            let addr = Int(address & UInt16(0xfffe))
            bytes[addr + 1] = UInt8(value & UInt16(0x00ff))
            bytes[addr] = UInt8(value >> 8)
        }
    }
}


class MemoryBus {
    static let shared = MemoryBus(has32kExpansion: true)
    static let mainMemorySize: Int = 0x10000
    static let mainMemoryBankSize: Int = 0x2000
    static let vdpMemorySize: Int = 0x4000
    static let gromMemorySize: Int = 0x10000
    static let gromMemoryBankSize: Int = 0x2000
    static let gromMemoryBanksRequired: Int = 3
    static let gromMemoryBanksMax: Int = 8

    private(set) var has32kExpansion: Bool
    private(set) var mainMemory: MemoryPool
    private(set) var vdpMemory: MemoryPool
    private(set) var gromMemory: MemoryPool
    
    var gromAddress: UInt16 = UInt16(0x0000)
    private var gromAddressChanging: Bool = false
    private var gromCurrentByte: UInt8 = UInt8(0x00)
    
    var vdpAddress: UInt16 = UInt16(0x0000)
    var vdpRegisters: [UInt8] = [0,0,0,0,0,0,0,0]
    var vdpStatusRegister: UInt8 = UInt8(0x00)
    private var vdpAddressChanging: Bool = false
    
    
    private init(has32kExpansion: Bool) {
        self.has32kExpansion = has32kExpansion
        self.mainMemory = MemoryPool(capacity: Self.mainMemorySize, readOnly: false)
        self.vdpMemory = MemoryPool(capacity: Self.vdpMemorySize, readOnly: false)
        self.gromMemory = MemoryPool(capacity: Self.gromMemorySize, readOnly: true)
        
        if (!mainMemory.loadBIOSFile(name: "rom0", count: Self.mainMemoryBankSize)) {
            fatalError("Missing console ROM")
        }
        
        _ = mainMemory.loadBIOSFile(name: "rom3", start: 0x6000, count: Self.mainMemoryBankSize)
        
        for gromMemoryBank in 0..<Self.gromMemoryBanksMax {
            if (!gromMemory.loadBIOSFile(name: "grom\(gromMemoryBank)",
                                         start: gromMemoryBank * Self.gromMemoryBankSize,
                                         count: Self.gromMemoryBankSize)) {
                if (gromMemoryBank < Self.gromMemoryBanksRequired) {
                    fatalError("Missing console GROM \(gromMemoryBank)")

                }
            }
        }
    }
    
    
    public func readByte(_ address: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        let word = readWord(address, instruction: instruction)
        if (address & UInt16(0x0001) != 0) {
            // Low byte
            return UInt8(word & UInt16(0x00ff))
        } else {
            // High byte
            return UInt8((word & UInt16(0xff00)) >> 8)
        }
    }
    
    public func readWord(_ address: UInt16, instruction: TMS9900Instruction? = nil) -> UInt16 {
        var addr = UInt16(address & UInt16(0xfffe))
        
        if (addr >= UInt16(0x8000) && addr < UInt16(0x8400)) {
            // Scratchpad - no wait states - 0x80xx, 0x81xx, and 0x82xx all mapped to 0x83xx
            if ((addr & UInt16(0xff00)) != UInt16(0x8300)) {
                let newAddr = UInt16(0x8300) | (addr & UInt16(0x00ff))
                print("MemoryModel: Mapping read from scratchpad RAM: address=\(address.hex()) to \(newAddr.hex())")
                addr = newAddr
            }
        }
        else if ((addr >= UInt16(0x2000)) && (instruction != nil)) {
            // Anything other than ROM (<0x2000) or Scratchpad has 4 cycles added for wait states on 8-bit bus
            instruction!.cycles += 4
        }
        
        if (addr >= UInt16(0x4000) && addr < UInt16(0x6000)) {
            // TODO: DSR read implementation
            print("MemoryModel: Ignoring read from DSR space: address=\(address.hex())")
            return UInt16(0)
        }
        //else if (addr >= UInt16(0x6000) && addr < UInt16(0x8000)) {
        //    // TODO: Cartridge read implementation with bank switching...
        //    print("MemoryModel: Ignoring read from cartridge space: address=\(address.hex())")
        //    return UInt16(0)
        //}
        else if (addr >= UInt16(0x8400) && addr < UInt16(0xa000)) {
            // Mapped memory ports
            let result = UInt16(mappedRead(addr, instruction: instruction))
            return result << 8
        }
        
        // LSB is accessed first
        let lsb = UInt16(mainMemory.getByte(addr + 1))
        let msb = UInt16(mainMemory.getByte(addr))
        return (msb << 8) | lsb
    }
    
    public func writeByte(_ address: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        // Implement read-before-write semantics
        var word = readWord(address, instruction: instruction)
        if (address & UInt16(0x0001) != 0) {
            // Low byte
            word = (word & UInt16(0xff00)) | UInt16(value)
        } else {
            // High byte
            word = (word & UInt16(0x00ff)) | (UInt16(value) << 8)
        }
        writeWordInternal(address, word, instruction: instruction)
    }
    
    public func writeWord(_ address: UInt16, _ value: UInt16, instruction: TMS9900Instruction? = nil) {
        // Implement read-before-write semantics
        let _ = readWord(address, instruction: instruction)
        writeWordInternal(address, value, instruction: instruction)
    }
    
    private func writeWordInternal(_ address: UInt16, _ value: UInt16, instruction: TMS9900Instruction? = nil) {
        var addr = UInt16(address & UInt16(0xfffe))
        
        if (addr >= UInt16(0x8000) && addr < UInt16(0x8400)) {
            // Scratchpad - no wait states - 0x80xx, 0x81xx, and 0x82xx all mapped to 0x83xx
            if ((addr & UInt16(0xff00)) != UInt16(0x8300)) {
                let newAddr = UInt16(0x8300) | (addr & UInt16(0x00ff))
                print("MemoryModel: Mapping write to scratchpad RAM: address=\(address.hex()) to \(newAddr.hex()), value=\(value.hex())")
                addr = newAddr
            }
        }
        else if (addr < UInt16(0x2000)) {
            print("MemoryModel: Ignoring write to ROM: address=\(address.hex()), value=\(value.hex())")
            return
        }
        else if (instruction != nil) {
            // Anything other than ROM (<0x2000) or Scratchpad has 4 cycles added for wait states on 8-bit bus
            instruction!.cycles += 4
        }
        
        if (!self.has32kExpansion && ((addr >= UInt16(0x2000) && addr < UInt16(0x4000)) || addr >= UInt16(0xa000))) {
            print("MemoryModel: Ignoring write to missing 32k expansion: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= UInt16(0x4000) && addr < UInt16(0x6000)) {
            // TODO: DSR write implementation
            print("MemoryModel: Ignoring write to DSR space: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= UInt16(0x6000) && addr < UInt16(0x8000)) {
            // TODO: Cartridge write implementation
            print("MemoryModel: Ignoring write to cartridge space: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= UInt16(0x8400) && addr < UInt16(0xa000)) {
            // Mapped memory ports
            mappedWrite(addr, UInt8(value >> 8), instruction: instruction)
            return
        }
        
        mainMemory.setByte(addr + 1, UInt8(value & UInt16(0x00ff)))
        mainMemory.setByte(addr, UInt8(value >> 8))
    }
    
    
    private func mappedRead(_ address: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        switch (address & UInt16(0xfc00)) {
        case 0x8400: // Sound Write
            // Ignore
            return UInt8(0x00)
        case 0x8800: // VDP Read
            return readVDP(address, instruction: instruction)
        case 0x8c00: // VDP Write
            // Ignore
            return UInt8(0x00)
        case 0x9000: // Speech Read
            // TODO: Speech Read
            return UInt8(0x00)
        case 0x9400: // Speech Write
            // Ignore
            return UInt8(0x00)
        case 0x9800: // GROM Read
            return readGROM(address, instruction: instruction)
        case 0x9c00: // GROM Write
            // Ignore
            return UInt8(0x00)
        default:
            fatalError("Not reached")
        }
    }
    
    private func readGROM(_ address: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        gromAddressChanging = false // Reading resets address setting
        
        if ((address & UInt16(0x0002)) != 0) {
            // Read GROM address
            let result: UInt8 = UInt8(gromAddress >> 8)
            // Destroys the current GROM address in the process
            gromAddress = UInt16(gromAddress << 8) | UInt16(gromAddress & UInt16(0x00ff))
            if let instr = instruction {
                instr.cycles += 13
            }
            return result
        }
        else {
            // Read GROM data
            let result: UInt8 = gromCurrentByte
            // Pre-fetch next byte - GROM address is always one byte ahead of what's been read
            gromCurrentByte = gromMemory.getByte(gromAddress)
            gromAddress = gromAddress.addingReportingOverflow(UInt16(0x0001)).partialValue
            if let instr = instruction {
                instr.cycles += 19
            }
            return result
        }
    }
    
    private func readVDP(_ address: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        vdpAddressChanging = false // Reading resets address setting
        
        if ((address & UInt16(0x0002)) != 0) {
            // Read VDP Status Register
            let result: UInt8 = vdpStatusRegister
            // Clear the F, 5S, and C bits
            vdpStatusRegister = vdpStatusRegister & UInt8(0x1f)
            // TODO: Tell VDP it can trigger a new interupt...
            // if result & 0x80...
            return result
        }
        else {
            // Read VDP data
            let result: UInt8 = vdpMemory.getByte(vdpAddress)
            vdpAddress = vdpAddress.addingReportingOverflow(UInt16(0x0001)).partialValue & UInt16(0x3fff)
            return result
        }
    }
    
    
    private func mappedWrite(_ address: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        switch (address & UInt16(0xfc00)) {
        case 0x8400: // Sound Write
            // TODO: Sound Write
            print("MemoryModel: Sound Write not implemented: address=\(address.hex()) value=\(value.hex())")
        case 0x8800: // VDP Read
            // Ignore
            break
        case 0x8c00: // VDP Write
            writeVDP(address, value, instruction: instruction)
        case 0x9000: // Speech Read
            // Ignore
            break
        case 0x9400: // Speech Write
            // TODO: Speech Write
            print("MemoryModel: Speech Write not implemented: address=\(address.hex()) value=\(value.hex())")
        case 0x9800: // GROM Read
            // Ignore
            break
        case 0x9c00: // GROM write
            writeGROM(address, value, instruction: instruction)
        default:
            fatalError("Not reached")
        }
    }
    
    private func writeGROM(_ address: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        if ((address & UInt16(0x0002)) != 0) {
            // Write GROM address - first byte is MSB, second byte is LSB
            gromAddress = UInt16(gromAddress << 8) | UInt16(value)
            if (gromAddressChanging) {
                // LSB being written - have full address now, so pre-fetch next byte - GROM address is always one byte ahead of what's been read
                gromCurrentByte = gromMemory.getByte(gromAddress)
                gromAddress = gromAddress.addingReportingOverflow(UInt16(0x0001)).partialValue
                if let instr = instruction {
                    instr.cycles += 21  // second write is more expensive
                }
            }
            else if let instr = instruction {
                instr.cycles += 15  // first write is less expensive
            }
            gromAddressChanging = !gromAddressChanging
        }
        else {
            // Write GROM data
            gromAddressChanging = false
            if let instr = instruction {
                instr.cycles += 22
            }
            print("MemoryModel: GROM Write Data not implemented: address=\(address.hex()) gromAddress=\(gromAddress.hex()) value=\(value.hex())")
            gromAddress = gromAddress.addingReportingOverflow(UInt16(0x0001)).partialValue
        }
    }
    
    private func writeVDP(_ address: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        if ((address & UInt16(0x0002)) != 0) {
            // Write VDP address - first byte is LSB, second byte is MSB
            if (vdpAddressChanging) {
                // MSB being written
                vdpAddress = vdpAddress & UInt16(0x00ff) | (UInt16(value) << 8)
                if ((vdpAddress & UInt16(0x8000)) != 0) {
                    // VDP register write
                    let register: Int = Int(UInt16(vdpAddress & UInt16(0x0300)) >> 8)
                    let value: UInt8 = UInt8(vdpAddress & UInt16(0xff))
                    vdpRegisters[register] = value
                }
                vdpAddress = vdpAddress & UInt16(0x3fff)
            }
            else {
                // LSB being written
                vdpAddress = vdpAddress & UInt16(0xff00) | UInt16(value)
                if let instr = instruction {
                    instr.cycles += 15  // first write is less expensive
                }
            }
            vdpAddressChanging = !vdpAddressChanging
        }
        else {
            // Write VDP data
            vdpAddressChanging = false
            vdpMemory.setByte(vdpAddress, value)
            vdpAddress = vdpAddress.addingReportingOverflow(UInt16(0x0001)).partialValue & UInt16(0x3fff)
        }
    }
}



public extension UInt8 {
    func hex() -> String {
        return String(format:"%02X", self)
    }
    
    func msb() -> Bool {
        return (self & UInt8(0x80)) != 0
    }
    
    func lsb() -> Bool {
        return (self & UInt8(0x01)) != 0
    }
}

public extension UInt16 {
    func hex() -> String {
        return String(format:"%04X", self)
    }
    
    func msb() -> Bool {
        return (self & UInt16(0x8000)) != 0
    }
    
    func lsb() -> Bool {
        return (self & UInt16(0x0001)) != 0
    }

    func highByte() -> UInt8 {
        return UInt8((self >> 8) & UInt16(0x00ff))
    }

    func lowByte() -> UInt8 {
        return UInt8(self & UInt16(0x00ff))
    }
}

//
//  MemoryModel.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import Foundation

class MemoryModel : ObservableObject {
    static let shared = MemoryModel()
    static let memorySize: Int = 65536

    @Published var memory: UnsafeMutableBufferPointer<UInt8>

    private let memoryBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: memorySize)
    
    
    private init() {
        self.memory = UnsafeMutableBufferPointer<UInt8>(start: memoryBuffer, count: MemoryModel.memorySize)
        
        if let biosURL = Bundle.main.url(forResource: "rom0", withExtension: "bin") {
            do {
                let data = try Data(contentsOf: biosURL)
                data.copyBytes(to: memory, count: 8192)
            } catch {
                fatalError(error.localizedDescription)
            }
        }
        else {
            fatalError("Unable to load BIOS ROM")
        }
    }
    
    public func readByte(_ address: UInt16) -> UInt8 {
        return self.memory[Int(address)]
    }
    
    public func readWord(_ address: UInt16) -> UInt16 {
        let addr = address & 0xfffe
        return UInt16(readByte(addr)) << 8 + UInt16(readByte(addr + 1))
    }
    
    public func writeByte(_ address: UInt16, _ value: UInt8) {
        self.memory[Int(address)] = value
        self.objectWillChange.send()
    }
    
    public func writeWord(_ address: UInt16, _ value: UInt16) {
        let addr = address & 0xfffe
        writeByte(addr, UInt8(value >> 8))
        writeByte(addr + 1, UInt8(value & 0xff))
    }
}

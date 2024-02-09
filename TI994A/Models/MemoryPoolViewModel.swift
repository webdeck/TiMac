//
//  MemoryPoolViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/4/24.
//

import Foundation

class MemoryPoolViewModel: RefreshableViewModel {
    @Published var startAddress: UInt16 = 0 {
        didSet { refresh() }
    }

    private var pool: MemoryPool
    private var size: UInt16
    private var bytes: [UInt8]
    
    
    init(pool: MemoryPool, size: UInt16, windowId: AppWindowId) {
        self.pool = pool
        self.size = size
        self.bytes = [UInt8](repeating: UInt8(0), count: Int(size))
        super.init(windowId: windowId)
        refresh()
    }
    
    
    func getSize() -> UInt16 {
        return size
    }
    
    
    func getByte(_ offset: UInt16) -> UInt8 {
        return bytes[Int(offset)]
    }
    
    func getWord(_ offset: UInt16) -> UInt16 {
        let addr = Int(offset & UInt16(0xfffe))
        let lsb = UInt16(bytes[addr + 1])
        let msb = UInt16(bytes[addr])
        return (msb << 8) | lsb
    }
    
    
    override func refresh() {
        let capacity = pool.capacity
        for offset: UInt16 in 0..<size {
            bytes[Int(offset)] = pool.getByte(UInt16(Int(startAddress + offset) % capacity))
        }
        objectWillChange.send()
    }
}

//
//  MemoryPoolViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/4/24.
//

import Foundation
import Observation // Import Observation framework

@Observable
class MemoryPoolViewModel: RefreshableViewModel {
    var startAddress: UInt16 = 0 {
        didSet {
            // Because refresh is now async, calling it directly from didSet
            // requires launching an async Task.
            Task { await refresh() }
        }
    }

    private var pool: MemoryPool
    private var size: UInt16
    private var bytes: [UInt8]
    
    
    init(pool: MemoryPool, size: UInt16, windowId: AppWindowId) {
        self.pool = pool
        self.size = size
        self.bytes = [UInt8](repeating: UInt8(0), count: Int(size))
        super.init(windowId: windowId)
        // Call refresh as an async task from init
        Task { await refresh() }
    }
    
    
    func getSize() -> UInt16 {
        return size
    }
    
    
    func getByte(_ offset: UInt16) -> UInt8 {
        return bytes[Int(offset)]
    }
    
    func getWord(_ offset: UInt16) -> UInt16 {
        return bytes.withUnsafeBufferPointer { buffer in
            let addr = Int(offset & UInt16(0xfffe))
            let lsb = UInt16(buffer[addr + 1])
            let msb = UInt16(buffer[addr])
            return (msb << 8) | lsb
        }
    }
    
    
    override func refresh() async { // Make refresh async
        let newBytes = await Task.detached(priority: .userInitiated) { () -> [UInt8] in
            let capacity = self.pool.capacity
            var tempBytes = [UInt8](repeating: UInt8(0), count: Int(self.size))
            
            for offset: UInt16 in 0..<self.size {
                tempBytes[Int(offset)] = self.pool.getByte(UInt16(Int(self.startAddress + offset) % capacity))
            }
            return tempBytes
        }.value
        
        await MainActor.run {
            self.bytes = newBytes
        }
    }
}

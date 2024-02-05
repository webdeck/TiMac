//
//  TI994AViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import Foundation


class TI994AViewModel: RefreshableViewModel {
    static let shared = TI994AViewModel(windowId: .emulator)
        
    @Published var screenContents: [String] = Array<String>(repeating: "", count: 24)
    @Published var basicBias: Bool = false
    
    private var memory = MemoryBus.shared
    private var cru = TMS9901CRU.shared
    
    private let maxFrameTimeNanoseconds = dispatch_time_t(16_666_666)
    
    
    func updateScreenContents() {
        for row in 0..<24 {
            screenContents[row] = toASCII(address: UInt16(row * 32), length: UInt16(32))
        }
    }
    
    func toASCII(address: UInt16, length: UInt16) -> String {
        var s = ""
        let lastAddr = address.addingReportingOverflow(length - 1).partialValue
        for addr in address...lastAddr {
            var byte = memory.vdpMemory.getByte(addr)
            if (basicBias) {
                byte = UInt8(max(0, Int(byte) - 0x60))
            }
            if (byte >= 32 && byte < 127) {
                s = s + String(Character(UnicodeScalar(byte)))
            } else {
                s = s + "\u{2727}"
            }
        }
        return s
    }
    
    
    override func refresh() {
        let startTime = DispatchTime.now().uptimeNanoseconds
        updateScreenContents()
        let endTime = DispatchTime.now().uptimeNanoseconds
        
        let renderTimeNanoseconds = endTime - startTime
        if (renderTimeNanoseconds > maxFrameTimeNanoseconds) {
            print("Long render: \(renderTimeNanoseconds / NSEC_PER_MSEC)ms")
        }
    }
}



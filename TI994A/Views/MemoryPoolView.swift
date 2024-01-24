//
//  MemoryView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

struct MemoryPoolView: View {
    @ObservedObject private var pool: MemoryPool
    @State private var addressString: String = "0000"
    @State private var address: UInt16 = 0
    
    public init(_ pool: MemoryPool) {
        self.pool = pool
    }
    
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Address:").bold()
                TextField("", text: $addressString)
                    .onSubmit {
                        setAddress(addressString)
                    }
                    .fixedSize()
                Spacer()
            }
            
            Text("")
            
            ForEach((0...15), id: \.self) { row in
                HStack {
                    let rowAddr = self.address + UInt16(row * 16)
                    Text(String(format: ">%04X:", rowAddr)).bold()
                    ForEach((0...7), id: \.self) { col in
                        let colAddr = rowAddr + UInt16(col * 2)
                        Text(String(format: "%04X", getWord(colAddr)))
                    }
                    Text(" ")
                    Text(toASCII(address: rowAddr, length: 16))
                }
            }
            
            Button("Munge it") {
                setWord(address, UInt16(0xbeef))
            }
        }
        .font(.body.monospaced())
    }
    
    func setAddress(_ addressString: String) {
        self.address = (UInt16(addressString, radix: 16) ?? 0) & 0xfffe
        self.addressString = String(format: "%04X", self.address)
    }
    
    func toASCII(address: UInt16, length: UInt16) -> String {
        var s = ""
        for addr in address...address+length-1 {
            let byte = pool.getByte(addr)
            if (byte >= 32 && byte < 127) {
                s = s + String(Character(UnicodeScalar(byte)))
            } else {
                s = s + "\u{2727}"
            }
        }
        return s
    }
    
    func getWord(_ addr: UInt16) -> UInt16 {
        let lsb = UInt16(pool.getByte(addr + 1))
        let msb = UInt16(pool.getByte(addr))
        return (msb << 8) | lsb
    }
    
    func setWord(_ addr: UInt16, _ value: UInt16) {
        pool.setByte(addr + 1, UInt8(value & 0xff))
        pool.setByte(addr, UInt8(value >> 8))
        
    }
}


#Preview {
    MemoryPoolView(MemoryModel.shared.mainMemory)
}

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
    private var title: String
    private var wordOriented: Bool
    
    public init(pool: MemoryPool, title: String, wordOriented: Bool = true) {
        self.pool = pool
        self.title = title
        self.wordOriented = wordOriented
    }
    
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("\(title) Address:").bold()
                TextField("", text: $addressString)
                    .hexWordSize()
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
                    if (wordOriented) {
                        ForEach((0...7), id: \.self) { col in
                            let colAddr = rowAddr + UInt16(col * 2)
                            Text(String(format: "%04X", pool.getWord(colAddr)))
                        }
                    }
                    else {
                        ForEach((0...15), id: \.self) { col in
                            let colAddr = rowAddr + UInt16(col)
                            Text(String(format: "%02X", pool.getByte(colAddr)))
                        }
                    }
                    Text(" ")
                    Text(toASCII(address: rowAddr, length: 16))
                }
            }
            
            Button("Munge it") {
                if (wordOriented) {
                    pool.setWord(address, UInt16(0xbeef))
                } else {
                    pool.setByte(address, UInt8(0xf8))
                }
            }
        }
        .font(.body.monospaced())
    }
    
    func setAddress(_ addressString: String) {
        self.address = (UInt16(addressString, radix: 16) ?? 0) & UInt16(0xfffe)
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
}


#Preview {
    MemoryPoolView(pool: MemoryModel.shared.mainMemory, title: "CPU")
}

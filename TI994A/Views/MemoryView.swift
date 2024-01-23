//
//  MemoryView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

struct MemoryView: View {
    @ObservedObject private var model: MemoryModel
    @State private var addressString: String = "0000"
    @State private var address: UInt16 = 0
    
    public init(_ model: MemoryModel) {
        self.model = model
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
                        Text(String(format: "%04X", model.readWord(colAddr)))
                    }
                    Text(" ")
                    Text(toASCII(address: rowAddr, length: 16))
                }
            }
            
            Button("Munge it") {
                self.model.writeWord(address, UInt16(0xbeef))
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
            let byte = model.readByte(addr)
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
    MemoryView(MemoryModel.shared)
}

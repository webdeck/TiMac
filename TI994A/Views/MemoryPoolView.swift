//
//  MemoryView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

struct MemoryPoolView: View {
    @ObservedObject private var pool: MemoryPool
    @State private var address: UInt16
    private var id: AppWindowId
    private var title: String
    private var wordOriented: Bool
    
    public init(pool: MemoryPool, id: AppWindowId, title: String, wordOriented: Bool = true, address: UInt16 = 0) {
        self.pool = pool
        self.id = id
        self.title = title
        self.wordOriented = wordOriented
        self.address = UInt16(address & UInt16(0xfffe))
    }
    
    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(self.id, window.windowNumber)
                }
            }

            VStack(alignment: .leading) {
                HStack {
                    Text("\(title) Address:").bold()
                    TextField("", value: $address, formatter: HexWordFormatter())
                        .hexWordSize()
                        .fixedSize()
                    Spacer()
                }
                
                Text("")
                
                ForEach((0...15), id: \.self) { row in
                    HStack {
                        let rowAddr = self.address.addingReportingOverflow(UInt16(row * 16)).partialValue
                        Text(String(format: ">%04X:", rowAddr)).bold()
                        if (wordOriented) {
                            ForEach((0...7), id: \.self) { col in
                                let colAddr = rowAddr.addingReportingOverflow(UInt16(col * 2)).partialValue
                                Text(String(format: "%04X", pool.getWord(colAddr)))
                            }
                        }
                        else {
                            ForEach((0...15), id: \.self) { col in
                                let colAddr = rowAddr.addingReportingOverflow(UInt16(col)).partialValue
                                Text(String(format: "%02X", pool.getByte(colAddr)))
                            }
                        }
                        Text(" ")
                        Text(toASCII(address: rowAddr, length: 16))
                    }
                }
            }
            .padding(20.0)
        .font(.body.monospaced())
        }
    }
    
    func toASCII(address: UInt16, length: UInt16) -> String {
        var s = ""
        let lastAddr = address.addingReportingOverflow(length - 1).partialValue
        for addr in address...lastAddr {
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
    MemoryPoolView(pool: MemoryBus.shared.mainMemory, id: .memoryExplorer, title: "CPU")
}

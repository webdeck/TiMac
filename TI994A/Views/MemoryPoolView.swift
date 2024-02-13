//
//  MemoryView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

struct MemoryPoolView: View {
    @ObservedObject private var model: MemoryPoolViewModel
    private var id: AppWindowId
    private var title: String
    private var wordOriented: Bool
    
    public init(pool: MemoryPool, id: AppWindowId, title: String? = nil, wordOriented: Bool = true, address: UInt16 = 0) {
        self.model = MemoryPoolViewModel(pool: pool, size: UInt16(0x0100), windowId: id)
        self.id = id
        if let t = title {
            self.title = t + " "
        } else {
            self.title = ""
        }
        self.wordOriented = wordOriented
        self.model.startAddress = UInt16(address & UInt16(0xfffe))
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
                    TextField("", value: $model.startAddress, formatter: HexWordFormatter())
                        .hexWordSize()
                        .fixedSize()
                    Spacer()
                }
                
                Text("")
                
                ForEach((0...15), id: \.self) { row in
                    HStack {
                        let rowOffset = UInt16(row * 16)
                        let rowAddr = model.startAddress.addingReportingOverflow(rowOffset).partialValue
                        Text(String(format: ">%04X:", rowAddr)).bold()
                        if (wordOriented) {
                            ForEach((0...7), id: \.self) { col in
                                let colOffset = rowOffset.addingReportingOverflow(UInt16(col * 2)).partialValue
                                Text(String(format: "%04X", model.getWord(colOffset)))
                            }
                        }
                        else {
                            ForEach((0...15), id: \.self) { col in
                                let colOffset = rowOffset.addingReportingOverflow(UInt16(col)).partialValue
                                Text(String(format: "%02X", model.getByte(colOffset)))
                            }
                        }
                        Text(" ")
                        Text(toASCII(offset: rowOffset, length: 16))
                    }
                }
            }
            .padding(20.0)
        .font(.body.monospaced())
        }
    }
    
    func toASCII(offset: UInt16, length: UInt16) -> String {
        var s = ""
        let lastAddr = offset.addingReportingOverflow(length - 1).partialValue
        for addr in offset...lastAddr {
            let byte = model.getByte(addr)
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

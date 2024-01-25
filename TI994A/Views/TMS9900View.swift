//
//  TMS9900View.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import SwiftUI

struct TMS9900View: View {
    @ObservedObject private var model: TMS9900Model
    @State private var pcString: String
    @State private var wpString: String
    @State private var stString: String
    @State private var showingAlert = false

    public init(_ model: TMS9900Model) {
        self.model = model
        pcString = model.pc.hex()
        wpString = model.wp.hex()
        stString = model.st.hex()
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("PC:").bold()
                TextField("", text: $pcString)
                    .hexWordSize()
                    .onSubmit {
                        setPC(pcString)
                    }
                Spacer()
            }
            
            HStack {
                Text("WP:").bold()
                TextField("", text: $wpString)
                    .hexWordSize()
                    .onSubmit {
                        setWP(wpString)
                    }
                Spacer()
            }
            
            HStack {
                Text("ST:").bold()
                TextField("", text: $stString)
                    .hexWordSize()
                    .onSubmit {
                        setST(stString)
                    }
                Spacer()
            }
            
            Text("")
            
            HStack {
                Text(model.pc.hex()).bold()
                Text(model.disassembleInstruction())
                Spacer()
            }
            
            Text("")
            
            ForEach((0...3), id: \.self) { row in
                HStack {
                    ForEach((0...3), id: \.self) { col in
                        let reg = UInt(row + (col * 4))
                        Text(String(format: "R%02d:", reg)).bold()
                        Text(model.readRegister(reg).hex())
                        Text("   ")
                    }
                    Spacer()
                }
            }
            
            Text("")
            
            Button("Reset") {
                showingAlert = true
            }
            .alert(isPresented:$showingAlert) {
                Alert(
                    title: Text("Are you sure you want to reset the CPU?"),
                    message: Text("This action cannot be undone"),
                    primaryButton: .destructive(Text("Yes")) {
                        model.reset()
                    },
                    secondaryButton: .cancel(Text("No"))
                )
            }
        }
        .font(.body.monospaced())
    }
    
    func setPC(_ pcString: String) {
        model.setPC(UInt16(pcString, radix: 16) ?? 0)
        self.pcString = model.pc.hex()
    }
    
    func setWP(_ wpString: String) {
        model.setWP(UInt16(wpString, radix: 16) ?? 0)
        self.wpString = model.wp.hex()
    }
    
    func setST(_ stString: String) {
        model.setST(UInt16(stString, radix: 16) ?? 0)
        self.stString = model.st.hex()
    }
}


#Preview {
    TMS9900View(TMS9900Model.shared)
}

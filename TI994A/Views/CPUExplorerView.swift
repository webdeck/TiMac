//
//  ContentView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

struct CPUExplorerView: View {
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                TMS9900View(TMS9900CPU.shared)
                Spacer()
                MemoryPoolView(pool: MemoryModel.shared.mainMemory, title: "CPU", address: UInt16(0x8300))
            }
            Spacer()
            VStack(alignment: .leading) {
                MemoryPoolView(pool: MemoryModel.shared.vdpMemory, title: "VDP", wordOriented: false)
                Spacer()
                MemoryPoolView(pool: MemoryModel.shared.gromMemory, title: "GROM", wordOriented: false)
            }
        }
        .padding()
    }
}

#Preview {
    CPUExplorerView()
}

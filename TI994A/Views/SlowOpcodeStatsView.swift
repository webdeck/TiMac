//
//  SlowOpcodeStatsView.swift
//  TI994A
//
//  Created by Mike Riccio on 7/7/24.
//

import SwiftUI

struct SlowOpcodeStatsView: View {
    private let model = AppModel.shared.slowOpcodeStatsViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.slowOpcodeStats, window.windowNumber)
                }
            }

            HStack(alignment: .top) {
                ZStack(alignment: .topLeading) {
                    // Room for every opcode (69 plus DATA, four a line), so the window never grows
                    Text(verbatim: String(repeating: "\n", count: 17)).hidden()
                    Text(verbatim: model.slowOpcodeStats)
                }
                .padding(20.0)
                .font(.body.monospaced())

                Spacer()
            }
        }
    }
}

#Preview {
    SlowOpcodeStatsView()
}

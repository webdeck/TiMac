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
                VStack(alignment: .leading) {
                    Text(verbatim: model.slowOpcodeStats)
                    Spacer()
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

//
//  SlowOpcodeStatsView.swift
//  TI994A
//
//  Created by Mike Riccio on 7/7/24.
//

import SwiftUI
import Observation // Import Observation framework

struct SlowOpcodeStatsView: View {
    // Changed @ObservedObject to @State for @Observable ViewModel
    @State private var model = SlowOpcodeStatsViewModel(windowId: .slowOpcodeStats)

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.slowOpcodeStats, window.windowNumber)
                }
            }
            
            HStack(alignment: .top) {
                VStack(alignment: .leading) {
                    Text("\(model.slowOpcodeStats)")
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

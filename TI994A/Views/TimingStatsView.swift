//
//  TimingStatsView.swift
//  TI994A
//
//  Created by Mike Riccio on 2/6/24.
//

import SwiftUI
import Observation // Import Observation framework

struct TimingStatsView: View {
    // Changed @ObservedObject to @State for @Observable ViewModel
    @State private var model = TimingStatsViewModel(windowId: .timingStats)

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.timingStats, window.windowNumber)
                }
            }
            
            HStack(alignment: .top) {
                VStack(alignment: .leading) {
                    Text("Instruction Time:     \(model.instructionTimeAverage)ns")
                    Text("Instruction Delta:    \(model.instructionDeltaAverage)ns")
                    Text("Slow Instructions:    \(model.slowInstructionPercentage)")
                    Spacer().frame(height: 20)
                    Text("FPS:                  \(model.fps)")
                    Text("Frame Rate Jitter:    \(model.frameJitterAverage)ns")
                    Text("Frame Render Time:    \(model.frameTimeAverage)ms")
                    Text("Slow Frame Renders:   \(model.slowFramePercentage)")
                    Spacer().frame(height: 20)
                    Text("Sleep Delta:          \(model.sleepDeltaAverage)ns")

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
    TimingStatsView()
}

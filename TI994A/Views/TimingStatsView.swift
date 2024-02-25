//
//  TimingStatsView.swift
//  TI994A
//
//  Created by Mike Riccio on 2/6/24.
//

import SwiftUI

struct TimingStatsView: View {
    @ObservedObject private var model = TimingStatsViewModel(windowId: .timingStats)

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.timingStats, window.windowNumber)
                }
            }
            
            HStack(alignment: .top) {
                VStack(alignment: .leading) {
                    Text("Instructions/Sec:     \(model.instructionsPerSecondAverage)")
                    Text("Instruction Time:     \(model.instructionTimeAverage)ns")
                    Text("Instruction Delta:    \(model.instructionDeltaAverage)ns")
                    Text("Sleep Time:           \(model.sleepTimeAverage)ns")
                    Text("Sleep Delta:          \(model.sleepDeltaAverage)ns")
                    Text("Slow Instructions:    \(model.slowInstructionPercentage)%")
                    Text("Cumulative Late Time: \(model.cumulativeLateNS)ns")
                    Spacer().frame(height: 20)
                    Text("FPS:                  \(model.fps)")
                    Text("Frame Render Time:    \(model.frameTimeAverage)ns")
                    Text("Slow Frame Renders:   \(model.slowFramePercentage)%")
 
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

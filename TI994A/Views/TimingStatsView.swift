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
                    Text("Instructions/Sec:     \(model.timingStats.instructionCount * 60)") // we update at 60fps
                    Text("Instruction Time:     \(model.timingStats.averageInstructionTime)ns")
                    Text("Instruction Delta:    \(model.timingStats.averageInstructionDelta)ns")
                    Text("Sleep Time:           \(model.timingStats.averageSleepTime)ns")
                    Text("Sleep Delta:          \(model.cumulativeSleepDeltaAverage)ns")
                    Text("Slow Instructions:    \(model.timingStats.slowInstructionPercentage)%")
                    Text("Late Time:            \(model.timingStats.averageLateTime)ns")
                    Text("Cumulative Late Time: \(model.timingStats.currentCumulativeLateTime)ns")
                    Spacer().frame(height: 20)
                    Text("Frame Render Time:    \(model.vdpTimingStats.averageFrameTime)ns")
                    Text("Slow Frame Renders:   \(model.vdpTimingStats.slowFramesPercentage)%")
 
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

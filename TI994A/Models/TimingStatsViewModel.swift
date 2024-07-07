//
//  TimingStatsViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/6/24.
//

import Foundation

class TimingStatsViewModel: RefreshableViewModel {
    private var timingStats = TimingStats.shared
    private var tiview = TI994AViewModel.shared
    
    @Published private(set) var instructionTimeAverage: Int = 0
    @Published private(set) var instructionDeltaAverage: Int = 0
    @Published private(set) var slowInstructionPercentage: String = "0.00%"
    @Published private(set) var sleepDeltaAverage: Int = 0
    @Published private(set) var fps: Int = 0
    @Published private(set) var frameTimeAverage: String = "0.00"
    @Published private(set) var frameJitterAverage: Int = 0
    @Published private(set) var slowFramePercentage: String = "0.00%"
    
    
    override func refresh() {
        instructionTimeAverage = Int(timingStats.instructionTimeAverage.getAverage().rounded())
        instructionDeltaAverage = Int(timingStats.instructionDeltaAverage.getAverage().rounded())
        slowInstructionPercentage = String(format: "%.2f%%", timingStats.slowInstructionAverage.getAverage() * 100.0)
        sleepDeltaAverage = Int(timingStats.sleepDeltaAverage.getAverage().rounded())
        
        fps = tiview.fps
        frameTimeAverage = String(format: "%.2f", (tiview.frameTimeAverage.getAverage() / 10000.0).rounded() / 100.0)
        frameJitterAverage = Int(tiview.frameJitterAverage.getAverage().rounded())
        slowFramePercentage = String(format: "%.2f%%", tiview.slowFrameAverage.getAverage() * 100.0)
    }
}

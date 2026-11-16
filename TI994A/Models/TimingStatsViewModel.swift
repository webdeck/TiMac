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
    
    
    override func refresh() async { // Make refresh async
        let (newInstructionTimeAverage, newInstructionDeltaAverage, newSlowInstructionPercentage, newSleepDeltaAverage, newFps, newFrameTimeAverage, newFrameJitterAverage, newSlowFramePercentage) = await Task.detached(priority: .userInitiated) { () -> (Int, Int, String, Int, Int, String, Int, String) in
            
            let tempInstructionTimeAverage = Int(self.timingStats.instructionTimeAverage.getAverage().rounded())
            let tempInstructionDeltaAverage = Int(self.timingStats.instructionDeltaAverage.getAverage().rounded())
            let tempSlowInstructionPercentage = String(format: "%.2f%%", self.timingStats.slowInstructionAverage.getAverage() * 100.0)
            let tempSleepDeltaAverage = Int(self.timingStats.sleepDeltaAverage.getAverage().rounded())
            
            // Access properties of tiview.
            let tempFps = self.tiview.fps
            let tempFrameTimeAverage = String(format: "%.2f", (self.tiview.frameTimeAverage.getAverage() / 10000.0).rounded() / 100.0)
            let tempFrameJitterAverage = Int(self.tiview.frameJitterAverage.getAverage().rounded())
            let tempSlowFramePercentage = String(format: "%.2f%%", self.tiview.slowFrameAverage.getAverage() * 100.0)
            
            return (tempInstructionTimeAverage, tempInstructionDeltaAverage, tempSlowInstructionPercentage, tempSleepDeltaAverage, tempFps, tempFrameTimeAverage, tempFrameJitterAverage, tempSlowFramePercentage)
        }.value

        await MainActor.run {
            self.instructionTimeAverage = newInstructionTimeAverage
            self.instructionDeltaAverage = newInstructionDeltaAverage
            self.slowInstructionPercentage = newSlowInstructionPercentage
            self.sleepDeltaAverage = newSleepDeltaAverage
            
            self.fps = newFps
            self.frameTimeAverage = newFrameTimeAverage
            self.frameJitterAverage = newFrameJitterAverage
            self.slowFramePercentage = newSlowFramePercentage
        }
    }
}

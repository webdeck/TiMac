//
//  TimingStatsViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/6/24.
//

import Foundation

class TimingStatsViewModel: RefreshableViewModel {
    private var cpu = TMS9900CPU.shared
    private var tiview = TI994AViewModel.shared
    
    @Published private(set) var instructionTimeAverage: Int = 0
    @Published private(set) var instructionsPerSecondAverage: Int = 0
    @Published private(set) var instructionDeltaAverage: Int = 0
    @Published private(set) var sleepTimeAverage: Int = 0
    @Published private(set) var slowInstructionPercentage: Double = 0
    @Published private(set) var sleepDeltaAverage: Int = 0
    @Published private(set) var cumulativeLateNS: Int = 0
    @Published private(set) var fps: Int = 0
    @Published private(set) var frameTimeAverage: Int = 0
    @Published private(set) var slowFramePercentage: Double = 0
    
    
    override func refresh() {
        cpu.lock.withLock {
            instructionTimeAverage = Int(cpu.instructionTimeAverage.getAverage().rounded())
            instructionsPerSecondAverage = Int(cpu.instructionsPerSecondAverage.getAverage().rounded())
            instructionDeltaAverage = Int(cpu.instructionDeltaAverage.getAverage().rounded())
            sleepTimeAverage = Int(cpu.sleepTimeAverage.getAverage().rounded())
            slowInstructionPercentage = cpu.slowInstructionAverage.getAverage() * 100.0
            sleepDeltaAverage = Int(cpu.sleepDeltaAverage.getAverage().rounded())
            cumulativeLateNS = Int(cpu.cumulativeLateNS)
        }
        
        fps = tiview.fps
        frameTimeAverage = Int(tiview.frameTimeAverage.getAverage().rounded())
        slowFramePercentage = tiview.slowFrameAverage.getAverage() * 100.0
    }
}

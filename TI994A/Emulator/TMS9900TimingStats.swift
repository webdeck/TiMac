//
//  TMS9900TimingStats.swift
//  TI994A
//
//  Created by Mike Riccio on 2/5/24.
//

import Foundation


struct TMS9900TimingStats {
    var totalInstructionTime: Int = 0   // running total of wall clock time executing instructions
    var totalInstructionDelta: Int = 0  // running total difference of expected execution time vs wall clock time - negative is too fast, positive is too slow
    var totalSleepTime: Int = 0
    var totalSleepDelta: Int = 0
    var totalLateTime: Int = 0
    var currentCumulativeLateTime: Int = 0
    var slowInstructions: Int = 0
    var instructionCount: Int = 1
    
    var averageInstructionTime: Int {
        return totalInstructionTime / instructionCount
    }
    
    var averageInstructionDelta: Int {
        return totalInstructionDelta / instructionCount
    }
    
    var averageSleepTime: Int {
        return totalSleepTime / instructionCount
    }
    
    var averageSleepDelta: Int {
        return totalSleepDelta / instructionCount
    }
    
    var averageLateTime: Int {
        return totalLateTime / instructionCount
    }
    
    var slowInstructionPercentage: Double {
        return (Double(slowInstructions) / Double(instructionCount) * 100.0)
    }
}

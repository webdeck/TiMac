//
//  TMS9900TimingStats.swift
//  TI994A
//
//  Created by Mike Riccio on 2/5/24.
//

import Foundation


struct TMS9900TimingStats {
    var totalInstructionTime: Int = 0
    var totalInstructionDelta: Int = 0
    var totalSleepTime: Int = 0
    var slowInstructions: Int = 0
    var instructionCount: Int = 0
    
    var averageInstructionTime: Int {
        if (instructionCount > 0) {
            return totalInstructionTime / instructionCount
        } else {
            return 0
        }
    }
    
    var averageInstructionDelta: Int {
        if (instructionCount > 0) {
            return totalInstructionDelta / instructionCount
        } else {
            return 0
        }
    }
    
    var averageSleepTime: Int {
        if (instructionCount > 0) {
            return totalSleepTime / instructionCount
        } else {
            return 0
        }
    }
    
    var slowInstructionPercentage: Double {
        if (instructionCount > 0) {
            return (Double(slowInstructions) / Double(instructionCount) * 100.0)
        } else {
            return 0.0
        }
    }
}

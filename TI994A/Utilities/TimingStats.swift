//
//  TimingStats.swift
//  TI994A
//
//  Created by Mike Riccio on 7/7/24.
//

import Foundation


class TimingStats {
    static let shared = TimingStats()
    
    var instructionTimeAverage = RollingAverage(windowSize: 1_000)
    var instructionDeltaAverage = RollingAverage(windowSize: 1_000)
    var slowInstructionAverage = RollingAverage(windowSize: 1_000)
    var sleepDeltaAverage = RollingAverage(windowSize: 1_000)
    var slowOpcodeAverages: [String: RollingAverage] = [:]
        
    
    public func addInstructionTimingStats(instruction: TMS9900Instruction,
                                          instructionCycleNS: dispatch_time_t,
                                          instructionDispatchTime: dispatch_time_t,
                                          nextInstructionTime: dispatch_time_t) {
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsedInstructionNS = now - instructionDispatchTime
        instructionTimeAverage.addValue(Int(elapsedInstructionNS))
        
        if (elapsedInstructionNS <= instructionCycleNS) {
            let sleepTime: Int = Int(instructionCycleNS - elapsedInstructionNS)
            instructionDeltaAverage.addValue(-sleepTime)
            slowInstructionAverage.addValue(0)
            addSlowOpcode(opcodeName: instruction.opcodeName ?? "DATA", isSlow: false)
       }
        else {
            let slowTime: Int = Int(elapsedInstructionNS - instructionCycleNS)
            instructionDeltaAverage.addValue(slowTime)
            slowInstructionAverage.addValue(1)
            addSlowOpcode(opcodeName: instruction.opcodeName ?? "DATA", isSlow: true)
       }
    }
    
    private func addSlowOpcode(opcodeName: String, isSlow: Bool) {
        let value = (isSlow) ? 1 : 0
        if let slowOpcodeAverage: RollingAverage = slowOpcodeAverages[opcodeName] {
            slowOpcodeAverage.addValue(value)
        }
        else {
            let slowOpcodeAverage = RollingAverage(windowSize: 100)
            slowOpcodeAverage.addValue(value)
            slowOpcodeAverages[opcodeName] = slowOpcodeAverage
        }
    }
    
    public func getSlowOpcodeAveragesAsString() -> String {
        var result = ""
        var i = 0
        for (opcodeName, slowOpcodeAverage) in slowOpcodeAverages.sorted(by: { $0.key < $1.key }) {
            result += opcodeName.padding(toLength: 5, withPad: " ", startingAt: 0) +
                      String(format: "%.2f%%", slowOpcodeAverage.getAverage() * 100.0).leftPad(toLength: 7)
            i = i + 1
            if (i == 4) {
                result += "\n"
                i = 0
            } else {
                result += "    "
            }
        }

        return result
    }
}


public extension String {
    func leftPad(toLength: Int) -> String {
        if (count < toLength) {
            return "".padding(toLength: toLength - count, withPad: " ", startingAt: 0) + self
        } else {
            return self
        }
    }
}


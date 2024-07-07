//
//  Timing.swift
//  TI994A
//
//  Created by Mike Riccio on 7/7/24.
//

import Foundation


class Timing {
    static func delayUntil(_ targetAwakeTime: dispatch_time_t) {
        var now = DispatchTime.now().uptimeNanoseconds
        while (now < targetAwakeTime) {
            now = DispatchTime.now().uptimeNanoseconds
        }
        
        TimingStats.shared.sleepDeltaAverage.addValue(Int(now - targetAwakeTime))
    }
}

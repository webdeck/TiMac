//
//  Timing.swift
//  TI994A
//
//  Created by Mike Riccio on 7/7/24.
//

import Foundation


class Timing {
    /// Spins until the target time and records how late it woke in the CPU timing
    /// statistics. Only the CPU thread should call this; use `spinUntil` elsewhere.
    static func delayUntil(_ targetAwakeTime: dispatch_time_t) {
        let now = spinUntil(targetAwakeTime)
        TimingStats.shared.sleepDeltaAverage.addValue(Int(now - targetAwakeTime))
    }

    /// Spins until the target time without touching any shared statistics, so it is
    /// safe to call from any thread. Returns the time it actually woke.
    @discardableResult
    static func spinUntil(_ targetAwakeTime: dispatch_time_t) -> dispatch_time_t {
        var now = DispatchTime.now().uptimeNanoseconds
        while (now < targetAwakeTime) {
            now = DispatchTime.now().uptimeNanoseconds
        }
        return now
    }
}

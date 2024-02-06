//
//  TimingStatsViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/6/24.
//

import Foundation

class TimingStatsViewModel: RefreshableViewModel {
    private var cpu = TMS9900CPU.shared
    
    @Published private(set) var timingStats = TMS9900TimingStats()
    @Published private(set) var cumulativeSleepDeltaAverage: Int = 0

    
    override func refresh() {
        cpu.lock.withLock {
            timingStats = cpu.getAndResetTimingStats()
            cumulativeSleepDeltaAverage = cpu.cumulativeSleepDeltaAverage
        }
    }
}

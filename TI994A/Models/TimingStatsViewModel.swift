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
    
    @Published private(set) var timingStats = TMS9900TimingStats()
    @Published private(set) var cumulativeSleepDeltaAverage: Int = 0
    @Published private(set) var vdpTimingStats = TMS9918ATimingStats()

    
    override func refresh() {
        cpu.lock.withLock {
            timingStats = cpu.getAndResetTimingStats()
            cumulativeSleepDeltaAverage = cpu.cumulativeSleepDeltaAverage
        }
        vdpTimingStats = tiview.getAndResetTimingStats()
    }
}

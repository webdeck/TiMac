//
//  SlowOpcodeStatsViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 7/7/24.
//

import Foundation


@MainActor
@Observable
final class SlowOpcodeStatsViewModel: RefreshableViewModel {
    @ObservationIgnored private let timingStats = TimingStats.shared

    private(set) var slowOpcodeStats: String = ""

    func refresh() {
        update(\.slowOpcodeStats, to: timingStats.getSlowOpcodeAveragesAsString())
    }
}

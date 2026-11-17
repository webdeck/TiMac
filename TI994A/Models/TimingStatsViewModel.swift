//
//  TimingStatsViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/6/24.
//

import Foundation

@MainActor
@Observable
final class TimingStatsViewModel: RefreshableViewModel {
    @ObservationIgnored private let timingStats = TimingStats.shared
    @ObservationIgnored private let emulatorViewModel: TI994AViewModel

    private(set) var instructionTimeAverage: Int = 0
    private(set) var instructionDeltaAverage: Int = 0
    private(set) var slowInstructionPercentage: String = "0.00%"
    private(set) var sleepDeltaAverage: Int = 0
    private(set) var fps: Int = 0
    private(set) var frameTimeAverage: String = "0.00"
    private(set) var frameJitterAverage: Int = 0
    private(set) var slowFramePercentage: String = "0.00%"


    init(emulatorViewModel: TI994AViewModel) {
        self.emulatorViewModel = emulatorViewModel
    }

    func refresh() {
        update(\.instructionTimeAverage, to: Int(timingStats.instructionTimeAverage.getAverage().rounded()))
        update(\.instructionDeltaAverage, to: Int(timingStats.instructionDeltaAverage.getAverage().rounded()))
        update(\.slowInstructionPercentage, to: String(format: "%.2f%%", timingStats.slowInstructionAverage.getAverage() * 100.0))
        update(\.sleepDeltaAverage, to: Int(timingStats.sleepDeltaAverage.getAverage().rounded()))

        update(\.fps, to: emulatorViewModel.fps)
        update(\.frameTimeAverage, to: String(format: "%.2f", (emulatorViewModel.frameTimeAverage.getAverage() / 10000.0).rounded() / 100.0))
        update(\.frameJitterAverage, to: Int(emulatorViewModel.frameJitterAverage.getAverage().rounded()))
        update(\.slowFramePercentage, to: String(format: "%.2f%%", emulatorViewModel.slowFrameAverage.getAverage() * 100.0))
    }
}

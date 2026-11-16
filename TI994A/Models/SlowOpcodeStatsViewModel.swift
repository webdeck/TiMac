//
//  SlowOpcodeStatsViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 7/7/24.
//

import Foundation


class SlowOpcodeStatsViewModel: RefreshableViewModel {
    private var timingStats = TimingStats.shared
    
    @Published private(set) var slowOpcodeStats: String = ""
    
    override func refresh() async { // Make refresh async
        let newSlowOpcodeStats = await Task.detached(priority: .userInitiated) { () -> String in
            return self.timingStats.getSlowOpcodeAveragesAsString()
        }.value
        
        await MainActor.run {
            self.slowOpcodeStats = newSlowOpcodeStats
        }
    }
}

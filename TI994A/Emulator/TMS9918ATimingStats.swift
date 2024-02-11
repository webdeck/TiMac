//
//  TMS9918ATimingStats.swift
//  TI994A
//
//  Created by Mike Riccio on 2/10/24.
//

import Foundation

struct TMS9918ATimingStats {
    var totalFrameTime: Int = 0   // running total of wall clock time rendering frames
    var slowFrames: Int = 0
    var frameCount: Int = 1
    
    var averageFrameTime: Int {
        return totalFrameTime / frameCount
    }
    
    var slowFramesPercentage: Double {
        return (Double(slowFrames) / Double(frameCount) * 100.0)
    }

}

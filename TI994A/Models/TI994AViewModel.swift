//
//  TI994AViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import SwiftUI
import Observation // Import Observation framework

@Observable
class TI994AViewModel: RefreshableViewModel {
    static let shared = TI994AViewModel(windowId: .emulator)
    
    var backgroundImage: Image
    var screenImage: Image
    var isScreenVisible: Bool
    
    var frameTimeAverage = RollingAverage(windowSize: 60)
    var slowFrameAverage = RollingAverage(windowSize: 60)
    var frameJitterAverage = RollingAverage(windowSize: 60)
    var fps: Int = 0
    
    private var vdp = TMS9918AVDP.shared
    private var backgroundColorNumber: Int
    // Fix: Added the missing declaration for lastVdpFrameCounter
    private var lastVdpFrameCounter: Int = 0 

    private let maxFrameTimeNanoseconds = dispatch_time_t(16_666_666)
    private var frameCount: Int = 0
    private var nextSecond: dispatch_time_t = 0
    private var nextFrameTime: dispatch_time_t = 0

    
    override init(windowId: AppWindowId) {
        // Fix: Directly reference TMS9918AVDP.shared to avoid accessing 'self' before super.init.
        backgroundImage = Image(nsImage: TMS9918AVDP.shared.getBlankScreenBitmap().image!)
        screenImage = Image(nsImage: TMS9918AVDP.shared.getScreenBitmap().image!)
        isScreenVisible = !TMS9918AVDP.shared.isScreenBlanked()
        backgroundColorNumber = TMS9918AVDP.shared.getBackgroundColorNumber()
        
        super.init(windowId: windowId)
        // Initialize counter after super.init, ensuring vdp is available.
        self.lastVdpFrameCounter = vdp.frameUpdateCounter
    }
    
    override func refresh() async {
        // This refresh is now purely a state reader. The actual VDP rendering
        // is driven by the TMS9900CPU's emulation loop.
        
        await MainActor.run {
            let currentTime = DispatchTime.now().uptimeNanoseconds
            
            if (currentTime > self.nextSecond) {
                self.fps = self.frameCount
                self.frameCount = 0
                self.nextSecond = currentTime + NSEC_PER_SEC
            }
            
            // Check if VDP has rendered a new frame
            if (self.vdp.frameUpdateCounter != self.lastVdpFrameCounter) {
                self.lastVdpFrameCounter = self.vdp.frameUpdateCounter
                
                let backgroundColor = self.vdp.getBackgroundColorNumber()
                if (backgroundColor != self.backgroundColorNumber) {
                    self.backgroundColorNumber = backgroundColor
                    self.backgroundImage = Image(nsImage: self.vdp.getBlankScreenBitmap().image!)
                }

                let visible = !self.vdp.isScreenBlanked()
                if (visible != self.isScreenVisible) {
                    self.isScreenVisible = visible
                }

                if (visible) {
                    self.screenImage = Image(nsImage: self.vdp.getScreenBitmap().image!)
                }

                // Update stats only if a new frame was rendered
                self.frameCount += 1

                if (self.nextFrameTime == 0) {
                    self.nextFrameTime = currentTime
                }

                if (self.nextFrameTime > currentTime) {
                    self.frameJitterAverage.addValue(Int(self.nextFrameTime - currentTime))
                } else {
                    self.frameJitterAverage.addValue(-Int(currentTime - self.nextFrameTime))
                }
                self.nextFrameTime = currentTime + self.maxFrameTimeNanoseconds

                let renderTimeNanoseconds = currentTime - self.vdp.frameStartTime
                self.frameTimeAverage.addValue(Int(renderTimeNanoseconds))
                self.slowFrameAverage.addValue((renderTimeNanoseconds > self.maxFrameTimeNanoseconds) ? 1 : 0)
            }
        }
    }
}

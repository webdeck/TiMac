//
//  TI994AViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import SwiftUI


class TI994AViewModel: RefreshableViewModel {
    static let shared = TI994AViewModel(windowId: .emulator)
    
    @Published var backgroundImage: Image
    @Published var screenImage: Image
    @Published var isScreenVisible: Bool
    
    var frameTimeAverage = RollingAverage(windowSize: 60)
    var slowFrameAverage = RollingAverage(windowSize: 60)
    var frameJitterAverage = RollingAverage(windowSize: 60)
    var fps: Int = 0
    
    private var vdp = TMS9918AVDP.shared
    private var backgroundColorNumber: Int

    private let maxFrameTimeNanoseconds = dispatch_time_t(16_666_666)
    private var frameCount: Int = 0
    private var nextSecond: dispatch_time_t = 0
    private var nextFrameTime: dispatch_time_t = 0

    
    override init(windowId: AppWindowId) {
        backgroundImage = Image(nsImage: vdp.getBlankScreenBitmap().image!)
        screenImage = Image(nsImage: vdp.getScreenBitmap().image!)
        isScreenVisible = !vdp.isScreenBlanked()
        backgroundColorNumber = vdp.getBackgroundColorNumber()
        super.init(windowId: windowId)
    }
    
    override func refresh() {
        let startTime = DispatchTime.now().uptimeNanoseconds
        if (nextFrameTime == 0) {
            nextFrameTime = startTime
        }

        if (startTime > nextSecond) {
            fps = frameCount
            frameCount = 0
            nextSecond = startTime + NSEC_PER_SEC
        }
        
        let rendered = vdp.refresh()

        if (rendered) {
            let backgroundColor = vdp.getBackgroundColorNumber()
            if (backgroundColor != backgroundColorNumber) {
                backgroundColorNumber = backgroundColor
                backgroundImage = Image(nsImage: vdp.getBlankScreenBitmap().image!)
            }

            let visible = !vdp.isScreenBlanked()
            if (visible != isScreenVisible) {
                isScreenVisible = visible
            }

            if (visible) {
                screenImage = Image(nsImage: vdp.getScreenBitmap().image!)
            }

            // Update stats
            frameCount += 1

            if (nextFrameTime > startTime) {
                frameJitterAverage.addValue(Int(nextFrameTime - startTime))
            } else {
                frameJitterAverage.addValue(-Int(startTime - nextFrameTime))
            }
            nextFrameTime = startTime + 16_666_666

            let endTime = DispatchTime.now().uptimeNanoseconds
            let renderTimeNanoseconds = endTime - startTime
            frameTimeAverage.addValue(Int(renderTimeNanoseconds))
            slowFrameAverage.addValue((renderTimeNanoseconds > maxFrameTimeNanoseconds) ? 1 : 0)
        }
    }
}

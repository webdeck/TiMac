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
    var fps: Int = 0
    
    private var vdp = TMS9918AVDP.shared
    private var backgroundColorNumber: Int

    private let maxFrameTimeNanoseconds = dispatch_time_t(16_666_666)
    private var frameCount: Int = 0
    private var nextSecond: dispatch_time_t = 0

    
    override init(windowId: AppWindowId) {
        backgroundImage = Image(nsImage: vdp.getBlankScreenBitmap().image!)
        screenImage = Image(nsImage: vdp.getScreenBitmap().image!)
        isScreenVisible = !vdp.isScreenBlanked()
        backgroundColorNumber = vdp.getBackgroundColorNumber()
        super.init(windowId: windowId)
    }
    
    override func refresh() {
        let startTime = DispatchTime.now().uptimeNanoseconds
        
        if (startTime > nextSecond) {
            fps = frameCount
            frameCount = 0
            nextSecond = startTime + NSEC_PER_SEC
        }
        else if (frameCount >= 60) {
            // Cap at 60 FPS
            return
        }
        
        vdp.refresh()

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
            if let bitmap = vdp.getScreenBitmapIfChanged() {
                screenImage = Image(nsImage: bitmap.image!)
            }
        }

        let endTime = DispatchTime.now().uptimeNanoseconds
        
        let renderTimeNanoseconds = endTime - startTime
        
        frameCount += 1
        frameTimeAverage.addValue(Int(renderTimeNanoseconds))
        slowFrameAverage.addValue((renderTimeNanoseconds > maxFrameTimeNanoseconds) ? 1 : 0)
    }
}

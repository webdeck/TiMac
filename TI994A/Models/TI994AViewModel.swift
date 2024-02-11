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
    
    private var vdp = TMS9918AVDP.shared
    private var backgroundColorNumber: Int

    private let maxFrameTimeNanoseconds = dispatch_time_t(16_666_666)
    private var timingStats = TMS9918ATimingStats()

    
    override init(windowId: AppWindowId) {
        backgroundImage = Image(nsImage: vdp.getBlankScreenBitmap().image!)
        screenImage = Image(nsImage: vdp.getScreenBitmap().image!)
        isScreenVisible = !vdp.isScreenBlanked()
        backgroundColorNumber = vdp.getBackgroundColorNumber()
        super.init(windowId: windowId)
    }
    
    override func refresh() {
        let startTime = DispatchTime.now().uptimeNanoseconds
        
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
        
        timingStats.totalFrameTime += Int(renderTimeNanoseconds)
        timingStats.frameCount += 1

        if (renderTimeNanoseconds > maxFrameTimeNanoseconds) {
            timingStats.slowFrames += 1
//            print("Long render: \(renderTimeNanoseconds / NSEC_PER_MSEC)ms")
        }
        
        //objectWillChange.send()
    }
    
    
    func getAndResetTimingStats() -> TMS9918ATimingStats {
        let stats = timingStats
        timingStats = TMS9918ATimingStats()
        return stats
    }
}

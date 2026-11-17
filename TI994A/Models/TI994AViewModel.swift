//
//  TI994AViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import SwiftUI

/// Presents the VDP's most recent frame. The VDP renders on the emulator thread and
/// publishes a finished `CGImage`; this model only wraps it, so the main thread does
/// no pixel work.
@MainActor
@Observable
final class TI994AViewModel: RefreshableViewModel {
    private(set) var backgroundImage: Image
    private(set) var screenImage: Image?
    private(set) var isScreenVisible: Bool

    // Frame statistics, read by TimingStatsViewModel. No view observes these directly.
    @ObservationIgnored let frameTimeAverage = RollingAverage(windowSize: 60)
    @ObservationIgnored let slowFrameAverage = RollingAverage(windowSize: 60)
    @ObservationIgnored let frameJitterAverage = RollingAverage(windowSize: 60)
    @ObservationIgnored private(set) var fps: Int = 0

    @ObservationIgnored private let vdp = TMS9918AVDP.shared
    @ObservationIgnored private let backgroundImages: [Image]
    @ObservationIgnored private var backgroundColorNumber: Int
    @ObservationIgnored private var lastFrameCounter: Int = 0

    @ObservationIgnored private let maxFrameTimeNanoseconds: UInt64 = 16_666_666
    @ObservationIgnored private var frameCount: Int = 0
    @ObservationIgnored private var nextSecond: UInt64 = 0
    @ObservationIgnored private var nextFrameTime: UInt64 = 0


    init() {
        let vdp = TMS9918AVDP.shared
        // The border images are static per palette entry; build them once.
        backgroundImages = (0..<16).map { Image(nsImage: vdp.getBlankScreenBitmap(colorNumber: $0).image!) }
        backgroundColorNumber = vdp.getBackgroundColorNumber()
        backgroundImage = backgroundImages[backgroundColorNumber]
        isScreenVisible = !vdp.isScreenBlanked()
        screenImage = nil
    }

    func refresh() {
        let now = DispatchTime.now().uptimeNanoseconds

        if (now > nextSecond) {
            fps = frameCount
            frameCount = 0
            nextSecond = now + NSEC_PER_SEC
        }

        // Nothing to do until the VDP has finished another frame.
        guard let frame = vdp.latestFrame(ifNewerThan: lastFrameCounter) else { return }
        lastFrameCounter = frame.counter

        if (frame.backgroundColorNumber != backgroundColorNumber) {
            backgroundColorNumber = frame.backgroundColorNumber
            backgroundImage = backgroundImages[backgroundColorNumber]
        }

        let visible = !frame.isScreenBlanked
        update(\.isScreenVisible, to: visible)
        if (visible), let cgImage = frame.image {
            screenImage = Image(decorative: cgImage, scale: 1)
        }

        // Frame statistics
        frameCount += 1

        if (nextFrameTime == 0) {
            nextFrameTime = now
        }
        if (nextFrameTime > now) {
            frameJitterAverage.addValue(Int(nextFrameTime - now))
        } else {
            frameJitterAverage.addValue(-Int(now - nextFrameTime))
        }
        nextFrameTime = now + maxFrameTimeNanoseconds

        frameTimeAverage.addValue(Int(frame.renderTimeNanoseconds))
        slowFrameAverage.addValue((frame.renderTimeNanoseconds > maxFrameTimeNanoseconds) ? 1 : 0)
    }
}

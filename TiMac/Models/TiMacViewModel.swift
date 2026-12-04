//
//  TiMacViewModel.swift
//  TiMac
//
//  Created by Mike Riccio on 2/3/24.
//

import SwiftUI

/// Presents the VDP's most recent frame. The VDP renders on the emulator thread and
/// publishes a finished `CGImage`; this model only wraps it, so the main thread does
/// no pixel work.
@MainActor
@Observable
final class TiMacViewModel: RefreshableViewModel {
    private(set) var backgroundImage: Image
    private(set) var screenImage: Image?
    private(set) var isScreenVisible: Bool
    /// The frame is the whole screen, border included (pico9918-core).
    private(set) var screenIncludesBorder = false
    /// The window title: the console being emulated, which Settings can change
    private(set) var consoleTitle = Console.current.title

    // Frame statistics, read by TimingStatsViewModel. No view observes these directly.
    @ObservationIgnored let frameTimeAverage = RollingAverage(windowSize: 60)
    @ObservationIgnored let slowFrameAverage = RollingAverage(windowSize: 60)
    @ObservationIgnored let frameJitterAverage = RollingAverage(windowSize: 60)
    @ObservationIgnored private(set) var fps: Int = 0

    /// The VDP fitted, which Settings can change.
    private var vdp: VideoDisplayProcessor { VDP.current }
    @ObservationIgnored private let backgroundImages: [Image]
    @ObservationIgnored private var backgroundColorNumber: Int
    @ObservationIgnored private var lastFrameCounter: Int = 0

    private var maxFrameTimeNanoseconds: UInt64 { VDPRenderClock.frameNanoseconds }
    @ObservationIgnored private var frameCount: Int = 0
    @ObservationIgnored private var nextSecond: UInt64 = 0
    @ObservationIgnored private var nextFrameTime: UInt64 = 0
    /// Set by AppModel while frames refresh live. Paused, stepped or forced refreshes aren't
    /// timed, so a pause doesn't count as one very late frame.
    @ObservationIgnored var isTimingFrames = false {
        didSet { nextFrameTime = 0 }
    }


    init() {
        let vdp = TMS9918AVDP.shared    // its border images (it draws no border itself)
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

        update(\.consoleTitle, to: Console.current.title)

        // Nothing to do until the VDP has finished another frame.
        guard let frame = vdp.latestFrame(ifNewerThan: lastFrameCounter) else { return }
        lastFrameCounter = frame.counter

        if (frame.backgroundColorNumber != backgroundColorNumber) {
            backgroundColorNumber = frame.backgroundColorNumber
            backgroundImage = backgroundImages[backgroundColorNumber]
        }

        let visible = !frame.isScreenBlanked
        update(\.isScreenVisible, to: visible)
        update(\.screenIncludesBorder, to: frame.includesBorder)
        if (visible), let cgImage = frame.image {
            screenImage = Image(decorative: cgImage, scale: 1)
        }

        // Frame statistics
        frameCount += 1

        if (isTimingFrames) {
            // The first frame after a resume only sets the baseline
            if (nextFrameTime > now) {
                frameJitterAverage.addValue(Int(nextFrameTime - now))
            } else if (nextFrameTime > 0) {
                frameJitterAverage.addValue(-Int(now - nextFrameTime))
            }
            nextFrameTime = now + maxFrameTimeNanoseconds
        }

        frameTimeAverage.addValue(Int(frame.renderTimeNanoseconds))
        slowFrameAverage.addValue((frame.renderTimeNanoseconds > maxFrameTimeNanoseconds) ? 1 : 0)
    }
}


/// The emulator window's size: 1x, 2x or 4x the TI's 256x192 screen, border included.
///
/// The chosen scale is saved in UserDefaults. A scale is offered only if the window
/// would fit on its screen's visible area; when the saved scale doesn't fit (a smaller
/// display, or the window moved), the largest one that fits is shown instead, and the
/// saved choice comes back once it fits again.
@MainActor
@Observable
final class EmulatorWindowScale {
    static let shared = EmulatorWindowScale()

    static let scales = [1, 2, 4]
    /// TI screen plus a 10-pixel border on each side, in TI pixels.
    static let baseWidth: CGFloat = 256 + 20
    /// The F18A's 30 rows (240 lines) fit; 192-line screens get 24 lines of border above and below.
    static let baseHeight: CGFloat = 240

    private static let defaultsKey = "EmulatorWindowScale"

    /// The scale the user chose.
    private(set) var preferredScale: Int
    /// The largest scale whose window fits on the window's screen.
    private(set) var largestFittingScale: Int = 4
    /// In full screen the content fills the screen, and the TI screen is scaled to fit it.
    private(set) var isFullScreen = false
    /// The full-screen content size, in points.
    private(set) var fullScreenSize: CGSize = .zero
    /// Points per TI pixel in full screen: the largest that fits, in whole device pixels.
    private(set) var fullScreenScale: CGFloat = 1
    private var windowIsOpen = false

    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// The scale actually shown in a window.
    var scale: Int {
        Self.scales.last { $0 <= preferredScale && $0 <= largestFittingScale } ?? 1
    }

    /// Points per TI pixel for the screen as shown: the menu's scale, or the full-screen fit.
    var displayScale: CGFloat {
        isFullScreen ? fullScreenScale : CGFloat(scale)
    }

    /// The emulator view's size: the window's content, or the whole screen.
    var contentSize: CGSize {
        isFullScreen ? fullScreenSize : Self.contentSize(for: scale)
    }

    private init() {
        let saved = UserDefaults.standard.integer(forKey: Self.defaultsKey)
        preferredScale = Self.scales.contains(saved) ? saved : 2
    }

    static func contentSize(for scale: Int) -> CGSize {
        CGSize(width: baseWidth * CGFloat(scale), height: baseHeight * CGFloat(scale))
    }

    func fits(_ scale: Int) -> Bool {
        !isFullScreen && scale <= largestFittingScale
    }

    /// Whether the emulator window is open, for the Full Screen command.
    var hasWindow: Bool {
        windowIsOpen
    }

    /// Enters or leaves full screen with the emulator window, whichever window is key.
    func toggleFullScreen() {
        guard let window = window else { return }
        allowFullScreen()
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)
    }

    /// SwiftUI gives a `.contentSize` window `fullScreenNone`, no `.resizable` and a full-screen size
    /// no bigger than the window, and AppKit refuses full screen for each. The content's fixed frame
    /// still sets the window's minimum and maximum size, so the window can't be resized by hand.
    /// Also takes away the close button (and Close, ⌘W): the emulator window stays open.
    /// SwiftUI resets the flags at times, so this runs again then.
    private func allowFullScreen() {
        guard let window = window else { return }
        window.styleMask.remove(.closable)
        window.collectionBehavior.remove(.fullScreenNone)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.styleMask.insert(.resizable)
        window.maxFullScreenContentSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    }

    func setScale(_ scale: Int) {
        guard Self.scales.contains(scale), fits(scale) else { return }
        preferredScale = scale
        UserDefaults.standard.set(scale, forKey: Self.defaultsKey)
    }

    /// Tracks the emulator window so the fitting scales follow its screen.
    func attach(to window: NSWindow) {
        guard window !== self.window else { return }
        self.window = window
        windowIsOpen = true
        allowFullScreen()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = [
            NotificationCenter.default.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { self.setFullScreen(true) }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated {
                    self.setFullScreen(false)
                    // SwiftUI resets the window's flags as it resizes it back; after that, for the green button
                    DispatchQueue.main.async { self.allowFullScreen() }
                }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { self.allowFullScreen() }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated {
                    // Reopening attaches the window again
                    self.windowIsOpen = false
                    self.window = nil
                    self.isFullScreen = false
                }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeScreenNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { self.updateFit() }
            },
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { self.updateFit() }
            },
        ]
        // macOS restores a window that was in full screen when the app quit, in a Space it never shows
        // and at its windowed size; bring it back as a window instead.
        if (window.styleMask.contains(.fullScreen)) {
            window.toggleFullScreen(nil)
        }
        updateFit()
    }

    private func setFullScreen(_ fullScreen: Bool) {
        if (fullScreen) {
            updateFullScreenFit()
        }
        isFullScreen = fullScreen
        if (!fullScreen) {
            updateFit()
        }
    }

    /// The TI screen and border scaled as large as the screen allows, keeping its shape, in whole device pixels
    /// so nearest-neighbor draws every TI pixel the same size.
    private func updateFullScreenFit() {
        guard let screen = window?.screen ?? NSScreen.main else { return }
        let size = screen.frame.size
        let backing = screen.backingScaleFactor
        let fit = min(size.width / Self.baseWidth, size.height / Self.baseHeight)
        fullScreenSize = size
        fullScreenScale = max(1, (fit * backing).rounded(.down)) / backing
    }

    private func updateFit() {
        if (isFullScreen) {
            updateFullScreenFit()
            return
        }
        guard let screen = window?.screen ?? NSScreen.main else { return }
        let available = screen.visibleFrame.size
        let styleMask = window?.styleMask ?? [.titled, .closable, .miniaturizable]
        let fitting = Self.scales.last { scale in
            let content = NSRect(origin: .zero, size: Self.contentSize(for: scale))
            let frame = NSWindow.frameRect(forContentRect: content, styleMask: styleMask)
            return frame.width <= available.width && frame.height <= available.height
        } ?? 1
        if (fitting != largestFittingScale) {
            largestFittingScale = fitting
        }
    }
}


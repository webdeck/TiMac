//
//  TiMacViewModel.swift
//  TiMac
//
//  Created by Mike Riccio on 2/3/24.
//

import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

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
    /// The frame shown, for the display filters
    private(set) var frame: VDPFrame?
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
        self.frame = frame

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


/// Edit > Copy Screen Text and View > Save Screenshot…
@MainActor
enum ScreenCapture {
    /// Copies the screen's characters, without the blank rows above and below them.
    static func copyText() {
        guard !NSApp.isShowingModal else { return }
        guard VDP.current.showsText else {
            show("The screen can't be copied as text", "The program is showing graphics rather than characters. Use View > Save Screenshot… instead.")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(VDP.current.screenText().trimmingCharacters(in: .newlines), forType: .string)
    }

    /// Asks for a file and saves the screen as it was when the command was chosen.
    static func saveWithPanel() {
        guard !NSApp.isShowingModal, let png = png() else { return }
        let panel = NSSavePanel()
        panel.title = "Save Screenshot"
        panel.prompt = "Save"
        panel.nameFieldStringValue = fileName("png")
        panel.allowedContentTypes = [.png]
        guard let url = Automation.run(panel).first else { return }
        do {
            try png.write(to: url)
        } catch {
            show("Unable to save the screenshot", "\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// The cartridge's name and the time, for a save panel
    static func fileName(_ pathExtension: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = (EmulatorStateModel.cartridgeTitle() ?? "TI-99 4A")
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return "\(name) \(formatter.string(from: Date())).\(pathExtension)"
    }

    nonisolated static let size = CGSize(width: EmulatorWindowScale.baseWidth * 2, height: EmulatorWindowScale.baseHeight * 2)

    private static func png() -> Data? {
        guard let frame = VDP.current.latestFrame(ifNewerThan: -1) else { return nil }
        let settings = DisplayFilterSettings.saved
        if settings.isActive, UserDefaults.standard.bool(forKey: DisplayFilterSettings.screenshotsKey),
           let image = filterSource(frame).flatMap({ DisplayFilterRenderer.image(of: $0, settings) }) {
            return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        }
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        draw(frame, in: context)
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// The picture and its border as the emulator window shows them at 2×, so pixels are square
    /// in every mode (80 columns has half-width pixels).
    nonisolated static func draw(_ frame: VDPFrame, in context: CGContext) {
        let full = CGRect(x: 0, y: 0, width: context.width, height: context.height)
        let scale = full.width / EmulatorWindowScale.baseWidth
        context.interpolationQuality = .none
        if !frame.includesBorder,
           let border = TMS9918AVDP.shared.getBlankScreenBitmap(colorNumber: frame.backgroundColorNumber)
            .image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            context.draw(border, in: full)
        }
        if !frame.isScreenBlanked, let image = frame.image {
            context.draw(image, in: frame.includesBorder ? full : full.insetBy(dx: (full.width - 256 * scale) / 2, dy: (full.height - 192 * scale) / 2))
        }
    }

    /// The frame with its border, unscaled, for `DisplayFilterRenderer`
    nonisolated static func filterSource(_ frame: VDPFrame) -> CGImage? {
        if frame.includesBorder { return frame.image }
        let width = DisplayFilterRenderer.pictureWidth, height = DisplayFilterRenderer.pictureHeight
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        draw(frame, in: context)
        return context.makeImage()
    }

    static func show(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        Automation.show(alert)
    }
}


/// View > Record Movie…: the TI screen and sound, in an H.264 movie
@MainActor
@Observable
final class MovieRecorder: NSObject {
    static let shared = MovieRecorder()

    private(set) var isRecording = false
    @ObservationIgnored private var writer: MovieWriter?

    /// In the emulator window's title bar while recording; a click stops it
    @ObservationIgnored private(set) lazy var button: NSButton = {
        let button = NSButton(image: NSImage(systemSymbolName: "record.circle", accessibilityDescription: "Stop recording")!,
                              target: self, action: #selector(stop))
        button.isBordered = false
        button.contentTintColor = .systemRed
        button.toolTip = "Recording a movie. Click to stop."
        button.isHidden = true
        return button
    }()

    /// Asks for a file, then records until Stop Recording.
    func startWithPanel() {
        guard !isRecording, !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "Record Movie"
        panel.prompt = "Record"
        panel.nameFieldStringValue = ScreenCapture.fileName("mp4")
        panel.allowedContentTypes = [.mpeg4Movie]
        guard let url = Automation.run(panel).first else { return }
        do {
            // The panel has asked about replacing it; AVAssetWriter won't
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            writer = try MovieWriter(url: url) { [weak self] in self?.stop() }
            setRecording(true)
        } catch {
            ScreenCapture.show("Unable to record the movie", "\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    @objc func stop() {
        guard let writer else { return }
        self.writer = nil
        setRecording(false)
        writer.finish { error in
            guard let error else { return }
            DispatchQueue.main.async {
                ScreenCapture.show("The recording stopped early", "\(writer.url.lastPathComponent): \(error.localizedDescription). The movie ends up to a few seconds before that.")
            }
        }
    }

    /// The movie can't be played until it's finished, so quitting waits for that.
    func finishBeforeQuitting() {
        guard let writer else { return }
        self.writer = nil
        let done = DispatchSemaphore(value: 0)
        writer.finish { _ in done.signal() }
        _ = done.wait(timeout: .now() + 10)
    }

    private func setRecording(_ recording: Bool) {
        isRecording = recording
        button.isHidden = !recording
        TitlebarLights.fit()
    }
}


/// Writes one movie. Its times are host times since it began: a frame's when it's seen, and a
/// sound's when the CPU wrote it, so they line up although sound plays 40 ms behind. Everything
/// but `addAudio` runs on `queue`.
final class MovieWriter {
    // The one recording, for the audio callback
    private static let currentLock = NSLock()
    private static var current: MovieWriter?

    let url: URL
    private let queue = DispatchQueue(label: "MovieWriter", qos: .userInitiated)
    private let startTime = DispatchTime.now().uptimeNanoseconds
    private let onFailure: () -> Void

    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let pixels: AVAssetWriterInputPixelBufferAdaptor
    private var timer: DispatchSourceTimer?
    private var frameCounter = -1
    private var frameTime = -1.0            // seconds, of the last frame written
    /// Draws the frames with the display filter, if Settings > Video says so when recording starts
    private let filter: DisplayFilterRenderer?

    // Sound arrives at the audio device's 1.79 MHz
    private static let outputRate = 48_000.0
    private static let batchFrames = 65_536 // 37 ms
    private let audio: AVAssetWriterInput
    private let converter: AVAudioConverter
    private var batch: AVAudioPCMBuffer
    private var framesIn = 0
    private var framesOut = 0

    /// Starts recording. `onFailure` is called on the main queue if writing fails (a full disk).
    init(url: URL, onFailure: @escaping () -> Void) throws {
        self.url = url
        self.onFailure = onFailure
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        filter = UserDefaults.standard.bool(forKey: DisplayFilterSettings.moviesKey) ? DisplayFilterRenderer() : nil
        let size = (filter == nil) ? ScreenCapture.size
            : CGSize(width: DisplayFilterRenderer.captureWidth, height: DisplayFilterRenderer.captureHeight)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: (filter == nil) ? 4_000_000 : 12_000_000],
        ])
        video.expectsMediaDataInRealTime = true
        pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Self.outputRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 160_000,
        ])
        audio.expectsMediaDataInRealTime = true
        guard let input = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Int(TMS9919Sound.sampleFrequency)),
                                        channels: 2, interleaved: true),
              let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.outputRate, channels: 2, interleaved: true),
              let converter = AVAudioConverter(from: input, to: output),
              let batch = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(Self.batchFrames)) else {
            throw CocoaError(.featureUnsupported)
        }
        self.converter = converter
        self.batch = batch
        writer.add(video)
        writer.add(audio)
        // Keeps what was recorded so far playable after a full disk or a crash
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        timer.setEventHandler { [unowned self] in addFrame() }
        self.timer = timer
        timer.resume()
        Self.currentLock.withLock { Self.current = self }
    }

    private var now: Double { Double(DispatchTime.now().uptimeNanoseconds - startTime) / 1e9 }

    func finish(_ completion: @escaping (Error?) -> Void) {
        Self.currentLock.withLock { Self.current = nil }
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            guard writer.status == .writing else { return completion(writer.error) }
            // The last picture lasts until now, also if the emulator was paused
            let end = now
            if let frame = VDP.current.latestFrame(ifNewerThan: -1), end > frameTime {
                append(frame, at: end)
            }
            convertBatch()
            video.markAsFinished()
            audio.markAsFinished()
            writer.finishWriting { [self] in completion(writer.status == .completed ? nil : writer.error) }
        }
    }

    // MARK: Video

    private func addFrame() {
        if (writer.status == .failed) {
            timer?.cancel()
            DispatchQueue.main.async(execute: onFailure)
            return
        }
        guard let frame = VDP.current.latestFrame(ifNewerThan: frameCounter) else { return }
        // Evenly spaced by frame count, so the polling's jitter doesn't show; from the clock
        // at first, and after a pause or missed frames
        let duration = Double(VDPRenderClock.frameNanoseconds) / 1e9
        let now = self.now
        var time = frameTime + Double(frame.counter - frameCounter) * duration
        if (frameTime < 0) {
            time = 0
        } else if (abs(time - now) > 1.5 * duration) || (time <= frameTime) {
            time = max(now, frameTime + duration / 2)
        }
        frameCounter = frame.counter
        append(frame, at: time)
    }

    private func append(_ frame: VDPFrame, at time: Double) {
        guard video.isReadyForMoreMediaData, let pool = pixels.pixelBufferPool else { return }
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        guard let pixelBuffer else { return }
        if let filter {
            // The filter chosen now, so changing it shows in the movie
            guard let source = ScreenCapture.filterSource(frame) else { return }
            _ = filter.setSource(source)
            guard filter.draw(.saved, to: pixelBuffer) else { return }
        } else {
            drawSharp(frame, on: pixelBuffer)
        }
        if pixels.append(pixelBuffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: 60_000)) {
            frameTime = time
        }
    }

    private func drawSharp(_ frame: VDPFrame, on pixelBuffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer), width: CVPixelBufferGetWidth(pixelBuffer),
                                   height: CVPixelBufferGetHeight(pixelBuffer), bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue) {
            ScreenCapture.draw(frame, in: context)
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
    }

    // MARK: Sound

    /// The audio callback's stereo samples, and the host time (ns) of the first
    static func addAudio(_ samples: UnsafePointer<Int16>, frames: Int, time: Double) {
        guard let writer = currentLock.withLock({ current }) else { return }
        let data = Data(bytes: samples, count: frames * 4)
        writer.queue.async { writer.addAudio(data, frames: frames, time: time) }
    }

    private func addAudio(_ data: Data, frames: Int, time: Double) {
        guard writer.status == .writing else { return }
        // Follows the sound's own times: silence fills a stall, and what overlaps is dropped
        let rate = converter.inputFormat.sampleRate
        var gap = Int((time - Double(startTime)) * rate / 1e9) - framesIn
        let tolerance = Int(rate / 100)
        guard gap > -tolerance, framesIn > 0 || gap >= 0 else { return }
        if (gap > tolerance) {
            while (gap > 0) {
                let count = min(gap, Self.batchFrames)
                addToBatch(Data(count: count * 4), frames: count)
                gap -= count
            }
        }
        addToBatch(data, frames: frames)
    }

    private func addToBatch(_ data: Data, frames: Int) {
        if (Int(batch.frameLength) + frames > Self.batchFrames) {
            convertBatch()
        }
        data.withUnsafeBytes { raw in
            let target = batch.int16ChannelData![0] + Int(batch.frameLength) * 2
            target.update(from: raw.bindMemory(to: Int16.self).baseAddress!, count: frames * 2)
        }
        batch.frameLength += AVAudioFrameCount(frames)
        framesIn += frames
    }

    private func convertBatch() {
        guard batch.frameLength > 0 else { return }
        defer { batch.frameLength = 0 }
        let capacity = AVAudioFrameCount(Double(batch.frameLength) * Self.outputRate / converter.inputFormat.sampleRate) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return }
        var isUsed = false
        converter.convert(to: output, error: nil) { [batch] _, status in
            status.pointee = isUsed ? .noDataNow : .haveData
            defer { isUsed = true }
            return isUsed ? nil : batch
        }
        guard output.frameLength > 0 else { return }
        let time = CMTime(value: CMTimeValue(framesOut), timescale: CMTimeScale(Self.outputRate))
        framesOut += Int(output.frameLength)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateWithPacketDescriptions(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                                                        formatDescription: output.format.formatDescription, sampleCount: CMItemCount(output.frameLength),
                                                        presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &sample)
        guard let sample, CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                                                                        flags: 0, bufferList: output.audioBufferList) == noErr,
              audio.isReadyForMoreMediaData else { return }
        audio.append(sample)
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
    nonisolated static let baseWidth: CGFloat = 256 + 20
    /// The F18A's 30 rows (240 lines) fit; 192-line screens get 24 lines of border above and below.
    nonisolated static let baseHeight: CGFloat = 240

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


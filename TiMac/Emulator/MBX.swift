//
//  MBX.swift
//  TiMac
//
//  The Milton Bradley MBX plugged into the joystick port: connects `MBXConsole` to the 9901, the
//  sound output, the Mac's microphone, the keypad window and the joysticks. See docs/mbx.md.
//

import AVFoundation
import os

/// What's plugged into the console's joystick port.
enum JoystickPortDevice: String, CaseIterable {
    case joysticks, mechatronicsMouse, mbx, irHandsets

    var title: String {
        switch self {
        case .joysticks: return "Joysticks"
        case .mechatronicsMouse: return "Mechatronics Mouse"
        case .mbx: return "MBX"
        case .irHandsets: return "IR Handsets"
        }
    }

    /// The Geneve takes no MBX; the saved choice is kept for a TI
    var fitsConsole: Bool { self != .mbx || !Console.current.hasTMS9995 }

    static var current: JoystickPortDevice {
        if (UserDefaults.standard.bool(forKey: MBX.defaultsKey) && MBX.hasROM) {
            return JoystickPortDevice.mbx.fitsConsole ? .mbx : .joysticks
        }
        if (UserDefaults.standard.bool(forKey: IRHandsets.defaultsKey)) {
            return .irHandsets
        }
        return UserDefaults.standard.bool(forKey: MechatronicsMouse.defaultsKey) ? .mechatronicsMouse : .joysticks
    }

    static func select(_ device: JoystickPortDevice) {
        UserDefaults.standard.set(device == .mbx, forKey: MBX.defaultsKey)
        UserDefaults.standard.set(device == .mechatronicsMouse, forKey: MechatronicsMouse.defaultsKey)
        UserDefaults.standard.set(device == .irHandsets, forKey: IRHandsets.defaultsKey)
        plugIn()
    }

    /// Plugs in the chosen device, after a change of the choice or the console
    static func plugIn() {
        MechatronicsMouse.shared.setAttached(current == .mechatronicsMouse)
        MBX.shared.setAttached(current == .mbx)
        IRHandsets.shared.setAttached(current == .irHandsets)
    }
}

final class MBX {
    static let shared = MBX()
    static let defaultsKey = "JoystickPortMBX"
    static let microphoneKey = "MBXMicrophone"
    /// The bookmark of the picture behind the keypad window's keys
    static let overlayBookmarkKey = "MBXOverlayBookmark"

    static var hasROM: Bool { BIOSStore.shared.data(.mbxROM) != nil }
    static var isAvailable: Bool { hasROM && JoystickPortDevice.mbx.fitsConsole }

    /// Read on the CPU and main threads without a lock, as the console model is.
    private(set) var isAttached = false

    /// CPU thread, or any thread inside `TMS9900CPU.synchronized`
    @ReadByWindows private(set) var board: MBXConsole?
    private var halfCycle = 0
    /// The loudest speech sample (0-128) since it was last cleared, for the MCP server
    var speechPeak = 0

    private init() {}

    /// Plugs the MBX in (which powers it on) or removes it. Without its ROM it stays out.
    func setAttached(_ attached: Bool) {
        let rom = BIOSStore.shared.data(.mbxROM)
        TMS9900CPU.shared.performAtInstructionBoundary {
            if (attached), let rom, rom.count == MBXConsole.romSize {
                if (self.board == nil) {
                    self.board = self.makeBoard(rom: [UInt8](rom))
                }
                self.isAttached = true
            }
            else {
                self.isAttached = false
                self.board = nil
            }
        }
        MBXMicrophone.shared.update(attached: attached && rom != nil)
    }

    /// Turns the MBX off and on. It keeps its trained words through a console reset, not through this.
    func powerCycle() {
        TMS9900CPU.shared.performAtInstructionBoundary {
            self.board?.reset()
        }
    }

    private func makeBoard(rom: [UInt8]) -> MBXConsole {
        let board = MBXConsole(rom: rom)
        board.input = { [unowned self] in self.makeInput() }
        board.onClick = { [unowned self] isHigh in self.clickLevel = isHigh ? 0.25 : 0 }
        board.speech.onOutput = { [unowned self] in
            self.speechLevel = Float($0) / 128
            self.speechPeak = max(self.speechPeak, abs($0))
        }
        board.speech.microphone = { MBXMicrophone.shared.nextSample(rate: $0) }
        return board
    }

    // MARK: CPU thread

    /// The TI's 3 MHz clock is exactly twice the 6809's E clock.
    @inline(__always)
    func advance(cycles: Int) {
        guard (isAttached) else {
            return
        }
        run(cycles: cycles)
    }

    private func run(cycles: Int) {
        guard let board else {
            return
        }
        let total = cycles + halfCycle
        halfCycle = total & 1
        board.advance(cycles: total >> 1)
        produceAudio(cycles: total >> 1)
    }

    func select(_ stick: Int) {
        board?.select(stick)
    }

    /// A console reset (a new cartridge) counts as switching the console off and on: the firmware then
    /// drops a half-sent byte (>E32B) and keeps its trained words. Otherwise the next game could wait
    /// for the MBX forever. It lasts until the TI next writes its column select lines.
    func consoleReset() {
        board?.select(MBXConsole.consoleOff)
    }

    func readPort() -> UInt8 {
        board?.readPort() ?? 0x1f
    }

    // MARK: Keypad and joysticks

    /// Key codes are row * 8 + column from the top left
    static let topRow = ["Reset", "Volume Up", "Volume Down", "Mic", "Yes", "No", "Pause", "Go"]

    struct Stick: Equatable {
        /// -1 to 1, left to right and up to down
        var x: Float = 0
        var y: Float = 0
        /// The knob, 0 to 1 over its turn
        var knob: Float = 0.5
        /// Bit 0 is the trigger, bits 1 to 3 the auxiliary buttons
        var buttons: UInt8 = 0
    }

    private struct Controls {
        var heldKeys: UInt64 = 0
        var sticks = [Stick(), Stick()]
    }

    private let controls = OSAllocatedUnfairLock(initialState: Controls())

    func setKey(_ code: Int, pressed: Bool) {
        controls.withLock { $0.heldKeys = pressed ? $0.heldKeys | (1 << code) : $0.heldKeys & ~(1 << code) }
    }

    /// The MBX reports its keypad only once in the number of polls a game sets (>384D: 32 in Honey
    /// Hunt, 64 in Championship Baseball, at 60 polls a second), so a click holds its key that long.
    private var minimumPress: Double {
        let polls = TMS9900CPU.shared.synchronized { board?.peek(0x384d) ?? 0 }
        return Double(polls) / 60 + 0.1
    }
    /// Main thread: when each key went down
    private var pressTimes: [Int: Date] = [:]

    /// A click on the keypad window's key
    func pressKey(_ code: Int, _ pressed: Bool) {
        if (pressed) {
            pressTimes[code] = Date()
            setKey(code, pressed: true)
            return
        }
        let start = pressTimes[code]
        let remaining = minimumPress + (start?.timeIntervalSinceNow ?? 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, remaining)) {
            // Not if it was pressed again meanwhile
            if (self.pressTimes[code] == start) {
                self.setKey(code, pressed: false)
            }
        }
    }

    var heldKeys: UInt64 { controls.withLock { $0.heldKeys } }

    func setStick(_ index: Int, _ change: (inout Stick) -> Void) {
        controls.withLock { controls in change(&controls.sticks[index]) }
    }

    func stick(_ index: Int) -> Stick { controls.withLock { $0.sticks[index] } }

    /// The resistor ladder's lowest reading for each button combination (firmware table >E584).
    /// Combinations it leaves out can't be told apart, so the trigger alone is kept.
    private static let buttonLevels: [UInt8: UInt8] = [
        0x0: 0xff, 0x1: 0xd9, 0x4: 0xc4, 0x5: 0xb2, 0x2: 0xa4, 0x3: 0x98,
        0x6: 0x8d, 0x7: 0x84, 0x8: 0x7c, 0x9: 0x75, 0xc: 0x6f, 0xd: 0x68
    ]

    /// Key code -> matrix position (column * 8 + row), inverted from the firmware's table at >E47A
    private lazy var matrixPositions: [Int] = {
        var positions = [Int](repeating: 0, count: 64)
        for position in 0..<64 {
            positions[Int((board?.peek(UInt16(0xe47a + position)) ?? 0) & 0x3f)] = position
        }
        return positions
    }()

    private func makeInput() -> MBXConsole.Input {
        let (held, sticks) = controls.withLock { ($0.heldKeys, $0.sticks) }
        var input = MBXConsole.Input()
        if (held != 0) {
            for code in 0..<64 where (held >> code) & 1 != 0 {
                let position = matrixPositions[code]
                input.keys[position >> 3] |= 1 << (position & 7)
            }
        }
        for index in 0..<2 {
            var stick = sticks[index]
            // The keyboard's joystick keys and the controllers' d-pads: rows fire, left, right, down, up.
            // `peek`, as the MBX reads its sticks all the time: counted as scans, E/S/D/X and the rest would never type
            func isPressed(_ row: Int) -> Bool { KeyboardMatrix.shared.isKeyPressed(row: row, col: 6 + index, peek: true) }
            if (isPressed(1)) { stick.x = -1 }
            if (isPressed(2)) { stick.x = 1 }
            if (isPressed(3)) { stick.y = 1 }
            if (isPressed(4)) { stick.y = -1 }
            if (stick.buttons == 0 && isPressed(0)) { stick.buttons = 1 }
            let channel = (index == 0) ? 4 : 0
            input.analog[channel] = Self.level(stick.y)
            input.analog[channel + 1] = Self.level(stick.x)
            input.analog[channel + 2] = Self.level(stick.knob * 2 - 1)
            let level = Self.buttonLevels[stick.buttons] ?? Self.buttonLevels[stick.buttons & 1]!
            input.analog[channel + 3] = level == 0xff ? level : level + 2
        }
        return input
    }

    private static func level(_ value: Float) -> UInt8 {
        UInt8(clamping: Int((128 + value * 127.5).rounded(.down)))
    }

    // MARK: Sound (produced on the CPU thread, played by the audio callback)

    private static let audioRate = 44_100
    /// Kept between the CPU and the audio callback, to ride out uneven timing
    private static let latency = audioRate / 25

    private struct AudioQueue {
        var samples = [Float](repeating: 0, count: 8192)
        var head = 0
        var count = 0
        var isFilling = true
    }
    private let queue = OSAllocatedUnfairLock(initialState: AudioQueue())
    private var audioClock = 0
    private var speechLevel: Float = 0
    private var clickLevel: Float = 0
    private var speechFilter = SpeechFilter()

    /// The low-pass after the SP1000's pulse-width output: a recording of an MBX falls off like a
    /// sixth-order Chebyshev with 1 dB of ripple and a 3.3 kHz corner.
    private struct SpeechFilter {
        private struct Section {
            let b: Float, a1: Float, a2: Float
            var z1: Float = 0, z2: Float = 0

            mutating func process(_ x: Float) -> Float {
                let y = b * x + z1
                z1 = 2 * b * x - a1 * y + z2
                z2 = b * x - a2 * y
                return y
            }
        }

        private var sections: [Section] = (1...3).map { m in
            let warp = tan(Double.pi * 3300 / Double(MBX.audioRate))
            let mu = asinh(1 / (pow(10, 0.1) - 1).squareRoot()) / 6
            let angle = Double.pi * Double(2 * m - 1) / 12
            let real = warp * sinh(mu) * sin(angle), imaginary = warp * cosh(mu) * cos(angle)
            let square = real * real + imaginary * imaginary
            let a0 = 1 + 2 * real + square
            return Section(b: Float(square / a0), a1: Float(2 * (square - 1) / a0), a2: Float((1 - 2 * real + square) / a0))
        }

        mutating func process(_ x: Float) -> Float {
            var y = x
            for i in sections.indices {
                y = sections[i].process(y)
            }
            return y
        }
    }

    private func produceAudio(cycles: Int) {
        audioClock += cycles * Self.audioRate
        while (audioClock >= MBXConsole.clockHz) {
            audioClock -= MBXConsole.clockHz
            let sample = speechFilter.process(speechLevel) + clickLevel
            queue.withLock { queue in
                // The CPU ran ahead (turbo): drop what can't be played in time
                guard (queue.count < Self.latency * 3) else {
                    return
                }
                queue.samples[(queue.head + queue.count) % queue.samples.count] = sample
                queue.count += 1
            }
        }
    }

    // Audio callback only
    private var mixPhase: Float = 1
    private var previousSample: Float = 0
    private var currentSample: Float = 0

    /// Adds the MBX's speaker to the sound chip's output, as `TMS5220Speech.mixAudio` does.
    func mixAudio(into buffer: inout [Int16], count: Int, outputRate: Float) {
        guard (isAttached) else {
            return
        }
        let gain = 16384 * TMS9919Sound.shared.getMasterVolume()
        let step = Float(Self.audioRate) / outputRate
        for i in 0..<count {
            mixPhase += step
            if (mixPhase >= 1) {
                mixPhase -= 1
                previousSample = currentSample
                currentSample = nextQueuedSample()
            }
            let sample = previousSample + (currentSample - previousSample) * mixPhase
            buffer[i] = Int16(clamping: Int(buffer[i]) + Int(sample * gain))
        }
    }

    private func nextQueuedSample() -> Float {
        queue.withLock { queue in
            if (queue.count == 0) {
                queue.isFilling = true
            }
            else if (queue.count >= Self.latency) {
                queue.isFilling = false
            }
            guard (!queue.isFilling) else {
                return 0
            }
            let sample = queue.samples[queue.head]
            queue.head = (queue.head + 1) % queue.samples.count
            queue.count -= 1
            return sample
        }
    }
}


/// The MBX's headset microphone: the Mac's input, or synthesized words for testing.
final class MBXMicrophone {
    static let shared = MBXMicrophone()

    private struct Buffer {
        var samples: [Float] = []
        var position = 0.0
        var rate = 48_000.0
    }
    private let buffer = OSAllocatedUnfairLock(initialState: Buffer())
    // Main thread
    private var engine: AVAudioEngine?
    private var synthesizer: AVSpeechSynthesizer?
    private var isAttached = false
    private var filter = [Float](repeating: 0, count: 4)

    private init() {}

    /// Starts or stops listening. macOS asks for permission the first time.
    func update(attached: Bool) {
        DispatchQueue.main.async {
            self.isAttached = attached
            let wanted = attached && UserDefaults.standard.bool(forKey: MBX.microphoneKey)
            if (!wanted) {
                self.stop()
            }
            else if (self.engine == nil) {
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    DispatchQueue.main.async {
                        if (granted && self.isAttached && UserDefaults.standard.bool(forKey: MBX.microphoneKey)) {
                            self.start()
                        }
                    }
                }
            }
        }
    }

    func settingChanged() {
        update(attached: isAttached)
    }

    private func start() {
        guard (engine == nil) else {
            return
        }
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard (format.sampleRate > 0 && format.channelCount > 0) else {
            print("MBX: no microphone")
            return
        }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] audio, _ in
            guard let self, let data = audio.floatChannelData else {
                return
            }
            self.append(UnsafeBufferPointer(start: data[0], count: Int(audio.frameLength)), rate: format.sampleRate, limit: 0.1)
        }
        do {
            try engine.start()
            self.engine = engine
        } catch {
            print("MBX: the microphone didn't start: \(error.localizedDescription)")
        }
    }

    private func stop() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    /// `limit`: the most sound kept waiting, in seconds; older sound is dropped.
    private func append(_ input: UnsafeBufferPointer<Float>, rate: Double, limit: Double?) {
        // Four poles at 2.8 kHz, for the SP1000's 6.1 kHz sampling
        let k = Float(1 - exp(-2 * Double.pi * 2800 / rate))
        let filtered = input.map { sample -> Float in
            var value = sample
            for i in filter.indices {
                filter[i] += (value - filter[i]) * k
                value = filter[i]
            }
            return value
        }
        buffer.withLock { buffer in
            if (buffer.rate != rate) {
                buffer = Buffer(rate: rate)
            }
            let used = min(Int(buffer.position), buffer.samples.count)
            buffer.samples.removeFirst(used)
            buffer.position -= Double(used)
            buffer.samples += filtered
            if let limit, buffer.samples.count > Int(limit * rate) {
                buffer.samples.removeFirst(buffer.samples.count - Int(limit * rate))
                buffer.position = 0
            }
        }
    }

    /// The next sample at `rate`; silence when there's none. CPU thread.
    func nextSample(rate: Double) -> Double {
        buffer.withLock { buffer in
            let index = Int(buffer.position)
            guard (index + 1 < buffer.samples.count) else {
                return 0
            }
            let fraction = buffer.position - Double(index)
            buffer.position += buffer.rate / rate
            return Double(buffer.samples[index]) * (1 - fraction) + Double(buffer.samples[index + 1]) * fraction
        }
    }

    /// Says `text` into the MBX's microphone with the Mac's voice (not heard).
    @MainActor
    func say(_ text: String) {
        let synthesizer = self.synthesizer ?? AVSpeechSynthesizer()
        self.synthesizer = synthesizer
        synthesizer.write(AVSpeechUtterance(string: text)) { [weak self] audio in
            guard let self, let pcm = audio as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                return
            }
            let rate = pcm.format.sampleRate, count = Int(pcm.frameLength)
            if let data = pcm.floatChannelData {
                self.append(UnsafeBufferPointer(start: data[0], count: count), rate: rate, limit: nil)
            }
            else if let data = pcm.int16ChannelData {
                let floats = (0..<count).map { Float(data[0][$0]) / 32768 }
                floats.withUnsafeBufferPointer { self.append($0, rate: rate, limit: nil) }
            }
        }
    }
}


// MARK: - Saved state

extension MBX {
    /// Nil while it isn't plugged in
    var savedState: MBXConsole.State? { isAttached ? board?.savedState : nil }

    func restore(_ state: MBXConsole.State) {
        board?.restore(state)
    }
}

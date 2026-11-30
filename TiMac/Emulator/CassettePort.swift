//
//  CassettePort.swift
//  TiMac
//
//  The console's cassette port, wired as in MAME ti99_4x.cpp (the same on the 99/4, 4A and 4QI):
//  P6 (CRU 22) is CS1's motor, P7 (23) CS2's, P9 (25) the output to both decks, and INT11/P11
//  (27) CS1's input; CS2 is record-only. P8 (24), the audio gate, does nothing, as in MAME.
//  The tape's sound plays on its own audio device. The wiring follows ti99_4x.cpp's behavior
//  (LGPL-2.1+, Michael Zapf); no code is ported from it.
//

import Foundation
import SDL2


final class CassettePort {
    static let shared = CassettePort()
    static let driveCount = 2

    let drives = [CassetteDrive(), CassetteDrive()]

    /// Tape audio volume, relative to the master volume (MAME routes CS1 at 0.25)
    private let audioGain: Float = 0.25
    private let sampleFrequency: Int32 = 44100
    private let numSamples = 1024

    /// Emulated time, in CPU cycles; only the CPU thread moves it
    private(set) var cycles: UInt64 = 0
    private var nextPublish: UInt64 = 0
    /// `cycles` as of about 3 ms ago, for the audio thread and the UI
    private var publishedCycles: UInt64 = 0
    private let clockLock = NSLock()

    private var audioSpec = SDL_AudioSpec()
    private var audioDeviceId: SDL_AudioDeviceID = 0
    private var mixBuffer: [Float] = []
    private var outputBuffer: [Int16] = []

    /// Silences the tape while the emulator is paused
    var isMuted = false {
        didSet {
            if (audioDeviceId > 0) {
                SDL_PauseAudioDevice(audioDeviceId, isMuted ? 1 : 0)
            }
        }
    }

    /// Settings > Emulator > Play Cassette Audio
    var isAudioEnabled = SettingsModel.getCassetteAudioEnabled()

    private init() {
        openAudioDevice()
    }

    /// `cycles` for code off the CPU thread
    var now: UInt64 {
        return clockLock.withLock { publishedCycles }
    }


    // MARK: CPU thread

    @inline(__always)
    func advance(cycles count: Int) {
        cycles &+= UInt64(count)
        if (cycles >= nextPublish) {
            let value = cycles
            clockLock.withLock { publishedCycles = value }
            nextPublish = value + 10_000
        }
    }

    /// A write to one of the 9901's cassette pins
    func cruWrite(_ bit: UInt16, _ value: Bool) {
        switch (bit) {
        case ConsoleCRUBit.cs1Motor.rawValue:
            drives[0].setMotor(value, now: cycles)
        case ConsoleCRUBit.cs2Motor.rawValue:
            drives[1].setMotor(value, now: cycles)
        case ConsoleCRUBit.csMicrophoneOutput.rawValue:
            drives[0].output(value, now: cycles)
            drives[1].output(value, now: cycles)
        default:
            break
        }
    }

    /// The 9901's INT11/P11 pin: CS1's audio input
    func input() -> Bool {
        return drives[0].input(now: cycles)
    }

    /// System reset: the motors stop. The tapes stay where they are.
    func reset() {
        for drive in drives {
            drive.setMotor(false, now: cycles)
        }
    }


    // MARK: Audio

    /// Plays a moment of the tape at `seconds`, for the position slider
    func scrub(_ index: Int, at seconds: Double) {
        guard isAudioEnabled else { return }
        drives[index].scrub(at: seconds, outputRate: Int(audioSpec.freq))
    }

    private func openAudioDevice() {
        guard SDL_InitSubSystem(SDL_INIT_AUDIO) == 0 else {
            print("CassettePort: SDL Error: " + String(cString: SDL_GetError()))
            return
        }
        var audioSpecDesired = SDL_AudioSpec(
            freq: sampleFrequency,
            format: UInt16(AUDIO_S16SYS),
            channels: UInt8(1),
            silence: UInt8(0),
            samples: UInt16(numSamples),
            padding: UInt16(MemoryLayout<Int16>.stride - MemoryLayout<Int16>.size),
            size: UInt32(0),
            callback: { CassettePort.shared.audioCallback(stream: $1, length: $2) },
            userdata: nil
        )
        audioDeviceId = SDL_OpenAudioDevice(nil, Int32(0), &audioSpecDesired, &audioSpec, Int32(0))
        guard audioDeviceId > 0 else {
            print("CassettePort: SDL Error: " + String(cString: SDL_GetError()))
            return
        }
        mixBuffer = Array(repeating: 0, count: Int(audioSpec.samples))
        outputBuffer = Array(repeating: 0, count: Int(audioSpec.samples))
        SDL_PauseAudioDevice(audioDeviceId, isMuted ? 1 : 0)
    }

    private func audioCallback(stream: UnsafeMutablePointer<Uint8>?, length: Int32) {
        guard let streamPtr = stream else {
            return
        }
        let count = min(Int(length) / MemoryLayout<Int16>.stride, mixBuffer.count)
        for i in 0..<count {
            mixBuffer[i] = 0
        }
        if (isAudioEnabled) {
            let time = now
            for drive in drives {
                drive.mixAudio(into: &mixBuffer, outputRate: Int(audioSpec.freq), now: time)
            }
        }
        let volume = TMS9919Sound.shared.getMasterVolume() * audioGain * 32767
        for i in 0..<count {
            outputBuffer[i] = Int16(max(-32767, min(32767, mixBuffer[i] * volume)))
        }
        outputBuffer.withUnsafeBytes { bytes in
            _ = memcpy(streamPtr, bytes.baseAddress, count * MemoryLayout<Int16>.stride)
        }
        if (count * MemoryLayout<Int16>.stride < Int(length)) {
            memset(streamPtr + count * MemoryLayout<Int16>.stride, 0, Int(length) - count * MemoryLayout<Int16>.stride)
        }
    }
}

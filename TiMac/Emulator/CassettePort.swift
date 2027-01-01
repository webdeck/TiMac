//
//  CassettePort.swift
//  TiMac
//
//  The console's cassette port, wired as in MAME ti99_4x.cpp (the same on the 99/4, 4A and 4QI):
//  P6 (CRU 22) is CS1's motor, P7 (23) CS2's, P9 (25) the output to both decks, and INT11/P11
//  (27) CS1's input; CS2 is record-only. P8 (24), the audio gate, does nothing, as in MAME.
//  The tape's sound is mixed into the sound chip's audio device. The wiring follows ti99_4x.cpp's behavior
//  (LGPL-2.1+, Michael Zapf); no code is ported from it.
//

import Foundation


final class CassettePort {
    static let shared = CassettePort()
    static let driveCount = 2

    let drives = [CassetteDrive(), CassetteDrive()]

    /// Tape audio volume, relative to the master volume (MAME routes CS1 at 0.25)
    private let audioGain: Float = 0.25

    /// Emulated time, in CPU cycles; only the CPU thread moves it
    private(set) var cycles: UInt64 = 0
    private var nextPublish: UInt64 = 0
    /// `cycles` as of about 3 ms ago, for the audio thread and the UI
    private var publishedCycles: UInt64 = 0
    private let clockLock = NSLock()

    /// A tape is playing or recording, which holds the CPU at normal speed (`SettingsModel.setCPUSpeed`): the console
    /// times its waits before the data by VDP interrupts, which keep real time. Changes on the main thread.
    private(set) var isTapeRunning = false
    /// `isTapeRunning` as the CPU thread last saw it
    private var wasTapeRunning = false

    private var mixBuffer: [Float] = []

    /// Silences the tape while the emulator is paused
    var isMuted = false

    /// Settings > Emulator > Play Cassette Audio
    var isAudioEnabled = SettingsModel.getCassetteAudioEnabled()

    private init() {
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
            let running = drives.contains { $0.isRunning(now: value) }
            if (running != wasTapeRunning) {
                wasTapeRunning = running
                DispatchQueue.main.async {
                    self.isTapeRunning = running
                    SettingsModel.setCPUSpeed()
                }
            }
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
        drives[index].scrub(at: seconds, outputRate: Int(TMS9919Sound.sampleFrequency))
    }

    /// Adds the tapes' sound to the sound chip's output. Called from its audio callback.
    func mixAudio(into buffer: inout [Int16], count: Int, outputRate: Int) {
        guard isAudioEnabled && !isMuted else {
            return
        }
        if (mixBuffer.count != count) {
            mixBuffer = Array(repeating: 0, count: count)
        } else {
            for i in 0..<count {
                mixBuffer[i] = 0
            }
        }
        let time = now
        for drive in drives {
            drive.mixAudio(into: &mixBuffer, outputRate: outputRate, now: time)
        }
        let volume = TMS9919Sound.shared.getMasterVolume() * audioGain * 32767
        for i in 0..<count {
            buffer[i] = Int16(clamping: Int(buffer[i]) + Int(mixBuffer[i] * volume))
        }
    }
}


// MARK: - Saved state

extension CassettePort {
    struct SavedState: Codable {
        var cycles: UInt64
        var drives: [CassetteDrive.SavedState]
    }

    var savedState: SavedState {
        SavedState(cycles: cycles, drives: drives.map { $0.savedState })
    }

    func restore(_ state: SavedState) {
        cycles = state.cycles
        nextPublish = 0
        clockLock.withLock { publishedCycles = state.cycles }
        for (drive, driveState) in zip(drives, state.drives) {
            drive.restore(driveState)
        }
    }
}

//
//  Cassette.swift
//  TiMac
//
//  A cassette deck (CS1 or CS2) and the WAV tape format.
//
// Derived from MAME:
//     devices/imagedev/cassette.cpp
//     license:BSD-3-Clause
//     copyright-holders:Nathan Woods, Miodrag Milanovic
//     lib/formats/cassimg.cpp, lib/formats/wavfile.cpp
//     license:BSD-3-Clause
//     copyright-holders:Nathan Woods
//

import Foundation


enum TapeTransport: String, Codable, Equatable {
    case stopped, play, record
}


/// A tape's waveform: one array of samples per channel, all the same length.
struct TapeWaveform {
    var sampleRate: Int
    var channels: [[Int16]]

    /// MAME's blank tape: 44.1 kHz, mono
    static let blank = TapeWaveform(sampleRate: 44100, channels: [[]])

    var sampleCount: Int { return channels.first?.count ?? 0 }
    var length: Double { return Double(sampleCount) / Double(sampleRate) }
}


/// RIFF WAVE files, as MAME's `wavfile.cpp` reads and writes them.
enum WAVFile {
    struct FormatError: LocalizedError {
        let errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }

    /// Reads 8-bit (unsigned), 16-bit and 32-bit PCM, any rate and channel count.
    /// Chunks other than "fmt " and "data" are skipped.
    static func decode(_ data: Data) throws -> TapeWaveform {
        let bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { return Int(bytes[at]) | (Int(bytes[at + 1]) << 8) }
        func u32(_ at: Int) -> Int { return u16(at) | (u16(at + 2) << 16) }

        guard bytes.count >= 12, bytes[0..<4].elementsEqual("RIFF".utf8), bytes[8..<12].elementsEqual("WAVE".utf8) else {
            throw FormatError("The file is not a WAV file.")
        }
        let statedSize = min(u32(4) + 8, bytes.count)

        var waveform: TapeWaveform? = nil
        var bitsPerSample = 0
        var channelCount = 0
        var offset = 12
        while (offset + 8 <= statedSize) {
            let tag = bytes[offset..<(offset + 4)]
            let tagSize = u32(offset + 4)
            offset += 8
            if (tag.elementsEqual("fmt ".utf8)) {
                guard waveform == nil, tagSize >= 16, offset + 16 <= bytes.count else {
                    throw FormatError("The WAV file's format chunk is invalid.")
                }
                let formatType = u16(offset)
                channelCount = u16(offset + 2)
                let sampleRate = u32(offset + 4)
                let bytesPerSecond = u32(offset + 8)
                bitsPerSample = u16(offset + 14)
                guard formatType == 1 else {
                    throw FormatError("The WAV file isn't PCM audio.")
                }
                guard channelCount > 0, sampleRate > 0, sampleRate * bitsPerSample * channelCount / 8 == bytesPerSecond else {
                    throw FormatError("The WAV file's format chunk is inconsistent.")
                }
                guard [8, 16, 32].contains(bitsPerSample) else {
                    throw FormatError("\(bitsPerSample)-bit WAV files aren't supported (8, 16 or 32-bit only).")
                }
                waveform = TapeWaveform(sampleRate: sampleRate, channels: Array(repeating: [], count: channelCount))
            } else if (tag.elementsEqual("data".utf8)) {
                guard var tape = waveform else {
                    throw FormatError("The WAV file has data before its format chunk.")
                }
                let bytesPerSample = bitsPerSample / 8
                let frameSize = bytesPerSample * channelCount
                let available = max(0, min(tagSize, bytes.count - offset))
                let frames = available / frameSize
                tape.channels = (0..<channelCount).map { channel in
                    var samples = [Int16](repeating: 0, count: frames)
                    var at = offset + channel * bytesPerSample
                    for i in 0..<frames {
                        switch (bytesPerSample) {
                        case 1:  samples[i] = Int16((Int(bytes[at]) - 128) << 8)
                        case 2:  samples[i] = Int16(truncatingIfNeeded: u16(at))
                        default: samples[i] = Int16(truncatingIfNeeded: u16(at + 2))
                        }
                        at += frameSize
                    }
                    return samples
                }
                waveform = tape
            }
            offset += tagSize
        }

        guard let tape = waveform else {
            throw FormatError("The WAV file has no format chunk.")
        }
        return tape
    }

    /// 16-bit PCM at the tape's rate and channel count, as MAME saves it.
    static func encode(_ tape: TapeWaveform) -> Data {
        let channelCount = max(1, tape.channels.count)
        let frames = tape.sampleCount
        let dataSize = frames * 2 * channelCount
        var out = [UInt8]()
        out.reserveCapacity(44 + dataSize)
        func put16(_ value: Int) { out.append(UInt8(value & 0xff)); out.append(UInt8((value >> 8) & 0xff)) }
        func put32(_ value: Int) { put16(value & 0xffff); put16((value >> 16) & 0xffff) }
        out.append(contentsOf: "RIFF".utf8)
        put32(dataSize + 36)
        out.append(contentsOf: "WAVEfmt ".utf8)
        put32(16)
        put16(1)                                    // PCM
        put16(channelCount)
        put32(tape.sampleRate)
        put32(tape.sampleRate * 2 * channelCount)   // bytes per second
        put16(2 * channelCount)                     // block align
        put16(16)
        out.append(contentsOf: "data".utf8)
        put32(dataSize)
        for i in 0..<frames {
            for channel in 0..<channelCount {
                put16(Int(UInt16(bitPattern: tape.channels[channel][i])))
            }
        }
        return Data(out)
    }
}


/// One cassette deck, after MAME's `cassette_image_device`. The tape moves while the transport
/// is in Play or Record and the TI has the motor on; its position follows emulated time
/// (CPU cycles at 3 MHz). The emulation calls in on the CPU thread; the audio thread reads the
/// tape under `lock`.
final class CassetteDrive {
    static let cyclesPerSecond = 3_000_000.0
    /// The level the TI writes, as a 16-bit sample (MAME writes ±1.0 at full scale)
    static let highLevel: Int16 = 32767

    let lock = NSLock()

    private(set) var tape: TapeWaveform? = nil
    private(set) var transport = TapeTransport.stopped
    private(set) var isMotorOn = false
    private(set) var isReadOnly = false
    /// Seconds from the start of the tape, as of `positionCycles`
    private(set) var position = 0.0
    private var positionCycles: UInt64 = 0
    /// The sample last read in Play, or the TI's output level in Record
    private var level: Int16 = 0
    /// Recorded since the last save
    private(set) var isModified = false
    /// Set when a recording stops (Stop, motor off) and the tape should be written back
    private var isSavePending = false

    // Audio thread state
    private var audioPosition = 0.0
    private var scrubPosition = 0.0
    private var scrubSamplesRemaining = 0

    var hasTape: Bool { return lock.withLock { tape != nil } }

    /// A recording stopped and wants writing back (`takeTapeToSave`)
    var needsSave: Bool { return lock.withLock { isSavePending && isModified } }

    var isMoving: Bool { return tape != nil && transport != .stopped && isMotorOn }

    /// Whether the TI is playing or recording the tape as of `now`, for code outside the lock. Past the end,
    /// Play only changes to Stop at the next input read, so the position decides.
    func isRunning(now: UInt64) -> Bool {
        return lock.withLock {
            guard isMoving, let length = tape?.length else { return false }
            return transport == .record || now < positionCycles || position + Double(now - positionCycles) / Self.cyclesPerSecond < length
        }
    }


    // MARK: Tape

    func insert(_ waveform: TapeWaveform, transport: TapeTransport, readOnly: Bool, now: UInt64) {
        lock.withLock {
            tape = waveform
            isReadOnly = readOnly
            self.transport = (readOnly && transport == .record) ? .stopped : transport
            position = 0
            positionCycles = now
            level = 0
            isModified = false
            isSavePending = false
        }
    }

    /// Removes the tape; returns it when it holds a recording not yet saved.
    func eject(now: UInt64) -> TapeWaveform? {
        return lock.withLock {
            update(now)
            let unsaved = isModified ? tape : nil
            tape = nil
            transport = .stopped
            position = 0
            level = 0
            isModified = false
            isSavePending = false
            return unsaved
        }
    }

    /// The tape to write back once a recording stopped (`force` also takes one still recording,
    /// at quit); nil when nothing needs saving.
    func takeTapeToSave(now: UInt64, force: Bool = false) -> TapeWaveform? {
        return lock.withLock {
            guard (isSavePending || force), isModified, tape != nil else {
                return nil
            }
            update(now)
            isSavePending = false
            isModified = false
            return tape
        }
    }


    // MARK: The TI's side

    /// CS1's audio input (9901 bit 27): MAME's `input() > 0`
    func input(now: UInt64) -> Bool {
        return lock.withLock {
            update(now)
            return level > 0
        }
    }

    /// The tape output (P9); recorded only in Record
    func output(_ high: Bool, now: UInt64) {
        let newLevel = high ? Self.highLevel : -Self.highLevel
        lock.withLock {
            if (transport == .record && level != newLevel) {
                update(now)
                level = newLevel
            }
        }
    }

    /// The motor relay (P6 for CS1, P7 for CS2)
    func setMotor(_ on: Bool, now: UInt64) {
        lock.withLock {
            guard on != isMotorOn else { return }
            update(now)
            isMotorOn = on
            if (!on && transport == .record && isModified) {
                isSavePending = true
            }
        }
    }


    // MARK: Transport controls

    func setTransport(_ newTransport: TapeTransport, now: UInt64) {
        lock.withLock {
            guard newTransport != transport, tape != nil, !(newTransport == .record && isReadOnly) else { return }
            update(now)
            if (transport == .record && isModified) {
                isSavePending = true
            }
            transport = newTransport
        }
    }

    /// Moves to `seconds`, clipped to the tape (MAME `seek`)
    func seek(to seconds: Double, now: UInt64) {
        lock.withLock {
            guard let tape = tape else { return }
            update(now)
            position = min(max(seconds, 0), tape.length)
        }
    }

    /// Position, length, transport and motor, with the position as of `now`
    func status(now: UInt64) -> (position: Double, length: Double, transport: TapeTransport, isMotorOn: Bool, hasTape: Bool) {
        return lock.withLock {
            var current = position
            if (isMoving && now > positionCycles) {
                current += Double(now - positionCycles) / Self.cyclesPerSecond
            }
            // A recording reaches the tape at the next level change; count it already
            var length = tape?.length ?? 0
            if (transport == .record && isMoving) {
                length = max(length, current)
            }
            return (transport == .play ? min(current, length) : current, length, transport, isMotorOn, tape != nil)
        }
    }


    // MARK: Moving the tape (MAME cassette_image_device::update). Caller holds the lock.

    private func update(_ now: UInt64) {
        guard now >= positionCycles else { return }     // a clock read off the CPU thread lags
        if (isMoving), let length = tape?.length {
            var newPosition = position + Double(now &- positionCycles) / Self.cyclesPerSecond
            switch (transport) {
            case .record:
                put(from: position, to: newPosition, level)
            case .play:
                level = sample(at: newPosition)
                if (newPosition > length) {
                    transport = .stopped
                    newPosition = length
                }
            case .stopped:
                break
            }
            position = newPosition
        }
        positionCycles = now
    }

    /// Channel 0's sample at `seconds`; 0 off the end
    private func sample(at seconds: Double) -> Int16 {
        guard let tape = tape, seconds >= 0 else { return 0 }
        let index = Int(seconds * Double(tape.sampleRate))
        return index < tape.sampleCount ? tape.channels[0][index] : 0
    }

    /// Fills channel 0 from `start` to `end` with `value`, growing the tape (MAME `put_sample`)
    private func put(from start: Double, to end: Double, _ value: Int16) {
        guard var waveform = tape, end >= start else { return }
        tape = nil      // keeps the arrays uniquely referenced while they change
        let rate = Double(waveform.sampleRate)
        let first = Int(start * rate)
        var last = Int(end * rate)
        if (last > first) {
            last -= 1
        }
        if (last >= waveform.sampleCount) {
            let grow = last + 1 - waveform.sampleCount
            for channel in waveform.channels.indices {
                waveform.channels[channel].append(contentsOf: repeatElement(0, count: grow))
            }
        }
        waveform.channels[0].withUnsafeMutableBufferPointer { samples in
            for i in first...last {
                samples[i] = value
            }
        }
        tape = waveform
        isModified = true
    }


    // MARK: Audio (audio thread)

    /// Plays a short stretch from `seconds`, for scrubbing with the position slider.
    func scrub(at seconds: Double, outputRate: Int) {
        lock.withLock {
            scrubPosition = seconds
            scrubSamplesRemaining = outputRate * 80 / 1000
        }
    }

    /// Adds the tape's sound to `buffer`. A cursor runs at real time about 50 ms behind the
    /// tape (so a recording is already written there), and jumps when it drifts 100 ms off,
    /// as after a seek or in turbo.
    func mixAudio(into buffer: inout [Float], outputRate: Int, now: UInt64) {
        lock.withLock {
            guard let tape = tape else { return }
            let step = 1.0 / Double(outputRate)
            let samples = tape.channels[0]
            let rate = Double(tape.sampleRate)
            // The TI records a full-scale square wave; play it at 20% (real tapes average about 30%)
            let gain: Float = (transport == .record ? 0.2 : 1.0) / 32768.0
            // In Record, the tape past the last update holds old audio; the head is writing `level`
            let recordedEnd = (transport == .record) ? Int(position * rate) : Int.max
            func mix(from start: Double, count: Int) {
                var t = start
                for i in 0..<count {
                    let index = Int(t * rate)
                    if (index >= recordedEnd) {
                        buffer[i] += Float(level) * gain
                    } else if (index >= 0 && index < samples.count) {
                        buffer[i] += Float(samples[index]) * gain
                    }
                    t += step
                }
            }

            if (isMoving) {
                var target = position - 0.05
                if (now > positionCycles) {
                    target += Double(now - positionCycles) / Self.cyclesPerSecond
                }
                if (abs(audioPosition - target) > 0.1) {
                    audioPosition = target
                }
                mix(from: audioPosition, count: buffer.count)
                audioPosition += step * Double(buffer.count)
            } else if (scrubSamplesRemaining > 0) {
                let count = min(scrubSamplesRemaining, buffer.count)
                mix(from: scrubPosition, count: count)
                scrubPosition += step * Double(count)
                scrubSamplesRemaining -= count
            }
        }
    }
}


// MARK: - Saved state

extension CassetteDrive {
    /// Where the tape is and what the deck is doing. The tape is read again from its file (a
    /// recording is written back before saving).
    struct SavedState: Codable {
        var transport: TapeTransport
        var isMotorOn: Bool
        var position: Double
        var positionCycles: UInt64
        var level: Int16
    }

    var savedState: SavedState {
        lock.withLock {
            SavedState(transport: transport, isMotorOn: isMotorOn, position: position,
                       positionCycles: positionCycles, level: level)
        }
    }

    /// After the tape was inserted again. A deck without its tape stays empty.
    func restore(_ state: SavedState) {
        lock.withLock {
            guard let tape = tape else { return }
            transport = (isReadOnly && state.transport == .record) ? .stopped : state.transport
            isMotorOn = state.isMotorOn
            position = min(max(state.position, 0), tape.length)
            positionCycles = state.positionCycles
            level = state.level
        }
    }
}

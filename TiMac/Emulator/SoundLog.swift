//
//  SoundLog.swift
//  TiMac
//
//  The Sound Explorer's write log: one entry per byte written to the sound chip (>8400) or
//  edited in the explorer, recorded only between Record and Stop, so the CPU thread pays one
//  Bool test otherwise. Also the decoding the explorer and the MCP `sound` tool share.
//

import Foundation

final class SoundLog {
    static let shared = SoundLog()
    static let capacity = 10_000

    struct Entry: Equatable {
        var sequence: Int
        /// Milliseconds since Record
        var time: Double
        /// nil: a Sound Explorer edit
        var pc: UInt16?
        var byte: UInt8
        var register: Int
        var value: UInt16
    }

    /// Read on the CPU thread without the lock: a stale value only records or skips one more write.
    private(set) var isRecording = false

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var next = 0        // where the next entry goes once the buffer is full
    private var sequence = 0    // entries recorded since the last Clear, including any overwritten
    private var startTime: UInt64 = 0

    func start() {
        lock.withLock {
            startTime = DispatchTime.now().uptimeNanoseconds
            isRecording = true
        }
    }

    func stop() {
        lock.withLock { isRecording = false }
    }

    func clear() {
        lock.withLock {
            entries.removeAll(keepingCapacity: true)
            next = 0
            sequence = 0
            startTime = DispatchTime.now().uptimeNanoseconds
        }
    }

    /// The entries, oldest first, and how many were recorded since Clear (more than the entries once it wraps).
    func snapshot() -> (entries: [Entry], total: Int) {
        lock.withLock {
            let ordered = (entries.count < Self.capacity) ? entries : Array(entries[next...] + entries[..<next])
            return (ordered, sequence)
        }
    }

    var total: Int {
        lock.withLock { sequence }
    }

    func record(pc: UInt16?, byte: UInt8, register: Int, value: UInt16) {
        lock.withLock {
            guard isRecording else { return }
            sequence += 1
            let time = Double(DispatchTime.now().uptimeNanoseconds &- startTime) / 1e6
            let entry = Entry(sequence: sequence, time: time, pc: pc, byte: byte, register: register, value: value)
            if (entries.count < Self.capacity) {
                entries.append(entry)
            } else {
                entries[next] = entry
                next = (next + 1) % Self.capacity
            }
        }
    }
}


// MARK: - Decoding

/// What the sound chip's registers mean. Registers 0, 2, 4: tone 1-3 periods (10 bits);
/// 1, 3, 5, 7: attenuations (4 bits, 2 dB steps, 15 = off); 6: noise control (3 bits).
enum SoundRegisters {
    static let channelNames = ["Tone 1", "Tone 2", "Tone 3", "Noise"]
    static let registerNames = ["tone 1 period", "tone 1 attenuation", "tone 2 period", "tone 2 attenuation",
                                "tone 3 period", "tone 3 attenuation", "noise control", "noise attenuation"]
    /// The chip's 3.579545 MHz clock divided by 32: a period's square wave frequency is this / period
    static let toneClock = 3_579_545.0 / 32.0

    /// Period 0 counts 1024.
    static func frequency(period: UInt16) -> Double {
        toneClock / Double(period == 0 ? 1024 : period)
    }

    /// "A4 +3¢"; nil outside a piano's range.
    static func note(_ hz: Double) -> String? {
        guard hz >= 20, hz <= 20_000 else { return nil }
        let midi = 69 + 12 * log2(hz / 440)
        let nearest = Int(midi.rounded())
        let cents = Int(((midi - Double(nearest)) * 100).rounded())
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let name = names[((nearest % 12) + 12) % 12] + "\(nearest / 12 - 1)"
        return cents == 0 ? name : name + (cents > 0 ? " +\(cents)¢" : " \(cents)¢")
    }

    static func attenuationText(_ value: UInt16) -> String {
        value >= 15 ? "off" : value == 0 ? "0 dB" : "-\(value * 2) dB"
    }

    static func isWhiteNoise(_ control: UInt16) -> Bool { (control & 0x04) != 0 }

    /// The noise shift rate: "6991 Hz", or "tone 3" for rate 3.
    static func noiseRateText(_ control: UInt16) -> String {
        switch control & 0x03 {
        case 3:  return "tone 3"
        default: return String(format: "%.0f Hz", 3_579_545.0 / Double(512 << Int(control & 0x03)))
        }
    }

    static func noiseText(_ control: UInt16) -> String {
        (isWhiteNoise(control) ? "white" : "periodic") + ", " + noiseRateText(control)
    }

    /// "Tone 1 period >1AB (261.7 Hz, C4)", "Noise attenuation >0 (0 dB)"
    static func describe(register: Int, value: UInt16) -> String {
        let channel = channelNames[register / 2]
        if (register & 1) == 1 {
            return "\(channel) attenuation >\(String(value, radix: 16, uppercase: true)) (\(attenuationText(value)))"
        }
        if register == 6 {
            return "Noise control >\(String(value, radix: 16, uppercase: true)) (\(noiseText(value)))"
        }
        let hz = frequency(period: value)
        let note = note(hz).map { ", \($0)" } ?? ""
        return "\(channel) period >\(String(format: "%03X", value)) (\(String(format: "%.1f", hz)) Hz\(note))"
    }
}

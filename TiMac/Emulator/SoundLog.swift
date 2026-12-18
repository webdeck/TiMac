//
//  SoundLog.swift
//  TiMac
//
//  The Sound Explorer's write log: one entry per byte written to the sound chip (>8400) the
//  SID Master 99's SID (>5800) or the FORTi card's chips, or edited in the explorer, recorded only between Record and Stop, so the CPU thread pays one
//  Bool test otherwise. Also the decoding the explorer and the MCP `sound` tool share.
//

import Foundation

final class SoundLog {
    static let shared = SoundLog()
    static let capacity = 10_000

    enum Chip: String {
        case sound = "TMS9919"
        case sid = "SID"
        case forti = "FORTi"
    }

    struct Entry: Equatable {
        var sequence: Int
        /// Milliseconds since Record
        var time: Double
        /// nil: a Sound Explorer edit
        var pc: UInt16?
        var byte: UInt8
        var register: Int
        var value: UInt16
        var chip: Chip = .sound
        /// The FORTi chips written, bits 1-4 (`FORTi.chips(for:)`)
        var fortiChips: UInt8 = 0

        /// "Tone 1 period >1AB (261.7 Hz, C4)", "SID Voice 1 control >41 (pulse, gate)", "FORTi 1+3 Tone 1 period >1AB (...)"
        var writeText: String {
            switch chip {
            case .sid: return "SID " + SIDRegisters.describe(register: register, value: UInt8(truncatingIfNeeded: value))
            case .forti: return "FORTi \(FORTi.chipNames(fortiChips)) " + SoundRegisters.describe(register: register, value: value)
            case .sound: return SoundRegisters.describe(register: register, value: value)
            }
        }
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

    func record(pc: UInt16?, byte: UInt8, register: Int, value: UInt16, chip: Chip = .sound, fortiChips: UInt8 = 0) {
        lock.withLock {
            guard isRecording else { return }
            sequence += 1
            let time = Double(DispatchTime.now().uptimeNanoseconds &- startTime) / 1e6
            let entry = Entry(sequence: sequence, time: time, pc: pc, byte: byte, register: register, value: value, chip: chip, fortiChips: fortiChips)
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


/// What the SID's registers mean (MOS 6581/8580 data sheet). Per voice (7 registers from 0, 7, 14):
/// frequency low/high, pulse width low/high (12 bits), control, attack/decay, sustain/release.
/// >15/>16: filter cutoff (11 bits), >17: resonance and routing, >18: filter mode and volume.
enum SIDRegisters {
    static let voiceRegisterNames = ["frequency low", "frequency high", "pulse width low", "pulse width high",
                                     "control", "attack/decay", "sustain/release"]
    static let globalRegisterNames = ["filter cutoff low", "filter cutoff high", "resonance/routing", "mode/volume",
                                      "paddle X", "paddle Y", "oscillator 3", "envelope 3"]
    // Milliseconds, from the data sheet (at 1 MHz)
    static let attackTimes = ["2 ms", "8 ms", "16 ms", "24 ms", "38 ms", "56 ms", "68 ms", "80 ms",
                              "100 ms", "250 ms", "500 ms", "800 ms", "1 s", "3 s", "5 s", "8 s"]
    static let decayTimes = ["6 ms", "24 ms", "48 ms", "72 ms", "114 ms", "168 ms", "204 ms", "240 ms",
                             "300 ms", "750 ms", "1.5 s", "2.4 s", "3 s", "9 s", "15 s", "24 s"]

    static func name(_ register: Int) -> String {
        register < 21 ? "Voice \(register / 7 + 1) \(voiceRegisterNames[register % 7])"
                      : register < 29 ? globalRegisterNames[register - 21].prefix(1).uppercased() + globalRegisterNames[register - 21].dropFirst()
                                      : "Unused >\(String(format: "%02X", register))"
    }

    /// A voice's oscillator frequency in Hz: f = Fn × clock / 2^24
    static func frequency(_ registers: [UInt8], voice: Int) -> Double {
        let fn = Int(registers[voice * 7]) | Int(registers[voice * 7 + 1]) << 8
        return Double(fn) * SIDMaster99.clockFrequency / 16_777_216
    }

    /// Pulse width as a duty cycle, 0–100 %
    static func pulseWidth(_ registers: [UInt8], voice: Int) -> Double {
        let pw = Int(registers[voice * 7 + 2]) | Int(registers[voice * 7 + 3] & 0x0f) << 8
        return Double(pw) / 40.95
    }

    /// "pulse+saw, gate, sync, ring" from a control register
    static func controlText(_ control: UInt8) -> String {
        var waves: [String] = []
        if control & 0x10 != 0 { waves.append("triangle") }
        if control & 0x20 != 0 { waves.append("saw") }
        if control & 0x40 != 0 { waves.append("pulse") }
        if control & 0x80 != 0 { waves.append("noise") }
        var parts = [waves.isEmpty ? "no waveform" : waves.joined(separator: "+")]
        if control & 0x01 != 0 { parts.append("gate") }
        if control & 0x02 != 0 { parts.append("sync") }
        if control & 0x04 != 0 { parts.append("ring") }
        if control & 0x08 != 0 { parts.append("test") }
        return parts.joined(separator: ", ")
    }

    static func attackDecayText(_ value: UInt8) -> String {
        "attack \(attackTimes[Int(value >> 4)]), decay \(decayTimes[Int(value & 0x0f)])"
    }

    static func sustainReleaseText(_ value: UInt8) -> String {
        "sustain \(value >> 4), release \(decayTimes[Int(value & 0x0f)])"
    }

    /// Filter cutoff register value, 0–2047
    static func cutoff(_ registers: [UInt8]) -> Int {
        Int(registers[0x15] & 0x07) | Int(registers[0x16]) << 3
    }

    static func routingText(_ value: UInt8) -> String {
        let routed = (0..<4).filter { value & (1 << $0) != 0 }.map { $0 == 3 ? "ext" : "\($0 + 1)" }
        return "resonance \(value >> 4), filters " + (routed.isEmpty ? "none" : routed.joined(separator: ", "))
    }

    static func modeVolumeText(_ value: UInt8) -> String {
        var modes: [String] = []
        if value & 0x10 != 0 { modes.append("low") }
        if value & 0x20 != 0 { modes.append("band") }
        if value & 0x40 != 0 { modes.append("high") }
        let mode = modes.isEmpty ? "no filter output" : modes.joined(separator: "+") + " pass"
        return mode + (value & 0x80 != 0 ? ", voice 3 off" : "") + ", volume \(value & 0x0f)"
    }

    /// "Voice 1 control >41 (pulse, gate)"; frequencies are described by the high byte's write, with both bytes.
    static func describe(register: Int, value: UInt8, registers: [UInt8]? = nil) -> String {
        let text = "\(name(register)) >\(String(format: "%02X", value))"
        let detail: String?
        switch (register < 21 ? register % 7 : register) {
        case 4 where register < 21:  detail = controlText(value)
        case 5 where register < 21:  detail = attackDecayText(value)
        case 6 where register < 21:  detail = sustainReleaseText(value)
        case 1 where register < 21:
            detail = registers.map { regs in
                let hz = frequency(regs, voice: register / 7)
                return String(format: "%.1f Hz", hz) + (SoundRegisters.note(hz).map { ", \($0)" } ?? "")
            }
        case 0x17: detail = routingText(value)
        case 0x18: detail = modeVolumeText(value)
        default:   detail = nil
        }
        return detail.map { "\(text) (\($0))" } ?? text
    }
}

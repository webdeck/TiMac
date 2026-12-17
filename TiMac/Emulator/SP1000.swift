//
//  SP1000.swift
//  TiMac
//
//  General Instrument SP1000 voice recognition/synthesis chip, from its data sheet (DS50001C).
//  The data sheet leaves out the excitation waveforms, the coefficients' number format, the
//  analyzer's adaptation rule and the gain control thresholds: those are marked "Inferred".
//

import Foundation

final class SP1000 {
    static let clockHz = 3_579_545

    enum Index {
        // Synthesis: K10-K1 are 0-9
        static let excitationType = 0x0a, excitationAmplitude = 0x0b
        static let synthesisT1 = 0x0c, synthesisT2 = 0x0d, synthesisSR = 0x0e
        // Recognition: KR1-KR8 are 0-7
        static let energy = 0x08, recognitionT1 = 0x09, recognitionT2 = 0x0a, recognitionSR = 0x0b
    }

    private enum Control {
        static let synthesis: UInt8 = 0x40, enableT1: UInt8 = 0x20, enableT2: UInt8 = 0x10
        static let add: UInt8 = 0x08, timer1Implements: UInt8 = 0x04
    }

    struct State: Codable {
        var control: UInt8 = 0
        var parameterAddress: UInt8 = 0
        var dataOutput: UInt8 = 0
        var timerFlags: UInt8 = 0               // status bits 5 and 4
        var busyClocks = 0                      // until the interface is free
        /// 9-bit values: the first buffer is in use, the second takes the processor's writes
        var first = [Int](repeating: 0, count: 16)
        var second = [Int](repeating: 0, count: 16)
        var sampleClocks = 0                    // clocks into the current sample
        var timer1 = 0
        var timer2 = 0
        // Synthesizer
        var delay = [Double](repeating: 0, count: 11)
        var excitationPhase = 0
        var noise: UInt32 = 1
        var output = 0                          // the D/A's 8-bit value
        // Analyzer
        var backward = [Double](repeating: 0, count: 9)
        var correlation = [Double](repeating: 0, count: 8)
        var power = [Double](repeating: 0, count: 8)
        var reflection = [Double](repeating: 0, count: 8)
        var energyLevel = 0.0
        var gainStep = 7                        // 6 dB steps, 0-7
        var peak = 0.0
    }

    private(set) var s = State()

    /// Called for each synthesized sample with the D/A's signed 8-bit value
    var onOutput: ((Int) -> Void)?
    /// The next microphone sample, -1 to 1, for the given rate
    var microphone: ((Double) -> Double)?

    // The MBX Explorer's scope: the last samples put out or heard, kept only while it's on
    static let scopeSize = 4096
    var isScopeOn = false
    private var scope = [Int8](repeating: 0, count: SP1000.scopeSize)
    private var scopeNext = 0
    var scopeSamples: [Int8] { Array(scope[scopeNext...] + scope[..<scopeNext]) }

    private func addToScope(_ sample: Int) {
        scope[scopeNext] = Int8(clamping: sample)
        scopeNext = (scopeNext + 1) % Self.scopeSize
    }

    var isSynthesizing: Bool { (s.control & Control.synthesis) != 0 }

    /// IRQ*, active while an enabled timer's flag is set
    var isInterrupting: Bool {
        ((s.timerFlags & 0x20) != 0 && (s.control & Control.enableT1) != 0)
            || ((s.timerFlags & 0x10) != 0 && (s.control & Control.enableT2) != 0)
    }

    var sampleClockCount: Int {
        let rate = s.first[isSynthesizing ? Index.synthesisSR : Index.recognitionSR] & 0x3f
        return (28 + rate) * (isSynthesizing ? 10 : 8)
    }

    var sampleRate: Double { Double(Self.clockHz) / Double(sampleClockCount) }

    func reset() {
        s = State()
    }

    func restore(_ state: State) {
        s = state
    }

    // MARK: Processor interface

    /// Clocks an access has to wait with WAIT* low: codes 1, 2, 3 and 7 while BUSY.
    func waitClocks(address: Int, isWrite: Bool) -> Int {
        let needsInterface = isWrite ? (address != 0) : (address == 3)
        return needsInterface ? s.busyClocks : 0
    }

    func read(_ address: Int) -> UInt8 {
        switch address {
        case 0:
            let status = (s.busyClocks > 0 ? 0x80 : 0) | (s.control & Control.synthesis) | s.timerFlags
            s.timerFlags = 0
            return status
        case 2:
            return s.dataOutput
        case 3:
            let value = s.dataOutput
            s.dataOutput = fetch()
            startTransfer()
            return value
        default:
            return 0xff
        }
    }

    func write(_ address: Int, _ value: UInt8) {
        switch address {
        case 0:
            if ((value ^ s.control) & Control.synthesis) != 0 {
                modeChanged()
            }
            s.control = value
        case 1:
            s.parameterAddress = value & 0x2f
        default:
            // A0 is the ninth, least significant, data bit
            let data = (Int(value) << 1) | (address & 1)
            let index = Int(s.parameterAddress & 0x0f)
            s.second[index] = data
            if (!isSynthesizing && index >= Index.recognitionT1) {
                s.first[index] = data >> 1
                if (index == Index.recognitionT1) { s.timer1 = data >> 1 }
                if (index == Index.recognitionT2) { s.timer2 = data >> 1 }
            }
            startTransfer()
        }
    }

    private func fetch() -> UInt8 {
        let index = Int(s.parameterAddress & 0x0f)
        if (!isSynthesizing && index <= Index.energy) {
            if (index == Index.energy) {
                return UInt8(clamping: energyCode)
            }
            return UInt8(bitPattern: Int8(clamping: Int((s.reflection[index] * 127).rounded())))
        }
        return UInt8((s.second[index] >> 1) & 0xff)
    }

    /// The registers recirculate once a sample, and the next one in sequence passes a slot later.
    private func startTransfer() {
        s.busyClocks = sampleClockCount / 16
        s.parameterAddress = (s.parameterAddress & 0x20) | ((s.parameterAddress + 1) & 0x0f)
    }

    private func modeChanged() {
        s.sampleClocks = 0
        s.delay = [Double](repeating: 0, count: 11)
        s.backward = [Double](repeating: 0, count: 9)
        s.correlation = [Double](repeating: 0, count: 8)
        s.power = [Double](repeating: 0, count: 8)
        s.reflection = [Double](repeating: 0, count: 8)
        s.energyLevel = 0
        s.gainStep = 7
        s.excitationPhase = 0
        s.first = [Int](repeating: 0, count: 16)
        s.timer1 = 0
        s.timer2 = 0
        s.timerFlags = 0
    }

    // MARK: Timing

    func advance(clocks: Int) {
        s.busyClocks = max(0, s.busyClocks - clocks)
        s.sampleClocks += clocks
        while (s.sampleClocks >= sampleClockCount) {
            s.sampleClocks -= sampleClockCount
            if (isSynthesizing) {
                synthesize()
                if (isScopeOn) { addToScope(s.output) }
            }
            else {
                analyze()
            }
            countTimers()
        }
    }

    /// A timer lasts its value plus one sample: measured on a recording of an MBX.
    private func countTimers() {
        let isSynthesis = isSynthesizing
        s.timer1 -= 1
        s.timer2 -= 1
        let expired1 = s.timer1 <= 0, expired2 = s.timer2 <= 0
        if (isSynthesis && ((s.control & Control.timer1Implements) != 0 ? expired1 : expired2)) {
            implementParameters()
        }
        if (expired1) {
            s.timerFlags |= 0x20
            s.timer1 = (s.first[isSynthesis ? Index.synthesisT1 : Index.recognitionT1] & 0xff) + 1
        }
        if (expired2) {
            s.timerFlags |= 0x10
            s.timer2 = (s.first[isSynthesis ? Index.synthesisT2 : Index.recognitionT2] & 0xff) + 1
            if (!isSynthesis) {
                adjustGain()
            }
        }
    }

    /// Moves the written parameters into the first buffer, or adds them to it. The MBX's frames
    /// each last one pitch period, so this also starts the next voiced pulse.
    private func implementParameters() {
        s.excitationPhase = 0
        let adds = (s.control & Control.add) != 0
        for index in 0...Index.synthesisSR {
            let isCoefficient = index < Index.excitationType
            let new = isCoefficient ? s.second[index] : s.second[index] >> 1
            let mask = isCoefficient ? 0x1ff : 0xff
            s.first[index] = adds ? (s.first[index] + new) & mask : new
        }
    }

    // MARK: Synthesizer

    /// Voiced 1, recovered from a recording of an MBX saying "Ready" (least squares against the
    /// firmware's frames, unit energy), so it includes some of the MBX's speaker. All the firmware's
    /// frames checked use it.
    private static let voiced1: [Double] = [
        -0.067, 0.003, -0.322, -0.030, 0.489, 0.175, -0.260, -0.079, 0.141, 0.097,
        -0.044, -0.217, -0.255, -0.073, 0.072, -0.025, -0.108, 0.076, 0.223, 0.148,
        0.092, 0.109, 0.138, 0.166, 0.059, -0.109, -0.173, -0.134, -0.011, 0.065,
        -0.048, -0.102, -0.006, 0.019, -0.080, -0.114, -0.122, -0.100, -0.051, 0.022,
        0.028, 0.081, 0.084, 0.156, 0.113, 0.122, 0.103, 0.123, 0.108, 0.072
    ]

    /// Inferred: types 2 to 5 spread voiced 1 through 1 to 4 all-pass sections.
    private static let voiced: [[Double]] = (0..<5).map { sections in
        var pulse = voiced1
        for _ in 0..<sections {
            var lastInput = 0.0, lastOutput = 0.0
            for i in pulse.indices {
                let input = pulse[i]
                lastOutput = lastInput - 0.5 * input + 0.5 * lastOutput
                lastInput = input
                pulse[i] = lastOutput
            }
        }
        return pulse
    }

    private func synthesize() {
        let type = (s.first[Index.excitationType] >> 4) & 7
        let amplitude = s.first[Index.excitationAmplitude]
        // Base-2 logarithm: 4 exponent bits, 3 mantissa bits
        let magnitude = pow(2, Double(amplitude & 0x7f) / 8 - 16)
        var excitation = 0.0
        switch type {
        case 1:
            excitation = (amplitude & 0x80) != 0 ? -1 : 1
        case 2:
            s.noise = (s.noise >> 1) ^ ((s.noise & 1) != 0 ? 0xa3000000 : 0)
            excitation = (s.noise & 1) != 0 ? 0.5 : -0.5
        case 3...7:
            let pulse = Self.voiced[type - 3]
            excitation = s.excitationPhase < pulse.count ? pulse[s.excitationPhase] : 0
        default:
            break
        }
        s.excitationPhase += 1

        // All-pole lattice, K10 (index 0) nearest the excitation
        var forward = excitation * magnitude
        for stage in stride(from: 10, through: 1, by: -1) {
            let k = coefficient(s.first[10 - stage])
            forward -= k * s.delay[stage - 1]
            s.delay[stage] = s.delay[stage - 1] + k * forward
        }
        forward = min(max(forward, -1), 1)
        s.delay[0] = forward

        // The post-filter gain picks 8 of the output's bits: 0 is the top of the word extended
        // by four sign bits, and each step moves one bit down
        let gain = s.first[Index.excitationType] & 7
        s.output = Int(clamping: Int((forward * Double(1 << gain) * 8).rounded()))
        s.output = min(max(s.output, -128), 127)
        onOutput?(s.output)
    }

    /// Inferred: two's complement, 9 bits, -1 to +1.
    private func coefficient(_ value: Int) -> Double {
        Double((value & 0x100) != 0 ? value - 0x200 : value) / 256
    }

    // MARK: Analyzer

    /// Inferred: a gradient (Burg) lattice. Recognition compares words with templates made by
    /// this same analyzer, so it has to be consistent, not bit-exact.
    private func analyze() {
        let rate = sampleRate
        let gain = Double(1 << s.gainStep) / 8
        let input = min(max((microphone?(rate) ?? 0) * gain, -1), 1)
        let sample = (input * 127).rounded() / 127
        if (isScopeOn) { addToScope(Int(sample * 127)) }
        s.peak = max(s.peak, abs(sample))
        s.energyLevel += (abs(sample) / gain - s.energyLevel) / 64

        var forward = sample
        var previous = s.backward[0]
        s.backward[0] = sample
        for stage in 0..<8 {
            let k = s.reflection[stage]
            let nextForward = forward - k * previous
            let nextBackward = previous - k * forward
            s.correlation[stage] += (2 * forward * previous - s.correlation[stage]) / 128
            s.power[stage] += (forward * forward + previous * previous - s.power[stage]) / 128
            s.reflection[stage] = s.power[stage] > 1e-7 ? min(max(s.correlation[stage] / s.power[stage], -1), 1) : 0
            previous = s.backward[stage + 1]
            s.backward[stage + 1] = nextBackward
            forward = nextForward
        }
    }

    /// Logarithmic, 0 to 63 (the Lis'ner 1000 manual: it never exceeds >3F)
    var energyCode: Int {
        s.energyLevel > 0 ? min(max(Int((log2(s.energyLevel) + 10) * 6), 0), 63) : 0
    }

    /// Inferred: once per timer 2 period, a 6 dB step toward a peak within the top two bits.
    private func adjustGain() {
        if (s.peak > 0.75 && s.gainStep > 0) {
            s.gainStep -= 1
        }
        else if (s.peak < 0.25 && s.gainStep < 7) {
            s.gainStep += 1
        }
        s.peak = 0
    }
}

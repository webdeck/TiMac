//
//  SIDMaster99.swift
//  TiMac
//
//  The SID Master 99 card (Marc Hull's circuit, 2010; board by Jim Fetzner): a MOS 6581 or
//  CSG 8580 SID in the PEB. Its behavior follows MAME's bus/ti99/peb/sidmaster.cpp (Michael Zapf):
//  - It has no DSR and no CRU bits. It's selected at power-up, deselected by any CRU access at
//    >1000 or above (a card's DSR) and selected again by one below >1000 (the 9901). Going from
//    selected to deselected resets the SID.
//  - While selected, a write to >5800->5FFF goes to SID register (address >> 1) & >1F. Reads
//    aren't answered.
//  - The SID runs at 17.734472 MHz / 18, a PAL C64's 985,248 Hz.
//  The chip itself is libresidfp's reSIDfp (Packages/ReSIDfp, GPL-2.0-or-later).
//

import Foundation
import ReSIDfp

final class SIDMaster99 {
    static let shared = SIDMaster99()

    static let enabledKey = "SIDMaster99Enabled"
    static let chipKey = "SIDMaster99Chip"
    static let clockFrequency = 17_734_472.0 / 18.0
    /// reSIDfp's output rate, interpolated up to the sound chip's device rate
    static let sampleRate = 48_000.0
    static let registerCount = 0x20

    enum Chip: Int, CaseIterable, Identifiable {
        case mos6581 = 0
        case csg8580 = 1
        var id: Int { rawValue }
        var title: String { self == .mos6581 ? "6581" : "8580" }
    }

    /// Read on the CPU thread without a lock: one stale access at a switch only adds or drops one write.
    private(set) var isEnabled = false
    /// The card's select latch (CPU thread)
    private(set) var isSelected = true
    private(set) var chip = Chip.mos6581
    /// Silences the SID while the emulator is paused, as the other sources
    var isMuted = false

    // Writes are stamped with the host time and played `writeDelayNS` later, as TMS9919Sound's are
    private struct TimedWrite {
        let time: UInt64
        /// nil: the card was deselected, which resets the SID
        let register: Int?
        let value: UInt8
    }
    private let writeLock = NSLock()
    private var pendingWrites: [TimedWrite] = []                                            // Under writeLock
    /// The registers as the CPU last wrote them, for the Sound Explorer, MCP and saved states
    private var shadowRegisters = [UInt8](repeating: 0, count: registerCount)               // Under writeLock
    private static let writeDelayNS: Double = 40_000_000
    private static let maxPendingWrites = 1 << 16

    // The chip and its timeline: audio callback, or the main thread while paused, under synthLock
    private let synthLock = NSLock()
    private let sid: OpaquePointer
    /// What the chip was last given, unmasked by the voice mutes
    private var chipRegisters = [UInt8](repeating: 0, count: registerCount)
    private var voiceEnabled = [true, true, true]
    private var playTime: Double = 0
    private var sidTime: Double = 0
    private var cycleFraction: Double = 0
    private var dueWrites: [TimedWrite] = []
    private var clockBuffer = [Int16](repeating: 0, count: 4096)
    /// reSIDfp's samples not yet interpolated into the output
    private var fifo: [Float] = []
    private var fifoHead = 0
    private var mixPhase: Double = 1
    private var previousSample: Float = 0
    private var currentSample: Float = 0
    /// The chip's output at 48 kHz, for the Sound Explorer's scope: about 85 ms, frozen while muted
    static let scopeLength = 4096
    private var scope = [Int16](repeating: 0, count: scopeLength)
    private var scopeNext = 0

    private init() {
        let saved = Chip(rawValue: UserDefaults.standard.integer(forKey: Self.chipKey)) ?? .mos6581
        chip = saved
        sid = residfp_shim_create(Int32(saved.rawValue), Self.clockFrequency, Self.sampleRate)
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    static var libraryVersion: String { String(cString: residfp_shim_version()) }


    // MARK: Settings

    /// Applies the settings (at launch, after a change in Settings or a restored state's settings).
    func reloadSettings() {
        setChip(Chip(rawValue: UserDefaults.standard.integer(forKey: Self.chipKey)) ?? .mos6581)
        setEnabled(UserDefaults.standard.bool(forKey: Self.enabledKey))
    }

    /// Fits or removes the card. Removing it silences it at once.
    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        powerUp()
    }

    /// Swaps the chip. Its registers keep their values, as when the new chip is fed the old one's writes.
    func setChip(_ newChip: Chip) {
        guard newChip != chip else { return }
        synthLock.withLock {
            chip = newChip
            residfp_shim_set_model(sid, Int32(newChip.rawValue))
            for register in 0..<0x19 {
                writeChip(register, chipRegisters[register])
            }
        }
    }


    // MARK: CPU side

    /// Power-up or console reset: the card is selected and the SID reset.
    func powerUp() {
        isSelected = true
        synthLock.withLock {
            writeLock.withLock {
                pendingWrites.removeAll(keepingCapacity: true)
                shadowRegisters = [UInt8](repeating: 0, count: Self.registerCount)
            }
            resetChip()
        }
    }

    /// Any CRU access (`bit` is the CRU bit address, R12 / 2): selects the card below >1000, deselects it above.
    @inline(__always)
    func cruAccess(_ bit: UInt16) {
        guard isEnabled else { return }
        let selected = bit < 0x0800
        if (isSelected && !selected) {
            queue(TimedWrite(time: DispatchTime.now().uptimeNanoseconds, register: nil, value: 0))
        }
        isSelected = selected
    }

    /// Whether a write to `address` reaches the SID
    @inline(__always)
    func isMapped(_ address: UInt16) -> Bool {
        isEnabled && isSelected && (address & 0xf800) == 0x5800
    }

    /// A CPU write the card decodes (`isMapped`). Returns the register written.
    @discardableResult
    func write(_ address: UInt16, _ value: UInt8, pc: UInt16?) -> Int {
        let register = Int((address >> 1) & 0x1f)
        queue(TimedWrite(time: DispatchTime.now().uptimeNanoseconds, register: register, value: value))
        if Breakpoints.shared.isArmed {
            Breakpoints.shared.sidRegisterWrite(register, value)
        }
        if SoundLog.shared.isRecording {
            SoundLog.shared.record(pc: pc, byte: value, register: register, value: UInt16(value), chip: .sid)
        }
        return register
    }

    /// The Sound Explorer's or MCP's edit: heard, logged and shadowed as a program's write.
    func writeRegister(_ register: Int, _ value: UInt8) {
        let register = register & 0x1f
        queue(TimedWrite(time: DispatchTime.now().uptimeNanoseconds, register: register, value: value))
        SoundLog.shared.record(pc: nil, byte: value, register: register, value: UInt16(value), chip: .sid)
    }

    private func queue(_ write: TimedWrite) {
        let overflow: [TimedWrite]? = writeLock.withLock {
            if let register = write.register {
                shadowRegisters[register] = write.value
            } else {
                shadowRegisters = [UInt8](repeating: 0, count: Self.registerCount)
            }
            pendingWrites.append(write)
            guard pendingWrites.count >= Self.maxPendingWrites else { return nil }
            // The audio device has stalled: apply them now rather than grow without limit
            defer { pendingWrites.removeAll(keepingCapacity: true) }
            return pendingWrites
        }
        if let writes = overflow {
            synthLock.withLock { writes.forEach(apply) }
        }
    }

    /// The registers as the CPU last wrote them (the chip plays them 40 ms later).
    func shadowSnapshot() -> [UInt8] {
        writeLock.withLock { shadowRegisters }
    }

    /// Voice 3's oscillator and envelope (registers >1B and >1C) as the chip plays them now.
    func voice3Readback() -> (oscillator: UInt8, envelope: UInt8) {
        synthLock.withLock { (residfp_shim_peek(sid, 0x1b), residfp_shim_peek(sid, 0x1c)) }
    }

    /// The chip's last `scopeLength` samples, oldest first (before the volume).
    func scopeSnapshot() -> [Int16] {
        synthLock.withLock { Array(scope[scopeNext...] + scope[..<scopeNext]) }
    }

    /// The Sound Explorer's mute/solo, per voice: the voice's waveform is withheld from the chip,
    /// so its oscillator still drives sync and ring modulation. Not saved.
    func setVoiceEnabled(_ enabled: [Bool]) {
        guard enabled.count == 3 else { return }
        synthLock.withLock {
            guard enabled != voiceEnabled else { return }
            voiceEnabled = enabled
            for voice in 0..<3 {
                writeChip(voice * 7 + 4, chipRegisters[voice * 7 + 4])
            }
        }
    }


    // MARK: Synthesis (under synthLock)

    private func apply(_ write: TimedWrite) {
        if let register = write.register {
            writeChip(register, write.value)
        } else {
            resetChip()
        }
    }

    private func writeChip(_ register: Int, _ value: UInt8) {
        chipRegisters[register] = value
        var played = value
        if (register < 21 && register % 7 == 4 && !voiceEnabled[register / 7]) {
            played &= 0x0f      // gate, sync, ring and test; no waveform
        }
        residfp_shim_write(sid, Int32(register), played)
    }

    /// The RES pin: registers cleared and oscillators stopped (the test bit). Not reSIDfp's reset, which
    /// also clears the analog filters and output stage: the output jumped by its DC offset and popped
    /// at every disk access. Envelopes release at rate 0 (about 6 ms) instead of dropping at once.
    private func resetChip() {
        for voice in 0..<3 {
            residfp_shim_write(sid, Int32(voice * 7 + 4), 0x08)
        }
        for register in 0..<0x19 {
            writeChip(register, 0)
        }
    }

    /// Runs the chip up to host time `time`, queueing its samples.
    private func clockChip(until time: Double) {
        guard time > sidTime else { return }
        let cycles = (time - sidTime) * Self.clockFrequency / 1e9 + cycleFraction
        var whole = cycles.rounded(.down)
        cycleFraction = cycles - whole
        sidTime = time
        while (whole > 0) {
            // 40,000 cycles make about 1,950 samples: well inside clockBuffer
            let chunk = min(whole, 40_000)
            whole -= chunk
            let count = clockBuffer.withUnsafeMutableBufferPointer { buffer in
                Int(residfp_shim_clock(sid, UInt32(chunk), buffer.baseAddress))
            }
            for i in 0..<count {
                fifo.append(Float(clockBuffer[i]))
            }
            if (!isMuted) {
                for i in 0..<count {
                    scope[scopeNext] = clockBuffer[i]
                    scopeNext = (scopeNext + 1) % Self.scopeLength
                }
            }
        }
    }

    private func nextSample() -> Float {
        guard fifoHead < fifo.count else { return currentSample }
        let sample = fifo[fifoHead]
        fifoHead += 1
        return sample
    }

    /// Adds the SID to the sound chip's output (called from its audio callback).
    func mixAudio(into buffer: inout [Int16], count: Int, outputRate: Float) {
        guard isEnabled else { return }
        let gain = 0.75 * TMS9919Sound.shared.getMasterVolume()
        synthLock.withLock {
            // This callback's span of host time, writeDelayNS behind; resynced after a stall or a jump
            let nsPerSample = 1e9 / Double(outputRate)
            let target = Double(DispatchTime.now().uptimeNanoseconds) - Self.writeDelayNS
            if (abs(playTime - target) > Self.writeDelayNS) {
                playTime = target
                sidTime = target
                cycleFraction = 0
                fifo.removeAll(keepingCapacity: true)
                fifoHead = 0
            }
            let endTime = playTime + Double(count) * nsPerSample
            dueWrites.removeAll(keepingCapacity: true)
            writeLock.withLock {
                let due = pendingWrites.firstIndex { Double($0.time) >= endTime } ?? pendingWrites.count
                dueWrites.append(contentsOf: pendingWrites[..<due])
                pendingWrites.removeFirst(due)
            }
            for write in dueWrites {
                clockChip(until: Double(write.time))
                apply(write)
            }
            clockChip(until: endTime)
            playTime = endTime

            let step = Self.sampleRate / Double(outputRate)
            let level = isMuted ? 0 : gain
            for i in 0..<count {
                mixPhase += step
                if (mixPhase >= 1) {
                    mixPhase -= 1
                    previousSample = currentSample
                    currentSample = nextSample()
                }
                guard level > 0 else { continue }
                let sample = previousSample + (currentSample - previousSample) * Float(mixPhase)
                buffer[i] = Int16(clamping: Int(buffer[i]) + Int(sample * level))
            }
            // Keep what this span didn't use (at most a sample or two)
            fifo.removeFirst(fifoHead)
            fifoHead = 0
        }
    }


    // MARK: Saved states

    struct SavedState: Codable {
        var chip: Int
        var isSelected: Bool
        var registers: [UInt8]
        /// reSIDfp's own state (oscillators, envelopes, filter): exact, but only for this library version
        var chipState: Data
        var libraryVersion: String
    }

    /// Writes still waiting for their play time are applied first: they're part of the chip's state.
    var savedState: SavedState? {
        guard isEnabled else { return nil }
        return synthLock.withLock {
            let writes = writeLock.withLock {
                defer { pendingWrites.removeAll(keepingCapacity: true) }
                return pendingWrites
            }
            writes.forEach(apply)
            var data = Data(count: Int(residfp_shim_state_size(sid)))
            data.withUnsafeMutableBytes { bytes in
                _ = residfp_shim_save_state(sid, bytes.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(bytes.count))
            }
            return SavedState(chip: chip.rawValue, isSelected: isSelected, registers: chipRegisters,
                              chipState: data, libraryVersion: Self.libraryVersion)
        }
    }

    /// Restores the chip exactly when the state came from this reSIDfp version; otherwise replays its registers.
    func restore(_ state: SavedState) {
        guard isEnabled, state.registers.count == Self.registerCount else { return }
        setChip(Chip(rawValue: state.chip) ?? .mos6581)
        isSelected = state.isSelected
        synthLock.withLock {
            writeLock.withLock {
                pendingWrites.removeAll(keepingCapacity: true)
                shadowRegisters = state.registers
            }
            let size = Int(residfp_shim_state_size(sid))
            if (state.libraryVersion == Self.libraryVersion && state.chipState.count == size) {
                var data = state.chipState
                data.withUnsafeMutableBytes { bytes in
                    residfp_shim_restore_state(sid, bytes.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(bytes.count))
                }
                chipRegisters = state.registers
                for voice in 0..<3 where !voiceEnabled[voice] {
                    writeChip(voice * 7 + 4, chipRegisters[voice * 7 + 4])
                }
            } else {
                resetChip()
                for register in 0..<0x19 {
                    writeChip(register, state.registers[register])
                }
            }
        }
    }
}

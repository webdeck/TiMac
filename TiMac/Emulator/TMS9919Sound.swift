//
//  TMS9919Sound.swift
//  TiMac
//
//  Created by Mike Riccio on 6/7/24.
//
// Derived from MAME:
//     sh76496.cpp
//     license:BSD-3-Clause
//     copyright-holders:Nicola Salmoria
//

import Foundation
import SDL2


/// One TMS9919 (SN94624): registers, tone and noise counters. The console's chip and the FORTi
/// card's four are clocked together by `TMS9919Sound`, under its `lock`.
final class SoundGenerator {
    static let numChannels = 4
    static let noiseChannel = 3
    private static let noiseChannelRegister = 6
    private static let noiseShifterMask: UInt32 = 0x4000

    var registers: [UInt16] = Array(repeating: 0, count: 8)
    var lastRegister = 0
    private(set) var channelVolume: [UInt16] = Array(repeating: 0, count: 4)
    private var channelPeriod: [UInt16] = Array(repeating: 1, count: 4)
    var channelCount: [UInt16] = Array(repeating: 0, count: 4)
    var channelBit: [Bool] = Array(repeating: false, count: 4)
    var noiseShifter: UInt32 = 0x4000
    private var isWhiteNoise = false
    /// The Sound Explorer's mute/solo, per channel: output only, the chip runs on. Not saved.
    var outputEnabled: [Bool] = [true, true, true, true]
    /// The audible channels' summed level, kept current by `tick`, `setRegister` and `updateLevel`
    private(set) var level = 0

    /// Each channel's level at every chip clock tick, for the Sound Explorer's scope
    var scope: [[UInt16]] = Array(repeating: Array(repeating: 0, count: TMS9919Sound.scopeLength), count: 4)

    // The registers as the CPU writes them, decoded at once (under TMS9919Sound's writeLock)
    var shadowRegisters: [UInt16] = Array(repeating: 0, count: 8)
    var shadowLatch = 0

    func reset() {
        for channel in 0..<Self.numChannels {
            registers[channel*2] = 1
            registers[channel*2+1] = 0x0f        // Muted
            channelVolume[channel] = 0
            channelPeriod[channel] = 1
            channelCount[channel] = 0
            channelBit[channel] = false
        }
        lastRegister = 0
        isWhiteNoise = false
        noiseShifter = Self.noiseShifterMask
        channelBit[Self.noiseChannel] = ((noiseShifter & 0x0001) != 0)
        shadowRegisters = registers
        shadowLatch = 0
        updateLevel()
    }

    func refreshVolumes(_ volumeTable: [UInt16]) {
        for channel in 0..<Self.numChannels {
            channelVolume[channel] = volumeTable[Int(registers[channel*2+1] & 0x0f)]
        }
        updateLevel()
    }

    func updateLevel() {
        var sum = 0
        for channel in 0..<Self.numChannels where channelBit[channel] && outputEnabled[channel] {
            sum += Int(channelVolume[channel])
        }
        level = sum
    }

    func setRegister(_ register: Int, _ value: UInt16, volumeTable: [UInt16]) {
        let channel = register / 2
        if ((register & 0x01) == 1) {
            // Attenuator - 4-bit
            let v = value & UInt16(0x000f)
            registers[register] = v
            channelVolume[channel] = volumeTable[Int(v)]
        }
        else if (register < Self.noiseChannelRegister) {
            // Tone frequency divider - 10 bits
            var v = value & UInt16(0x03ff)
            registers[register] = v
            if (v == 0) {
                v = UInt16(0x0400)
            }
            channelPeriod[channel] = v

            // Update noise generator if using tone 2 as frequency
            if (channel == 2 && ((registers[6] & UInt16(0x0003)) == 0x0003)) {
                channelPeriod[3] = channelPeriod[2] << 1
            }
        }
        else {
            // Noise frequency divider - 3 bits
            let v = value & UInt16(0x0007)
            registers[register] = v
            isWhiteNoise = ((v & UInt16(0x0004)) != 0)
            if ((v & UInt16(0x0003)) == 0x0003) {
                channelPeriod[3] = channelPeriod[2] << 1
            } else {
                channelPeriod[3] = 1 << (5 + (v & 0x0003))
            }
            noiseShifter = Self.noiseShifterMask
        }
        updateLevel()

        if (TMS9919Sound.shared.debug) {
            print("SoundGenerator.setRegister(\(register), \(value.hex())) -> value=\(registers[register].hex()), channel=\(channel) channelVolume=\(channelVolume[channel]), channelPeriod=\(channelPeriod[channel]), isWhiteNoise=\(isWhiteNoise), noiseShifter=\(noiseShifter.hex())")
        }
    }

    /// Decodes one byte written to the chip
    func applyWrite(_ byte: UInt8, volumeTable: [UInt16]) {
        let (register, value) = TMS9919Sound.decode(byte, latch: &lastRegister, registers: registers)
        setRegister(register, value, volumeTable: volumeTable)
    }

    /// One chip clock tick (3.579545 MHz / 16); records the scope at `scopeIndex` when it's >= 0
    func tick(minChannelPeriod: UInt16, scopeIndex: Int) {
        // Tone channels
        for channel in 0..<Self.noiseChannel {
            if (channelPeriod[channel] <= minChannelPeriod) {
                // Ultrasonic: held high, as the chip's period 1 is. TI sample playback
                // sets period 1 and writes the samples as volumes
                channelBit[channel] = true
            }
            else if (channelCount[channel] > 0) {
                channelCount[channel] -= 1
                if (channelCount[channel] == 0) {
                    channelBit[channel] = !channelBit[channel]
                    channelCount[channel] = channelPeriod[channel]
                }
            }
            else {
                channelBit[channel] = false
                channelCount[channel] = channelPeriod[channel]
            }
        }

        // Noise channel
        let noise = Self.noiseChannel
        if (channelCount[noise] > 0) {
            channelCount[noise] -= 1
            if (channelCount[noise] == 0) {
                if (noiseShifter.lsb() != (((noiseShifter & UInt32(0x02)) != UInt32(0)) && isWhiteNoise)) {
                    noiseShifter >>= 1
                    noiseShifter |= Self.noiseShifterMask
                }
                else {
                    noiseShifter >>= 1
                }
                channelBit[noise] = noiseShifter.lsb()
                channelCount[noise] = channelPeriod[noise]
            }
        }
        else {
            channelBit[noise] = false
            channelCount[noise] = channelPeriod[noise]
        }

        if (scopeIndex >= 0) {
            for channel in 0..<Self.numChannels {
                scope[channel][scopeIndex] = channelBit[channel] ? channelVolume[channel] : 0
            }
        }
        updateLevel()
    }

    func savedState(clockCounter: UInt32) -> TMS9919Sound.SavedState {
        TMS9919Sound.SavedState(registers: registers, lastRegister: lastRegister, channelCount: channelCount,
                                channelBit: channelBit, clockCounter: clockCounter, noiseShifter: noiseShifter)
    }

    /// Restores everything but the clock counter, which the chips share. False if the state doesn't fit.
    func restore(_ state: TMS9919Sound.SavedState, volumeTable: [UInt16]) -> Bool {
        guard (state.registers.count == registers.count), (state.channelCount.count == Self.numChannels),
              (state.channelBit.count == Self.numChannels) else {
            return false
        }
        // setRegister derives each channel's volume and period; the noise register resets the shifter
        for register in 0..<registers.count {
            setRegister(register, state.registers[register], volumeTable: volumeTable)
        }
        lastRegister = state.lastRegister & 0x07
        shadowRegisters = registers
        shadowLatch = lastRegister
        channelCount = state.channelCount
        channelBit = state.channelBit
        noiseShifter = state.noiseShifter
        updateLevel()
        return true
    }
}


class TMS9919Sound {
    static let shared = TMS9919Sound()

    /// Shared by the sound chip and the speech synthesizer
    private var masterVolume: Float = Float(SettingsModel.getMasterVolume())

    /// Silences the channels while the emulator is paused; the volume preview still plays
    var isMuted = false
    /// The console chip's mute/solo, per channel: output only, the chip runs on. Not saved.
    var outputEnabled: [Bool] {
        get { console.outputEnabled }
        set { setOutputEnabled(newValue, chip: 0) }
    }

    /// Chip 0 is the console's; 1-4 are the FORTi card's (its chips 1-4, selected by address bits >0002->0010)
    static let chipCount = 5
    private let generators: [SoundGenerator] = (0..<5).map { _ in SoundGenerator() }
    private var console: SoundGenerator { generators[0] }
    /// The FORTi card's chips are clocked and mixed only while it's on (under `lock`)
    private var isFORTiActive = false

    /// Each channel's level at every chip clock tick, for the Sound Explorer's scope (under `lock`)
    static let scopeLength = 8192
    private var scopeNext = 0

    private let numChannels =               4
    /// The one SDL audio device's rate; speech and tape are mixed in at this rate too
    static let sampleFrequency: Float =     3_579_545.0 / 2.0
    private var sampleFrequency: Float { Self.sampleFrequency }
    // About 0.6 ms. SDL queues at least 15 ms of buffers either way; smaller ones only
    // multiply AudioQueue enqueues (16 samples was 112,000 a second)
    private let numSamples =                1024
    private let clockFrequency: Float =     3_579_545.0 / 16.0

    private var clockCounter: UInt32 = 0
    private var clockCounterReset: UInt32 = 1
    private var minChannelPeriod: UInt16 = 0

    private var volumeTable: [UInt16] = Array(repeating: 0, count: 16)
    private var audioSpec: SDL_AudioSpec = SDL_AudioSpec()
    private var audioDeviceId: SDL_AudioDeviceID = 0
    /// Mono: the console chip and every other source, played on both sides
    private var mixBuffer: [Int16] = Array()
    /// The FORTi card's sides: chips 1+3 left, 2+4 right, as MAME's forti.cpp
    private var fortiLeft: [Int32] = Array()
    private var fortiRight: [Int32] = Array()
    private var fortiMixed = false      // Callback thread only

    private let lock = NSRecursiveLock()

    // Writes are stamped with the host time and applied when synthesis reaches that time, a fixed
    // delay behind. Applied at callback time instead, a burst of callbacks (SDL fills 15+ ms at
    // once) collapsed the thousands of volume writes a second of sample playback into a few.
    private struct TimedWrite {
        let time: UInt64
        let byte: UInt8
        /// Bit n: chip n (bit 0 the console's)
        let chips: UInt8
    }
    private var pendingWrites: [TimedWrite] = []    // Under writeLock
    private var dueWrites: [TimedWrite] = []        // Callback thread only
    private let writeLock = NSLock()
    /// Host time (ns) of the next sample synthesized
    private var playTime: Double = 0
    private static let writeDelayNS: Double = 40_000_000
    private static let maxPendingWrites = 1 << 16

    // Volume preview beep, mixed on top of the emulated channels so it never touches
    // the sound registers a running program owns.
    private let previewFrequency: Float =   1397.0  // TI console startup beep
    private let previewDuration: Float =    0.15
    private var previewSamplesRemaining =   0
    private var previewHalfPeriodCount =    0
    private var previewBit =                false

    var debug: Bool = SettingsModel.getDebugSound()


    // The only SDL audio device: speech and tape are mixed into its callback. Several devices
    // each enqueue from their own AudioQueue thread, and AudioToolbox's XPC bridge then
    // tripped "dispatch_sync called on queue already owned by current thread"
    private init() {
        // Set up before the callback can first reach them
        _ = TMS5220Speech.shared
        _ = CassettePort.shared
        _ = SIDMaster99.shared

        guard SDL_InitSubSystem(SDL_INIT_AUDIO) == 0 else {
            fatalError(getSDLError())
        }

        // Stereo for the FORTi card; every other source is mono, the same on both sides
        var audioSpecDesired = SDL_AudioSpec(
            freq: Int32(sampleFrequency),
            format: UInt16(AUDIO_S16SYS),
            channels: UInt8(2),
            silence: UInt8(0),
            samples: UInt16(numSamples),
            padding: UInt16(MemoryLayout<Int16>.stride - MemoryLayout<Int16>.size),
            size: UInt32(0),
            callback: { TMS9919Sound.shared.audioCallback(userData: $0, stream: $1, length: $2) },
            userdata: nil
        )

        audioDeviceId = SDL_OpenAudioDevice(nil, Int32(0), &audioSpecDesired, &audioSpec, Int32(0))
        guard audioDeviceId > 0 else {
            fatalError(getSDLError())
        }
        guard (audioSpec.format & 0x00ff) == 0x0010, audioSpec.channels == 2 else {
            fatalError("TMS9919Sound: audioSpec.format=\(audioSpec.format) channels=\(audioSpec.channels)")
        }

        if (debug) {
            print("TMS9919Sound.init(): audioSpec=\(audioSpec))")
        }

        mixBuffer = Array(repeating: Int16(audioSpec.silence), count: Int(audioSpec.samples))
        fortiLeft = Array(repeating: 0, count: Int(audioSpec.samples))
        fortiRight = Array(repeating: 0, count: Int(audioSpec.samples))
        clockCounterReset = UInt32(sampleFrequency / clockFrequency) - 1
        minChannelPeriod = UInt16(clockFrequency / 40_000.0)

        reset()

        SDL_PauseAudioDevice(audioDeviceId, 0)
    }

    deinit {
        if (audioDeviceId > 0) {
            SDL_PauseAudioDevice(audioDeviceId, 1)
            SDL_CloseAudioDevice(audioDeviceId)
        }
    }

    func reset() {
        if (debug) {
            print("TMS9919Sound.reset()")
        }

        lock.withLock {
            writeLock.withLock {
                pendingWrites.removeAll(keepingCapacity: true)
                generators.forEach { $0.reset() }
            }
            setMasterVolume(volume: masterVolume)
        }
    }

    /// Turns the FORTi card's chips on or off; either way they start from reset.
    func setFORTiActive(_ active: Bool) {
        lock.withLock {
            writeLock.withLock {
                pendingWrites.removeAll { $0.chips & 0x1e != 0 && $0.chips & 0x01 == 0 }
                generators[1...].forEach { $0.reset() }
            }
            generators[1...].forEach { $0.refreshVolumes(volumeTable) }
            isFORTiActive = active
        }
    }

    func setOutputEnabled(_ enabled: [Bool], chip: Int) {
        lock.withLock {
            generators[chip].outputEnabled = enabled
            generators[chip].updateLevel()
        }
    }

    func outputEnabled(chip: Int) -> [Bool] {
        lock.withLock { generators[chip].outputEnabled }
    }


    func getMasterVolume() -> Float {
        return masterVolume
    }

    func setMasterVolume(volume: Float) {
        if (debug) {
            print("TMS9919Sound.setMasterVolume(\(volume))")
        }

        lock.withLock {
            masterVolume = max(0.0, min(1.0, volume))

            // Set loudest volume to max possible level / 4 (so 4 audio channels won't clip)
            var volume: Float = (32767.0 / Float(numChannels)) * masterVolume;
            for i in 0..<(volumeTable.count - 1) {
                volumeTable[i] = UInt16(volume)
                volume = volume / 1.258925412 // Reduce volume by 2dB
            }
            volumeTable[volumeTable.count - 1] = 0

            generators.forEach { $0.refreshVolumes(volumeTable) }
        }
    }


    /// Plays a short beep at the current master volume, at the loudness of one channel
    /// at full volume, so the user can judge the volume setting.
    func playVolumePreview() {
        lock.withLock {
            previewSamplesRemaining = Int(sampleFrequency * previewDuration)
            previewHalfPeriodCount = 0
            previewBit = false
        }
    }


    func getRegister(_ register: Int, chip: Int = 0) -> UInt16 {
        return generators[chip].registers[register]
    }


    /// A CPU write to >8400 (`chips` 1, the console's) or to the FORTi card (bits 1-4). Returns the
    /// register it changed and its new value in the lowest chip selected, decoded at once (the
    /// chips play it `writeDelayNS` later).
    @discardableResult
    func writeByte(_ byte: UInt8, chips: UInt8 = 0x01) -> (register: Int, value: UInt16) {
        let write = TimedWrite(time: DispatchTime.now().uptimeNanoseconds, byte: byte, chips: chips)
        var decoded: (register: Int, value: UInt16)? = nil
        let overflow: [TimedWrite]? = writeLock.withLock {
            for chip in 0..<Self.chipCount where chips & (1 << chip) != 0 {
                let generator = generators[chip]
                let result = Self.decode(byte, latch: &generator.shadowLatch, registers: generator.shadowRegisters)
                generator.shadowRegisters[result.register] = result.value
                decoded = decoded ?? result
            }
            pendingWrites.append(write)
            guard pendingWrites.count >= Self.maxPendingWrites else {
                return nil
            }
            // The audio device has stalled: apply them now rather than grow without limit
            defer { pendingWrites.removeAll(keepingCapacity: true) }
            return pendingWrites
        }
        if let writes = overflow {
            lock.withLock {
                writes.forEach { applyWrite($0) }
            }
        }
        return decoded ?? (0, 0)
    }

    /// The Sound Explorer's edit: writes the bytes a program would to set `register` to `value`
    /// (a latch byte, then a data byte for a tone period), so it's heard, logged and shadowed.
    func writeRegister(_ register: Int, _ value: UInt16, chip: Int = 0) {
        let register = register & 0x07
        let value = value & Self.registerMask(register)
        let bytes: [UInt8] = (register & 1) == 0 && register < 6
            ? [0x80 | UInt8(register << 4) | UInt8(value & 0x0f), UInt8(value >> 4)]
            : [0x80 | UInt8(register << 4) | UInt8(value & 0x0f)]
        let chips = UInt8(1 << chip)
        for byte in bytes {
            let (decodedRegister, decodedValue) = writeByte(byte, chips: chips)
            SoundLog.shared.record(pc: nil, byte: byte, register: decodedRegister, value: decodedValue,
                                   chip: chip == 0 ? .sound : .forti, fortiChips: chip == 0 ? 0 : chips)
        }
    }

    /// The registers and latched register as the CPU last wrote them (the chip plays them 40 ms later).
    func shadowSnapshot(chip: Int = 0) -> (registers: [UInt16], latch: Int) {
        writeLock.withLock { (generators[chip].shadowRegisters, generators[chip].shadowLatch) }
    }

    /// The last `count` chip clock ticks (about 223.7 kHz) of each channel's output level (0 when its
    /// bit is low), oldest first, and the level of one channel at full volume. Captured only while
    /// the emulator runs (and, for the FORTi chips, while the card is on).
    func scopeSnapshot(chip: Int = 0) -> (channels: [[UInt16]], fullScale: UInt16) {
        lock.withLock {
            let scope = generators[chip].scope
            let channels = (0..<numChannels).map { channel in
                Array(scope[channel][scopeNext...] + scope[channel][..<scopeNext])
            }
            return (channels, volumeTable[0])
        }
    }

    /// Decodes one byte written to the chip: the register it changes and that register's new
    /// value, masked to its width. `latch` is the latched register, updated by a latch byte.
    static func decode(_ byte: UInt8, latch: inout Int, registers: [UInt16]) -> (register: Int, value: UInt16) {
        let value: UInt16
        if (byte.msb()) {
            // Latch register, low 4 bits
            latch = Int((byte & 0x70) >> 4)
            value = (registers[latch] & 0x03f0) | UInt16(byte & 0x0f)
        } else if ((latch & 0x01) == 1 || latch == 6) {
            // Attenuation, or the noise control (a data byte to it sets the low bits)
            value = (registers[latch] & 0x03f0) | UInt16(byte & 0x0f)
        } else {
            // Tone period, high 6 bits
            value = (registers[latch] & 0x000f) | (UInt16(byte & 0x3f) << 4)
        }
        return (latch, value & registerMask(latch))
    }

    static func registerMask(_ register: Int) -> UInt16 {
        (register & 1) == 1 ? 0x000f : register == 6 ? 0x0007 : 0x03ff
    }

    /// Applies one write to each chip it selects. Called with `lock` held.
    private func applyWrite(_ write: TimedWrite) {
        for chip in 0..<Self.chipCount where write.chips & (1 << chip) != 0 {
            generators[chip].applyWrite(write.byte, volumeTable: volumeTable)
        }
    }


    private func audioCallback(userData: UnsafeMutableRawPointer?, stream: UnsafeMutablePointer<Uint8>?, length: Int32) {
        guard let streamPtr = stream else {
            return
        }
        let frameBytes = 2 * MemoryLayout<Int16>.stride
        let numSamples = min(Int(length) / frameBytes, mixBuffer.count)
        synthesize(numSamples)
        // Speech runs even at zero volume, so its FIFO and status bits keep draining
        TMS5220Speech.shared.mixAudio(into: &mixBuffer, count: numSamples, outputRate: sampleFrequency)
        CassettePort.shared.mixAudio(into: &mixBuffer, count: numSamples, outputRate: Int(sampleFrequency))
        MBX.shared.mixAudio(into: &mixBuffer, count: numSamples, outputRate: sampleFrequency)
        SIDMaster99.shared.mixAudio(into: &mixBuffer, count: numSamples, outputRate: sampleFrequency)
        streamPtr.withMemoryRebound(to: Int16.self, capacity: numSamples * 2) { out in
            if (fortiMixed) {
                for sample in 0..<numSamples {
                    let mono = Int32(mixBuffer[sample])
                    out[2*sample] = Int16(clamping: mono + fortiLeft[sample])
                    out[2*sample+1] = Int16(clamping: mono + fortiRight[sample])
                }
            } else {
                for sample in 0..<numSamples {
                    out[2*sample] = mixBuffer[sample]
                    out[2*sample+1] = mixBuffer[sample]
                }
            }
            MemoryBus.shared.scsi.mixAudio(into: out, count: numSamples, outputRate: sampleFrequency)
            MovieWriter.addAudio(out, frames: numSamples, time: playTime - Double(numSamples) * 1e9 / Double(sampleFrequency))
        }
        if (numSamples * frameBytes < Int(length)) {
            memset(streamPtr + numSamples * frameBytes, 0, Int(length) - numSamples * frameBytes)
        }
    }

    /// The sound chips' channels and the volume preview: the console's into `mixBuffer`, the
    /// FORTi card's into `fortiLeft`/`fortiRight` (`fortiMixed` says whether they were filled)
    private func synthesize(_ numSamples: Int) {
        // This callback's span of host time, writeDelayNS behind; resynced after a stall or a jump
        let nsPerSample = 1e9 / Double(sampleFrequency)
        let target = Double(DispatchTime.now().uptimeNanoseconds) - Self.writeDelayNS
        if (abs(playTime - target) > Self.writeDelayNS) {
            playTime = target
        }
        let endTime = playTime + Double(numSamples) * nsPerSample
        dueWrites.removeAll(keepingCapacity: true)
        writeLock.withLock {
            let due = pendingWrites.firstIndex { Double($0.time) >= endTime } ?? pendingWrites.count
            dueWrites.append(contentsOf: pendingWrites[..<due])
            pendingWrites.removeFirst(due)
        }
        let startTime = playTime
        playTime = endTime

        lock.withLock() {
            var nextWrite = 0
            let forti = isFORTiActive
            fortiMixed = forti && !isMuted && masterVolume > 0
            if (masterVolume == 0.0) {
                dueWrites.forEach { applyWrite($0) }
                for sample in 0..<numSamples {
                    mixBuffer[sample] = 0
                }
                return
            }

            let console = self.console
            let chip1 = generators[1], chip2 = generators[2], chip3 = generators[3], chip4 = generators[4]
            for sample in 0..<numSamples {
                let sampleTime = startTime + Double(sample) * nsPerSample
                while (nextWrite < dueWrites.count && Double(dueWrites[nextWrite].time) <= sampleTime) {
                    applyWrite(dueWrites[nextWrite])
                    nextWrite += 1
                }
                if (clockCounter > 0) {
                    clockCounter -= 1
                }
                else {
                    clockCounter = clockCounterReset
                    let scopeIndex = isMuted ? -1 : scopeNext
                    console.tick(minChannelPeriod: minChannelPeriod, scopeIndex: scopeIndex)
                    if (forti) {
                        chip1.tick(minChannelPeriod: minChannelPeriod, scopeIndex: scopeIndex)
                        chip2.tick(minChannelPeriod: minChannelPeriod, scopeIndex: scopeIndex)
                        chip3.tick(minChannelPeriod: minChannelPeriod, scopeIndex: scopeIndex)
                        chip4.tick(minChannelPeriod: minChannelPeriod, scopeIndex: scopeIndex)
                    }
                    if (!isMuted) {
                        scopeNext = (scopeNext + 1) % Self.scopeLength
                    }
                }

                var amplitude = isMuted ? 0 : console.level

                if (previewSamplesRemaining > 0) {
                    previewSamplesRemaining -= 1
                    if (previewHalfPeriodCount > 0) {
                        previewHalfPeriodCount -= 1
                    } else {
                        previewBit = !previewBit
                        previewHalfPeriodCount = Int(sampleFrequency / (previewFrequency * 2.0))
                    }
                    if (previewBit) {
                        amplitude += Int(volumeTable[0])
                    }
                }

                mixBuffer[sample] = Int16(min(amplitude, Int(Int16.max)))
                if (fortiMixed) {
                    fortiLeft[sample] = Int32(chip1.level + chip3.level)
                    fortiRight[sample] = Int32(chip2.level + chip4.level)
                }
            }
            // Those after the last sample but before endTime: losing one left a tone on
            dueWrites[nextWrite...].forEach { applyWrite($0) }
        }
    }


    private func getSDLError() -> String {
        return "TMS9919Sound: SDL Error: " + String(cString: SDL_GetError())
    }
}


// MARK: - Saved state

extension TMS9919Sound {
    struct SavedState: Codable {
        var registers: [UInt16]
        var lastRegister: Int
        var channelCount: [UInt16]
        var channelBit: [Bool]
        var clockCounter: UInt32
        var noiseShifter: UInt32
    }

    /// Writes still waiting for their play time are applied first: they're part of the chips' state.
    private func flushPendingWrites() {
        let writes = writeLock.withLock {
            defer { pendingWrites.removeAll(keepingCapacity: true) }
            return pendingWrites
        }
        writes.forEach { applyWrite($0) }
    }

    var savedState: SavedState {
        lock.withLock {
            flushPendingWrites()
            return console.savedState(clockCounter: clockCounter)
        }
    }

    func restore(_ state: SavedState) {
        lock.withLock {
            writeLock.withLock {
                pendingWrites.removeAll(keepingCapacity: true)
                if console.restore(state, volumeTable: volumeTable) {
                    clockCounter = state.clockCounter
                }
            }
        }
    }

    /// The FORTi card's chips 1-4
    var fortiSavedState: [SavedState] {
        lock.withLock {
            flushPendingWrites()
            return generators[1...].map { $0.savedState(clockCounter: clockCounter) }
        }
    }

    func restoreFORTi(_ states: [SavedState]) {
        guard states.count == 4 else { return }
        lock.withLock {
            writeLock.withLock {
                pendingWrites.removeAll { $0.chips & 0x01 == 0 }
                for (chip, state) in zip(1..., states) {
                    _ = generators[chip].restore(state, volumeTable: volumeTable)
                }
            }
        }
    }
}

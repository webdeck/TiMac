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


class TMS9919Sound {
    static let shared = TMS9919Sound()
    
    /// Shared by the sound chip and the speech synthesizer
    private var masterVolume: Float = Float(SettingsModel.getMasterVolume())

    /// Silences the channels while the emulator is paused; the volume preview still plays
    var isMuted = false
    /// The Sound Explorer's mute/solo, per channel: output only, the chip runs on. Not saved.
    var outputEnabled: [Bool] = [true, true, true, true]

    /// Each channel's level at every chip clock tick, for the Sound Explorer's scope (under `lock`)
    static let scopeLength = 8192
    private var scope: [[UInt16]] = Array(repeating: Array(repeating: 0, count: 8192), count: 4)
    private var scopeNext = 0
    
    private let numChannels =               4
    private let noiseChannelNumber =        3
    private let noiseChannelRegister =      6
    /// The one SDL audio device's rate; speech and tape are mixed in at this rate too
    static let sampleFrequency: Float =     3_579_545.0 / 2.0
    private var sampleFrequency: Float { Self.sampleFrequency }
    // About 0.6 ms. SDL queues at least 15 ms of buffers either way; smaller ones only
    // multiply AudioQueue enqueues (16 samples was 112,000 a second)
    private let numSamples =                1024
    private let clockFrequency: Float =     3_579_545.0 / 16.0
    private let noiseShifterMask: UInt32 =  0x4000

    private var registers: [UInt16] = Array(repeating: Uint16(0), count: 8)
    private var lastRegister = 0
    private var channelAttenuation: [Int] = Array(repeating: Int(0x0f), count: 4)
    private var channelVolume: [UInt16] = Array(repeating: 0, count: 4)
    private var channelPeriod: [UInt16] = Array(repeating: 0, count: 4)
    private var channelCount: [Uint16] = Array(repeating: 0, count: 4)
    private var channelBit: [Bool] = Array(repeating: false, count: 4)
    private var clockCounter: UInt32 = 0
    private var clockCounterReset: UInt32 = 1
    private var minChannelPeriod: UInt16 = 0
    private var noiseShifter: UInt32 = 0
    private var isWhiteNoise: Bool = false

    private var volumeTable: [UInt16] = Array(repeating: 0, count: 16)
    private var audioSpec: SDL_AudioSpec = SDL_AudioSpec()
    private var audioDeviceId: SDL_AudioDeviceID = 0
    private var mixBuffer: [Int16] = Array()

    private let lock = NSRecursiveLock()

    // Writes are stamped with the host time and applied when synthesis reaches that time, a fixed
    // delay behind. Applied at callback time instead, a burst of callbacks (SDL fills 15+ ms at
    // once) collapsed the thousands of volume writes a second of sample playback into a few.
    private struct TimedWrite {
        let time: UInt64
        let byte: UInt8
    }
    private var pendingWrites: [TimedWrite] = []    // Under writeLock
    // The registers as the CPU writes them, decoded at once, for the Sound Explorer, MCP and breakpoints
    private var shadowRegisters: [UInt16] = Array(repeating: 0, count: 8)    // Under writeLock
    private var shadowLatch = 0                                             // Under writeLock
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
        
        var audioSpecDesired = SDL_AudioSpec(
            freq: Int32(sampleFrequency),
            format: UInt16(AUDIO_S16SYS),
            channels: UInt8(1),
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
        guard (audioSpec.format & 0x00ff) == 0x0010 else {
            fatalError("TMS9919Sound: audioSpec.format=\(audioSpec.format)")
        }

        if (debug) {
            print("TMS9919Sound.init(): audioSpec=\(audioSpec))")
        }

        mixBuffer = Array(repeating: Int16(audioSpec.silence), count: Int(audioSpec.samples))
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
            for channel in 0..<numChannels {
                registers[channel*2] = 1
                registers[channel*2+1] = 0x0f        // Muted
                channelAttenuation[channel] = 0x0f   // Muted
                channelVolume[channel] = 0
                channelPeriod[channel] = 1
                channelCount[channel] = 0
                channelBit[channel] = false
            }
            lastRegister = 0
            noiseShifter = noiseShifterMask
            writeLock.withLock {
                pendingWrites.removeAll(keepingCapacity: true)
                shadowRegisters = registers
                shadowLatch = 0
            }
            channelBit[noiseChannelNumber] = ((noiseShifter & 0x0001) != 0)

            setMasterVolume(volume: masterVolume)
        }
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
            
            for channel in 0..<numChannels {
                channelVolume[channel] = volumeTable[channelAttenuation[channel]]
            }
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


    func getRegister(_ register: Int) -> UInt16 {
        return registers[register]
    }
    
    private func setRegister(_ register: Int, _ value: UInt16) {
        let channel = register / 2
        if ((register & 0x01) == 1) {
            // Attenuator - 4-bit
            let v = value & UInt16(0x000f)
            registers[register] = v
            channelVolume[channel] = volumeTable[Int(v)]
        }
        else if (register < noiseChannelRegister) {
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
            noiseShifter = noiseShifterMask
        }

        if (debug) {
            print("TMS9919Sound.setRegister(\(register), \(value.hex())) -> value=\(registers[register].hex()), channel=\(channel) channelVolume=\(channelVolume[channel]), channelPeriod=\(channelPeriod[channel]), isWhiteNoise=\(isWhiteNoise), noiseShifter=\(noiseShifter.hex())")
        }
    }


    /// A CPU write to >8400. Returns the register it changed and its new value, decoded at once
    /// (the chip plays it `writeDelayNS` later).
    @discardableResult
    func writeByte(_ byte: UInt8) -> (register: Int, value: UInt16) {
        let write = TimedWrite(time: DispatchTime.now().uptimeNanoseconds, byte: byte)
        var decoded = (register: 0, value: UInt16(0))
        let overflow: [TimedWrite]? = writeLock.withLock {
            decoded = Self.decode(byte, latch: &shadowLatch, registers: shadowRegisters)
            shadowRegisters[decoded.register] = decoded.value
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
                writes.forEach { applyWrite($0.byte) }
            }
        }
        return decoded
    }

    /// The Sound Explorer's edit: writes the bytes a program would to set `register` to `value`
    /// (a latch byte, then a data byte for a tone period), so it's heard, logged and shadowed.
    func writeRegister(_ register: Int, _ value: UInt16) {
        let register = register & 0x07
        let value = value & Self.registerMask(register)
        let bytes: [UInt8] = (register & 1) == 0 && register < 6
            ? [0x80 | UInt8(register << 4) | UInt8(value & 0x0f), UInt8(value >> 4)]
            : [0x80 | UInt8(register << 4) | UInt8(value & 0x0f)]
        for byte in bytes {
            let (decodedRegister, decodedValue) = writeByte(byte)
            SoundLog.shared.record(pc: nil, byte: byte, register: decodedRegister, value: decodedValue)
        }
    }

    /// The registers and latched register as the CPU last wrote them (the chip plays them 40 ms later).
    func shadowSnapshot() -> (registers: [UInt16], latch: Int) {
        writeLock.withLock { (shadowRegisters, shadowLatch) }
    }

    /// The last `count` chip clock ticks (about 223.7 kHz) of each channel's output level (0 when its
    /// bit is low), oldest first, and the level of one channel at full volume. Captured only while
    /// the emulator runs.
    func scopeSnapshot() -> (channels: [[UInt16]], fullScale: UInt16) {
        lock.withLock {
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

    /// Decodes one byte written to the chip. Called with `lock` held.
    private func applyWrite(_ byte: UInt8) {
        let (register, value) = Self.decode(byte, latch: &lastRegister, registers: registers)
        setRegister(register, value)
    }

    
    private func audioCallback(userData: UnsafeMutableRawPointer?, stream: UnsafeMutablePointer<Uint8>?, length: Int32) {
        guard let streamPtr = stream else {
            return
        }
        let numSamples = min(Int(length) / MemoryLayout<Int16>.stride, mixBuffer.count)
        synthesize(numSamples)
        // Speech runs even at zero volume, so its FIFO and status bits keep draining
        TMS5220Speech.shared.mixAudio(into: &mixBuffer, count: numSamples, outputRate: sampleFrequency)
        CassettePort.shared.mixAudio(into: &mixBuffer, count: numSamples, outputRate: Int(sampleFrequency))
        MBX.shared.mixAudio(into: &mixBuffer, count: numSamples, outputRate: sampleFrequency)
        SIDMaster99.shared.mixAudio(into: &mixBuffer, count: numSamples, outputRate: sampleFrequency)
        mixBuffer.withUnsafeBytes { bytes in
            _ = memcpy(streamPtr, bytes.baseAddress, numSamples * MemoryLayout<Int16>.stride)
        }
        if (numSamples * MemoryLayout<Int16>.stride < Int(length)) {
            memset(streamPtr + numSamples * MemoryLayout<Int16>.stride, 0, Int(length) - numSamples * MemoryLayout<Int16>.stride)
        }
    }

    /// The sound chip's channels and the volume preview, into `mixBuffer`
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
            if (masterVolume == 0.0) {
                dueWrites.forEach { applyWrite($0.byte) }
                for sample in 0..<numSamples {
                    mixBuffer[sample] = 0
                }
                return
            }

            for sample in 0..<numSamples {
                let sampleTime = startTime + Double(sample) * nsPerSample
                while (nextWrite < dueWrites.count && Double(dueWrites[nextWrite].time) <= sampleTime) {
                    applyWrite(dueWrites[nextWrite].byte)
                    nextWrite += 1
                }
                if (clockCounter > 0) {
                    clockCounter -= 1
                }
                else {
                    clockCounter = clockCounterReset
                    
                    // Tone channels
                    for channel in 0..<noiseChannelNumber {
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
                    if (channelCount[noiseChannelNumber] > 0) {
                        channelCount[noiseChannelNumber] -= 1
                        if (channelCount[noiseChannelNumber] == 0) {
                            if (noiseShifter.lsb() != (((noiseShifter & Uint32(0x02)) != UInt32(0)) && isWhiteNoise)) {
                                noiseShifter >>= 1
                                noiseShifter |= noiseShifterMask
                            }
                            else {
                                noiseShifter >>= 1
                            }
                            channelBit[noiseChannelNumber] = noiseShifter.lsb()
                            channelCount[noiseChannelNumber] = channelPeriod[noiseChannelNumber]
                        }
                    }
                    else {
                        channelBit[noiseChannelNumber] = false
                        channelCount[noiseChannelNumber] = channelPeriod[noiseChannelNumber]
                    }

                    if (!isMuted) {
                        for channel in 0..<numChannels {
                            scope[channel][scopeNext] = channelBit[channel] ? channelVolume[channel] : 0
                        }
                        scopeNext = (scopeNext + 1) % Self.scopeLength
                    }
                }
 
                var amplitude = 0
                for channel in 0..<numChannels where !isMuted {
                    if (channelBit[channel] && outputEnabled[channel]) {
                        amplitude += Int(channelVolume[channel])
                    }
                }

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
            }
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

    /// Writes still waiting for their play time are applied first: they're part of the chip's state.
    var savedState: SavedState {
        lock.withLock {
            let writes = writeLock.withLock {
                defer { pendingWrites.removeAll(keepingCapacity: true) }
                return pendingWrites
            }
            writes.forEach { applyWrite($0.byte) }
            return SavedState(registers: registers, lastRegister: lastRegister, channelCount: channelCount,
                              channelBit: channelBit, clockCounter: clockCounter, noiseShifter: noiseShifter)
        }
    }

    func restore(_ state: SavedState) {
        guard (state.registers.count == registers.count), (state.channelCount.count == numChannels),
              (state.channelBit.count == numChannels) else {
            return
        }
        lock.withLock {
            writeLock.withLock {
                pendingWrites.removeAll(keepingCapacity: true)
            }
            // setRegister derives each channel's volume and period; the noise register resets the shifter
            for register in 0..<registers.count {
                setRegister(register, state.registers[register])
            }
            lastRegister = state.lastRegister & 0x07
            writeLock.withLock {
                shadowRegisters = registers
                shadowLatch = lastRegister
            }
            channelCount = state.channelCount
            channelBit = state.channelBit
            clockCounter = state.clockCounter
            noiseShifter = state.noiseShifter
        }
    }
}

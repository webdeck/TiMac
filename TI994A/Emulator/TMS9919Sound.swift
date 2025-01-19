//
//  TMS9919Sound.swift
//  TI994A
//
//  Created by Mike Riccio on 6/7/24.
//
// Derived from ti99-sim code Copyright (c) 2000-2004 Marc Rousseau, All Rights Reserved.
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program; if not, write to the Free Software
// Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307, USA.
//

import Foundation
import SDL2


enum TMS9919NoiseFrequencyType: Int {
    case freq512 = 0
    case freq1024 = 1
    case freq2048 = 2
    case channel3 = 3
}
    

class TMS9919SoundChannel {
    var period: Float = 0
    var toggle: Float = 0
    var amplitude: Int16  = 0
    var sampleFrequency: Float = 3579545.0 / 2.0
    
    
    func setSampleFrequency(_ sampleFrequency: Int32) {
        self.sampleFrequency = Float(sampleFrequency)
    }
    
    func setFrequency(_ frequency: Float) {
        let newPeriod = (frequency != 0) ? (sampleFrequency / frequency) / 2.0 : 0
        if (period != newPeriod) {
            period = newPeriod
            toggle = newPeriod
        }
    }
    
    func setVolume(_ volume: Int16) {
        amplitude = (amplitude >= 0) ? volume : -volume
    }
    
    
    func getNextPCMSample() -> Int16 {
        if (period == 0) {
            return 0
        }
        
        let result = amplitude
        toggle -= 1.0
        if (toggle < 0.5) {
            toggle += period
            handleNewPeriod()
        }
        return result
    }
    
    func handleNewPeriod() {
        amplitude = -amplitude
    }
    
    var description: String {
        return "TMS9919SoundChannel(period=\(period), toggle=\(toggle), amplitude=\(amplitude))"
    }
}


class TMS9919NoiseChannel : TMS9919SoundChannel {
    let shiftRegisterReset =   0x00f35
    let generatorWhite =       0x12000
    let generatorPeriodic =    0x08000

    var shiftRegister = 0
    var generator = 0
    var isPeriodic: Bool = false

    
    override init() {
        shiftRegister = shiftRegisterReset
        generator = generatorWhite
        super.init()
    }
    
    func setIsPeriodic(_ isPeriodic: Bool) {
        if (self.isPeriodic != isPeriodic) {
            shiftRegister = shiftRegisterReset
        }
        
        self.isPeriodic = isPeriodic
        generator = (isPeriodic) ? generatorPeriodic : generatorWhite
    }
    
    
    override func handleNewPeriod() {
        if ((shiftRegister & 1) != 0) {
            shiftRegister ^= generator
            if (shiftRegister == 0) {
                shiftRegister = shiftRegisterReset
            }
            amplitude = -amplitude
        }
        shiftRegister >>= 1
    }
}


class TMS9919Sound {
    static let shared = TMS9919Sound()
    
    private var masterVolume: Float = 0.25
    
    private let numChannels =               4
    private let noiseChannelNumber =        3
    private let sampleFrequency: Float =    3579545.0 / 2.0
    private let numSamples =                16
    private let clockFrequency: Float =     3579545.0

    private var channelFrequency: [UInt16] = Array(repeating: UInt16(0), count: 4)
    private var channelAttenuation: [Int] = Array(repeating: Int(0x0f), count: 4)
    private var noiseIsPeriodic = false
    private var noiseFrequencyType = TMS9919NoiseFrequencyType.freq512.rawValue
    private var lastChannel = 0
    private var lastCommandIsAttenuation = false
    private var lastFrequencyDivisorLowBits: UInt16 = UInt16(0)

    private var volumeTable: [Int16] = Array(repeating: Int16(0), count: 16)
    private var audioSpec: SDL_AudioSpec = SDL_AudioSpec()
    private var audioDeviceId: SDL_AudioDeviceID = 0
    private var channels: [TMS9919SoundChannel] = Array()
    private var noiseChannel: TMS9919NoiseChannel = TMS9919NoiseChannel()
    private var mixBuffer: [Int16] = Array()

    private let lock = NSRecursiveLock()
    
    var debug: Bool = SettingsModel.getDebugSound()

    
    private init() {
        for _ in 0..<noiseChannelNumber {
            channels.append(TMS9919SoundChannel())
        }
        channels.append(noiseChannel)

        guard SDL_InitSubSystem(SDL_INIT_AUDIO) == 0 else {
            fatalError(getSDLError())
        }
        
        setMasterVolume(volume: masterVolume)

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

        for channel in channels {
            channel.setSampleFrequency(audioSpec.freq)
        }
        mixBuffer = Array(repeating: Int16(audioSpec.silence), count: Int(audioSpec.samples))

        SDL_PauseAudioDevice(audioDeviceId, 0)
    }
    
    deinit {
        if (audioDeviceId > 0) {
            SDL_PauseAudioDevice(audioDeviceId, 1)
            SDL_CloseAudioDevice(audioDeviceId)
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
            var volume: Float = (32768.0 / Float(numChannels)) * masterVolume;
            for i in 0..<(volumeTable.count - 1) {
                volumeTable[i] = Int16(volume)
                volume = volume / 1.258925412 // Reduce volume by 2dB
            }
            volumeTable[volumeTable.count - 1] = 0
            
            for channel in 0..<numChannels {
                channels[channel].setVolume(volumeTable[channelAttenuation[channel]])
            }
        }
    }
    
    
    func writeByte(_ byte: UInt8) {
        if (debug) {
            print("TMS9919Sound.writeByte(0x\(byte.hex()))")
        }
        
        lock.withLock() {
            if (byte.msb()) {
                // New command to latch
                lastChannel = Int((byte >> 5) & UInt8(0x03))
                lastCommandIsAttenuation = (byte & UInt8(0x10)) != 0
                if (!lastCommandIsAttenuation) {
                    lastFrequencyDivisorLowBits = UInt16(byte & UInt8(0x0f))
                }
            }
                    
            if (lastCommandIsAttenuation) {
                let attenuation = UInt8(byte & 0x0f)
                setAttenuation(channel: lastChannel, attenuation: attenuation)
            }
            else {
                if (lastChannel == noiseChannelNumber) {
                    setNoise(isPeriodic: ((byte & UInt8(0x04)) == 0), frequencyType: Int(byte & 0x03))
                }
                else if (!byte.msb()) {
                    let frequency = ((UInt16(byte & UInt8(0x3f)) << 4) | lastFrequencyDivisorLowBits) << 5
                    setFrequency(channel: lastChannel, frequency: frequency)
                }
            }
        }
    }
    
    
    private func setFrequency(channel: Int, frequency: UInt16) {
        var freq: Float = 0
        if (frequency > 0) {
            freq = clockFrequency / Float(frequency)
            if (Int32(freq) > (audioSpec.freq / 2)) {
                freq = 0
            }
        }
        else {
            freq = 1024
        }
        
        if (debug) {
            print("TMS9919Sound.setFrequency(channel: \(channel), frequency: 0x\(frequency.hex())) - freq=\(freq)")
        }
        
        channelFrequency[channel] = frequency
        channels[channel].setFrequency(freq)
        
        if ((channel == 2) && (noiseFrequencyType == TMS9919NoiseFrequencyType.channel3.rawValue)) {
            setFrequency(channel: noiseChannelNumber, frequency: channelFrequency[2])
        }
    }
    
    private func setNoise(isPeriodic: Bool, frequencyType: Int) {
        if (debug) {
            print("TMS9919Sound.setNoise(isPeriodic: \(isPeriodic), frequencyType: \(frequencyType))")
        }

        noiseChannel.setIsPeriodic(isPeriodic)

        var frequency: UInt16 = 0
        noiseFrequencyType = frequencyType & 0x03
        
        switch (frequencyType & 0x03) {
        case TMS9919NoiseFrequencyType.freq512.rawValue:
            frequency = UInt16(512)
            break
        case TMS9919NoiseFrequencyType.freq1024.rawValue:
            frequency = UInt16(1024)
            break
        case TMS9919NoiseFrequencyType.freq2048.rawValue:
            frequency = UInt16(2048)
            break
        case TMS9919NoiseFrequencyType.channel3.rawValue:
            frequency = channelFrequency[2]
            break
        default:
            fatalError("Not reached")
        }
        
        setFrequency(channel: noiseChannelNumber, frequency: frequency)
    }
    
    private func setAttenuation(channel: Int, attenuation: UInt8) {
        if (debug) {
            print("TMS9919Sound.setAttenuation(channel: \(channel), attenuation: \(attenuation))")
        }
        
        channelAttenuation[channel] = Int(attenuation & UInt8(0x0f))
        channels[channel].setVolume(volumeTable[channelAttenuation[channel]])
    }
    
    
    private func audioCallback(userData: UnsafeMutableRawPointer?, stream: UnsafeMutablePointer<Uint8>?, length: Int32) {
        lock.withLock() {
            guard let streamPtr = stream else {
                return
            }
            
            if (masterVolume == 0.0) {
                memset(streamPtr, Int32(audioSpec.silence), Int(length))
                return
            }
            
            let numSamples = Int(length) / MemoryLayout<Int16>.stride
            for sample in 0..<numSamples {
                var amplitude: Int16 = 0
                for channel in 0..<numChannels {
                    amplitude += channels[channel].getNextPCMSample()
                }
                mixBuffer[sample] = amplitude
            }
            SDL_memcpy(streamPtr, &mixBuffer, Int(length))
        }
    }

    
    private func getSDLError() -> String {
        return "TMS9919Sound: SDL Error: " + String(cString: SDL_GetError())
    }
}

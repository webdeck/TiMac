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
    
class TMS9919SoundChannelInfo {
    var period: Float = 0
    var toggle: Float = 0
    var setting: Int  = 0
}


class TMS9919Sound {
    static let shared = TMS9919Sound()
    
    private var masterVolume: Float = 0.5
    
    private let numChannels =               4
    private let noiseChannel =              3
    private let numSamples =                2048
    private let sampleFrequency =           44100
    private let clockFrequency: Float =     3579545
    private let noiseShiftRegisterReset =   0x00f35
    private let noiseGeneratorWhite =       0x12000
    private let noiseGeneratorPeriodic =    0x08000
    private let lock = NSRecursiveLock()

    private var channelFrequency: [UInt16] = Array(repeating: UInt16(0), count: 4)
    private var channelAttenuation: [Int] = Array(repeating: Int(0x0f), count: 4)
    private var noiseIsPeriodic = false
    private var noiseFrequencyType = TMS9919NoiseFrequencyType.freq512.rawValue
    private var lastChannel = 0
    private var lastCommandIsAttenuation = false
    private var lastFrequencyDivisorLowBits: UInt16 = UInt16(0)

    private var volumeTable: [Int] = Array(repeating: 0, count: 16)
    private var audioSpec: SDL_AudioSpec = SDL_AudioSpec()
    private var audioDeviceId: SDL_AudioDeviceID = 0
    private var channelInfo: [TMS9919SoundChannelInfo] = Array(repeating: TMS9919SoundChannelInfo(), count: 4)
    private var mixBuffer: [Int16] = Array()

    private var noiseShiftRegister = 0
    private var noiseGenerator = 0

    
    private init() {
        guard SDL_InitSubSystem(SDL_INIT_AUDIO) == 0 else {
            fatalError(getSDLError())
        }
        
        // Set loudest volume to max possible level / 4 (so 4 audio channels won't clip)
        var volume: Float = 32768.0 / Float(numChannels);
        for i in 0..<(volumeTable.count - 1) {
            volumeTable[i] = Int(volume)
            volume = volume / 1.258925412 // Reduce volume by 2dB
        }
        volumeTable[volumeTable.count - 1] = 0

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

        mixBuffer = Array(repeating: Int16(audioSpec.silence), count: Int(audioSpec.samples))
        noiseShiftRegister = noiseShiftRegisterReset

        SDL_PauseAudioDevice(audioDeviceId, 0)
    }
    
    deinit {
        if (audioDeviceId > 0) {
            SDL_PauseAudioDevice(audioDeviceId, 1)
            SDL_CloseAudioDevice(audioDeviceId)
        }
    }
    
    
    func writeByte(_ byte: UInt8) {
        //print("TMS9919Sound.writeByte(0x\(byte.hex()))")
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
            if (lastChannel == noiseChannel) {
                setNoise(isPeriodic: ((byte & UInt8(0x04)) == 0), frequencyType: Int(byte & 0x03))
            }
            else if (!byte.msb()) {
                let frequency = ((UInt16(byte & UInt8(0x3f)) << 4) | lastFrequencyDivisorLowBits) << 5
                if (frequency != 0) {
                    setFrequency(channel: lastChannel, frequency: frequency)
                }
            }
        }
    }
    
    
    func getMasterVolume() -> Float {
        return masterVolume
    }

    func setMasterVolume(volume: Float) {
        masterVolume = max(0.0, min(1.0, volume))
    }
    
    
    private func setFrequency(channel: Int, frequency: UInt16) {
        print("TMS9919Sound.setFrequency(channel: \(channel), frequency: 0x\(frequency.hex()))")
        channelFrequency[channel] = frequency
        
        let info = channelInfo[channel]
        if (/*(frequency < (audioSpec.freq / 2)) &&*/ (frequency != 0)) {
            let volume = volumeTable[channelAttenuation[channel]]
            info.period = Float(audioSpec.freq) / (clockFrequency / Float(frequency)) / 2.0
            info.setting = (info.setting > 0) ? volume : -volume
        }
        else {
            info.period = Float(audioSpec.samples)
            info.setting = 0
        }
        
        if ((channel == 2) && (noiseFrequencyType == TMS9919NoiseFrequencyType.channel3.rawValue)) {
            setNoise(isPeriodic: noiseIsPeriodic, frequencyType: noiseFrequencyType)
        }
    }
    
    private func setNoise(isPeriodic: Bool, frequencyType: Int) {
        print("TMS9919Sound.setNoise(isPeriodic: \(isPeriodic), frequencyType: \(frequencyType))")
        if (noiseIsPeriodic != isPeriodic) {
            noiseShiftRegister = noiseShiftRegisterReset
        }
        
        noiseIsPeriodic = isPeriodic
        noiseFrequencyType = frequencyType & 0x03
        noiseGenerator = (isPeriodic) ? noiseGeneratorPeriodic : noiseGeneratorWhite
        
        switch (frequencyType & 0x03) {
        case TMS9919NoiseFrequencyType.freq512.rawValue:
            channelFrequency[noiseChannel] = 512
            break
        case TMS9919NoiseFrequencyType.freq1024.rawValue:
            channelFrequency[noiseChannel] = 1024
            break
        case TMS9919NoiseFrequencyType.freq2048.rawValue:
            channelFrequency[noiseChannel] = 2048
            break
        case TMS9919NoiseFrequencyType.channel3.rawValue:
            channelFrequency[noiseChannel] = channelFrequency[2]
            break
        default:
            fatalError("Not reached")
        }
        
        let info = channelInfo[noiseChannel]
        if (channelFrequency[noiseChannel] != 0) {
            let volume = volumeTable[channelAttenuation[noiseChannel]]
            info.period = Float(audioSpec.freq) / (clockFrequency / Float(channelFrequency[noiseChannel])) / 2.0
            info.setting = (info.setting > 0) ? volume : -volume
        }
        else {
            info.period = 0.0
        }
    }
    
    private func setAttenuation(channel: Int, attenuation: UInt8) {
        print("TMS9919Sound.setAttenuation(channel: \(channel), attenuation: \(attenuation))")
        channelAttenuation[channel] = Int(attenuation & UInt8(0x0f))
        
        let info = channelInfo[channel]
        let volume = volumeTable[channelAttenuation[channel]]
        info.setting = (info.setting > 0) ? volume : -volume
    }
    
    
    private func audioCallback(userData: UnsafeMutableRawPointer?, stream: UnsafeMutablePointer<Uint8>?, length: Int32) {
        guard let streamPtr = stream else {
            return
        }
        
        lock.withLock {
            memset(streamPtr, Int32(audioSpec.silence), Int(length))

            if (masterVolume == 0.0) {
                return
            }
            
            memset(&mixBuffer, Int32(audioSpec.silence), Int(length))
            var mix = false
            let numSamples = Int(length) / MemoryLayout<Int16>.stride
            
            for channel in 0..<numChannels {
                let info = channelInfo[channel]
                if ((channelAttenuation[channel] != 0x0f) && (info.period >= 1.0)) {
                    mix = true
                    var remainingSamples = numSamples
                    var sampleIndex = 0
                    repeat {
                        var count = min(Int(info.toggle), remainingSamples)
                        remainingSamples -= count
                        info.toggle -= Float(count)
                        while (count > 0) {
                            mixBuffer[sampleIndex] += Int16(info.setting)
                            sampleIndex += 1
                            count -= 1
                        }
                        if (info.toggle < 1.0) {
                            info.toggle += info.period
                            if (channel == noiseChannel) {
                                if ((noiseShiftRegister & 1) != 0) {
                                    noiseShiftRegister ^= noiseGenerator
                                    if (noiseShiftRegister == 0) {
                                        noiseShiftRegister = noiseShiftRegisterReset
                                    }
                                    info.setting = -info.setting
                                }
                                noiseShiftRegister >>= 1
                            }
                            else {
                                info.setting = -info.setting
                            }
                        }
                    } while (remainingSamples > 0)
                }
            }
            
            if (mix) {
                //Mixing to adjust volume wasn't working for some reason, so just did it above
                //let volume = Int32(masterVolume * Float(SDL_MIX_MAXVOLUME))
                //SDL_MixAudioFormat(streamPtr, &mixBuffer, audioSpec.format, UInt32(length), volume)
                //SDL_MixAudio(streamPtr, &mixBuffer, UInt32(length), Int32(volume))
                SDL_memcpy(streamPtr, &mixBuffer, Int(length))
                //print("mixBuffer[0]=\(mixBuffer[0]) stream[0]=\(streamPtr[0])")
            }
        }
    }

    
    private func getSDLError() -> String {
        return "TMS9919Sound: SDL Error: " + String(cString: SDL_GetError())
    }
}

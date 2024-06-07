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
import AudioKit
import SoundpipeAudioKit


class TMS9919Sound {
    static let shared = TMS9919Sound()
    
    var volume = 0
    
    private let numChannels = 4
    private let noiseChannel = 3
    
    private let clockFrequency =            3579545
    private let noiseReset =                0x00f35
    private let noiseWhiteGenerator =       0x12000
    private let noisePeriodicGenerator =    0x08000
    private let frequencyDivisor =          AUValue(111860.8)
    
    private var engine = AudioEngine()
    private var mixer = Mixer()
    private var oscillators = [DynamicOscillator]()
    private var volumeTable: [Int] = Array(repeating: 0, count: 16)
    
    private var lastCommand: UInt8 = UInt8(0)
    private var lastChannel: UInt8 = UInt8(0)
    private var lastFrequency: [UInt16] = Array(repeating: UInt16(0), count: 3)
    private var shiftRegister: UInt16 = UInt16(0)
    private var noiseGenerator: UInt16 = UInt16(0)

    
    private init() {
        for _ in 0..<numChannels {
            let osc = DynamicOscillator(amplitude: 0)
            osc.setWaveform(Table(.square))
            osc.start()
            oscillators.append(osc)
            mixer.addInput(osc)
        }
        engine.output = mixer
        mixer.start()
        
        // Set loudest volume to max possible level / 4 (so 4 audio channels won't clip)
        var volume: Float = 32768.0 / 4.0;
        for i in 0..<(volumeTable.count - 1) {
            volumeTable[i] = Int(volume)
            volume = volume / 1.258925412 // Reduce volume by 2dB
        }
        
        try! engine.start()
    }
    
    deinit {
        mixer.stop()
        engine.stop()
    }
    
    
    func writeByte(_ byte: UInt8) {
        // print("TMS9919Sound.writeByte(0x\(byte.hex()))")
        if (byte.msb()) {
            // New command to latch
            lastCommand = byte
            lastChannel = UInt8((byte & UInt8(0x60)) >> 5)
            
            if ((byte & UInt8(0x10)) != 0) {
                setAttenuation(channel: lastChannel, attenuation: byte & UInt8(0x0f))
            }
            else if (lastChannel == noiseChannel) {
                // TODO: Noise Channel
            } else {
                let c = Int(lastChannel)
                lastFrequency[c] = lastFrequency[c] & UInt16(0xfff0) | UInt16(byte & UInt8(0x0f))
                setFrequency(channel: lastChannel, frequency: lastFrequency[c])
            }
        }
        else if ((lastCommand & UInt8(0x10)) != 0) {
            setAttenuation(channel: lastChannel, attenuation: byte & UInt8(0x0f))
        }
        else if (lastChannel == noiseChannel) {
            // TODO: Noise Channel
        } else {
            let c = Int(lastChannel)
            lastFrequency[c] = lastFrequency[c] & UInt16(0x000f) | (UInt16(byte & UInt8(0x3f)) << 4)
            setFrequency(channel: lastChannel, frequency: lastFrequency[c])
        }
    }
    
    
    private func setFrequency(channel: UInt8, frequency: UInt16) {
        // print("TMS9919Sound.setFrequency(channel: \(channel), frequency: 0x\(frequency.hex()))")
        let c = Int(channel & UInt8(0x07))
        if (c == noiseChannel) {
            // TODO: Noise Channel
        } else {
            let f = frequencyDivisor / AUValue(frequency & UInt16(0x03ff))
            // print("                          frequency=\(f)")
            oscillators[c].frequency = f
        }
    }
    
    private func setAttenuation(channel: UInt8, attenuation: UInt8) {
        // print("TMS9919Sound.setAttenuation(channel: \(channel), attenuation: \(attenuation))")
        let c = Int(channel & UInt8(0x07))
        if (c == noiseChannel) {
            // TODO: Noise Channel
        } else {
            let a = AUValue(attenuation & UInt8(0x0f))
            oscillators[c].amplitude = AUValue((1.0 - (a * 1.0/15.0)) / 8.0)
        }
    }
    
    func setAudioGateOn(_ isOn: Bool) {
        // print("TMS9919Sound.setAudioGateOn(\(isOn))")
        if (isOn) {
            mixer.start()
        } else {
            mixer.stop()
        }
    }
}

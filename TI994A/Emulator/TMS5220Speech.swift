//
//  TMS5220Speech.swift
//  TI994A
//
// TI-99/4A Speech Synthesizer: a TMS5200 (CD2501E) voice synthesis processor
// reading LPC speech data from a TMS6100 voice synthesis memory (the 32K speech ROM),
// or from its 16-byte FIFO when the CPU feeds it data directly (Speak External).
//
// Derived from MAME:
//     tms5220.cpp, tms5110r.hxx
//     license:BSD-3-Clause
//     copyright-holders:Frank Palazzolo, Aaron Giles, Jonathan Gevaryahu, Raphael Nabet, Couriersud, Michael Zapf
//     tms6100.cpp
//     license:BSD-3-Clause
//     copyright-holders:hap, Couriersud
//

import Foundation
import SDL2


class TMS5220Speech {
    static let shared = TMS5220Speech()

    // MARK: Constants

    private let sampleFrequency: Int32 =    640_000 / 80   // 8 kHz
    private let numSamples =                64              // 8ms per audio callback
    private let fifoSize =                  16
    private let romSize =                   0x8000
    private let noCommand: UInt8 =          0xff

    /// Longest a CPU write is held off (READY low) waiting for room in the FIFO before
    /// the byte is dropped, so a stalled audio device can't hang the CPU.
    private let maxWriteStallNanoseconds: UInt64 = 50_000_000

    /// Speech is mixed on top of the four TMS9919 channels, so leave headroom.
    private let outputGain: Float = 0.5

    // TMS5200/CD2501E coefficients (MAME tms5110r.hxx: T0285_2501E_coeff)
    private static let energyTable: [Int] = [
        0,  1,  2,  3,  4,  6,  8, 11,
        16, 23, 33, 47, 63, 85,114,  0
    ]

    private static let pitchTable: [Int] = [
        0,  14,  15,  16,  17,  18,  19,  20,
        21,  22,  23,  24,  25,  26,  27,  28,
        29,  30,  31,  32,  34,  36,  38,  40,
        41,  43,  45,  48,  49,  51,  54,  55,
        57,  60,  62,  64,  68,  72,  74,  76,
        81,  85,  87,  90,  96,  99, 103, 107,
        112, 117, 122, 127, 133, 139, 145, 151,
        157, 164, 171, 178, 186, 194, 202, 211
    ]

    private static let kBits: [Int] = [5, 5, 4, 4, 4, 4, 4, 3, 3, 3]

    private static let kTable: [[Int]] = [
        // K1
        [ -501, -498, -495, -490, -485, -478, -469, -459,
          -446, -431, -412, -389, -362, -331, -295, -253,
          -207, -156, -102,  -45,   13,   70,  126,  179,
           228,  272,  311,  345,  374,  399,  420,  437 ],
        // K2
        [ -376, -357, -335, -312, -286, -258, -227, -195,
          -161, -124,  -87,  -49,  -10,   29,   68,  106,
           143,  178,  212,  243,  272,  299,  324,  346,
           366,  384,  400,  414,  427,  438,  448,  506 ],
        // K3
        [ -407, -381, -349, -311, -268, -218, -162, -102,
           -39,   25,   89,  149,  206,  257,  302,  341 ],
        // K4
        [ -290, -252, -209, -163, -114,  -62,   -9,   44,
            97,  147,  194,  238,  278,  313,  344,  371 ],
        // K5
        [ -318, -283, -245, -202, -156, -107,  -56,   -3,
            49,  101,  150,  196,  239,  278,  313,  344 ],
        // K6
        [ -193, -152, -109,  -65,  -20,   26,   71,  115,
           158,  198,  235,  270,  301,  330,  355,  377 ],
        // K7
        [ -254, -218, -180, -140,  -97,  -53,   -8,   36,
            81,  124,  165,  204,  240,  274,  304,  332 ],
        // K8
        [ -205, -112,  -10,   92,  187,  269,  336,  387 ],
        // K9
        [ -249, -183, -110,  -32,   48,  126,  198,  261 ],
        // K10
        [ -190, -133,  -73,  -10,   53,  115,  173,  227 ]
    ]

    private static let chirpTable: [Int] = [
        0x00, 0x03, 0x0f, 0x28, 0x4c, 0x6c, 0x71, 0x50,
        0x25, 0x26, 0x4c, 0x44, 0x1a, 0x32, 0x3b, 0x13,
        0x37, 0x1a, 0x25, 0x1f, 0x1d, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00
    ]

    /// Interpolation shift for each interpolation period (IP)
    private static let interpolationShift: [Int] = [0, 3, 3, 3, 2, 2, 1, 1]

    // MARK: TMS6100 VSM state

    private enum VSMCommand {
        case nop
        case transferBit
        case loadAddress
        case readAndBranch
    }

    private var rom: [UInt8]
    private var vsmAddress: Int = 0
    private var vsmShifter: UInt8 = 0
    private var vsmCount: Int = 0
    private var vsmPreviousCommand: VSMCommand = .nop
    private var vsmDataBit: Int = 0

    // MARK: TMS5200 interface state

    private var fifo: [UInt8]
    private var fifoHead = 0
    private var fifoTail = 0
    private var fifoCount = 0
    private var fifoBitsTaken = 0

    private var previousTalkStatus = false
    private var speakEnable = false         // SPEN
    private var speakExternal = false       // DDIS: Speak External in progress, writes go to the FIFO
    private var talk = false                // TALK
    private var talkDelayed = false         // TALKD: TALK latched every RESETL4
    private var bufferLow = true
    private var bufferEmpty = true

    private var commandRegister: UInt8
    private var readByteRegister: UInt8 = 0
    private var readByteFlag = false        // RDB: next read returns the data register, not status
    private var scheduleDummyRead = false

    // MARK: Synthesis state

    private var oldFrameSilence = true      // OLDE
    private var oldFrameUnvoiced = true     // OLDP
    private var newFrameEnergyIndex = 0
    private var newFramePitchIndex = 0
    private var newFrameKIndex: [Int] = Array(repeating: 0, count: 10)

    private var currentEnergy = 0
    private var currentPitch = 0
    private var currentK: [Int] = Array(repeating: 0, count: 10)
    private var previousEnergy = 0

    private var subcycle = 0
    private let subcycleReload = 1
    private var parameterCounter = 0        // PC
    private var interpolationPeriod = 0     // IP
    private var inhibit = true
    private var uvZeroParameters = false    // uv_zpar: zero K5-K10
    private var zeroParameters = false      // zpar: zero all parameters
    private var pitchZero = false
    private var pitchCount = 0

    private var u: [Int] = Array(repeating: 0, count: 11)
    private var x: [Int] = Array(repeating: 0, count: 10)

    private var rng: UInt16 = 0x1fff
    private var excitationData = 0

    // MARK: Output

    private var audioSpec: SDL_AudioSpec = SDL_AudioSpec()
    private var audioDeviceId: SDL_AudioDeviceID = 0

    /// Stops the output device while the emulator is paused, so speech picks up where it left off
    var isMuted = false {
        didSet {
            if (audioDeviceId > 0) {
                SDL_PauseAudioDevice(audioDeviceId, isMuted ? 1 : 0)
            }
        }
    }
    private var mixBuffer: [Int16] = Array()

    private let lock = NSLock()

    /// True when the speech ROM was found in the app bundle.
    private(set) var isROMLoaded: Bool

    /// Mirrors the "Enable Speech Synthesizer" setting.
    var isEnabled: Bool = SettingsModel.getSpeechEnabled()

    /// True when the console should see a Speech Synthesizer attached.
    var isPresent: Bool { isROMLoaded && isEnabled }

    var debug: Bool = SettingsModel.getDebugSpeech()


    private convenience init() {
        let romBytes = Self.biosROM()
        self.init(rom: romBytes, opensAudioDevice: romBytes != nil)
    }

    /// MAME's ti99_speech set from the BIOS folder: two 16K VSMs, CD2325A at >0000 and
    /// CD2326A at >4000, in chip bit order.
    private static func biosROM() -> [UInt8]? {
        guard let low = BIOSStore.shared.data(.speechLow), let high = BIOSStore.shared.data(.speechHigh) else {
            return nil
        }
        return Array(low) + Array(high)
    }

    /// Reloads the ROM from the BIOS folder after it was chosen, opening the audio device the
    /// first time there's a ROM. The audio callback is locked out while the ROM is replaced.
    func loadROM() {
        let romBytes = Self.biosROM()
        if (audioDeviceId > 0) {
            SDL_LockAudioDevice(audioDeviceId)
        }
        rom = Self.chipOrder(romBytes, size: romSize)
        isROMLoaded = (romBytes != nil)
        if (audioDeviceId > 0) {
            SDL_UnlockAudioDevice(audioDeviceId)
        } else if (isROMLoaded) {
            openAudioDevice()
        }
    }

    init(rom romBytes: [UInt8]?, opensAudioDevice: Bool) {
        rom = Self.chipOrder(romBytes, size: romSize)
        isROMLoaded = (romBytes != nil)
        fifo = Array(repeating: 0, count: fifoSize)
        commandRegister = noCommand

        reset()

        if (opensAudioDevice) {
            openAudioDevice()
        }
    }

    /// The ROM padded to `size`, in chip bit order.
    private static func chipOrder(_ romBytes: [UInt8]?, size romSize: Int) -> [UInt8] {
        var bytes = romBytes ?? []
        if (bytes.count != romSize) {
            bytes = Array(bytes.prefix(romSize)) + Array(repeating: 0, count: max(0, romSize - bytes.count))
        }
        // The VSM shifts bytes out LSB first and the TMS5200 assembles them MSB first,
        // so the CPU reads the speech ROM's ID byte (>AA) from a stored >55. Dumps saved
        // in CPU-visible order (first byte >AA) are bit-reversed into chip order.
        if (bytes[0] == 0xaa) {
            bytes = bytes.map { byte in
                var reversed: UInt8 = 0
                for bit in 0..<8 where (byte & (1 << bit)) != 0 {
                    reversed |= 0x80 >> bit
                }
                return reversed
            }
        }
        return bytes
    }

    deinit {
        if (audioDeviceId > 0) {
            SDL_PauseAudioDevice(audioDeviceId, 1)
            SDL_CloseAudioDevice(audioDeviceId)
        }
    }

    private func openAudioDevice() {
        guard SDL_InitSubSystem(SDL_INIT_AUDIO) == 0 else {
            print(getSDLError())
            return
        }

        var audioSpecDesired = SDL_AudioSpec(
            freq: sampleFrequency,
            format: UInt16(AUDIO_S16SYS),
            channels: UInt8(1),
            silence: UInt8(0),
            samples: UInt16(numSamples),
            padding: UInt16(MemoryLayout<Int16>.stride - MemoryLayout<Int16>.size),
            size: UInt32(0),
            callback: { TMS5220Speech.shared.audioCallback(stream: $1, length: $2) },
            userdata: nil
        )

        audioDeviceId = SDL_OpenAudioDevice(nil, Int32(0), &audioSpecDesired, &audioSpec, Int32(0))
        guard audioDeviceId > 0 else {
            print(getSDLError())
            return
        }

        if (debug) {
            print("TMS5220Speech.openAudioDevice(): audioSpec=\(audioSpec))")
        }

        mixBuffer = Array(repeating: 0, count: Int(audioSpec.samples))
        SDL_PauseAudioDevice(audioDeviceId, isMuted ? 1 : 0)
    }


    // MARK: Reset

    /// Resets the synthesizer and the speech ROM's address logic (console reset).
    func reset() {
        if (debug) {
            print("TMS5220Speech.reset()")
        }

        lock.withLock {
            vsmAddress = 0
            vsmShifter = 0
            vsmCount = 0
            vsmPreviousCommand = .nop
            vsmDataBit = 0
            resetChip()
        }
    }

    /// TMS5200 reset, as performed by power-up or the Reset command (MAME device_reset).
    private func resetChip() {
        for i in 0..<fifoSize {
            fifo[i] = 0
        }
        fifoHead = 0
        fifoTail = 0
        fifoCount = 0
        fifoBitsTaken = 0

        speakEnable = false
        speakExternal = false
        talk = false
        talkDelayed = false
        previousTalkStatus = false
        bufferEmpty = true
        bufferLow = true

        commandRegister = noCommand
        readByteFlag = false

        newFrameEnergyIndex = 0
        currentEnergy = 0
        previousEnergy = 0
        newFramePitchIndex = 0
        currentPitch = 0
        zeroParameters = false
        uvZeroParameters = false
        for i in 0..<10 {
            newFrameKIndex[i] = 0
            currentK[i] = 0
        }

        inhibit = true
        subcycle = 0
        pitchCount = 0
        parameterCounter = 0
        oldFrameSilence = true
        oldFrameUnvoiced = true
        interpolationPeriod = 0
        rng = 0x1fff
        for i in 0..<u.count {
            u[i] = 0
        }
        for i in 0..<x.count {
            x[i] = 0
        }

        performDummyRead()
    }


    // MARK: CPU interface (>9000 read, >9400 write)

    /// Reads the data register after a Read Byte command, otherwise the status register.
    func readByte() -> UInt8 {
        lock.withLock {
            let value = statusRead()
            if (debug) {
                print("TMS5220Speech.readByte() -> \(value.hex())")
            }
            return value
        }
    }

    /// Writes a command, or FIFO data during Speak External. Returns the number of CPU
    /// cycles the write was held off because the FIFO was full: the real chip holds
    /// READY low until a byte has been shifted out to the synthesizer.
    func writeByte(_ value: UInt8) -> Int {
        let start = DispatchTime.now().uptimeNanoseconds
        var now = start

        while (true) {
            let accepted: Bool = lock.withLock {
                if (speakExternal && fifoCount >= fifoSize) {
                    return false
                }
                if (debug) {
                    print("TMS5220Speech.writeByte(\(value.hex()))")
                }
                dataWrite(value)
                return true
            }
            if (accepted) {
                break
            }
            if (now - start >= maxWriteStallNanoseconds) {
                if (debug) {
                    print("TMS5220Speech.writeByte(\(value.hex())): FIFO stayed full, dropping byte")
                }
                break
            }
            // The audio thread drains the FIFO; let it take the lock between checks.
            now = Timing.spinUntil(now + 20_000)
        }

        // 333ns per CPU clock cycle
        return Int((now - start) / 333)
    }

    private var talkStatus: Bool {
        speakEnable || talkDelayed
    }

    private func statusRead() -> UInt8 {
        if (readByteFlag) {
            readByteFlag = false
            return readByteRegister
        }
        return (talkStatus ? 0x80 : 0x00) | (bufferLow ? 0x40 : 0x00) | (bufferEmpty ? 0x20 : 0x00)
    }

    private func dataWrite(_ data: UInt8) {
        let oldBufferLow = bufferLow

        if (speakExternal) {
            // The caller guarantees there is room in the FIFO
            fifo[fifoTail] = data
            fifoTail = (fifoTail + 1) % fifoSize
            fifoCount += 1
            updateFifoStatus()

            // Start talking once the FIFO passes half full
            if (!speakEnable && oldBufferLow && !bufferLow) {
                if (debug) {
                    print("TMS5220Speech: Speak External FIFO past half full, starting speech")
                }
                startSpeaking()
            }
        } else {
            processCommand(data)
        }
    }

    /// Common setup for Speak, Speak External, and the Speak External start.
    private func startSpeaking() {
        speakEnable = true
        talk = true // MAME FAST_START_HACK
        clearNewFrame()
    }

    private func clearNewFrame() {
        zeroParameters = true
        uvZeroParameters = true
        oldFrameSilence = true
        oldFrameUnvoiced = true
        // Matches the idle state observed on the chip
        newFrameEnergyIndex = 0
        newFramePitchIndex = 0
        for i in 0..<4 {
            newFrameKIndex[i] = 0
        }
        for i in 4..<7 {
            newFrameKIndex[i] = 0xf
        }
        for i in 7..<10 {
            newFrameKIndex[i] = 0x7
        }
    }

    private func processCommand(_ command: UInt8) {
        commandRegister = command

        switch (command & 0x70) {
        case 0x10: // Read Byte
            if (debug) {
                print("TMS5220Speech: Read Byte command")
            }
            if (!talkStatus) {
                if (scheduleDummyRead) {
                    performDummyRead()
                }
                readByteRegister = UInt8(readBits(8))
                readByteFlag = true
                commandRegister = noCommand
            }

        case 0x30: // Read and Branch
            if (debug) {
                print("TMS5220Speech: Read and Branch command")
            }
            if (!talkStatus) {
                readByteFlag = false
                if (scheduleDummyRead) {
                    performDummyRead()
                }
                vsmCommand(.readAndBranch)
                commandRegister = noCommand
            }

        case 0x40: // Load Address
            if (debug) {
                print("TMS5220Speech: Load Address command, nibble=\((command & 0x0f).hex())")
            }
            // Suspended while talking; it runs when speech terminates
            if (!talkStatus) {
                vsmLoadAddress(command & 0x0f)
                scheduleDummyRead = true
                commandRegister = noCommand
            }

        case 0x50: // Speak
            if (debug) {
                print("TMS5220Speech: Speak command, VSM address=\(String(format: "%04X", vsmAddress))")
            }
            if (scheduleDummyRead) {
                performDummyRead()
            }
            speakExternal = false
            startSpeaking()
            commandRegister = noCommand

        case 0x60: // Speak External
            if (debug) {
                print("TMS5220Speech: Speak External command")
            }
            // Clears the FIFO; speech starts when the FIFO passes half full
            for i in 0..<fifoSize {
                fifo[i] = 0
            }
            fifoHead = 0
            fifoTail = 0
            fifoCount = 0
            fifoBitsTaken = 0
            speakExternal = true
            clearNewFrame()
            readByteFlag = false
            commandRegister = noCommand

        case 0x70: // Reset
            if (debug) {
                print("TMS5220Speech: Reset command")
            }
            if (scheduleDummyRead) {
                performDummyRead()
            }
            resetChip()
            commandRegister = noCommand

        default: // 0x00, 0x20: NOP on the TMS5200
            commandRegister = noCommand
        }

        updateFifoStatus()
    }

    /// Updates BL, BE and TS. Speech ending clears Speak External and resumes any
    /// command that was suspended while talking.
    private func updateFifoStatus() {
        // BL: FIFO at most half full
        bufferLow = (fifoCount <= 8)

        // BE: FIFO empty; during Speak External this stops speech immediately
        if (fifoCount == 0) {
            bufferEmpty = true
            if (speakExternal) {
                talk = false
                speakEnable = false
            }
        } else {
            bufferEmpty = false
        }

        if (previousTalkStatus && !talkStatus) {
            speakExternal = false
            previousTalkStatus = false

            if (commandRegister != noCommand) {
                processCommand(commandRegister)
            }
        }
        previousTalkStatus = talkStatus
    }


    // MARK: Speech data input

    private func readBits(_ count: Int) -> Int {
        var value = 0

        if (speakExternal) {
            for _ in 0..<count {
                if (fifoCount == 0) {
                    // Bits past the end of the FIFO read as zero
                    value <<= 1
                    continue
                }
                value = (value << 1) | Int((fifo[fifoHead] >> fifoBitsTaken) & 0x01)
                fifoBitsTaken += 1
                if (fifoBitsTaken >= 8) {
                    fifoCount -= 1
                    fifo[fifoHead] = 0
                    fifoHead = (fifoHead + 1) % fifoSize
                    fifoBitsTaken = 0
                    updateFifoStatus()
                }
            }
        } else {
            for _ in 0..<count {
                vsmCommand(.transferBit)
                value = (value << 1) | vsmDataBit
            }
        }

        return value
    }

    private func performDummyRead() {
        scheduleDummyRead = false
        vsmLoadAddress(0)
        vsmCommand(.transferBit)
    }


    // MARK: TMS6100 VSM

    private func vsmLoadAddress(_ nibble: UInt8) {
        vsmCommand(.loadAddress, nibble: Int(nibble & 0x0f))
    }

    private func vsmCommand(_ command: VSMCommand, nibble: Int = 0) {
        switch (command) {
        case .transferBit:
            if (vsmPreviousCommand == .loadAddress) {
                // Dummy read after Load Address
                vsmCount = 0
            } else {
                if (vsmCount == 0) {
                    vsmShifter = rom[vsmAddress & (romSize - 1)]
                } else {
                    // Rotate right; bits are shifted out LSB first
                    vsmShifter = (vsmShifter >> 1) | (vsmShifter << 7)
                }
                vsmDataBit = Int(vsmShifter & 0x01)
                vsmCount = (vsmCount + 1) & 7
                if (vsmCount == 0) {
                    vsmAddress += 1
                }
            }

        case .loadAddress:
            if (vsmPreviousCommand == .transferBit) {
                // First nibble of a new address
                vsmAddress = (vsmAddress & ~0xf) | nibble
                vsmCount = 0
            } else if (vsmPreviousCommand == .loadAddress) {
                // Consecutive nibbles, including the chip select bits
                if (vsmCount < 4) {
                    let shift = 4 * (vsmCount + 1)
                    vsmAddress = (vsmAddress & ~(0xf << shift)) | (nibble << shift)
                }
                vsmCount = (vsmCount + 1) & 7
            }

        case .readAndBranch:
            if (vsmPreviousCommand == .loadAddress || (vsmPreviousCommand == .transferBit && vsmCount == 0)) {
                vsmCount = 0
                var branch = Int(rom[vsmAddress & (romSize - 1)])
                vsmAddress += 1
                branch |= Int(rom[vsmAddress & (romSize - 1)]) << 8
                vsmAddress = (vsmAddress & ~0x3fff) | (branch & 0x3fff)
            }

        case .nop:
            break
        }

        vsmPreviousCommand = command
    }


    // MARK: Synthesis

    private var newFrameStop: Bool { newFrameEnergyIndex == 0x0f }
    private var newFrameSilence: Bool { newFrameEnergyIndex == 0 }
    private var newFrameUnvoiced: Bool { newFramePitchIndex == 0 }

    /// Parses the next frame into newFrameEnergyIndex, newFramePitchIndex and newFrameKIndex.
    private func parseFrame() {
        // Talking, so clear zpar; the P=0 and E=0 latches were reset by RESETL4
        uvZeroParameters = false
        zeroParameters = false
        interpolationPeriod = 0

        updateFifoStatus()
        if (speakExternal && bufferEmpty) {
            return
        }

        newFrameEnergyIndex = readBits(4)
        updateFifoStatus()
        if (speakExternal && bufferEmpty) {
            return
        }
        // Silence and stop frames have no further parameters
        if (newFrameEnergyIndex == 0 || newFrameEnergyIndex == 0x0f) {
            return
        }

        let repeatFlag = readBits(1)
        newFramePitchIndex = readBits(6)
        // Unvoiced frames zero K5-K10
        uvZeroParameters = newFrameUnvoiced
        updateFifoStatus()
        if (speakExternal && bufferEmpty) {
            return
        }
        // Repeat frames reuse the previous coefficients
        if (repeatFlag != 0) {
            return
        }

        for i in 0..<4 {
            newFrameKIndex[i] = readBits(Self.kBits[i])
            updateFifoStatus()
            if (speakExternal && bufferEmpty) {
                return
            }
        }

        // Unvoiced frames only carry K1-K4
        if (newFramePitchIndex == 0) {
            return
        }

        for i in 4..<10 {
            newFrameKIndex[i] = readBits(Self.kBits[i])
            updateFifoStatus()
            if (speakExternal && bufferEmpty) {
                return
            }
        }
    }

    private func interpolate(_ current: Int, _ target: Int, inhibited: Bool, zeroed: Bool) -> Int {
        if (zeroed) {
            return 0
        }
        let delta = inhibited ? 0 : (target - current)
        return current + (delta >> Self.interpolationShift[interpolationPeriod])
    }

    /// Generates samples at 8 kHz (MAME tms5220_device::process).
    private func process(_ buffer: UnsafeMutableBufferPointer<Int16>) {
        for index in 0..<buffer.count {
            if (talkDelayed) {
                if (interpolationPeriod == 0 && parameterCounter == 12 && subcycle == 1) {
                    // Apply a new frame
                    parseFrame()

                    // A stop frame clears TALK and SPEN; TALKD stays set while energy ramps to 0
                    if (newFrameStop) {
                        talk = false
                        speakEnable = false
                        updateFifoStatus()
                    }

                    // Interpolation is inhibited on voiced/unvoiced transitions, and
                    // when coming out of silence or going from unvoiced to silence.
                    inhibit = (!oldFrameUnvoiced && newFrameUnvoiced)
                        || (oldFrameUnvoiced && !newFrameUnvoiced)
                        || (oldFrameSilence && !newFrameSilence)
                        || (oldFrameUnvoiced && newFrameSilence)
                } else if (subcycle == 2) {
                    // Parameters update on the B cycle of each PC
                    let inhibited = inhibit && (interpolationPeriod != 0)
                    switch (parameterCounter) {
                    case 0:
                        if (interpolationPeriod == 0) {
                            pitchZero = false
                        }
                        currentEnergy = interpolate(currentEnergy, Self.energyTable[newFrameEnergyIndex],
                                                    inhibited: inhibited, zeroed: zeroParameters)
                    case 1:
                        currentPitch = interpolate(currentPitch, Self.pitchTable[newFramePitchIndex],
                                                   inhibited: inhibited, zeroed: zeroParameters)
                    case 2...11:
                        let k = parameterCounter - 2
                        currentK[k] = interpolate(currentK[k], Self.kTable[k][newFrameKIndex[k]],
                                                  inhibited: inhibited, zeroed: (k < 4) ? zeroParameters : uvZeroParameters)
                    default:
                        break
                    }
                }

                // Excitation: noise for unvoiced frames, the chirp for voiced frames
                if (oldFrameUnvoiced) {
                    excitationData = ((rng & 0x0001) != 0) ? ~0x3f : 0x40
                } else {
                    excitationData = Self.chirpTable[min(pitchCount, 51)]
                }

                // Update the LFSR 20 times every sample (once per T cycle)
                for _ in 0..<20 {
                    let bit = ((rng >> 12) ^ (rng >> 3) ^ (rng >> 2) ^ rng) & 0x0001
                    rng = (rng &<< 1) | bit
                }

                var sample = latticeFilter()

                // Force the result to 14 bits, since the final lattice stage can overflow
                while (sample > 16383) {
                    sample -= 32768
                }
                while (sample < -16384) {
                    sample += 32768
                }
                buffer[index] = clipAnalog(sample)

                // Update all counts
                subcycle += 1
                if (subcycle == 2 && parameterCounter == 12) {
                    // RESETF3
                    if (interpolationPeriod == 7 && inhibit) {
                        pitchZero = true
                    }
                    if (interpolationPeriod == 7) {
                        // RESETL4: latch OLDE and OLDP, latch TALKD from TALK
                        oldFrameSilence = newFrameSilence
                        oldFrameUnvoiced = newFrameUnvoiced
                        talkDelayed = talk
                        updateFifoStatus()
                        if (!talk && speakEnable) {
                            talk = true
                        }
                    }
                    subcycle = subcycleReload
                    parameterCounter = 0
                    interpolationPeriod = (interpolationPeriod + 1) & 0x07
                } else if (subcycle == 3) {
                    subcycle = subcycleReload
                    parameterCounter += 1
                }
                pitchCount += 1
                if (pitchCount >= currentPitch || pitchZero) {
                    pitchCount = 0
                }
                pitchCount &= 0x1ff
            } else {
                // Not talking: keep the counters running so TALK starts on a frame boundary
                subcycle += 1
                if (subcycle == 2 && parameterCounter == 12) {
                    if (interpolationPeriod == 7) {
                        talkDelayed = talk
                        updateFifoStatus()
                        if (!talk && speakEnable) {
                            talk = true
                        }
                    }
                    subcycle = subcycleReload
                    parameterCounter = 0
                    interpolationPeriod = (interpolationPeriod + 1) & 0x07
                } else if (subcycle == 3) {
                    subcycle = subcycleReload
                    parameterCounter += 1
                }
                // The chip outputs -1 every idle sample
                buffer[index] = -1
            }
        }
    }

    /// Clips the 14-bit lattice output to the chip's 8-bit analog DAC range, then
    /// upshifts and range-extends it to 16 bits.
    private func clipAnalog(_ value: Int) -> Int16 {
        var clipped = min(max(value, -2048), 2047)
        clipped &= ~0xf
        return Int16(truncatingIfNeeded: (clipped << 4) | ((clipped & 0x7f0) >> 3) | ((clipped & 0x400) >> 10))
    }

    /// a is a 10-bit K coefficient, b is the 14-bit running result.
    private func matrixMultiply(_ a: Int, _ b: Int) -> Int {
        var a = a
        var b = b
        while (a > 511) { a -= 1024 }
        while (a < -512) { a += 1024 }
        while (b > 16383) { b -= 32768 }
        while (b < -16384) { b += 32768 }
        return (a * b) >> 9
    }

    /// One full run of the 10-pole lattice filter for the current excitation sample.
    private func latticeFilter() -> Int {
        u[10] = matrixMultiply(previousEnergy, excitationData << 6)
        for i in stride(from: 9, through: 0, by: -1) {
            u[i] = u[i + 1] - matrixMultiply(currentK[i], x[i])
        }
        for i in stride(from: 9, through: 1, by: -1) {
            x[i] = x[i - 1] + matrixMultiply(currentK[i - 1], u[i - 1])
        }
        x[0] = u[0]
        previousEnergy = currentEnergy
        return u[0]
    }


    // MARK: Audio output

    private func audioCallback(stream: UnsafeMutablePointer<Uint8>?, length: Int32) {
        guard let streamPtr = stream else {
            return
        }

        let count = min(Int(length) / MemoryLayout<Int16>.stride, mixBuffer.count)
        let volume = TMS9919Sound.shared.getMasterVolume() * outputGain

        lock.withLock {
            mixBuffer.withUnsafeMutableBufferPointer { buffer in
                process(UnsafeMutableBufferPointer(rebasing: buffer[0..<count]))
                for i in 0..<count {
                    buffer[i] = Int16(Float(buffer[i]) * volume)
                }
            }
        }

        mixBuffer.withUnsafeBytes { bytes in
            _ = memcpy(streamPtr, bytes.baseAddress, count * MemoryLayout<Int16>.stride)
        }
        if (count * MemoryLayout<Int16>.stride < Int(length)) {
            memset(streamPtr + count * MemoryLayout<Int16>.stride, 0, Int(length) - count * MemoryLayout<Int16>.stride)
        }
    }

    private func getSDLError() -> String {
        return "TMS5220Speech: SDL Error: " + String(cString: SDL_GetError())
    }
}

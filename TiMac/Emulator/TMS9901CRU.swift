//
//  TMS9901CRU.swift
//  TiMac
//
//  Created by Mike Riccio on 1/31/24.
//

import Foundation

enum ConsoleCRUBit: UInt16 {
    case timer = 0
    case peripheralInterrupt
    case vdpInterrupt
    case keyboardRow0
    case keyboardRow1
    case keyboardRow2
    case keyboardRow3
    case keyboardRow4
    case keyboardRow5
    case keyboardRow6
    case keyboardRow7
    case remapTo27
    case pullUp10kTo5v
    case remapTo25
    case remapTo24
    case remapTo23
    case notConnected16
    case notConnected17
    case keyboardColumnBit3
    case keyboardColumnBit2
    case keyboardColumnBit1
    case keyboardColumnBit0 // only used for alpha lock
    case cs1Motor
    case cs2Motor
    case audioGate
    case csMicrophoneOutput
    case remapTo12
    case csMicrophontInput
    case remapTo10
    case remapTo9
    case remapTo8
    case remapTo7
    case count
}

enum CRUBitMode {
    case input
    case output
    case inputOutput
    case interrupt
    case mirrored
    case notConnected
}

class TMS9901CRU {
    static let shared = TMS9901CRU(keyboard: KeyboardMatrix.shared)
    static let cruBitsSize: Int = 0x1000
    
    private static let cruBitsToInitializeToZero: [UInt16] = [0,1,2,3,4,5,6,7,8,9,10,25,27]
    private static let cruConsoleBitRemapper: [UInt16: UInt16] = [
        ConsoleCRUBit.remapTo27.rawValue:   27,
        ConsoleCRUBit.remapTo25.rawValue:   25,
        ConsoleCRUBit.remapTo24.rawValue:   24,
        ConsoleCRUBit.remapTo23.rawValue:   23,
        ConsoleCRUBit.remapTo12.rawValue:   12,
        ConsoleCRUBit.remapTo9.rawValue:    9,
        ConsoleCRUBit.remapTo8.rawValue:    8,
        ConsoleCRUBit.remapTo7.rawValue:    7
    ]
    private static let cruConsoleBitMode: [UInt16: CRUBitMode] = [
        ConsoleCRUBit.timer.rawValue:               .inputOutput,
        ConsoleCRUBit.peripheralInterrupt.rawValue: .interrupt,
        ConsoleCRUBit.vdpInterrupt.rawValue:        .interrupt,
        ConsoleCRUBit.keyboardRow0.rawValue:        .input,
        ConsoleCRUBit.keyboardRow1.rawValue:        .input,
        ConsoleCRUBit.keyboardRow2.rawValue:        .input,
        ConsoleCRUBit.keyboardRow3.rawValue:        .input,
        ConsoleCRUBit.keyboardRow4.rawValue:        .input,
        ConsoleCRUBit.keyboardRow5.rawValue:        .input,
        ConsoleCRUBit.keyboardRow6.rawValue:        .input,
        ConsoleCRUBit.keyboardRow7.rawValue:        .input,
        ConsoleCRUBit.remapTo27.rawValue:           .mirrored,
        ConsoleCRUBit.pullUp10kTo5v.rawValue:       .input,
        ConsoleCRUBit.remapTo25.rawValue:           .mirrored,
        ConsoleCRUBit.remapTo24.rawValue:           .mirrored,
        ConsoleCRUBit.remapTo23.rawValue:           .mirrored,
        ConsoleCRUBit.notConnected16.rawValue:      .notConnected,
        ConsoleCRUBit.notConnected17.rawValue:      .notConnected,
        ConsoleCRUBit.keyboardColumnBit3.rawValue:  .output,
        ConsoleCRUBit.keyboardColumnBit2.rawValue:  .output,
        ConsoleCRUBit.keyboardColumnBit1.rawValue:  .output,
        ConsoleCRUBit.keyboardColumnBit0.rawValue:  .output,
        ConsoleCRUBit.cs1Motor.rawValue:            .output,
        ConsoleCRUBit.cs2Motor.rawValue:            .output,
        ConsoleCRUBit.audioGate.rawValue:           .output,
        ConsoleCRUBit.csMicrophoneOutput.rawValue:  .output,
        ConsoleCRUBit.remapTo12.rawValue:           .mirrored,
        ConsoleCRUBit.csMicrophontInput.rawValue:   .input,
        ConsoleCRUBit.remapTo10.rawValue:           .mirrored,
        ConsoleCRUBit.remapTo9.rawValue:            .mirrored,
        ConsoleCRUBit.remapTo8.rawValue:            .mirrored,
        ConsoleCRUBit.remapTo7.rawValue:            .mirrored
    ]

    private(set) var cruBits: MemoryPool
    /// The last value each bit (by effective address) gave the CPU, or `neverRead`, for the CRU Explorer
    static let neverRead: UInt8 = 0xff
    private(set) var lastRead = [UInt8](repeating: TMS9901CRU.neverRead, count: TMS9901CRU.cruBitsSize)
    /// Whether each bit (by effective address) was written since reset: `cruBits` starts every bit at 1.
    /// A P pin (16-31) that was written is an output until a reset or RST2*, and reads back what it drives.
    private(set) var wasWritten = [Bool](repeating: false, count: TMS9901CRU.cruBitsSize)
    private(set) var isTimerMode = false

    // Interrupts, modeled on MAME tms9901.cpp: devices drive INT1*-INT15* as levels, and
    // INTREQ* is held for as long as any unmasked line (or the timer, standing in for INT3
    // while the clock is enabled) is asserted. Lines are set from the VDP thread, so all
    // interrupt state is guarded by interruptLock.
    private let interruptLock = NSLock()
    private var interruptLines: UInt16 = 0      // bit n set = INTn* asserted
    private(set) var interruptMask: UInt16 = 0  // bit n set = INTn enabled
    private(set) var isInterruptRequested = false

    // Timer: the 14-bit clock register is loaded into the decrementer, which counts down
    // once every 64 CPU clock cycles. On reaching zero it raises the INT3 timer interrupt
    // and reloads. A clock register of zero disables the interrupt. Matches MAME tms9901.cpp.
    private static let cyclesPerDecrement = 64
    private static let clockRegisterMask: UInt16 = 0x3fff
    private(set) var clockRegister: UInt16 = 0
    private(set) var decrementer: UInt16 = 0
    private(set) var clockReadRegister: UInt16 = 0  // decrementer value latched on entering clock mode
    private(set) var isTimerInterruptPending = false
    private var decrementerCycles = 0

    var keyboard: KeyboardMatrix
    
    var isDebug = SettingsModel.getDebugCRU()
    
    private var memoryBus = MemoryBus.shared
    

    private init(keyboard: KeyboardMatrix) {
        self.keyboard = keyboard
        self.cruBits = MemoryPool(capacity: Self.cruBitsSize, readOnly: false, initialValue: UInt8(0x01))
        reset()
    }
    
    func reset() {
        cruBits.reset(toValue: UInt8(0x01))
        lastRead = [UInt8](repeating: Self.neverRead, count: Self.cruBitsSize)
        wasWritten = [Bool](repeating: false, count: Self.cruBitsSize)
        for bit in Self.cruBitsToInitializeToZero {
            cruBits.setByte(bit, UInt8(0x00))
        }
        isTimerMode = false
        clockRegister = 0
        decrementer = 0
        clockReadRegister = 0
        decrementerCycles = 0
        interruptLock.withLock {
            interruptMask = 0
            isTimerInterruptPending = false
            prioritizeInterrupts()
        }
    }
    
    
    // MARK: Bit I/O
    
    func readBit(_ cruAddress: UInt16) -> Bool {
        let bit = readBitUnchecked(cruAddress)
        lastRead[Int(cruAddress & 0x0fff)] = bit ? 1 : 0
        if (Breakpoints.shared.isArmed) {
            Breakpoints.shared.cruRead(cruAddress, bit)
        }
        return bit
    }

    /// For the CRU Explorer: the bit as the CPU would read it, without side effects. Keyboard
    /// rows don't count as scans, and card bits give the last value read (or written, if never read).
    func peekBit(_ cruAddress: UInt16) -> Bool {
        return readBitUnchecked(cruAddress, peek: true)
    }

    /// A read without breakpoint checks, which run once the bit is known.
    private func readBitUnchecked(_ cruAddress: UInt16, peek: Bool = false) -> Bool {
        if let board = memoryBus.board {
            return readBoardBit(cruAddress, board, peek: peek)
        }
        // Clock mode is checked before mirrored-bit remapping: bits 1-15 address the 9901's
        // internal clock registers, not its shared INT/P pins. Bits 16-31 (the I/O pins)
        // stay accessible in clock mode.
        if (isTimerMode), let consoleAddr = getConsoleAddress(cruAddress), (consoleAddr <= 15) {
            return readClockModeBit(consoleAddr)
        }

        if let consoleAddr = getConsoleAddress(cruAddress) {
            // As in MAME, a P pin that was written reads back its output, also through the INT
            // bit that shares the pin (INT7-INT15 = P15-P7)
            let pin = (consoleAddr >= 7 && consoleAddr <= 15) ? 38 - consoleAddr : consoleAddr
            if (pin >= 16 && wasWritten[Int(pin)]) {
                return getRawBit(pin)
            }

            // The TI-99/4's INT12/P10 pin (bits 12 and 26) is the IR handset's interrupt. Its ISR
            // tests bit 26 and runs the handset handshake on a 0, which then waits forever on P1.
            // As in MAME, the pin reads the line level (active low): high without a handset, and
            // always on the 4A, which only pulls it up.
            if (consoleAddr == 12 || consoleAddr == 26) {
                return !isInterruptLineAsserted(12)
            }
        }

        let cruAddr = getEffectiveAddress(cruAddress)
        if (isConsoleBit(cruAddr)) {
            return readConsoleBit(cruAddr, peek: peek)
        } else {
            if peek {
                let read = lastRead[Int(cruAddr)]
                return (read == Self.neverRead) ? getRawBit(cruAddr) : (read != 0)
            }
            if let result = memoryBus.readDeviceCRUBit(cruAddress: cruAddr) {
                return result
            }
            return getRawBit(cruAddr)
        }
    }
    
    func writeBit(_ cruAddress: UInt16, _ bit: Bool) {
        if (Breakpoints.shared.isArmed) {
            Breakpoints.shared.cruWrite(cruAddress, bit)
        }
        if let board = memoryBus.board {
            writeBoardBit(cruAddress, bit, board)
            return
        }
        if (UndoLog.shared.isOn) { logUndo(cruAddress, bit) }
        // See readBit for why clock mode is handled before remapping
        if (isTimerMode), let consoleAddr = getConsoleAddress(cruAddress), (consoleAddr >= 1), (consoleAddr <= 15) {
            writeClockModeBit(consoleAddr, bit)
            return
        }

        // INT7-15 share pins with P15-P7, but as in MAME a write to bits 1-15 sets only the
        // interrupt mask and a write to bits 16-31 drives only that P pin, so no remapping
        let cruAddr = getEffectiveAddress(cruAddress, remapMirrors: false)
        if (isConsoleBit(cruAddr)) {
            writeConsoleBit(cruAddr, bit)
        } else if ((cruAddr & 0x007f) == UInt16(0x0000)) {
            memoryBus.updateActiveDSR(cruAddress: cruAddr, cruBit: bit)
        }
        
        setRawBit(cruAddr, bit)
        wasWritten[Int(cruAddr)] = true
        memoryBus.writeDeviceCRUBit(cruAddress: cruAddr, cruBit: bit)
    }
    
    
    // MARK: Geneve and TI-99/8

    /// These decode the 9901 fully, at bits >000->01F, and wire its pins otherwise. Cards are at
    /// >800->FFF; a bit nothing answers reads 0.
    private func readBoardBit(_ bit: UInt16, _ board: ComputerBoard, peek: Bool) -> Bool {
        let bit = bit & 0x0fff
        switch bit {
        case 0:
            return isTimerMode
        case 1...15:
            if (bit == 8 && !peek && memoryBus.geneve?.runsTISoftware == false) { KeyboardMatrix.shared.countGeneveScan() }
            return isTimerMode ? readClockModeBit(bit) : board.readPin(bit, isInterruptAsserted: isInterruptLineAsserted(bit), peek: peek)
        case 16...31:
            // P7-P15 share pins with INT15-INT7; one that was written drives its pin
            if (!wasWritten[Int(bit)] && bit >= 23) {
                return board.readPin(38 - bit, isInterruptAsserted: isInterruptLineAsserted(38 - bit), peek: peek)
            }
            return wasWritten[Int(bit)] && getRawBit(bit)
        case 0x800...0xfff:
            if peek {
                return lastRead[Int(bit)] == Self.neverRead ? (wasWritten[Int(bit)] && getRawBit(bit)) : lastRead[Int(bit)] != 0
            }
            return memoryBus.readDeviceCRUBit(cruAddress: bit) ?? false
        default:
            return false
        }
    }

    private func writeBoardBit(_ bit: UInt16, _ value: Bool, _ board: ComputerBoard) {
        let bit = bit & 0x0fff
        switch bit {
        case 0...15:
            if (isTimerMode && bit > 0) {
                writeClockModeBit(bit, value)
                return
            }
            writeConsoleBit(bit, value)
        case 16...31:
            board.writePin(Int(bit) - 16, value)
        case 0x800...0xfff:
            if ((bit & 0x007f) == 0) {
                memoryBus.updateActiveDSR(cruAddress: bit, cruBit: value)
            }
            memoryBus.writeDeviceCRUBit(cruAddress: bit, cruBit: value)
        default:
            return
        }
        setRawBit(bit, value)
        wasWritten[Int(bit)] = true
    }

    // MARK: Step Back

    private func logUndo(_ cruAddress: UInt16, _ bit: Bool) {
        let log = UndoLog.shared
        let address = getEffectiveAddress(cruAddress, remapMirrors: false)
        guard isConsoleBit(address) || (isTimerMode && getConsoleAddress(cruAddress) != nil) else {
            log.add(.cruBit, address, getRawBit(address) ? 1 : 0)
            return
        }
        if (address >= ConsoleCRUBit.cs1Motor.rawValue && address <= ConsoleCRUBit.csMicrophoneOutput.rawValue && getRawBit(address) != bit) {
            log.touched(.cassette)
        }
        guard log.needs(.cruState) else { return }
        // The bits, then which were written
        log.add(.cruOutputs, 0, (0..<ConsoleCRUBit.count.rawValue).reduce(UInt64(0)) {
            $0 | (getRawBit($1) ? 1 << UInt64($1) : 0) | (wasWritten[Int($1)] ? 1 << UInt64($1 + 32) : 0)
        })
        log.add(.cruState, 0, UInt64(interruptMask) | UInt64(clockRegister) << 16 | UInt64(clockReadRegister) << 32
                | (isTimerMode ? 1 << 48 : 0) | (isTimerInterruptPending ? 1 << 49 : 0))
    }

    /// The timer's count isn't undone: it runs on with time
    func undo(_ change: UndoLog.Change) {
        let value = change.value
        switch change.kind {
        case .cruBit:
            setRawBit(change.address, value != 0)
        case .cruOutputs:
            for bit in 0..<ConsoleCRUBit.count.rawValue {
                setRawBit(bit, (value >> UInt64(bit)) & 1 != 0)
                wasWritten[Int(bit)] = (value >> UInt64(bit + 32)) & 1 != 0
            }
            selectJoystickPortLines()
        default:
            interruptLock.withLock {
                interruptMask = UInt16(truncatingIfNeeded: value)
                clockRegister = UInt16(truncatingIfNeeded: value >> 16)
                clockReadRegister = UInt16(truncatingIfNeeded: value >> 32)
                isTimerMode = (value >> 48) & 1 != 0
                isTimerInterruptPending = (value >> 49) & 1 != 0
                prioritizeInterrupts()
            }
        }
    }


    // MARK: Interrupts
    
    // Called by the device driving INTn* whenever its level changes
    func setInterruptLine(level: UInt16, asserted: Bool) {
        guard ((level >= 1) && (level <= 15)) else {
            fatalError("CRU: setInterruptLine: invalid level \(level)")
        }
        
        interruptLock.withLock {
            if (asserted) {
                interruptLines |= (UInt16(1) << level)
            }
            else {
                interruptLines &= ~(UInt16(1) << level)
            }
            prioritizeInterrupts()
        }
    }
    
    /// Cards that drive the PEB's INTA* line, which is wired-OR: each sets only its own bit.
    enum PeripheralInterruptSource: Int {
        case hfdc = 0, rs232Card1 = 1, rs232Card2 = 2
        /// Not a PEB card: the Thermal Printer's paper-feed button, on the I/O port's EXTINT*
        case thermalPrinter = 3
        case ide = 4
        case scsi = 5
        case hexbus = 6
    }
    private var peripheralInterruptSources: UInt8 = 0

    /// INTA* is asserted while any card asserts it.
    func setPeripheralInterrupt(_ source: PeripheralInterruptSource, asserted: Bool) {
        let level = ConsoleCRUBit.peripheralInterrupt.rawValue
        interruptLock.withLock {
            let bit = UInt8(1) << UInt8(source.rawValue)
            if (asserted) { peripheralInterruptSources |= bit } else { peripheralInterruptSources &= ~bit }
            let isAsserted = peripheralInterruptSources != 0
            // The Geneve wires INTA* to the TMS9995's INT4* too
            if (isAsserted != ((interruptLines & (UInt16(1) << level)) != 0)) {
                memoryBus.geneve?.chip.setInt4(isAsserted)
            }
            if (isAsserted) {
                interruptLines |= (UInt16(1) << level)
            } else {
                interruptLines &= ~(UInt16(1) << level)
            }
            prioritizeInterrupts()
        }
    }

    /// INT1*-INT15* (bit n set = asserted), for the CRU Explorer
    var interruptLineBits: UInt16 {
        interruptLock.withLock { interruptLines }
    }

    /// Whether a write to console bit 0-31 does anything: bits 0-15 set the clock mode and
    /// interrupt mask, bits 16-31 drive the output pins. For the CRU Explorer's toggles.
    static func isConsoleBitWritable(_ consoleBit: UInt16) -> Bool {
        guard consoleBit >= 16 else { return true }
        let mode = cruConsoleBitMode[consoleBit]
        return (mode == .output) || (mode == .inputOutput) || (mode == .interrupt)
    }

    /// A name for console bit 0-31: the 9901 pin and what the TI-99/4A wires to it. The "reads"
    /// bits are mirrors (`cruConsoleBitRemapper`).
    static func consoleBitName(_ consoleBit: UInt16) -> String {
        if let board = MemoryBus.shared.board { return board.pinName(consoleBit) }
        let names = ["Clock mode", "INT1 peripheral", "INT2 VDP", "INT3 timer, key row 0",
                     "INT4 key row 1", "INT5 key row 2", "INT6 key row 3", "INT7 key row 4",
                     "INT8 key row 5", "INT9 key row 6", "INT10 key row 7", "INT11 (reads bit 27)",
                     "INT12", "INT13 (reads bit 25)", "INT14 (reads bit 24)", "INT15 (reads bit 23)",
                     "P0", "P1", "P2 key column (1)", "P3 key column (2)",
                     "P4 key column (4)", "P5 Alpha Lock select", "P6 CS1 motor", "P7 CS2 motor",
                     "P8 audio gate", "P9 cassette out", "P10 (reads bit 12)", "P11 cassette in",
                     "P12", "P13 (reads bit 9)", "P14 (reads bit 8)", "P15 (reads bit 7)"]
        return (consoleBit < names.count) ? names[Int(consoleBit)] : ""
    }

    private func isInterruptLineAsserted(_ level: UInt16) -> Bool {
        return interruptLock.withLock { (interruptLines & (UInt16(1) << level)) != 0 }
    }
    
    // Recomputes INTREQ* and passes changes on to the CPU. Caller must hold interruptLock.
    // On the TI-99/4A the IC0-IC3 level lines aren't connected, so every interrupt is level 1.
    private func prioritizeInterrupts() {
        var lines = interruptLines
        let timerBit = UInt16(1) << ConsoleCRUBit.keyboardRow0.rawValue
        if (clockRegister != 0) {
            // An enabled clock replaces the INT3* input
            lines = isTimerInterruptPending ? (lines | timerBit) : (lines & ~timerBit)
        }
        
        let isRequested = ((lines & interruptMask & UInt16(0xfffe)) != 0)
        if (isRequested != isInterruptRequested) {
            isInterruptRequested = isRequested
            TMS9900CPU.shared.setInterruptRequest(isRequested)
        }
    }
    
    
    // MARK: Address mapping

    /// For breakpoints: whether a raw address reaches its console bit through a duplicate
    /// (the 32 bits repeat up to >3FF, and some bits mirror others), and whether that bit is input-only.
    func consoleBitAccess(_ cruAddress: UInt16) -> (isMirror: Bool, isInputOnly: Bool) {
        guard let consoleAddr = getConsoleAddress(cruAddress) else {
            return (false, false)
        }
        let isRepeat = (cruAddress & 0x0fff) >= 0x0020
        if (isTimerMode && consoleAddr <= 15) {
            // The clock registers, not pins
            return (isRepeat, false)
        }
        let isMirror = isRepeat || Self.cruConsoleBitMode[consoleAddr] == .mirrored
        let effective = Self.cruConsoleBitRemapper[consoleAddr] ?? consoleAddr
        // Writes to bits 1-15 set interrupt masks, so only the P pins (16-31) can be input-only
        return (isMirror, consoleAddr >= 16 && Self.cruConsoleBitMode[effective] == .input)
    }
    
    // Returns the console bit (0-31) a raw address selects, before mirrored-bit remapping,
    // or nil if the address is outside the console's range
    private func getConsoleAddress(_ cruAddress: UInt16) -> UInt16? {
        let addr: UInt16 = UInt16(cruAddress & UInt16(0x0fff))
        return (addr < UInt16(0x0400)) ? UInt16(addr & UInt16(0x001f)) : nil
    }
    
    private func getEffectiveAddress(_ cruAddress: UInt16, remapMirrors: Bool = true) -> UInt16 {
        let addr: UInt16 = UInt16(cruAddress & UInt16(0x0fff))
        if (isDebug && addr != cruAddress) {
            print("CRU: invalid address mapped into address space: \(cruAddress.hex()) -> \(addr.hex())")
        }
        // Fitst 32 bits repeat throughout the first >400 bits
        if (addr < UInt16(0x0400)) {
            let consoleAddr = UInt16(addr & UInt16(0x001f))
            if (isDebug && consoleAddr != addr) {
                print("CRU: remapped console cru bit to first 32 bits: \(addr.hex()) -> \(consoleAddr.hex())")
            }
            // Worse, some bits mirror others among these 32...
            if remapMirrors, let remappedAddr = Self.cruConsoleBitRemapper[consoleAddr] {
                if (isDebug) {
                    print("CRU: remapped mirrored console cru bit: \(addr.hex()) -> \(remappedAddr.hex())")
                }
                return remappedAddr
            }
            return consoleAddr
        }

        return addr
    }
    

    //
    // IMPORTANT NOTE: Every function below here takes an effective address, not the raw address
    //
    
    // MARK: Underlying Raw Bit I/O
    
    private func getRawBit(_ effectiveCruAddress: UInt16, logging: Bool = false) -> Bool {
        let result: Bool = (cruBits.getByte(effectiveCruAddress) != UInt8(0x00))
        if (logging) {
            print("CRU: getRawBit(\(effectiveCruAddress.hex()) (\(effectiveCruAddress)) -> \(result)")
        }
        return (result)
    }
    
    private func setRawBit(_ effectiveCruAddress: UInt16, _ bit: Bool, logging: Bool = false) {
        if (logging) {
            print("CRU: setRawBit(\(effectiveCruAddress.hex()) (\(effectiveCruAddress)), \(bit))")
        }
        cruBits.setByte(effectiveCruAddress, bit ? UInt8(0x01) : UInt8(0x00))
    }
    
    
    // MARK: Console Bit I/O
    
    private func isConsoleBit(_ effectiveCruAddress: UInt16) -> Bool {
        return (effectiveCruAddress < ConsoleCRUBit.count.rawValue)
    }
    
    private func readConsoleBit(_ effectiveCruAddress: UInt16, peek: Bool = false) -> Bool {
        // The TI-99/4's P1 is the IR handset's input (MAME `psi_input_4`: joyport bit 5). With
        // joysticks instead of a handset it reads 1. The console ROM's KSCAN waits for it.
        if ((effectiveCruAddress == ConsoleCRUBit.notConnected17.rawValue) && Console.current.hasFortyKeyKeyboard) {
            return !IRHandsets.shared.isAttached || IRHandsets.shared.state.clock
        }

        if let mode = Self.cruConsoleBitMode[effectiveCruAddress] {
            if ((mode != .input) && (mode != .inputOutput) && (mode != .interrupt)) {
                // An output pin nothing has written yet is still an input, with nothing on it (MAME: 1)
                return true
            }
        }
        
        // INT1* and INT2* read the latched line levels (active low)
        if ((effectiveCruAddress == ConsoleCRUBit.peripheralInterrupt.rawValue) ||
            (effectiveCruAddress == ConsoleCRUBit.vdpInterrupt.rawValue)) {
            return !isInterruptLineAsserted(effectiveCruAddress)
        }
        
        if (isKeyboardRow(effectiveCruAddress)) {
            return readKeyboardRow(Int(effectiveCruAddress - ConsoleCRUBit.keyboardRow0.rawValue), peek: peek)
        }

        if (effectiveCruAddress == ConsoleCRUBit.csMicrophontInput.rawValue) {
            if peek {
                return lastRead[Int(effectiveCruAddress)] == 1
            }
            return CassettePort.shared.input()
        }
        
        return getRawBit(effectiveCruAddress)
    }
    
    private func writeConsoleBit(_ effectiveCruAddress: UInt16, _ bit: Bool) {
        if (effectiveCruAddress == ConsoleCRUBit.timer.rawValue) {
            if (bit) {
                enterClockMode()
            }
            else {
                exitClockMode()
            }
        }
        else if (effectiveCruAddress <= 15) {
            // Clock mode writes to bits 1-15 never get here; see writeBit
            interruptLock.withLock {
                if (bit) {
                    interruptMask |= (UInt16(1) << effectiveCruAddress)
                }
                else {
                    interruptMask &= ~(UInt16(1) << effectiveCruAddress)
                }
                if (effectiveCruAddress == ConsoleCRUBit.keyboardRow0.rawValue) {
                    // Any write to mask bit 3 clears a pending timer interrupt
                    isTimerInterruptPending = false
                }
                prioritizeInterrupts()
            }
        }
        
        if (effectiveCruAddress == ConsoleCRUBit.notConnected16.rawValue) && IRHandsets.shared.isActive {
            IRHandsets.shared.setAcknowledge(bit)
        }

        if let mode = Self.cruConsoleBitMode[effectiveCruAddress] {
            if ((mode != .output) && (mode != .inputOutput) && (mode != .interrupt)) {
                if (isDebug) {
                    print("CRU: Ignoring write of non-output bit \(effectiveCruAddress.hex()) value=\(bit)")
                }
                return
            }
        }
        
        setRawBit(effectiveCruAddress, bit)
        if ((effectiveCruAddress >= ConsoleCRUBit.cs1Motor.rawValue) &&
            (effectiveCruAddress <= ConsoleCRUBit.csMicrophoneOutput.rawValue)) {
            CassettePort.shared.cruWrite(effectiveCruAddress, bit)
        }
        if ((effectiveCruAddress >= ConsoleCRUBit.keyboardColumnBit3.rawValue) &&
            (effectiveCruAddress <= ConsoleCRUBit.keyboardColumnBit1.rawValue)) {
            selectJoystickPortLines()
        }
    }
    
    
    // MARK: Timer Mode
    
    // RST2*: disables all interrupts and returns the I/O pins (bits 16-31) to their power-on
    // state. Unlike reset() (RST1*), it leaves the clock and clock mode alone.
    private func softReset() {
        if (isDebug) {
            print("CRU: Soft Reset")
        }
        interruptLock.withLock {
            interruptMask = 0
            prioritizeInterrupts()
        }
        for bit in UInt16(16)..<ConsoleCRUBit.count.rawValue {
            setRawBit(bit, !Self.cruBitsToInitializeToZero.contains(bit))
            wasWritten[Int(bit)] = false
        }
        selectJoystickPortLines()
    }
    
    private func enterClockMode() {
        if (!isTimerMode) {
            // The read register stops following the decrementer while in clock mode
            clockReadRegister = decrementer
            if (isDebug) {
                print("CRU: Enter clock mode, decrementer=\(decrementer)")
            }
        }
        isTimerMode = true
        setRawBit(ConsoleCRUBit.timer.rawValue, true)
    }
    
    private func exitClockMode() {
        if (isTimerMode && isDebug) {
            print("CRU: Exit clock mode, clock register=\(clockRegister)")
        }
        isTimerMode = false
        setRawBit(ConsoleCRUBit.timer.rawValue, false)
    }
    
    // consoleAddr is 0-15, unremapped
    private func readClockModeBit(_ consoleAddr: UInt16) -> Bool {
        switch consoleAddr {
        case 0:
            return true
        case 15:
            // INTREQ* (active low)
            return !interruptLock.withLock { isInterruptRequested }
        default:
            return (clockReadRegister & (UInt16(1) << (consoleAddr - 1))) != 0
        }
    }
    
    // consoleAddr is 1-15, unremapped
    private func writeClockModeBit(_ consoleAddr: UInt16, _ bit: Bool) {
        if (consoleAddr == 15) {
            if (!bit) {
                softReset()
            }
            return
        }
        
        let mask = UInt16(1) << (consoleAddr - 1)
        if (bit) {
            clockRegister |= mask
        }
        else {
            clockRegister &= ~mask
        }
        clockRegister &= Self.clockRegisterMask
        
        // Writing the clock register restarts the decrementer
        decrementer = clockRegister
        decrementerCycles = 0
    }
    
    // Called on the CPU thread after each instruction with the cycles it took. The
    // decrementer always runs (from >3FFF when the clock register is zero), but only
    // raises the interrupt when the clock register is nonzero.
    func advanceTimer(cycles: Int) {
        keyboard.cpuCycles &+= UInt64(cycles)
        decrementerCycles += cycles
        while (decrementerCycles >= Self.cyclesPerDecrement) {
            decrementerCycles -= Self.cyclesPerDecrement
            decrementer = (decrementer &- 1) & Self.clockRegisterMask
            if (decrementer == 0) {
                if (clockRegister != 0) {
                    fireTimerInterrupt()
                }
                decrementer = clockRegister
            }
        }
        
        if (!isTimerMode) {
            clockReadRegister = decrementer
        }
    }
    
    private func fireTimerInterrupt() {
        interruptLock.withLock {
            isTimerInterruptPending = true
            prioritizeInterrupts()
        }
    }

    
    // MARK: Keyboard Emulation
    
    private func isKeyboardRow(_ effectiveCruAddress: UInt16) -> Bool {
        return (effectiveCruAddress >= ConsoleCRUBit.keyboardRow0.rawValue &&
                effectiveCruAddress <= ConsoleCRUBit.keyboardRow7.rawValue)
    }
    
    static let alphaLockBlocksJoystickUpKey = "AlphaLockBlocksJoystickUp"

    /// Settings > Joysticks. Read on the CPU thread without a lock, as the mouse setting is.
    var alphaLockBlocksJoystickUp = UserDefaults.standard.bool(forKey: TMS9901CRU.alphaLockBlocksJoystickUpKey)

    private func readKeyboardRow(_ row: Int, peek: Bool = false) -> Bool {
        if (Console.current.hasFortyKeyKeyboard) {
            return readFortyKeyKeyboardRow(row, peek: peek)
        }
        // As MAME's psi_input_4a: P2-P4 select the column. P5 low (checking Alpha Lock) replaces
        // only INT7 (row 4) on keyboard columns; the other rows still read the selected column.
        let col = keyboardColumn()
        let isAlphaLocked = keyboard.isKeyPressed(row: 4, col: 8, peek: peek)
        if (col >= 6) {
            // Joysticks have no lines after /INT7
            if (row > 4) {
                return true
            }
            // The Alpha Lock bug (MAME's default, off here unless chosen in Settings): a locked
            // Alpha Lock holds /INT7 high, so joystick up isn't seen
            if (row == 4) && isAlphaLocked && alphaLockBlocksJoystickUp && (Console.current == .ti99_4a) {
                return true
            }
            if MechatronicsMouse.shared.isAttached {
                return ((MechatronicsMouse.shared.readPort() >> row) & 1) != 0
            }
            if MBX.shared.isAttached {
                return ((MBX.shared.readPort() >> row) & 1) != 0
            }
            return !keyboard.isKeyPressed(row: row, col: col, peek: peek)
        }
        if (row == 4) && !getRawBit(ConsoleCRUBit.keyboardColumnBit0.rawValue, logging: false) {
            return !isAlphaLocked
        }
        return !keyboard.isKeyPressed(row: row, col: col, peek: peek)
    }

    /// The column select lines P2-P4 (bits 18-20) as a number: 1 for bit 18, 2 for 19, 4 for 20.
    func keyboardColumn() -> Int {
        var col = 0
        if (getRawBit(ConsoleCRUBit.keyboardColumnBit1.rawValue, logging: false)) {
            col = col | 4
        }
        if (getRawBit(ConsoleCRUBit.keyboardColumnBit2.rawValue, logging: false)) {
            col = col | 2
        }
        if (getRawBit(ConsoleCRUBit.keyboardColumnBit3.rawValue, logging: false)) {
            col = col | 1
        }
        return col
    }

    /// Each change of the select lines tells the joystick port which stick is selected: 1, 2,
    /// or 0 for neither (MAME `set_keyboard_column` reports only the joystick columns). Only
    /// the Mechatronics mouse and the MBX listen.
    private func selectJoystickPortLines() {
        guard MechatronicsMouse.shared.isAttached || MBX.shared.isAttached else {
            return
        }
        let firstJoystickColumn = Console.current.hasFortyKeyKeyboard ? 5 : 6
        let col = keyboardColumn()
        let select = col - firstJoystickColumn + 1
        let stick = ((select == 1) || (select == 2)) ? select : 0
        if (MBX.shared.isAttached) {
            MBX.shared.select(stick)
        }
        else {
            MechatronicsMouse.shared.writePort(stick)
        }
    }

    /// The TI-99/4 (MAME `psi_input_4`): keys on columns 0-4 and joysticks 1 and 2 on columns
    /// 5 and 6, which are the matrix's joystick columns 6 and 7. There's no Alpha Lock line.
    private func readFortyKeyKeyboardRow(_ row: Int, peek: Bool) -> Bool {
        var col = 0
        if (getRawBit(ConsoleCRUBit.keyboardColumnBit1.rawValue, logging: false)) {
            col = col | 4
        }
        if (getRawBit(ConsoleCRUBit.keyboardColumnBit2.rawValue, logging: false)) {
            col = col | 2
        }
        if (getRawBit(ConsoleCRUBit.keyboardColumnBit3.rawValue, logging: false)) {
            col = col | 1
        }
        if (col >= 5) && IRHandsets.shared.isAttached {
            return IRHandsets.shared.readDataLine(row)
        }
        switch col {
        case 0...4:
            return !keyboard.isKeyPressed(row: row, col: col, peek: peek)
        case 5, 6:
            // Joysticks have no lines after /INT7
            if (MechatronicsMouse.shared.isAttached) {
                return (row > 4) || ((MechatronicsMouse.shared.readPort() >> row) & 1) != 0
            }
            if (MBX.shared.isAttached) {
                return (row > 4) || ((MBX.shared.readPort() >> row) & 1) != 0
            }
            return (row > 4) || !keyboard.isKeyPressed(row: row, col: col + 1, peek: peek)
        default:
            return true
        }
    }
}


// MARK: - Saved state

extension TMS9901CRU {
    struct SavedState: Codable {
        var cruBits: Data
        var isTimerMode: Bool
        var interruptLines: UInt16
        var interruptMask: UInt16
        var clockRegister: UInt16
        var decrementer: UInt16
        var clockReadRegister: UInt16
        var isTimerInterruptPending: Bool
        var decrementerCycles: Int
        /// Bit n set = Pn was written, so it's an output. Missing in older states.
        var outputPins: UInt16?
    }

    var savedState: SavedState {
        interruptLock.withLock {
            SavedState(cruBits: Data(UnsafeBufferPointer(cruBits.bytes)), isTimerMode: isTimerMode,
                       interruptLines: interruptLines, interruptMask: interruptMask,
                       clockRegister: clockRegister, decrementer: decrementer, clockReadRegister: clockReadRegister,
                       isTimerInterruptPending: isTimerInterruptPending, decrementerCycles: decrementerCycles,
                       outputPins: (0..<16).reduce(UInt16(0)) { $0 | (wasWritten[16 + $1] ? 1 << UInt16($1) : 0) })
        }
    }

    /// Restore after the VDP, whose interrupt line this overrides, and tells the CPU about INTREQ*.
    func restore(_ state: SavedState) {
        let count = min(state.cruBits.count, cruBits.capacity)
        state.cruBits.copyBytes(to: UnsafeMutableBufferPointer(rebasing: cruBits.bytes[0..<count]), count: count)
        // Not saved: the CRU Explorer starts over
        lastRead = [UInt8](repeating: Self.neverRead, count: Self.cruBitsSize)
        wasWritten = [Bool](repeating: false, count: Self.cruBitsSize)
        for pin in 0..<16 { wasWritten[16 + pin] = ((state.outputPins ?? 0) >> UInt16(pin)) & 1 != 0 }
        isTimerMode = state.isTimerMode
        clockRegister = state.clockRegister
        decrementer = state.decrementer
        clockReadRegister = state.clockReadRegister
        decrementerCycles = state.decrementerCycles
        // From the VDP, which was restored first: it starts from reset if it isn't the type saved, and
        // would never let go of the line the saved one held
        let vdpLine = UInt16(1) << ConsoleCRUBit.vdpInterrupt.rawValue
        let isVDPLineAsserted = VDP.current.isInterruptLineAsserted
        interruptLock.withLock {
            interruptLines = (state.interruptLines & ~vdpLine) | (isVDPLineAsserted ? vdpLine : 0)
            interruptMask = state.interruptMask
            isTimerInterruptPending = state.isTimerInterruptPending
            // The cards were restored first: rebuild which of them hold INTA*
            peripheralInterruptSources = MemoryBus.shared.peripheralInterruptSources
            isInterruptRequested = ((state.interruptLines & state.interruptMask & 0xfffe) != 0)
            prioritizeInterrupts()
            TMS9900CPU.shared.setInterruptRequest(isInterruptRequested)
        }
    }
}

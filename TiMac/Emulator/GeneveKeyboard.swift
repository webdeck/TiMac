//
//  GeneveKeyboard.swift
//  TiMac
//
//  The Geneve 9640's PC XT keyboard, and the shift register in the gate array that receives its scan codes.
//  See docs/geneve.md.
//
//  The keyboard is from MAME bus/ti99/internal/genkbd.cpp (BSD-3-Clause, Michael Zapf), the 101-key XT
//  keyboard; the shift register is from genboard.cpp (LGPL-2.1+, Michael Zapf).
//

import Foundation


final class GeneveKeyboard {
    /// A key's number, as in genkbd.cpp: its XT scan code, or >60->6F for a key the XT didn't have, which sends more.
    enum Key {
        static let control: UInt8 = 0x1d, leftShift: UInt8 = 0x2a, rightShift: UInt8 = 0x36, alt: UInt8 = 0x38
        static let capsLock: UInt8 = 0x3a, numLock: UInt8 = 0x45
        static let rightControl: UInt8 = 0x61, rightAlt: UInt8 = 0x62, keypadSlash: UInt8 = 0x63
        static let printScreen: UInt8 = 0x6e, pause: UInt8 = 0x6f
    }

    /// What keys >60->6D send after >E0
    private static let extendedCodes: [UInt8] = [0x1c, 0x1d, 0x38, 0x35, 0x47, 0x48, 0x49, 0x4b, 0x4d, 0x4f, 0x50, 0x51, 0x52, 0x53]

    // In polls, 120 a second
    private static let repeatDelay = 30, repeatRate = 6
    private static let resetPolls = 3

    // MARK: Main thread's side

    private let lock = NSLock()
    private var events: [(key: UInt8, isPressed: Bool)] = []
    private var keysDown: Set<UInt8> = []
    /// What the software's Caps Lock should be: off at a keyboard reset, then changed by each press sent
    private var isCapsLocked = false
    private var acceptedHandler: (() -> Void)?
    private var repeatsKeys = true

    /// A key going down or up. Every change is sent, in order, however short the tap.
    func setKey(_ key: UInt8, _ isPressed: Bool) {
        lock.withLock {
            guard isPressed ? keysDown.insert(key).inserted : (keysDown.remove(key) != nil) else { return }
            events.append((key, isPressed))
        }
    }

    func releaseAll() {
        lock.withLock {
            events += keysDown.sorted().map { ($0, false) }
            keysDown.removeAll()
        }
    }

    /// The PC's Caps Lock key only toggles, and the software keeps the state
    func setCapsLock(_ isOn: Bool) {
        lock.withLock {
            guard isOn != isCapsLocked else { return }
            isCapsLocked = isOn
            events += [(Key.capsLock, true), (Key.capsLock, false)]
        }
    }

    /// Calls `handler` once, on the CPU thread, when the software has taken every scan code so far.
    /// Without `repeats`, keys don't repeat until `endWatch()`, nor are sent again after a keyboard reset, since a
    /// pasted key can be down for long in turbo.
    func whenAccepted(repeats: Bool, _ handler: @escaping () -> Void) {
        lock.withLock {
            repeatsKeys = repeats
            acceptedHandler = handler
        }
    }

    func endWatch() {
        lock.withLock {
            repeatsKeys = true
            acceptedHandler = nil
        }
    }

    // MARK: CPU thread's side

    private var queue: [UInt8] = [] { didSet { queueLength = queue.count } }
    /// For the state panel, which can't read the queue itself while the CPU thread changes it
    private(set) var queueLength = 0
    private var repeatingKey: UInt8 = 0
    private var repeatTimer = 0
    private var isNumLocked = false
    private var modifiers: Set<UInt8> = []
    private var hasFakeShift = false
    private var hasFakeUnshift = false
    private var clockLowPolls = 0

    private var pollTimer: EmulatedTimer!
    private var sendTimer: EmulatedTimer!
    private var sentCode: UInt16 = 0
    private var sentBits = 0

    // The gate array's side of the lines
    private var isClockHeldLow = false
    private(set) var isShiftRegisterEnabled = false
    private var shiftRegister: UInt16 = 0

    private let onInterrupt: (Bool) -> Void

    init(scheduler: EmulatedScheduler, onInterrupt: @escaping (Bool) -> Void) {
        self.onInterrupt = onInterrupt
        pollTimer = scheduler.makeTimer { [unowned self] in poll() }
        sendTimer = scheduler.makeTimer { [unowned self] in sendBit() }
        pollTimer.adjust(.usec(1), period: .seconds(1) / 120)
    }

    /// The scan code at >F118, or >8008 in TI mode
    var scanCode: UInt8 { UInt8(truncatingIfNeeded: shiftRegister >> 1) }

    /// The start bit has reached the end of the shift register, so a whole code is there
    var hasScanCode: Bool { (shiftRegister & 1) != 0 }

    /// The console's reset
    func reset() {
        isClockHeldLow = false
        setShiftRegisterEnabled(false)
        resetKeyboard()
    }

    /// CRU >1EF0: 0 pulls the keyboard's clock line low, which resets it after 25 ms
    func setClock(_ value: Bool) {
        if (value) { clockLowPolls = 0 }
        isClockHeldLow = !value
    }

    /// CRU >1EF2: 0 clears the shift register, and with it the interrupt
    func setShiftRegisterEnabled(_ value: Bool) {
        isShiftRegisterEnabled = value
        guard !value else { return }
        let hadCode = hasScanCode
        shiftRegister = 0
        guard hadCode else { return }
        onInterrupt(false)
        // Now rather than at the next poll, since the software may reset the keyboard next
        if (queue.isEmpty) { takeAcceptedHandler()?() }
    }

    private func resetKeyboard() {
        sendTimer.reset()
        sentBits = 0
        repeatingKey = 0
        isNumLocked = false
        modifiers.removeAll()
        hasFakeShift = false
        hasFakeUnshift = false
        // The self test passed
        queue = [0xaa]
        // Keys still down are sent again (boot ROM 1.00 looks for the space bar), but a pasted one only once
        lock.withLock {
            // The software starts with it off: the boot ROM's reset would lose a press made at launch
            isCapsLocked = false
            if (repeatsKeys) { events = keysDown.sorted().map { ($0, true) } }
        }
    }

    private func poll() {
        let (changes, repeats) = lock.withLock {
            defer { events.removeAll() }
            return (events, repeatsKeys)
        }
        for change in changes { send(change.key, change.isPressed) }
        if (repeatingKey != 0) {
            repeatTimer -= 1
            if (repeatTimer <= 0) {
                if (repeats) { repeatKey() }
                repeatTimer = Self.repeatRate
            }
        }
        if (isClockHeldLow) {
            clockLowPolls += 1
            if (clockLowPolls == Self.resetPolls) { resetKeyboard() }
            return
        }
        // A code the software hasn't taken holds the data line low, and the next one waits
        guard !hasScanCode && sentBits == 0 else { return }
        guard !queue.isEmpty else {
            takeAcceptedHandler()?()
            return
        }
        // The XT's two start bits, 0 and 1, then the code from its lowest bit
        sentCode = UInt16(queue.removeFirst()) << 2 | 2
        sendTimer.adjust(.usec(1), period: .usec(100))
    }

    /// Nil while a change made since this poll is still to be sent
    private func takeAcceptedHandler() -> (() -> Void)? {
        lock.withLock {
            guard events.isEmpty else { return nil }
            defer { acceptedHandler = nil }
            return acceptedHandler
        }
    }

    private func sendBit() {
        guard sentBits < 10 else {
            sendTimer.reset()
            sentBits = 0
            return
        }
        // The register takes the data line as the clock falls
        if (isShiftRegisterEnabled) {
            let hadCode = hasScanCode
            shiftRegister = shiftRegister >> 1 | (sentCode & 1) << 8
            if (hasScanCode != hadCode) { onInterrupt(hasScanCode) }
        }
        sentCode >>= 1
        sentBits += 1
    }

    // MARK: Scan codes

    private func send(_ key: UInt8, _ isPressed: Bool) {
        repeatingKey = isPressed ? key : 0
        repeatTimer = Self.repeatDelay
        if (hasFakeShift) {
            queue += [0xe0, 0xaa]
            hasFakeShift = false
        }
        if (hasFakeUnshift) {
            queue += [0xe0, 0x2a]
            hasFakeUnshift = false
        }
        if (isPressed) { modifiers.insert(key) } else { modifiers.remove(key) }
        if (key == Key.numLock && isPressed) { isNumLocked.toggle() }

        let hasShift = modifiers.contains(Key.leftShift) || modifiers.contains(Key.rightShift)
        let hasControl = modifiers.contains(Key.control) || modifiers.contains(Key.rightControl)
        let release: UInt8 = isPressed ? 0 : 0x80
        switch key {
        case 0x60...0x6d:
            if (isPressed && key == Key.keypadSlash) {
                hasFakeUnshift = hasShift
            } else if (isPressed && key > Key.keypadSlash) {
                // The keypad's own key means this one only with Num Lock off
                hasFakeShift = isNumLocked && !hasShift
                hasFakeUnshift = !isNumLocked && hasShift
            }
            if (hasFakeShift) { queue += [0xe0, 0x2a] }
            if (hasFakeUnshift) { queue += [0xe0, 0xaa] }
            queue += [0xe0, Self.extendedCodes[Int(key) - 0x60] | release]
        case Key.printScreen:
            if (hasAlt) {
                queue.append(0x54 | release)    // SysRq
                return
            }
            if (isPressed && !hasShift && !hasControl) {
                queue += [0xe0, 0x2a]
                hasFakeShift = true
            }
            queue += [0xe0, 0x37 | release]
        case Key.pause:
            // It has no release and doesn't repeat
            guard isPressed else { return }
            queue += hasControl ? [0xe0, 0x46, 0xe0, 0xc6] : [0xe1, 0x1d, 0x45, 0xe1, 0x9d, 0xc5]
        default:
            queue.append(key | release)
        }
    }

    private var hasAlt: Bool { modifiers.contains(Key.alt) || modifiers.contains(Key.rightAlt) }

    private func repeatKey() {
        // Software that doesn't take codes gets no more of them
        guard queue.count < 16 else { return }
        switch repeatingKey {
        case 0x60...0x6d: queue += [0xe0, Self.extendedCodes[Int(repeatingKey) - 0x60]]
        case Key.printScreen: queue += hasAlt ? [0x54] : [0xe0, 0x37]
        case Key.pause: break
        default: queue.append(repeatingKey)
        }
    }
}


// MARK: - Saved state

extension GeneveKeyboard {
    struct SavedState: Codable {
        fileprivate var keysDown: Set<UInt8>
        fileprivate var isCapsLocked: Bool
        fileprivate var queue: [UInt8]
        fileprivate var repeatingKey: UInt8
        fileprivate var repeatTimer: Int
        fileprivate var isNumLocked: Bool
        fileprivate var modifiers: Set<UInt8>
        fileprivate var hasFakeShift: Bool
        fileprivate var hasFakeUnshift: Bool
        fileprivate var clockLowPolls: Int
        fileprivate var pollTimer: EmulatedTimerState
        fileprivate var sendTimer: EmulatedTimerState
        fileprivate var sentCode: UInt16
        fileprivate var sentBits: Int
        fileprivate var isClockHeldLow: Bool
        fileprivate var isShiftRegisterEnabled: Bool
        fileprivate var shiftRegister: UInt16
    }

    var savedState: SavedState {
        let (keysDown, isCapsLocked) = lock.withLock { (self.keysDown, self.isCapsLocked) }
        return SavedState(keysDown: keysDown, isCapsLocked: isCapsLocked, queue: queue, repeatingKey: repeatingKey,
                          repeatTimer: repeatTimer, isNumLocked: isNumLocked, modifiers: modifiers, hasFakeShift: hasFakeShift,
                          hasFakeUnshift: hasFakeUnshift, clockLowPolls: clockLowPolls, pollTimer: pollTimer.savedState,
                          sendTimer: sendTimer.savedState, sentCode: sentCode, sentBits: sentBits,
                          isClockHeldLow: isClockHeldLow, isShiftRegisterEnabled: isShiftRegisterEnabled,
                          shiftRegister: shiftRegister)
    }

    /// Keys that were down when it was saved are let go. Restore the scheduler's time first.
    func restore(_ state: SavedState) {
        lock.withLock {
            keysDown = []
            events = state.keysDown.sorted().map { ($0, false) }
            isCapsLocked = state.isCapsLocked
        }
        queue = state.queue
        repeatingKey = state.repeatingKey
        repeatTimer = state.repeatTimer
        isNumLocked = state.isNumLocked
        modifiers = state.modifiers
        hasFakeShift = state.hasFakeShift
        hasFakeUnshift = state.hasFakeUnshift
        clockLowPolls = state.clockLowPolls
        pollTimer.restore(state.pollTimer)
        sendTimer.restore(state.sendTimer)
        sentCode = state.sentCode
        sentBits = state.sentBits
        isClockHeldLow = state.isClockHeldLow
        isShiftRegisterEnabled = state.isShiftRegisterEnabled
        shiftRegister = state.shiftRegister
    }
}

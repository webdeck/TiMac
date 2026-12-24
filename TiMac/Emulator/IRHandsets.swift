//
//  IRHandsets.swift
//  TiMac
//
//  The TI-99/4's infrared handsets: up to four, each a 20-key keypad and a joystick with 15 positions
//  per axis. TI canceled them before the console shipped, but its ROM still has the code. After MAME
//  `bus/ti99/joyport/handset.cpp` (R. Nabet, Michael Zapf, LGPL-2.1+), with two differences the
//  console ROM's routine at >0A98 calls for; see docs/input.md.
//

import Foundation
import Carbon.HIToolbox
import os

final class IRHandsets {
    static let shared = IRHandsets()

    static let defaultsKey = "JoystickPortHandsets"
    static let keyboardKey = "HandsetsUseKeyboard"
    static let handsetCount = 4
    /// The keypad, in the order of the key codes (from 1). NEXT is the shift key.
    static let keyNames = ["CLR", "GO", "SET", "NEXT", "7", "4", "1", "STOP", "8", "5", "2", "0", "9", "6", "3", "E=", "/", "*", "NO", "YES"]
    private static let nextKey = 3
    static let center = 7

    /// The Mac keys that work handsets 1 and 2 (MAME's): each types its own character on the TI-99/4
    private static let macKeys: [CGKeyCode: (handset: Int, key: Int)] = {
        let keys = [[kVK_ANSI_1, kVK_ANSI_Q, kVK_Space, kVK_Shift, kVK_ANSI_2, kVK_ANSI_W, kVK_ANSI_A, kVK_ANSI_Z, kVK_ANSI_3, kVK_ANSI_E,
                     kVK_ANSI_S, kVK_ANSI_X, kVK_ANSI_4, kVK_ANSI_R, kVK_ANSI_D, kVK_ANSI_C, kVK_ANSI_5, kVK_ANSI_T, kVK_ANSI_F, kVK_ANSI_V],
                    [kVK_ANSI_6, kVK_ANSI_Y, kVK_ANSI_G, kVK_ANSI_B, kVK_ANSI_7, kVK_ANSI_U, kVK_ANSI_H, kVK_ANSI_N, kVK_ANSI_8, kVK_ANSI_I,
                     kVK_ANSI_J, kVK_ANSI_M, kVK_ANSI_9, kVK_ANSI_O, kVK_ANSI_K, kVK_ANSI_Period, kVK_ANSI_0, kVK_ANSI_P, kVK_ANSI_L, kVK_Return]]
        return Dictionary(uniqueKeysWithValues: keys.enumerated().flatMap { handset, codes in
            codes.enumerated().map { (CGKeyCode($1), (handset, $0)) }
        })
    }()

    /// Read on the CPU and main threads without a lock, as the console model is
    private(set) var isAttached = UserDefaults.standard.bool(forKey: IRHandsets.defaultsKey)
    /// Only the TI-99/4 has the wiring for them
    var isActive: Bool { isAttached && Console.current.hasFortyKeyKeyboard }

    private struct Input {
        var keys = [UInt32](repeating: 0, count: IRHandsets.handsetCount)   // a bit per key
        /// 0 to 14, right and up positive; nil follows the joystick keys and controllers (handsets 1 and 2)
        var sticks = [(x: Int, y: Int)?](repeating: nil, count: IRHandsets.handsetCount)
    }
    // Written by the main thread, read by the CPU thread
    private let input = OSAllocatedUnfairLock(uncheckedState: Input())

    struct SavedState: Codable {
        /// The message on its way, its low nibble on the lines (active low); all ones when idle
        var buffer = 0xfff
        var nibblesLeft = 0
        var clock = false
        var acknowledge = false
        var delay = 0           // cycles until the acknowledge takes effect; 0 is none
        var pollCycles = 0
        var keys = [Int](repeating: 0, count: IRHandsets.handsetCount)
        var sticks = [Int](repeating: 0x77, count: IRHandsets.handsetCount)     // Y, X
    }
    // CPU thread only
    private(set) var state = SavedState()

    private init() {}

    func setAttached(_ attached: Bool) {
        UserDefaults.standard.set(attached, forKey: Self.defaultsKey)
        TMS9900CPU.shared.performAtInstructionBoundary {
            self.isAttached = attached
            self.reset()
        }
    }

    /// Called by a system reset on the CPU thread
    func reset() {
        state = SavedState()
        TMS9901CRU.shared.setInterruptLine(level: 12, asserted: false)
    }

    func restore(_ saved: SavedState) {
        guard saved.keys.count == Self.handsetCount, saved.sticks.count == Self.handsetCount else { return }
        state = saved
        TMS9901CRU.shared.setInterruptLine(level: 12, asserted: saved.nibblesLeft == 3)
    }

    // MARK: Mac side

    /// Whether the key belongs to a handset, which then has it instead of the console's keyboard
    func hasKey(_ keyCode: CGKeyCode) -> Bool {
        isActive && (UserDefaults.standard.object(forKey: Self.keyboardKey) as? Bool ?? true) && (Self.macKeys[keyCode] != nil)
    }

    func applyKeyEvent(_ keyCode: CGKeyCode, isPressed: Bool) -> Bool {
        guard hasKey(keyCode), let (handset, key) = Self.macKeys[keyCode] else { return false }
        setKey(handset: handset, key: key, isPressed)
        return true
    }

    func setKey(handset: Int, key: Int, _ isPressed: Bool) {
        input.withLock { input in
            if (isPressed) {
                input.keys[handset] |= 1 << UInt32(key)
            } else {
                input.keys[handset] &= ~(1 << UInt32(key))
            }
        }
    }

    func setStick(handset: Int, _ position: (x: Int, y: Int)?) {
        input.withLockUnchecked { $0.sticks[handset] = position }
    }

    func releaseKeys() {
        input.withLock { $0.keys = [UInt32](repeating: 0, count: Self.handsetCount) }
    }

    private func stick(_ handset: Int) -> (x: Int, y: Int) {
        if let position = input.withLockUnchecked({ $0.sticks[handset] }) { return position }
        guard handset < GameControllerJoysticks.joystickCount else { return (Self.center, Self.center) }
        // Rows: fire, left, right, down, up
        let held = (0..<5).map { KeyboardMatrix.shared.isKeyPressed(row: $0, col: 6 + handset, peek: true) ? Self.center : 0 }
        return (Self.center + held[2] - held[1], Self.center + held[4] - held[3])
    }

    // MARK: Console side (CPU thread)

    /// The joystick port's /INT3 to /INT6: four bits of the message, active low
    func readDataLine(_ row: Int) -> Bool { (row > 3) || ((state.buffer >> row) & 1) != 0 }

    /// P0. The ROM raises it after the first nibble and lowers it after the second, waiting each
    /// time for the clock (P1) to follow, so either change counts. (MAME answers only the first.)
    func setAcknowledge(_ acknowledge: Bool) {
        guard state.nibblesLeft != 0, acknowledge != state.acknowledge else { return }
        state.acknowledge = acknowledge
        if (acknowledge == state.clock) {
            state.delay = 90    // 30 us: the ROM lowers P0 just before it reads the second nibble
        }
        UndoLog.shared.touched(.card)
    }

    @inline(__always)
    func advance(cycles: Int) {
        guard isAttached else { return }
        if (state.delay > 0) {
            state.delay -= cycles
            if (state.delay <= 0) { nextNibble() }
        }
        state.pollCycles += cycles
        if (state.pollCycles >= 50_050) {   // 60 times a second
            state.pollCycles = 0
            if (isActive) { poll() }
        }
    }

    private func nextNibble() {
        state.delay = 0
        state.clock.toggle()
        state.buffer = (state.buffer >> 4) | 0xf00
        state.nibblesLeft -= 1
        TMS9901CRU.shared.setInterruptLine(level: 12, asserted: false)
        if (state.nibblesLeft == 1) {
            // Nothing acknowledges the last nibble: 1 ms, as MAME
            state.delay = 3000
        } else if (state.nibblesLeft == 0) {
            state.acknowledge = false
            state.clock = false
            poll()
        }
    }

    /// Posts what changed, one message at a time; one not yet fetched is brought up to date
    private func poll() {
        if (state.nibblesLeft == 0) {
            for handset in 0..<Self.handsetCount where pollStick(handset) { return }
            for handset in 0..<Self.handsetCount where pollKeys(handset) { return }
        } else if (state.nibblesLeft == 3), !state.acknowledge {
            let message = ~state.buffer
            let handset = (message >> 1) & 3
            _ = ((message & 1) != 0) ? pollStick(handset) : pollKeys(handset)
        }
    }

    private func post(_ message: Int) {
        state.buffer = ~message & 0xfff
        state.nibblesLeft = 3
        state.clock = true
        TMS9901CRU.shared.setInterruptLine(level: 12, asserted: true)
    }

    private func pollKeys(_ handset: Int) -> Bool {
        let keys = input.withLock { $0.keys[handset] }
        let shift = ((keys >> Self.nextKey) & 1) != 0 ? 0x20 : 0
        let last = (state.keys[handset] & 0x1f) - 1
        var code: Int
        if (last >= 0) && (last != Self.nextKey) && ((keys >> last) & 1) != 0 {
            code = (last + 1) | shift       // still held: only the shift can change
        } else if let key = (0..<Self.keyNames.count).first(where: { ($0 != Self.nextKey) && ((keys >> $0) & 1) != 0 }) {
            code = (key + 1) | shift
        } else {
            code = shift != 0 ? (Self.nextKey + 1) | shift : 0
        }
        guard code != state.keys[handset] else { return false }
        state.keys[handset] = code
        post((code << 4) | (handset << 1))
        return true
    }

    private func pollStick(_ handset: Int) -> Bool {
        let (x, y) = stick(handset)
        guard ((y << 4) | x) != state.sticks[handset] else { return false }
        state.sticks[handset] = (y << 4) | x
        post(Self.stickMessage(x: x - Self.center, y: y - Self.center) | (handset << 1) | 1)
        return true
    }

    /// A sign and a Gray-coded magnitude for each axis. Zero has the sign set too: the ROM takes a
    /// message of zero for no message. (MAME's values are unsigned, so left and down go wrong there.)
    static func stickMessage(x: Int, y: Int) -> Int {
        func axis(_ value: Int) -> Int { (value <= 0 ? 8 : 0) | (abs(value) ^ (abs(value) >> 1)) }
        return (axis(y) << 7) | (axis(x) << 3)
    }

    var statusText: String {
        guard isAttached else { return "Handsets: not connected" }
        guard isActive else { return "Handsets: connected, but this console has no wiring for them (only the TI-99/4 does)" }
        return (0..<Self.handsetCount).map { i in
            let code = state.keys[i], key = code & 0x1f
            let name = key == 0 ? "no key" : ((code & 0x20) != 0 && key != Self.nextKey + 1 ? "NEXT+" : "") + Self.keyNames[key - 1]
            return "Handset \(i + 1): \(name), joystick \((state.sticks[i] & 15) - Self.center), \((state.sticks[i] >> 4) - Self.center)"
        }.joined(separator: "\n") + "\nNibbles waiting: \(state.nibblesLeft)"
    }
}

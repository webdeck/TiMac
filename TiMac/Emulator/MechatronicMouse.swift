//
//  MechatronicMouse.swift
//  TiMac
//
//  The Mechatronic mouse with its adapter, plugged into the joystick port in place of the
//  twin joysticks. Ported from MAME `bus/ti99/joyport/mecmouse.cpp` (Michael Zapf, LGPL-2.1+).
//
//  Motion comes back on the left, right and down lines as a 3-bit step count (+3 to -4,
//  stored as (step - 1) & 7). Each stick 1 -> stick 2 pulse latches the current axis and flips
//  to the other one (X first after a deselect); see writePort. Larger motions are split over
//  several reads. The fire line is button 1 and the up line button 2, both active low.
//

import AppKit
import os

final class MechatronicMouse {
    static let shared = MechatronicMouse()

    static let defaultsKey = "JoystickPortMouse"

    /// Whether the mouse is plugged in instead of the joysticks. Read on the CPU and main
    /// threads without a lock, as the console model is.
    private(set) var isAttached = UserDefaults.standard.bool(forKey: MechatronicMouse.defaultsKey)

    /// Mouse counts per Mac point (MAME's mouse sensitivity is 50%).
    static let countsPerPoint = 0.5

    private struct Motion {
        var x = 0           // counts still to report (MAME m_x, m_y)
        var y = 0
        var fractionX = 0.0 // sub-count remainders of the Mac deltas
        var fractionY = 0.0
        var buttons = 0     // bit 0 = button 1, bit 1 = button 2
    }
    // Written by the main thread, read by the CPU thread
    private let motion = OSAllocatedUnfairLock(initialState: Motion())

    // CPU thread only
    private var lastSelect = 0
    private var readYAxis = false
    private var stepBuffer = 7  // the latched step, (step - 1) & 7; 7 is no motion

    private init() {}

    func setAttached(_ attached: Bool) {
        UserDefaults.standard.set(attached, forKey: Self.defaultsKey)
        if (!attached) {
            Task { @MainActor in
                MouseCapture.shared.release()
            }
        }
        TMS9900CPU.shared.performAtInstructionBoundary {
            self.isAttached = attached
            self.reset()
        }
    }

    /// MAME `device_reset`. Called by a system reset on the CPU thread.
    func reset() {
        lastSelect = 0
        readYAxis = false
        stepBuffer = 7
        motion.withLock { motion in
            motion.x = 0
            motion.y = 0
            motion.fractionX = 0
            motion.fractionY = 0
        }
    }

    // MARK: Mac side (main thread)

    /// Adds a Mac pointer motion, in points (y grows downward, as the TI's does).
    func addMotion(dx: Double, dy: Double) {
        motion.withLock { motion in
            let x = motion.fractionX + dx * Self.countsPerPoint
            let y = motion.fractionY + dy * Self.countsPerPoint
            motion.x += Int(x.rounded(.towardZero))
            motion.y += Int(y.rounded(.towardZero))
            motion.fractionX = x - x.rounded(.towardZero)
            motion.fractionY = y - y.rounded(.towardZero)
        }
    }

    func setButton(_ button: Int, pressed: Bool) {
        motion.withLock { motion in
            if (pressed) {
                motion.buttons |= (1 << button)
            }
            else {
                motion.buttons &= ~(1 << button)
            }
        }
    }

    func releaseButtons() {
        motion.withLock { $0.buttons = 0 }
    }

    // MARK: Joystick port (CPU thread)

    /// MAME `read_dev`: |0|0|0|B2|V|V|V|B1|, the levels of the up, down, right, left and fire
    /// lines (bits 4 to 0), which the 9901 reads as keyboard rows 4 to 0.
    func readPort() -> UInt8 {
        let buttons = motion.withLock { $0.buttons }
        var answer = UInt8((stepBuffer << 1) & 0x0e)
        if ((buttons & 1) == 0) {
            answer |= 0x01  // action button
        }
        if ((buttons & 2) == 0) {
            answer |= 0x10  // home button
        }
        return answer
    }

    /// The stick selected: 1 or 2, or 0 when neither is (any other keyboard column).
    ///
    /// Unlike MAME's `write_dev`, which swaps the axes on a stick 2 -> stick 1 change, the
    /// adapter acts only on a direct stick 1 -> stick 2 pulse: it latches the current axis's
    /// step and flips to the other axis. Deselecting resets it to X. MAME's version breaks with
    /// TI-Artist's MECHA driver, which calls KSCAN between readings: KSCAN leaves stick 2
    /// selected, so each IN routine's stick 2 -> stick 1 swapped the axes again and both
    /// readings mixed X and Y (the pointer only moved diagonally).
    func writePort(_ select: Int) {
        switch select {
        case 2:
            if (lastSelect == 1) {
                let sampleY = readYAxis
                let step = motion.withLock { motion -> Int in
                    let value = sampleY ? motion.y : motion.x
                    let step = min(max(value, -4), 3)
                    if (sampleY) {
                        motion.y -= step
                    }
                    else {
                        motion.x -= step
                    }
                    return step
                }
                stepBuffer = (step - 1) & 7
                readYAxis.toggle()
            }
            lastSelect = 2
        case 1:
            lastSelect = 1
        default:
            lastSelect = 0
            readYAxis = false
        }
    }
}


/// Captures the Mac pointer for the TI mouse: a click on the emulator screen hides the pointer
/// and detaches it from the mouse, so motion goes to the TI. Escape, or the window or app
/// losing focus, gives it back.
@MainActor
final class MouseCapture {
    static let shared = MouseCapture()

    private(set) var isCaptured = false
    private weak var window: NSWindow?
    private var savedSubtitle = ""

    private init() {}

    func capture(in window: NSWindow) {
        guard (!isCaptured), MechatronicMouse.shared.isAttached, NSApp.isActive else {
            return
        }
        isCaptured = true
        self.window = window
        savedSubtitle = window.subtitle
        window.acceptsMouseMovedEvents = true
        // The capturing click is swallowed, so it doesn't make the window key by itself.
        // Make it key so Escape and the TI keys reach it, not an explorer window.
        window.makeKeyAndOrderFront(nil)
        window.subtitle = "Mouse captured: press Escape to release it"
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()
    }

    func release() {
        guard (isCaptured) else {
            return
        }
        isCaptured = false
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        window?.subtitle = savedSubtitle
        window = nil
        MechatronicMouse.shared.releaseButtons()
    }

    /// Handles a mouse event in the emulator window. Returns nil when it was used.
    func handle(_ event: NSEvent, in window: NSWindow) -> NSEvent? {
        guard MechatronicMouse.shared.isAttached else {
            release()
            return event
        }
        if (!isCaptured) {
            if (event.type == .leftMouseDown), let view = window.contentView,
               view.bounds.contains(view.convert(event.locationInWindow, from: nil)) {
                capture(in: window)
                return isCaptured ? nil : event
            }
            return event
        }
        let mouse = MechatronicMouse.shared
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            mouse.addMotion(dx: Double(event.deltaX), dy: Double(event.deltaY))
        case .leftMouseDown:
            mouse.setButton(0, pressed: true)
        case .leftMouseUp:
            mouse.setButton(0, pressed: false)
        case .rightMouseDown:
            mouse.setButton(1, pressed: true)
        case .rightMouseUp:
            mouse.setButton(1, pressed: false)
        default:
            return event
        }
        return nil
    }
}


// MARK: - Saved state

extension MechatronicMouse {
    struct SavedState: Codable {
        var lastSelect: Int
        var readYAxis: Bool
        var stepBuffer: Int
    }

    var savedState: SavedState {
        SavedState(lastSelect: lastSelect, readYAxis: readYAxis, stepBuffer: stepBuffer)
    }

    func restore(_ state: SavedState) {
        lastSelect = state.lastSelect
        readYAxis = state.readYAxis
        stepBuffer = state.stepBuffer
    }
}

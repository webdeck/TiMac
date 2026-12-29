//
//  GeneveMouse.swift
//  TiMac
//
//  The Geneve's bus mouse, on the V9938's color bus. The V9938 counts its motion while R#8 has
//  mouse mode on, and reports it in S#3 (X) and S#5 (Y) and two buttons in S#1; the left button goes
//  to the 9901. From MAME `video/v9938.cpp` and `bus/ti99/colorbus/busmouse.cpp` (BSD-3-Clause)
//  and `ti/geneve.cpp` (LGPL-2.1+).
//

import AppKit
import os

final class GeneveMouse {
    static let shared = GeneveMouse()

    static let defaultsKey = "GeneveMouse"

    /// Read on the main thread
    static var isAttached: Bool {
        UserDefaults.standard.bool(forKey: defaultsKey) && Console.current.isGeneve
    }

    private struct Motion {
        var x = 0.0
        var y = 0.0
        var buttons = 0     // bit 0 left, 1 right, 2 middle
    }
    // Written by the main thread, read by the CPU thread
    private let motion = OSAllocatedUnfairLock(initialState: Motion())

    private init() {}

    func reset() {
        motion.withLock { ($0.x, $0.y) = (0, 0) }
    }

    /// Adds a Mac pointer motion, in points. The V9938 stops counting at 127.
    func addMotion(dx: Double, dy: Double) {
        // Without mouse mode the V9938 doesn't look at the bus
        guard let registers = MemoryBus.shared.vdp.v9938State?.registers.bytes, Self.isMouseMode(registers[8]) else { return }
        motion.withLock { motion in
            motion.x = min(max(motion.x + dx * MechatronicsMouse.countsPerPoint, -127), 127)
            motion.y = min(max(motion.y + dy * MechatronicsMouse.countsPerPoint, -127), 127)
        }
    }

    func setButton(_ button: Int, pressed: Bool) {
        motion.withLock { motion in
            motion.buttons = pressed ? motion.buttons | (1 << button) : motion.buttons & ~(1 << button)
        }
    }

    func releaseButtons() {
        motion.withLock { $0.buttons = 0 }
    }

    var isLeftButtonDown: Bool { motion.withLock { $0.buttons & 1 != 0 } }

    /// R#8 has the mouse bit on and the light pen's off.
    static func isMouseMode(_ r8: UInt8) -> Bool { (r8 & 0xc0) == 0x80 }

    /// What a program reads from status register `register` in mouse mode, where the chip has `value`.
    /// Reading a count takes it.
    func status(_ register: UInt8, _ value: UInt8) -> UInt8 {
        @Sendable func take(_ count: inout Double) -> UInt8 {
            let whole = count.rounded(.towardZero)
            count -= whole
            return UInt8(bitPattern: Int8(whole))
        }
        return motion.withLock { motion in
            switch register {
            case 1: return (value & 0x3f) | (motion.buttons & 2 != 0 ? 0x40 : 0) | (motion.buttons & 4 != 0 ? 0x80 : 0)
            case 3: return take(&motion.x)
            case 5: return take(&motion.y)
            default: return value
            }
        }
    }
}

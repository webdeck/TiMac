//
//  MM58167A.swift
//  TiMac
//
//  The PGRAM card's real-time clock, after MAME's machine/mm58167.cpp (BSD-3-Clause, R. Belmont)
//  and the data sheet. The time is the Mac's clock plus an offset the TI sets, so it keeps running
//  while TiMac is quit, as on the card's battery.
//  shortcut: no interrupts (the card doesn't connect the pin), so the status register stays 0;
//  add them from MAME's chip if a card needs them.
//

import Foundation

struct MM58167A: Codable {
    private var clock = HostClock()
    private var weekdayOffset = 0
    /// Counters written with values that aren't a date yet (day 31 before its month)
    private var staged: [Int: UInt8] = [:]
    /// The compare registers, which software uses as RAM (8-15)
    private var ram = [UInt8](repeating: 0, count: 8)

    private static func bcd(_ v: Int) -> UInt8 { UInt8(((v / 10) << 4) | (v % 10)) }
    private static func fromBCD(_ b: UInt8) -> Int { Int(b >> 4) * 10 + Int(b & 0x0f) }

    func read(_ register: Int) -> UInt8 {
        if let value = staged[register] { return value }
        let now = clock.now
        let milliseconds = Int((clock.date.timeIntervalSince1970 * 1000).rounded(.down)) % 1000
        switch register {
        case 0: return UInt8(milliseconds % 10) << 4      // the data sheet's digit; MAME has it in the low one
        case 1: return Self.bcd(milliseconds / 10)
        case 2: return Self.bcd(now.second)
        case 3: return Self.bcd(now.minute)
        case 4: return Self.bcd(now.hour)
        case 5: return UInt8((now.weekday - 1 + weekdayOffset) % 7 + 1)
        case 6: return Self.bcd(now.day)
        case 7: return Self.bcd(now.month)
        case 8..<16: return ram[register - 8]
        default: return 0
        }
    }

    mutating func write(_ register: Int, _ value: UInt8) {
        switch register {
        case 2, 3, 4, 6, 7:
            staged[register] = value
            applyStaged()
        case 5:
            weekdayOffset = ((Int(value & 7) - clock.now.weekday) % 7 + 7) % 7
        case 8..<16:
            ram[register - 8] = value
        case 0x12 where value == 0xff:  // reset the counters
            staged = [2: 0, 3: 0, 4: 0, 6: 1, 7: 1]
            applyStaged()
            weekdayOffset = (8 - clock.now.weekday) % 7
        case 0x13 where value == 0xff:
            ram = [UInt8](repeating: 0, count: 8)
        case 0x15:  // GO: seconds start now
            clock.set(clock.now)
        default:
            break
        }
    }

    private mutating func applyStaged() {
        var fields = clock.now
        for (register, value) in staged {
            let number = Self.fromBCD(value)
            switch register {
            case 2: fields.second = number
            case 3: fields.minute = number
            case 4: fields.hour = number
            case 6: fields.day = number
            default: fields.month = number
            }
        }
        var trial = clock
        trial.set(fields)
        let result = trial.now
        // Setting day 31 in a short month gives another day: wait for the month
        guard result.day == fields.day, result.month == fields.month, result.hour == fields.hour, result.minute == fields.minute else { return }
        clock = trial
        staged = [:]
    }
}

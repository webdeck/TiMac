//
//  RTCChips.swift
//  TiMac
//
//  The Nouspikel IDE card's clock chips, after MAME's machine/rtc65271.cpp, bq4847.cpp and
//  bq48x2.cpp (BSD-3-Clause). The time is the Mac's clock plus an offset the TI sets, so it keeps
//  running while TiMac is quit, as on a battery. Registers, the update-inhibit bits and the
//  memory follow MAME.
//  shortcut: no alarm, periodic or watchdog interrupts (the IDE DSR doesn't use them); add timers
//  from MAME's chips if software needs them.
//

import Foundation

/// The clock: the Mac's time plus `offset` seconds.
struct HostClock: Codable {
    var offset: TimeInterval = 0

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    struct Fields: Equatable {
        var second = 0, minute = 0, hour = 0
        /// 1 = Sunday
        var weekday = 1
        var day = 1, month = 1
        /// Two digits; the century is taken as 20xx
        var year = 0
    }

    var now: Fields {
        let c = Self.calendar.dateComponents([.second, .minute, .hour, .weekday, .day, .month, .year],
                                             from: Date().addingTimeInterval(offset))
        return Fields(second: c.second ?? 0, minute: c.minute ?? 0, hour: c.hour ?? 0, weekday: c.weekday ?? 1,
                      day: c.day ?? 1, month: c.month ?? 1, year: (c.year ?? 2000) % 100)
    }

    /// Sets the clock; impossible dates are ignored.
    mutating func set(_ f: Fields) {
        guard (1...12).contains(f.month), (1...31).contains(f.day), (0...23).contains(f.hour),
              (0...59).contains(f.minute), (0...59).contains(f.second) else { return }
        let c = DateComponents(year: 2000 + f.year % 100, month: f.month, day: f.day,
                               hour: f.hour, minute: f.minute, second: f.second)
        guard let date = Self.calendar.date(from: c) else { return }
        offset = date.timeIntervalSinceNow
    }

    var date: Date { Date().addingTimeInterval(offset) }
}

@inline(__always) private func bcd(_ v: Int) -> UInt8 { UInt8(((v / 10) << 4) | (v % 10)) }
@inline(__always) private func fromBCD(_ b: UInt8) -> Int { Int(b >> 4) * 10 + Int(b & 0x0f) }

/// 12-hour BCD with bit 7 = PM (bq4847 and RTC-65271 in 12-hour mode).
private func hour12(_ h: Int, bcd useBCD: Bool) -> UInt8 {
    let h12 = (h % 12 == 0) ? 12 : h % 12
    return (useBCD ? bcd(h12) : UInt8(h12)) | (h >= 12 ? 0x80 : 0)
}

private func hour24(from value: UInt8, bcd useBCD: Bool) -> Int {
    let pm = (value & 0x80) != 0
    let h = useBCD ? fromBCD(value & 0x7f) : Int(value & 0x7f)
    return (h % 12) + (pm ? 12 : 0)
}


// MARK: bq4847

/// 16 registers at >4020->403F (even and odd bytes, index = A11-A14). UTI freezes the user copy;
/// writes made while it is set take effect when it clears.
struct BQ4847: Codable {
    static let regSeconds = 0, regMinutes = 2, regHours = 4, regDate = 6, regDays = 8, regMonth = 9, regYear = 10
    static let regInterrupts = 12, regFlags = 13, regControl = 14
    static let controlUTI: UInt8 = 0x08, controlRun: UInt8 = 0x04, control24: UInt8 = 0x02

    var registers = [UInt8](repeating: 0, count: 16)
    var clock = HostClock()
    private var writing = false

    init() {
        registers[Self.regControl] = Self.controlRun | Self.control24
    }

    private static let clockRegisters: Set<Int> = [regSeconds, regMinutes, regHours, regDate, regDays, regMonth, regYear]
    private var isInhibited: Bool { (registers[Self.regControl] & Self.controlUTI) != 0 }
    private var is24: Bool { (registers[Self.regControl] & Self.control24) != 0 }

    private mutating func refresh() {
        guard !isInhibited else { return }
        let f = clock.now
        registers[Self.regSeconds] = bcd(f.second)
        registers[Self.regMinutes] = bcd(f.minute)
        registers[Self.regHours] = is24 ? bcd(f.hour) : hour12(f.hour, bcd: true)
        registers[Self.regDate] = bcd(f.day)
        registers[Self.regDays] = bcd(f.weekday)
        registers[Self.regMonth] = bcd(f.month)
        registers[Self.regYear] = bcd(f.year)
    }

    private mutating func apply() {
        var f = HostClock.Fields()
        f.second = fromBCD(registers[Self.regSeconds] & 0x7f)
        f.minute = fromBCD(registers[Self.regMinutes] & 0x7f)
        f.hour = is24 ? fromBCD(registers[Self.regHours] & 0x3f) : hour24(from: registers[Self.regHours], bcd: true)
        f.day = fromBCD(registers[Self.regDate] & 0x3f)
        f.month = fromBCD(registers[Self.regMonth] & 0x1f)
        f.year = fromBCD(registers[Self.regYear])
        clock.set(f)
    }

    mutating func read(_ reg: Int) -> UInt8 {
        let r = reg & 0x0f
        if Self.clockRegisters.contains(r) { refresh() }
        switch r {
        // BVF: the battery is good; AF, PF, PWRF clear when read
        case Self.regFlags: return 0x01
        case Self.regInterrupts, Self.regControl, 11: return registers[r] & 0x0f
        case 15: return 0
        default: return registers[r]
        }
    }

    mutating func write(_ reg: Int, _ value: UInt8) {
        let r = reg & 0x0f
        guard r != Self.regFlags else { return }
        let wasInhibited = isInhibited
        if Self.clockRegisters.contains(r) {
            refresh()
            registers[r] = value
            if wasInhibited { writing = true } else { apply() }
            return
        }
        // Setting UTI freezes the user copy at the current time (MAME's copy is updated every second)
        if (r == Self.regControl && !wasInhibited && (value & Self.controlUTI) != 0) { refresh() }
        registers[r] = value
        if (r == Self.regControl && wasInhibited && !isInhibited && writing) {
            apply()
            writing = false
        }
    }
}


// MARK: bq4842 / bq4852

/// The chip is the card's SRAM (128K or 512K); its 16 registers are the top 16 bytes, year at the
/// very top. W freezes and loads the clock when it clears; R freezes the readable copy.
enum BQ48x2 {
    static let regYear = 0, regMonth = 1, regDate = 2, regDays = 3, regHours = 4, regMinutes = 5, regSeconds = 6
    static let regControl = 7, regFlags = 15
    static let flagW: UInt8 = 0x80, flagR: UInt8 = 0x40

    /// The register `address` (within the chip) is, or nil.
    static func register(_ address: Int, memSize: Int) -> Int? {
        let a = address & (memSize - 1)
        return (a & ~0x0f) == (memSize - 16) ? memSize - 1 - a : nil
    }

    private static func address(_ reg: Int, _ memSize: Int) -> Int { memSize - 1 - reg }

    /// Before a read of a register: the clock into the time registers unless R or W holds them.
    static func refresh(_ sram: UnsafeMutableBufferPointer<UInt8>, memSize: Int, clock: HostClock) {
        let control = sram[address(regControl, memSize)]
        guard (control & (flagW | flagR)) == 0 else { return }
        let f = clock.now
        func put(_ reg: Int, _ value: UInt8, _ mask: UInt8) {
            let a = address(reg, memSize)
            sram[a] = (sram[a] & ~mask) | (value & mask)
        }
        put(regYear, bcd(f.year), 0xff)
        put(regMonth, bcd(f.month), 0x1f)
        put(regDate, bcd(f.day), 0x3f)
        put(regDays, bcd(f.weekday), 0x07)
        put(regHours, bcd(f.hour), 0x3f)
        put(regMinutes, bcd(f.minute), 0x7f)
        put(regSeconds, bcd(f.second), 0x7f)
    }

    /// A write to register `reg`; returns false when the byte must not be stored (flags).
    static func write(_ reg: Int, _ value: UInt8, sram: UnsafeMutableBufferPointer<UInt8>, memSize: Int, clock: inout HostClock) -> Bool {
        if (reg == regFlags) { return false }
        if (reg == regControl) {
            let old = sram[address(regControl, memSize)]
            // Setting R or W freezes the registers at the current time
            if (old & (flagW | flagR)) == 0 && (value & (flagW | flagR)) != 0 {
                refresh(sram, memSize: memSize, clock: clock)
            }
            if (old & flagW) != 0 && (value & flagW) == 0 {
                var f = HostClock.Fields()
                f.year = fromBCD(sram[address(regYear, memSize)])
                f.month = fromBCD(sram[address(regMonth, memSize)] & 0x1f)
                f.day = fromBCD(sram[address(regDate, memSize)] & 0x3f)
                f.hour = fromBCD(sram[address(regHours, memSize)] & 0x3f)
                f.minute = fromBCD(sram[address(regMinutes, memSize)] & 0x7f)
                f.second = fromBCD(sram[address(regSeconds, memSize)] & 0x7f)
                clock.set(f)
            }
        }
        return true
    }
}


// MARK: RTC-65271

/// An MC146818-style clock: the register index at >4020, data at >4030 (A11), 64 registers
/// (14-63 are RAM), plus 4K of XRAM in 128 pages of 32 bytes at >4000->401F, page register at >4080.
struct RTC65271: Codable {
    static let regA = 10, regB = 11, regC = 12, regD = 13
    static let bSET: UInt8 = 0x80, bDM: UInt8 = 0x04, b24: UInt8 = 0x02

    var registers = [UInt8](repeating: 0, count: 64)
    var xram = [UInt8](repeating: 0, count: 4096)
    var xramPage = 0
    var index = 0
    var clock = HostClock()

    init() {
        registers[Self.regB] = Self.b24
    }

    private var isBCD: Bool { (registers[Self.regB] & Self.bDM) == 0 }
    private var is24: Bool { (registers[Self.regB] & Self.b24) != 0 }
    private var isSet: Bool { (registers[Self.regB] & Self.bSET) != 0 }

    private func enc(_ v: Int) -> UInt8 { isBCD ? bcd(v) : UInt8(v) }
    private func dec(_ v: UInt8) -> Int { isBCD ? fromBCD(v) : Int(v) }

    private mutating func refresh() {
        guard !isSet else { return }
        let f = clock.now
        registers[0] = enc(f.second)
        registers[2] = enc(f.minute)
        registers[4] = is24 ? enc(f.hour) : hour12(f.hour, bcd: isBCD)
        registers[6] = UInt8(f.weekday)
        registers[7] = enc(f.day)
        registers[8] = enc(f.month)
        registers[9] = enc(f.year)
    }

    private mutating func apply() {
        var f = HostClock.Fields()
        f.second = dec(registers[0] & 0x7f)
        f.minute = dec(registers[2])
        f.hour = is24 ? dec(registers[4]) : hour24(from: registers[4], bcd: isBCD)
        f.day = dec(registers[7])
        f.month = dec(registers[8])
        f.year = dec(registers[9])
        clock.set(f)
    }

    mutating func readRTC(data: Bool) -> UInt8 {
        guard data else { return UInt8(index) }
        switch index {
        case 0, 2, 4, 6, 7, 8, 9:
            refresh()
            return registers[index]
        case Self.regA: return (registers[Self.regA] & 0x0f) | 0x20     // UIP clear, normal divider
        case Self.regC: return 0
        case Self.regD: return 0x80                                      // VRT: the battery is good
        default: return registers[index]
        }
    }

    mutating func writeRTC(data: Bool, _ value: UInt8) {
        guard data else { index = Int(value & 0x3f); return }
        switch index {
        case 0, 2, 4, 6, 7, 8, 9:
            refresh()
            registers[index] = (index == 0) ? value & 0x7f : value
            if !isSet { apply() }
        case Self.regB:
            let wasSet = isSet
            registers[Self.regB] = value
            if wasSet && !isSet { apply() }
        case Self.regC, Self.regD:
            break
        default:
            registers[index] = value
        }
    }

    func readXRAM(_ offset: Int) -> UInt8 {
        (offset & 0x20) != 0 ? UInt8(xramPage) : xram[(offset & 0x1f) + 0x20 * xramPage]
    }

    mutating func writeXRAM(_ offset: Int, _ value: UInt8) {
        if (offset & 0x20) != 0 {
            xramPage = Int(value & 0x7f)
        } else {
            xram[(offset & 0x1f) + 0x20 * xramPage] = value
        }
    }
}

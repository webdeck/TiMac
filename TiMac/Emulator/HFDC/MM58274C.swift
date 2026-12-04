//
//  MM58274C.swift
//  TiMac
//
//  The National Semiconductor MM58274C real-time clock on the HFDC, set from the Mac's clock when
//  the card starts. Ported from MAME's devices/machine/mm58274c.cpp (BSD-3-Clause, Raphael Nabet).
//

import Foundation


final class MM58274C {
    // Status bits
    private static let stDCF = 0x8          // data-changed flag
    private static let stIF = 0x1           // interrupt flag

    // Control bits
    private static let ctlClkStop = 0x4     // clock stop
    private static let ctlIntSel = 0x2      // interrupt select
    private static let ctlIntStop = 0x1     // interrupt stop

    // Clock setting bits
    private static let clkSetLeap = 0xc     // leap year counter
    private static let clkSetLeapInc = 0x4  // leap year increment
    private static let clkSetPM = 0x2       // am/pm indicator
    private static let clkSet24 = 0x1       // 12/24-hour select

    // Interrupt control bits
    private static let intCtlRpt = 0x8      // 1 for repeated interrupt
    private static let intCtlDly = 0x7      // 0 no interrupt, 1 = .1 second, 2=.5, 3=1, 4=5, 5=10, 6=30, 7=60

    private let mode24: Int
    private let day1: Int

    private var status = 0
    private var control = 0
    private var clkSet = 0
    private var intCtl = 0
    private var wday = 0
    private var years1 = 0, years2 = 0
    private var months1 = 0, months2 = 0
    private var days1 = 0, days2 = 0
    private var hours1 = 0, hours2 = 0
    private var minutes1 = 0, minutes2 = 0
    private var seconds1 = 0, seconds2 = 0
    private var tenths = 0

    private var incrementTimer: EmulatedTimer! = nil
    private var interruptTimer: EmulatedTimer! = nil

    /// mode24: 1 for 24-hour mode; day1: the first day of the week (0 = Sunday)
    init(scheduler: EmulatedScheduler, mode24: Int, day1: Int) {
        self.mode24 = mode24
        self.day1 = day1
        incrementTimer = scheduler.makeTimer { [unowned self] in self.rtcIncrement() }
        incrementTimer.adjust(0, period: .msec(100))
        interruptTimer = scheduler.makeTimer { [unowned self] in self.rtcInterrupt() }
        status = 0
        control = 0
        setFromSystemClock()
    }

    /// device_rtc_interface: the clock starts at the current time.
    private func setFromSystemClock() {
        let calendar = Calendar(identifier: .gregorian)
        let parts = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute, .second], from: Date())
        rtcClockUpdated(year: (parts.year ?? 2000) % 100, month: parts.month ?? 1, day: parts.day ?? 1,
                        dayOfWeek: parts.weekday ?? 1, hour: parts.hour ?? 0, minute: parts.minute ?? 0,
                        second: parts.second ?? 0)
    }

    private func rtcClockUpdated(year: Int, month: Int, day: Int, dayOfWeek: Int, hour: Int, minute: Int, second: Int) {
        var hour = hour
        clkSet = (year & 3) << 2
        if (mode24 != 0) {
            clkSet |= Self.clkSet24
        }

        // The clock only supports 2-digit years
        wday = 1 + ((dayOfWeek - 1 - day1 + 7) % 7)
        years1 = (year / 10) % 10
        years2 = year % 10
        months1 = month / 10
        months2 = month % 10
        days1 = day / 10
        days2 = day % 10

        if (mode24 == 0) {
            // 12-hour mode
            if (hour > 12) {
                hour -= 12
                clkSet |= Self.clkSetPM
            }
            if (hour == 0) {
                hour = 12
            }
        }
        hours1 = hour / 10
        hours2 = hour % 10
        minutes1 = minute / 10
        minutes2 = minute % 10
        seconds1 = second / 10
        seconds2 = second % 10
        tenths = 0
    }

    private func interruptPeriod(_ value: Int) -> EmuTime {
        switch (value) {
        case 1: return .msec(100)
        case 2: return .msec(500)
        case 3: return .seconds(1)
        case 4: return .seconds(5)
        case 5: return .seconds(10)
        case 6: return .seconds(30)
        case 7: return .seconds(60)
        default: return 0
        }
    }

    func read(_ offset: Int) -> UInt8 {
        let reply: Int
        switch (offset & 0xf) {
        case 0x00:
            // Control register (read: status)
            reply = status
            status = 0
        case 0x01: reply = tenths
        case 0x02: reply = seconds2
        case 0x03: reply = seconds1
        case 0x04: reply = minutes2
        case 0x05: reply = minutes1
        case 0x06: reply = hours2
        case 0x07: reply = hours1
        case 0x08: reply = days2
        case 0x09: reply = days1
        case 0x0a: reply = months2
        case 0x0b: reply = months1
        case 0x0c: reply = years2
        case 0x0d: reply = years1
        case 0x0e: reply = wday
        case 0x0f:
            if ((control & Self.ctlIntSel) != 0) {
                // Interrupt register
                reply = intCtl
            } else if ((clkSet & Self.clkSet24) != 0) {
                // Clock setting register, in 24-hour mode the AM/PM bit reads 0
                reply = clkSet & ~Self.clkSetPM
            } else {
                reply = clkSet
            }
        default:
            reply = 0
        }
        return UInt8(reply & 0xff)
    }

    /// Reads without clearing the status, for the debugger.
    func peek(_ offset: Int) -> UInt8 {
        if ((offset & 0xf) == 0) {
            return UInt8(status & 0xff)
        }
        let saved = status
        let value = read(offset)
        status = saved
        return value
    }

    func write(_ offset: Int, _ value: UInt8) {
        let data = Int(value) & 0xf
        switch (offset & 0xf) {
        case 0x00:
            // Control register
            if ((control & Self.ctlIntStop) == 0 && (data & Self.ctlIntStop) != 0) {
                // Interrupt stop
                interruptTimer.reset()
            } else if ((control & Self.ctlIntStop) != 0 && (data & Self.ctlIntStop) == 0) {
                // Interrupt run
                startInterruptTimer()
            }
            if ((data & Self.ctlClkStop) != 0) {
                // Stopping the clock clears the tenth counter
                tenths = 0
            }
            control = data
        case 0x01: break    // Tenths of seconds: cannot be written
        case 0x02: seconds2 = data
        case 0x03: seconds1 = data
        case 0x04: minutes2 = data
        case 0x05: minutes1 = data
        case 0x06: hours2 = data
        case 0x07: hours1 = data
        case 0x08: days2 = data
        case 0x09: days1 = data
        case 0x0a: months2 = data
        case 0x0b: months1 = data
        case 0x0c: years2 = data
        case 0x0d: years1 = data
        case 0x0e: wday = data
        case 0x0f:
            if ((control & Self.ctlIntSel) != 0) {
                // Interrupt register
                intCtl = data
                if ((control & Self.ctlIntStop) == 0) {
                    startInterruptTimer()
                }
            } else {
                // Clock setting register
                clkSet = data
            }
        default:
            break
        }
    }

    private func startInterruptTimer() {
        let period = interruptPeriod(intCtl & Self.intCtlDly)
        if (period == 0) {
            // MAME fires at once without repeating
            interruptTimer.adjust(0)
        } else {
            interruptTimer.adjust(period, period: (intCtl & Self.intCtlRpt) != 0 ? period : 0)
        }
    }

    private func rtcInterrupt() {
        status |= Self.stIF
    }

    private func rtcIncrement() {
        if ((control & Self.ctlClkStop) != 0) {
            return
        }
        status |= Self.stDCF
        tenths += 1
        if (tenths != 10) { return }
        tenths = 0
        seconds2 += 1
        if (seconds2 != 10) { return }
        seconds2 = 0
        seconds1 += 1
        if (seconds1 != 6) { return }
        seconds1 = 0
        minutes2 += 1
        if (minutes2 != 10) { return }
        minutes2 = 0
        minutes1 += 1
        if (minutes1 != 6) { return }
        minutes1 = 0

        hours2 += 1
        if (hours2 == 10) {
            hours2 = 0
            hours1 += 1
        }

        // Handle wrap-around
        if ((clkSet & Self.clkSet24) == 0 && (hours1 * 10 + hours2) == 12) {
            clkSet ^= Self.clkSetPM
        }
        if ((clkSet & Self.clkSet24) == 0 && (hours1 * 10 + hours2) == 13) {
            hours1 = 0
            hours2 = 1
        }
        if ((clkSet & Self.clkSet24) != 0 && (hours1 * 10 + hours2) == 24) {
            hours1 = 0
            hours2 = 0
        }

        // Increment day if needed
        let newDay = ((clkSet & Self.clkSet24) != 0)
            ? ((hours1 * 10 + hours2) == 0)
            : (((hours1 * 10 + hours2) == 12) && (clkSet & Self.clkSetPM) == 0)
        if (!newDay) { return }

        days2 += 1
        if (days2 == 10) {
            days2 = 0
            days1 += 1
        }
        wday += 1
        if (wday == 8) {
            wday = 1
        }

        let daysInMonthArray = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        let month = months1 * 10 + months2
        let daysInMonth: Int
        if (month != 2 || (clkSet & Self.clkSetLeap) != 0) {
            daysInMonth = daysInMonthArray[max(0, min(11, month - 1))]
        } else {
            daysInMonth = 29
        }

        if ((days1 * 10 + days2) == daysInMonth + 1) {
            days1 = 0
            days2 = 1
            months2 += 1
            if (months2 == 10) {
                months2 = 0
                months1 += 1
            }
            if ((months1 * 10 + months2) == 13) {
                months1 = 0
                months2 = 1
                clkSet = (clkSet & ~Self.clkSetLeap) | ((clkSet + Self.clkSetLeapInc) & Self.clkSetLeap)
                years2 += 1
                if (years2 == 10) {
                    years2 = 0
                    years1 += 1
                    if (years1 == 10) {
                        years1 = 0
                    }
                }
            }
        }
    }
}


// MARK: - Saved state

extension MM58274C {
    struct SavedState: Codable {
        fileprivate var status: Int
        fileprivate var control: Int
        fileprivate var clkSet: Int
        fileprivate var intCtl: Int
        fileprivate var wday: Int
        fileprivate var years1: Int
        fileprivate var years2: Int
        fileprivate var months1: Int
        fileprivate var months2: Int
        fileprivate var days1: Int
        fileprivate var days2: Int
        fileprivate var hours1: Int
        fileprivate var hours2: Int
        fileprivate var minutes1: Int
        fileprivate var minutes2: Int
        fileprivate var seconds1: Int
        fileprivate var seconds2: Int
        fileprivate var tenths: Int
        fileprivate var incrementTimer: EmulatedTimerState
        fileprivate var interruptTimer: EmulatedTimerState
    }

    var savedState: SavedState {
        SavedState(
                   status: status,
                   control: control,
                   clkSet: clkSet,
                   intCtl: intCtl,
                   wday: wday,
                   years1: years1,
                   years2: years2,
                   months1: months1,
                   months2: months2,
                   days1: days1,
                   days2: days2,
                   hours1: hours1,
                   hours2: hours2,
                   minutes1: minutes1,
                   minutes2: minutes2,
                   seconds1: seconds1,
                   seconds2: seconds2,
                   tenths: tenths,
                   incrementTimer: incrementTimer.savedState,
                   interruptTimer: interruptTimer.savedState)
    }

    /// The clock reads the saved time, not the Mac's.
    func restore(_ state: SavedState) {
        status = state.status
        control = state.control
        clkSet = state.clkSet
        intCtl = state.intCtl
        wday = state.wday
        years1 = state.years1
        years2 = state.years2
        months1 = state.months1
        months2 = state.months2
        days1 = state.days1
        days2 = state.days2
        hours1 = state.hours1
        hours2 = state.hours2
        minutes1 = state.minutes1
        minutes2 = state.minutes2
        seconds1 = state.seconds1
        seconds2 = state.seconds2
        tenths = state.tenths
        incrementTimer.restore(state.incrementTimer)
        interruptTimer.restore(state.interruptTimer)
    }
}

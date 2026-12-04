//
//  EmulatedScheduler.swift
//  TiMac
//
//  Emulated time for the Myarc HFDC and its drives, standing in for MAME's attotime and emu_timer.
//

import Foundation


/// Emulated time in nanoseconds. A Double keeps the sub-nanosecond adjustments of MAME's PLLs
/// (attotime resolution) without integer rounding; `.never` is MAME's attotime::never.
typealias EmuTime = Double

extension EmuTime {
    static let never = Double.infinity
    var isNever: Bool { return self == .infinity }

    static func usec(_ value: Double) -> EmuTime { return value * 1_000 }
    static func msec(_ value: Double) -> EmuTime { return value * 1_000_000 }
    static func seconds(_ value: Double) -> EmuTime { return value * 1_000_000_000 }
}


/// MAME's emu_timer: fires its callback once its expiry is reached in emulated time, optionally
/// repeating with a period.
final class EmulatedTimer {
    private unowned let scheduler: EmulatedScheduler
    fileprivate(set) var expiry: EmuTime = .never
    fileprivate var period: EmuTime = 0
    fileprivate let callback: () -> Void

    fileprivate init(scheduler: EmulatedScheduler, callback: @escaping () -> Void) {
        self.scheduler = scheduler
        self.callback = callback
    }

    /// Fires after `delay` (immediately when zero or negative), then every `period` if nonzero.
    func adjust(_ delay: EmuTime, period: EmuTime = 0) {
        expiry = delay.isNever ? .never : scheduler.now + max(delay, 0)
        self.period = period
        scheduler.timerChanged(self)
    }

    /// Stops the timer (MAME's reset() and enable(false)).
    func reset() {
        expiry = .never
        period = 0
        scheduler.timerChanged(self)
    }

    var isEnabled: Bool { return !expiry.isNever }
}


/// Runs the HFDC's timers in emulated time. The CPU thread advances it by each instruction's cycles,
/// so the card and its drives keep the CPU's absolute schedule, turbo mode included.
final class EmulatedScheduler {
    /// The current emulated time. While a timer fires, it is that timer's expiry, as in MAME.
    private(set) var now: EmuTime = 0
    private var timers: [EmulatedTimer] = []
    private var nextExpiry: EmuTime = .never

    func makeTimer(_ callback: @escaping () -> Void) -> EmulatedTimer {
        let timer = EmulatedTimer(scheduler: self, callback: callback)
        timers.append(timer)
        return timer
    }

    func removeTimer(_ timer: EmulatedTimer) {
        timers.removeAll { $0 === timer }
        recomputeNextExpiry()
    }

    fileprivate func timerChanged(_ timer: EmulatedTimer) {
        if (timer.expiry < nextExpiry) {
            nextExpiry = timer.expiry
        } else {
            recomputeNextExpiry()
        }
    }

    private func recomputeNextExpiry() {
        var earliest = EmuTime.never
        for timer in timers where timer.expiry < earliest {
            earliest = timer.expiry
        }
        nextExpiry = earliest
    }

    /// Advances emulated time by `nanoseconds`, firing every timer that comes due, in order.
    @inline(__always)
    func advance(by nanoseconds: EmuTime) {
        let target = now + nanoseconds
        if (target >= nextExpiry) {
            runTimers(until: target)
        }
        now = target
    }

    private func runTimers(until target: EmuTime) {
        while (nextExpiry <= target) {
            var due: EmulatedTimer? = nil
            for timer in timers where timer.expiry <= target {
                if (due == nil || timer.expiry < due!.expiry) {
                    due = timer
                }
            }
            guard let timer = due else {
                recomputeNextExpiry()
                break
            }
            now = max(now, timer.expiry)
            if (timer.period > 0) {
                timer.expiry = now + timer.period
            } else {
                timer.expiry = .never
            }
            recomputeNextExpiry()
            timer.callback()
        }
    }
}


// MARK: - Saved state

/// A timer's expiry and period, for a saved state file.
struct EmulatedTimerState: Codable {
    var expiry: EmuTime
    var period: EmuTime
}

extension EmulatedTimer {
    var savedState: EmulatedTimerState {
        EmulatedTimerState(expiry: expiry, period: period)
    }

    /// Restore the scheduler's `now` first: expiries are absolute.
    func restore(_ state: EmulatedTimerState) {
        expiry = state.expiry
        period = state.period
        scheduler.timerChanged(self)
    }
}

extension EmulatedScheduler {
    /// Emulated time, which every absolute time in the card's state is measured on.
    func restoreNow(_ time: EmuTime) {
        now = time
    }
}

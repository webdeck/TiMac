//
//  CycleCounter.swift
//  TiMac
//

import Foundation

/// Counts CPU cycles from one address until another is reached, as Classic99's T() breakpoint does,
/// for the CPU Explorer and the MCP server. The start instruction counts, the end one doesn't;
/// the same address for both times a loop. Interrupts taken on the way are counted, so the minimum
/// is the time without one.
///
/// Every call is made with the CPU lock held.
final class CycleCounter {
    static let shared = CycleCounter()

    struct Results: Equatable {
        var count = 0
        var last = 0
        var minimum = 0
        var maximum = 0
        fileprivate var total = 0

        var average: Int { count == 0 ? 0 : (total + count / 2) / count }
    }

    /// The only thing the CPU reads while the counter is off.
    private(set) var isOn = false
    private(set) var start: UInt16 = 0
    private(set) var end: UInt16 = 0
    private(set) var results = Results()
    /// Cycles since the start address, or nil while waiting for it.
    private var running: Int?

    /// Changing any of them clears the results.
    func set(isOn: Bool, start: UInt16, end: UInt16) {
        self.start = start
        self.end = end
        self.isOn = isOn
        clear()
    }

    func clear() {
        results = Results()
        running = nil
    }

    /// The instruction at `address` is about to run.
    func willRun(_ address: UInt16) {
        if (address == end), let cycles = running {
            results.minimum = results.count == 0 ? cycles : min(results.minimum, cycles)
            results.maximum = max(results.maximum, cycles)
            results.last = cycles
            results.total += cycles
            results.count += 1
            running = nil
        }
        // Passing the start again before the end starts over
        if (address == start) {
            running = 0
        }
    }

    func didRun(cycles: Int) {
        running? += cycles
    }

    var statusText: String {
        guard isOn else { return "Off" }
        let range = "From >\(start.hex()) to >\(end.hex()): "
        guard results.count > 0 else { return range + (running == nil ? "start not reached" : "end not reached") }
        return range + "last \(results.last), min \(results.minimum), max \(results.maximum), average \(results.average), count \(results.count)"
    }
}

//
//  ThermalPrinter.swift
//  TiMac
//
//  The TI Thermal Printer (PHP1900), a sidecar on the console's I/O port, ported from MAME's
//  src/devices/bus/ti99/sidecar/thermal.cpp (LGPL-2.1+, copyright Michael Zapf), with the paper
//  stepper of machine/steppers.cpp and machine/bitmap_printer.cpp (BSD-3-Clause).
//

import Foundation

/// A 4K DSR ROM at >4000 and four LS259 latches on CRU >1800->183E: U5 (bits 0-7: ROM, heat
/// trigger, paper stepper, dots 0-1), U4 (8-15: dots 2-9), U7 (16-23: columns 0-7) and U6
/// (24-31: columns 8-15). Two fixed heads of 16 columns × 5 dots burn dots into `ThermalPaper`.
final class ThermalPrinter: DSRMemoryPool {
    static let cruBase: UInt16 = 0x1800
    static let enabledKey = "ThermalPrinterEnabled"
    static var hasROM: Bool { BIOSStore.shared.data(.thermalDSR) != nil }

    /// MAME's 74123 formula for the heat monoflop (a 74122 with Rint 10k, 4.7 µF): 0.28 R C (1 + 700/R)
    static let heatDuration: EmuTime = 14_084_000
    private static let cyclesToNanoseconds: EmuTime = 333
    /// Pixels: each character column has a blank pixel column on either side
    static let leftPad = 12
    static let paperWidth = 242

    let scheduler = EmulatedScheduler()
    private var heatTimer: EmulatedTimer!

    private(set) var u4: UInt8 = 0
    private(set) var u5: UInt8 = 0
    private(set) var u6: UInt8 = 0
    private(set) var u7: UInt8 = 0
    /// The monoflop's output: while it's off, the column latches are held cleared
    private(set) var isHeating = false
    private(set) var isFeedPressed = false
    /// Set from the main thread (`pressFeed`, MCP); the CPU thread applies it
    var feedRequested = false
    private var feedPressedAt: TimeInterval = 0
    private var feedToken = 0
    /// A tap is held this long, so the DSR's interrupt routine sees it
    private static let minimumFeedHold: TimeInterval = 0.15

    /// The window's button and the End key. Main thread.
    func pressFeed(_ pressed: Bool) {
        feedToken += 1
        let now = ProcessInfo.processInfo.systemUptime
        if (pressed) {
            feedPressedAt = now
            feedRequested = true
            return
        }
        let wait = feedPressedAt + Self.minimumFeedHold - now
        guard wait > 0 else {
            feedRequested = false
            return
        }
        let token = feedToken
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [self] in
            if (feedToken == token) { feedRequested = false }
        }
    }

    // The paper-feed stepper (MAME stepper_device with its standard drive table)
    private var phase = 10
    private(set) var stepPosition = 0
    /// Paper rows advanced: the stepper's ratio is 1/8
    var paperRow: Int { stepPosition / 8 }

    var columns: Int { Int(u6) << 8 | Int(u7) }
    var dots: Int { Int(u4) << 2 | Int(u5 & 0xc0) >> 6 }

    init() {
        super.init(cruAddress: Self.cruBase / 2)
        isEnabled = false
        heatTimer = scheduler.makeTimer { [unowned self] in heatEnded() }
    }

    func loadDSR() {
        loadBIOSROM(.thermalDSR, count: 0x1000, fill: 0xff)
    }

    @inline(__always)
    func advance(cycles: Int) {
        scheduler.advance(by: EmuTime(cycles) * Self.cyclesToNanoseconds)
        if (feedRequested != isFeedPressed) {
            isFeedPressed = feedRequested
            TMS9901CRU.shared.setPeripheralInterrupt(.thermalPrinter, asserted: isFeedPressed)
            if (isFeedPressed) { ThermalPaper.shared.activity() }
        }
    }

    // MARK: CRU

    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        // >1800->18FE: 0 while the feed button is pressed, else nothing drives the bus
        isFeedPressed ? false : nil
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        let n = Int(cruAddress & 0x7f)
        let q = n & 7
        switch n >> 3 {
        case 0:
            let old = u5
            set(&u5, q, bit)
            // Q1 is the monoflop's B input (A grounded): a rising edge (re)triggers it
            if (q == 1 && bit && old & 0x02 == 0) {
                isHeating = true
                heatTimer.adjust(Self.heatDuration)
            }
            if (q == 5) { lineFeed() }
        case 1:
            set(&u4, q, bit)
        case 2:
            if (isHeating) { set(&u7, q, bit) }
        case 3:
            if (isHeating) { set(&u6, q, bit) }
            if (q == 7) { writeLine() }
        default:
            break
        }
    }

    private func set(_ latch: inout UInt8, _ q: Int, _ bit: Bool) {
        if (bit) { latch |= UInt8(1) << q } else { latch &= ~(UInt8(1) << q) }
    }

    override func cruBitName(_ bit: Int) -> String? {
        switch bit {
        case 0: return "card select (ROM at >4000)"
        case 1: return "heat trigger (monoflop, \(Self.heatDuration / 1_000_000) ms)"
        case 2...5: return "paper stepper phase \(bit - 2)" + (bit == 5 ? " (write: step)" : "")
        case 6, 7: return "dot \(bit - 6)"
        case 8...15: return "dot \(bit - 6)"
        case 16...23: return "column \(bit - 16)"
        case 24...31: return "column \(bit - 16)" + (bit == 31 ? " (write: burn)" : "")
        default: return nil
        }
    }

    private func heatEnded() {
        isHeating = false
        u6 = 0
        u7 = 0
    }

    // MARK: Printing

    /// MAME write_line: every active column burns its active dots on the current row.
    private func writeLine() {
        let columns = columns, dots = dots
        guard columns != 0, dots != 0 else { return }
        var xs: [Int] = []
        for col in 0..<16 where columns & (1 << col) != 0 {
            for dot in 0..<10 where dots & (1 << dot) != 0 {
                let physcol = (dot >= 5) ? 31 - col : 15 - col
                xs.append(7 * physcol + dot % 5 + Self.leftPad)
            }
        }
        ThermalPaper.shared.burn(xs, row: paperRow)
    }

    /// MAME line_feed: U5 Q2-Q5, reversed, drive the paper stepper.
    private func lineFeed() {
        let bits = Int(u5 >> 2) & 0x0f
        let pattern = (bits & 1) << 3 | (bits & 2) << 1 | (bits & 4) >> 1 | (bits & 8) >> 3
        stepTo(pattern)
        ThermalPaper.shared.moved(to: paperRow)
    }

    /// MAME stepper_device::update with advance_phase's standard drive table (2,6,4,5,1,9,8,A).
    private func stepTo(_ pattern: Int) {
        var newPhase = phase
        switch pattern {
        case 0x02: newPhase = 7
        case 0x06: newPhase = 6
        case 0x04: newPhase = 5
        case 0x05: newPhase = 4
        case 0x01: newPhase = 3
        case 0x09: newPhase = 2
        case 0x08: newPhase = 1
        case 0x0a: newPhase = 0
        case 0x03: newPhase = (phase == 6 || phase == 0) ? 7 : 3
        case 0x0c: newPhase = (phase == 6 || phase == 4) ? 5 : 1
        default: break
        }
        var steps = phase - newPhase
        if (steps < -4) { steps += 8 }
        if (steps > 4) { steps -= 8 }
        phase = newPhase
        stepPosition += steps
    }

    // MARK: Memory

    // MAME readz: the 4K ROM answers all of >4000->5FFF, so >5000 mirrors it
    override func heatOffset(_ address: UInt16) -> Int? { Int(address & 0x0fff) }

    override func getByte(_ address: UInt16) -> UInt8 { bytes[Int(address & 0x0fff)] }

    override func peekWord(_ address: UInt16) -> UInt16 {
        let a = address & 0x1ffe
        return UInt16(getByte(a)) << 8 | UInt16(getByte(a + 1))
    }

    override func getWord(_ address: UInt16) -> UInt16 { peekWord(address) }

    override var dsrImageSize: Int { 0x1000 }
    override var dsrImagePageSize: Int { 0x1000 }

    // MARK: Reset

    /// MAME clear_latches: the console's RESET clears U4, U5 and the monoflop (the column latches
    /// follow the monoflop).
    override func resetCard() {
        u4 = 0
        u5 = 0
        heatTimer.reset()
        heatEnded()
    }

    override func disable() {
        // Not at init (isEnabled = false): the 9901 singleton needs MemoryBus, which is building us
        guard heatTimer != nil, isFeedPressed else { return }
        isFeedPressed = false
        TMS9901CRU.shared.setPeripheralInterrupt(.thermalPrinter, asserted: false)
    }

    var isInterruptAsserted: Bool { isEnabled && isFeedPressed }

    // MARK: Saved state

    struct SavedState: Codable {
        var now: EmuTime
        var u4, u5, u6, u7: UInt8
        var isHeating: Bool
        var heatTimer: EmulatedTimerState
        var phase: Int
        var stepPosition: Int
    }

    var savedState: SavedState {
        SavedState(now: scheduler.now, u4: u4, u5: u5, u6: u6, u7: u7, isHeating: isHeating,
                   heatTimer: heatTimer.savedState, phase: phase, stepPosition: stepPosition)
    }

    func restore(_ s: SavedState) {
        scheduler.restoreNow(s.now)
        u4 = s.u4; u5 = s.u5; u6 = s.u6; u7 = s.u7
        isHeating = s.isHeating
        heatTimer.restore(s.heatTimer)
        phase = s.phase
        stepPosition = s.stepPosition
        ThermalPaper.shared.moved(to: paperRow)
    }
}

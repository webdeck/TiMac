//
//  Hexbus.swift
//  TiMac
//
//  TI's Hexbus, a 4-bit serial-chained bus for small peripherals, the TP0370 bus controller, and Oso, the
//  TI-99/8's chip for it. See docs/ti99_8.md and docs/hx5102.md.
//
//  From MAME bus/hexbus/hexbus.cpp and tp0370.cpp (BSD-3-Clause) and bus/ti99/internal/998board.cpp (LGPL-2.1+), both by Michael Zapf.
//

import Foundation


/// The bus's lines, pulled up, so any device can pull one down. Data bits 0-1 are lines 0-1, and 2-3 lines 6-7.
final class Hexbus {
    static let hsk: UInt8 = 0x10
    static let bav: UInt8 = 0x04
    static let data: UInt8 = 0xc3

    fileprivate(set) var lines: UInt8 = 0xff
    fileprivate(set) var devices: [HexbusDevice] = []

    /// Bus available: the master is talking
    var isBAVLow: Bool { (lines & Self.bav) == 0 }
    /// Handshake: a nibble is there, or isn't yet taken
    var isHSKLow: Bool { (lines & Self.hsk) == 0 }
    var nibble: UInt8 { (lines & 0x03) | (lines >> 4 & 0x0c) }

    static func lines(nibble: UInt8, isBAVLow: Bool, isHSKLow: Bool) -> UInt8 {
        return (nibble & 0x03) | (nibble & 0x0c) << 4 | (isBAVLow ? 0 : bav) | (isHSKLow ? 0 : hsk) | 0x28
    }

    func connect(_ device: HexbusDevice) {
        guard !devices.contains(where: { $0 === device }) else { return }
        device.bus = self
        devices.append(device)
    }

    func disconnect(_ device: HexbusDevice) {
        device.releaseLines()
        devices.removeAll { $0 === device }
        device.bus = nil
    }
}

class HexbusDevice {
    fileprivate(set) weak var bus: Hexbus?
    /// What this device drives
    private(set) var ownLines: UInt8 = 0xff

    /// Another device changed BAV* or HSK*.
    func busChanged(_ bus: Hexbus) {}

    /// What the other devices leave high
    var otherLines: UInt8 { bus?.devices.reduce(UInt8(0xff)) { $1 === self ? $0 : $0 & $1.ownLines } ?? 0xff }

    func setLines(_ lines: UInt8) {
        ownLines = lines
        guard let bus else { return }
        // The data lines aren't meant to be driven by two devices, so the last one's count (MAME)
        let new = (otherLines | Hexbus.data) & lines
        guard ((new ^ bus.lines) & (Hexbus.hsk | Hexbus.bav)) != 0 else { return }
        bus.lines = new
        for device in bus.devices where device !== self { device.busChanged(bus) }
    }

    func releaseLines() { setLines(0xff) }

    /// Holds HSK* low as well, while another device has it low
    func latchHSK() { ownLines &= ~Hexbus.hsk }

    /// Sets the lines of a saved state, which the other devices already know of.
    func restoreLines(_ lines: UInt8) {
        ownLines = lines
        bus?.lines = (otherLines | Hexbus.data) & lines
    }
}


/// TI's bus controller TP0370, or 1052911 with fewer pins, for a CPU that does the protocol itself: the HX5102's, and
/// the TI-99/4A Hexbus Interface's. A nibble register each way, and a control and status register.
class HexbusController: HexbusDevice {
    struct Registers: Codable {
        var transmit: UInt8 = 0xf0, received: UInt8 = 0
        var isInhibited = true, isDisabled = true
        var isBAVLow = false, isHSKLow = false
        var hasInterrupt = false, isMessageComing = false, hasMessageStarted = false, isAnswering = false
    }
    final var controller = Registers()

    final func readControllerStatus() -> UInt8 {
        let state: UInt8
        if (controller.hasMessageStarted) { state = 0xc0 }
        else if (controller.hasInterrupt) { state = 0x80 }
        else { state = controller.isDisabled || controller.isInhibited ? 0x40 : 0 }
        controller.hasMessageStarted = false
        return state | (controller.isBAVLow ? 0x20 : 0) | (controller.isHSKLow ? 0x10 : 0)
    }

    final func writeControl(_ value: UInt8) {
        let isBAVLow = value & 0x20 != 0, isHSKLow = value & 0x10 != 0
        controller.isDisabled = value & 0x80 != 0
        controller.isInhibited = value & 0x40 != 0
        if (isHSKLow && controller.hasInterrupt) {
            controller.hasInterrupt = false
            return
        }
        // Answering: the handshake it makes itself isn't a nibble to take
        if (isHSKLow) { controller.isAnswering = true }
        // An unread nibble keeps HSK low until the interrupt is reset
        let holdsHSK = controller.hasInterrupt && !controller.isDisabled && !controller.isInhibited
        let lines = Hexbus.lines(nibble: holdsHSK ? 0x0f : controller.transmit >> 4, isBAVLow: isBAVLow, isHSKLow: isHSKLow || holdsHSK)
        let level = otherLines & lines
        controller.isBAVLow = level & Hexbus.bav == 0
        controller.isHSKLow = level & Hexbus.hsk == 0
        setLines(lines)
    }

    override func busChanged(_ bus: Hexbus) {
        let (wasBAVLow, wasHSKLow) = (controller.isBAVLow, controller.isHSKLow)
        controller.isBAVLow = bus.isBAVLow
        controller.isHSKLow = bus.isHSKLow
        guard !controller.isDisabled else { return }
        if (controller.isBAVLow && !wasBAVLow) {
            controller.isInhibited = false
            controller.isMessageComing = true
        } else if (!controller.isBAVLow && wasBAVLow) {
            controller.isAnswering = false
        }
        guard !controller.isInhibited, controller.isHSKLow, !wasHSKLow, !controller.isAnswering else { return }
        controller.received = bus.nibble
        controller.hasMessageStarted = controller.isMessageComing && !controller.hasMessageStarted
        if (controller.hasMessageStarted) { controller.isMessageComing = false }
        // It holds the handshake until its CPU has taken the nibble
        latchHSK()
        controller.hasInterrupt = true
    }
}


/// The TI-99/8's Hexbus controller: it sends and receives bytes, two nibbles each, by itself.
final class Oso: HexbusDevice {
    fileprivate struct Status: OptionSet, Codable {
        let rawValue: UInt8
        /// A byte was sent, or received, and BAV* went low or high, since the last read
        static let sent = Status(rawValue: 0x80), received = Status(rawValue: 0x40)
        static let bavLow = Status(rawValue: 0x20), bavHigh = Status(rawValue: 0x10)
        static let isBAVLow = Status(rawValue: 0x08), isSending = Status(rawValue: 0x04)
        static let isReceiving = Status(rawValue: 0x02), isHSKLow = Status(rawValue: 0x01)
    }

    /// Interrupt enables are 0x80 to 0x10; the TI-99/8 doesn't wire the interrupt (MAME)
    private static let controlBAV: UInt8 = 0x08, controlSend: UInt8 = 0x04, controlReceive: UInt8 = 0x02

    /// The chip's registers and flip-flops, named as in its schematics
    struct State: Codable {
        fileprivate var data: UInt8 = 0, status: Status = [], control: UInt8 = 0, transmit: UInt8 = 0
        fileprivate var bav = false, bavOld = false, sbavOld = false
        fileprivate var hsk = false, hskLocal = false, hskOld = false, shsk = false, sbav = false
        fileprivate var wq1 = false, wq2 = false, wq2Old = false, wnp = false, wbusy = false, wbusyOld = false
        fileprivate var sendByte = false, wrset = false, clockCount = 0
        fileprivate var rq1 = false, rq2 = false, rq2Old = false, rnib = false, rnibcOld = false, rdset = false, rdsetOld = false
        fileprivate var msns = false, lsns = false, rhsus = false
    }
    private(set) var state = State()
    private var isClockHigh = false

    func reset() {
        state = State()
        releaseLines()
    }

    func restore(_ state: State) {
        self.state = state
        update()
    }

    private func has(_ bit: UInt8) -> Bool { (state.control & bit) != 0 }

    private func set(_ bit: Status, _ value: Bool) {
        if (value) { state.status.insert(bit) } else { state.status.remove(bit) }
    }

    /// Nothing changes with its clock until the CPU or the bus does something.
    var isIdle: Bool {
        !has(Self.controlSend | Self.controlReceive) && state.sbav == state.bav && state.shsk == state.hsk && state.sbavOld == state.sbav
            && !state.hskLocal && !state.rhsus
    }

    /// Registers 0-3 are at >5FF8 up, one a word.
    func read(_ register: Int) -> UInt8 {
        switch register {
        case 0:
            state.rhsus = false     // lets the handshake go
            return state.data
        case 1:
            defer { state.status.subtract([.sent, .received, .bavLow, .bavHigh]) }
            return state.status.rawValue
        case 2: return state.control
        default: return state.transmit
        }
    }

    func write(_ register: Int, _ value: UInt8) {
        switch register {
        case 0:
            state.sendByte = true
            if (!state.wq1) {
                state.wbusyOld = true
                set(.isSending, true)
            }
            state.transmit = value
        case 1:
            state.control = value
            state.bav = has(Self.controlBAV)
            resetFlipFlops()
            update()
        default: break
        }
    }

    private func resetFlipFlops() {
        if (!has(Self.controlSend)) { (state.wq1, state.wq2, state.wrset, state.clockCount) = (false, false, false, 0) }
        if (!has(Self.controlReceive)) { (state.rq1, state.rq2, state.rdset) = (false, false, false) }
    }

    /// A cycle of CLKOUT
    func clock() {
        clockEdge(true)
        clockEdge(false)
    }

    private func clockEdge(_ isHigh: Bool) {
        isClockHigh = isHigh
        if (isHigh) {
            risingEdge()
        } else {
            state.wrset = state.sendByte
            state.clockCount = state.wq1 != state.wq2 ? state.clockCount + 1 : 0
        }
        resetFlipFlops()
    }

    private func risingEdge() {
        // The chip waits for a level to hold for two cycles; MAME takes it at once
        state.sbav = state.bav
        state.shsk = state.hsk
        set(.isHSKLow, state.shsk)
        set(.isBAVLow, state.sbav)
        if (state.sbav && !state.sbavOld) { set(.bavLow, true) }
        if (!state.sbav && state.sbavOld) { set(.bavHigh, true) }
        state.sbavOld = state.sbav

        if (has(Self.controlSend)) { stepSending() }
        if (has(Self.controlReceive)) { stepReceiving() } else { state.rhsus = false }
        state.hskLocal = state.wq1 != state.wq2 || state.rhsus
        update()
    }

    /// J and K* of a 74LS109
    private static func flipFlop(_ q: Bool, j: Bool, k: Bool) -> Bool { j ? (k || !q) : (k && q) }

    /// Sends the low nibble, then the high one, holding HSK* low for 30 cycles each and waiting for the receiver's.
    private func stepSending() {
        let isCounted = (state.clockCount & 0x1e) == 30
        let next = (state.wrset && !state.wq2 && !state.wq1) || (isCounted && state.wq2 && !state.wq1)
            || (isCounted && !state.wq2 && state.wq1) || (state.shsk && state.wq2 && state.wq1)
        let j1 = next && state.wq2, k1 = !(next && !state.wq2) && !(!next && state.wq2 && state.wnp)
        let j2 = next, k2 = !(state.wq1 && !next)
        if (state.wq1 == state.wq2) { state.clockCount = 0 }
        if (state.wq1) { state.sendByte = false }

        state.wbusy = state.sendByte || state.wq1 || state.wq2
        set(.isSending, state.wbusy)
        if (state.wbusyOld && !state.wbusy) { set(.sent, true) }
        state.wbusyOld = state.wbusy

        state.wq1 = Self.flipFlop(state.wq1, j: j1, k: k1)
        state.wq2 = Self.flipFlop(state.wq2, j: j2, k: k2)
        if (state.wq2 != state.wq2Old) {
            if (!state.wq2) { state.wnp = true }
            state.wq2Old = state.wq2
        }
        if (!state.wq2 && !state.wq1) { state.wnp = false }
    }

    private func stepReceiving() {
        let isStarting = !state.status.contains(.isSending) && state.sbav && state.shsk
        let next = (state.rdset && !state.rq2) || (state.shsk && state.rq2)
        let d1 = (next && state.rq2) || (state.rq2 && state.rq1 && !state.rnib)
        let j2 = next && !state.rq1, k2 = !state.rq1 || state.rnib
        if (isStarting && !state.rdsetOld) { state.rdset = true }
        state.rdsetOld = isStarting
        state.rq1 = d1
        state.rq2 = Self.flipFlop(state.rq2, j: j2, k: k2)
        if (state.rq2) { state.rdset = false }
        if (state.rq1 && !state.rnibcOld) { state.rnib.toggle() }
        state.rnibcOld = state.rq1

        let isBusy = state.rq1 || state.rq2
        set(.isReceiving, isBusy)
        if (!isBusy) { state.rnib = false }
        state.msns = state.rnib && !state.rq1 && state.rq2
        state.lsns = !state.rnib && !state.rq1 && state.rq2
        if (state.rq2Old && !state.rq2) {
            set(.received, true)
            state.rhsus = true
        }
        state.rq2Old = state.rq2
    }

    /// Puts changed lines on the bus
    private func update() {
        guard state.hskLocal != state.hskOld || state.bav != state.bavOld else { return }
        state.hskOld = state.hskLocal
        state.bavOld = state.bav
        let nibble = state.wbusy ? state.transmit : 0xff
        setLines(Hexbus.lines(nibble: state.wnp ? nibble >> 4 : nibble, isBAVLow: has(Self.controlBAV), isHSKLow: state.hskLocal))
        guard let bus else { return }
        state.bav = bus.isBAVLow
        state.hsk = bus.isHSKLow
        if (!state.hsk) { state.rdsetOld = false }      // it may not get a cycle to see this
    }

    override func busChanged(_ bus: Hexbus) {
        guard bus.isBAVLow != state.bav || bus.isHSKLow != state.hsk else { return }
        state.bav = bus.isBAVLow || has(Self.controlBAV)
        state.hsk = bus.isHSKLow
        let nibble = bus.nibble
        // The real chip gets some cycles between a peripheral's; here an instruction can hold several, so give it four (MAME)
        for _ in 0..<4 {
            if (state.msns) { state.data = (state.data & 0x0f) | nibble << 4 }
            if (state.lsns) { state.data = (state.data & 0xf0) | nibble }
            let wasHigh = isClockHigh
            clockEdge(!wasHigh)
            clockEdge(wasHigh)
        }
    }
}

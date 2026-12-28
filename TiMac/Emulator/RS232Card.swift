//
//  RS232Card.swift
//  TiMac
//
//  The TI RS232/PIO card, ported from MAME's src/devices/bus/ti99/peb/ti_rs232.cpp (LGPL-2.1+,
//  copyright Michael Zapf). Two cards fit: the first at CRU >1300 (RS232/1, RS232/2, PIO/1), the
//  second at >1500 (RS232/3, RS232/4, PIO/2); the same DSR ROM names its ports by its CRU base.
//  CorComp's and Myarc's cards (not in MAME) differ in their PIO wiring, worked out from their DSRs:
//  docs/rs232.md.
//

import Foundation

/// A 4K DSR ROM at >4000, the PIO data latch at >5000, an LS259 latch on CRU bits 0-7 and two
/// TMS9902s on bits >20-3F and >40-5F. The serial lines go to `SerialPort`s; the PIO too.
final class RS232Card: DSRMemoryPool, TMS9902Host {
    static let cruBases: [UInt16] = [0x1300, 0x1500]
    static let enabledKeys = ["RS232Card1Enabled", "RS232Card2Enabled"]

    /// Whose cards they are, both of them
    enum Make: String, CaseIterable, Identifiable {
        case ti, corcomp, myarc

        var id: String { rawValue }
        var name: String { self == .ti ? "TI" : self == .corcomp ? "CorComp" : "Myarc" }
        /// Its DSR, the first one that's in the ROMs folder
        var dsr: BIOSStore.ROM? {
            let roms: [BIOSStore.ROM] = self == .ti ? [.rs232DSR] : self == .corcomp ? [.corcompRS232DSR]
                                                                 : [.myarcRS232DijitDSR, .myarcRS232DSR]
            return roms.first { BIOSStore.shared.data($0) != nil }
        }
    }

    static let makeKey = "RS232CardType"
    /// The chosen type of card has its DSR
    static var hasROM: Bool { SettingsModel.getRS232Make().dsr != nil }

    /// 0 (>1300) or 1 (>1500)
    let cardIndex: Int
    let scheduler = EmulatedScheduler()
    private(set) var uarts: [TMS9902] = []
    private var receiveTimers: [EmulatedTimer] = []
    let ports: [SerialPort]
    private static let cyclesToNanoseconds: EmuTime = 333

    // LS259 latch outputs
    private(set) var latch: UInt8 = 0
    private(set) var pioInBuffer: UInt8 = 0
    private(set) var pioOutBuffer: UInt8 = 0
    private(set) var pioHandshakeIn = false
    private var lastRemoteReady = [true, true]

    /// The nanoPEB's serial half in card 1's place: its own ROM, one 9902 and no PIO; bit 1 enables
    /// the interrupt and the other latch bits go nowhere (nanoPEB_SIO.vhdl). See docs/cf7.md
    var isNanoPEB = false

    /// CorComp's: the PIO's output byte is CRU bits 8 (high) to 15 (low) and its handshake in bit 22.
    /// Myarc's: handshake in is bit 0, out is bit 1, the direction bit 2 and the LED bit 3 (0 = on).
    private(set) var make = Make.ti
    /// "CorComp RS232/PIO card 1"; TI's has no maker's name
    var title: String { (make == .ti ? "" : make.name + " ") + "RS232/PIO card \(cardIndex + 1)" }

    var pioDirectionIn: Bool { latch & (make == .myarc ? 0x04 : 0x02) != 0 }
    var pioHandshakeOut: Bool { latch & (make == .myarc ? 0x02 : 0x04) != 0 }
    var isLEDOn: Bool { make == .myarc ? latch & 0x08 == 0 : latch & 0x80 != 0 }

    init(cardIndex: Int) {
        self.cardIndex = cardIndex
        self.ports = (0..<3).map { SerialPorts.all[cardIndex * 3 + $0] }
        super.init(cruAddress: Self.cruBases[cardIndex] / 2)
        isEnabled = false
        for i in 0..<2 {
            let uart = TMS9902(scheduler: scheduler)
            uart.host = self
            uarts.append(uart)
            receiveTimers.append(scheduler.makeTimer { [unowned self] in receiveTick(i) })
        }
    }

    func loadDSR() {
        make = isNanoPEB ? .ti : SettingsModel.getRS232Make()
        if (isNanoPEB) {
            loadBIOSROM(.nanoPEBROM, from: 0x4000, count: 0x1000, fill: 0xff)
        } else {
            loadBIOSROM(make.dsr ?? .rs232DSR, count: 0x1000, fill: 0xff)
        }
    }

    @inline(__always)
    func advance(cycles: Int) {
        scheduler.advance(by: EmuTime(cycles) * Self.cyclesToNanoseconds)
    }

    // MARK: CRU

    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        let bit = Int(cruAddress & 0x7f)
        if (isNanoPEB && bit & 0x60 != 0x20) { return bit == 0 ? latch & 0x01 != 0 : nil }
        if (make == .corcomp && (8..<0x20).contains(bit)) { return bit == 22 ? pollPIOHandshake() : nil }
        if (make == .myarc && bit < 0x20) { return bit == 0 ? pollPIOHandshake() : nil }
        switch bit & 0x60 {
        case 0x00:
            switch bit & 7 {
            case 1: return pioDirectionIn
            case 2: return pollPIOHandshake()
            case 3: return false   // PIO spare in: nothing drives it
            case 4: return latch & 0x10 != 0
            case 5: return latch & 0x20 == 0    // CTS line asserted when the latch bit is 0
            case 6: return latch & 0x40 == 0
            case 7: return isLEDOn
            default: return false
            }
        case 0x20: return uarts[0].cruRead(bit)
        case 0x40: return uarts[1].cruRead(bit)
        default: return nil
        }
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        let n = Int(cruAddress & 0x7f)
        if (isNanoPEB && n & 0x60 != 0x20) {
            guard n < 2 else { return }
            latch = bit ? latch | UInt8(1) << n : latch & ~(UInt8(1) << n)
            if (n == 1) { updateInterrupt() }
            return
        }
        if (make == .myarc && (8..<0x20).contains(n)) { return }
        if (make == .corcomp && (8..<0x20).contains(n)) {
            guard n < 16 else { return }
            let mask = UInt8(0x80) >> (n - 8)
            pioOutBuffer = bit ? pioOutBuffer | mask : pioOutBuffer & ~mask
            return
        }
        switch n & 0x60 {
        case 0x20, 0x40:
            let i = n & 0x40 == 0 ? 0 : 1
            // A reset (bit 31) drops RBR: a byte delivered before the program opened the port goes
            // back in the queue, as the queue's perfect flow control promises
            if (n & 0x1f == 31), uarts[i].RBRL { ports[i].unreadInputByte(uarts[i].RBR) }
            uarts[i].cruWrite(n, bit)
        case 0x00: writeLatch(n & 7, bit)
        // >60-7F (R12 + >C0, the single-step board's >13C0 on card 1): MAME sends them to the
        // latch too; ignored so the board doesn't strobe the PIO
        default: break
        }
    }

    private func writeLatch(_ q: Int, _ value: Bool) {
        let old = latch
        if (value) { latch |= UInt8(1) << q } else { latch &= ~(UInt8(1) << q) }
        guard latch != old else { return }
        if (make == .myarc) {
            if (q == 1) { pioHandshakeOutChanged() }
            return
        }
        switch q {
        // Back to output after reading: the line's idle state is low again
        case 1: if (!pioDirectionIn && pioHandshakeOut) { pioHandshakeIn = false }
        case 2: pioHandshakeOutChanged()
        case 5, 6: sendLineSettings(q - 5)
        default: break
        }
    }

    override func cruBitName(_ bit: Int) -> String? {
        if (isNanoPEB && !(0x20...0x3f).contains(bit)) {
            return bit == 0 ? "card select (ROM at >4000)" : bit == 1 ? "interrupt enable" : nil
        }
        if (make == .myarc && bit < 0x20) {
            return bit < 4 ? ["card select (ROM at >4000, PIO at >5A00; in: PIO handshake in)", "PIO handshake out",
                              "PIO direction in", "LED (0 = on)"][bit] : nil
        }
        switch bit {
        case 0: return "card select (ROM at >4000, PIO at >5000)"
        case 1: return "PIO direction in"
        case 2: return make == .corcomp ? "PIO handshake out" : "PIO handshake out (in: handshake in)"
        case 8...15 where make == .corcomp: return "PIO data bit \(15 - bit) out"
        case 22 where make == .corcomp: return "PIO handshake in"
        case 3: return "PIO spare"
        case 4: return "flag 0"
        case 5: return "CTS out, \(ports[0].name) (0 = asserted)"
        case 6: return "CTS out, \(ports[1].name) (0 = asserted)"
        case 7: return "LED"
        case 0x20...0x3f: return "\(ports[0].name) 9902 " + Self.uartBitName(bit - 0x20)
        case 0x40...0x5f: return "\(ports[1].name) 9902 " + Self.uartBitName(bit - 0x40)
        default: return nil
        }
    }

    private static func uartBitName(_ b: Int) -> String {
        let names: [Int: String] = [
            0: "RBR0/XBR0", 7: "RBR7/XBR7 (write: transmit)", 9: "RCVERR", 10: "RPER / RDV8", 11: "ROVER / LXDR",
            12: "RFER / LRDR", 13: "LDIR", 14: "LDCTRL", 15: "RIN / TSTMD", 16: "RBINT / RTSON", 17: "XBINT / BRKON",
            18: "RIENB", 19: "TIMINT / XBIENB", 20: "DSCINT / TIMENB", 21: "RBRL / DSCENB", 22: "XBRE", 23: "XSRE",
            24: "TIMERR", 25: "TIMELP", 26: "RTS", 27: "DSR", 28: "CTS", 29: "DSCH", 30: "FLAG", 31: "INT / RESET"]
        return names[b] ?? "bit \(b)"
    }

    // MARK: Memory

    override func getByte(_ address: UInt16) -> UInt8 {
        if (address & 0x1000 == 0) { return bytes[Int(address & 0x0fff)] }
        return isNanoPEB ? 0 : pioDirectionIn ? pioInBuffer : pioOutBuffer
    }

    override func peekWord(_ address: UInt16) -> UInt16 {
        let a = address & 0x1ffe
        return UInt16(getByte(a)) << 8 | UInt16(getByte(a + 1))
    }

    override func getWord(_ address: UInt16) -> UInt16 { peekWord(address) }

    override func setWord(_ address: UInt16, _ value: UInt16) {
        // Only the even byte reaches the latch (MAME: (offset & 0x1001) == 0x1000)
        if (isWritable(address)) { pioOutBuffer = UInt8(value >> 8) }
    }

    /// The Geneve writes bytes
    override func setByte(_ address: UInt16, _ value: UInt8) {
        if (address & 1 == 0) { setWord(address, UInt16(value) << 8) }
    }

    override func isWritable(_ address: UInt16) -> Bool { address & 0x1000 != 0 && !isNanoPEB && make != .corcomp }

    override func heatOffset(_ address: UInt16) -> Int? {
        address & 0x1000 == 0 ? Int(address & 0x0fff) : nil
    }

    override var dsrImageSize: Int { 0x1000 }
    override var dsrImagePageSize: Int { 0x1000 }

    // MARK: PIO

    /// MAME's pio_handshake_out_w. Output: the falling edge strobes the byte out; input: it asks for
    /// the next byte.
    private func pioHandshakeOutChanged() {
        let pio = ports[2]
        if (!pioDirectionIn) {
            guard pio.isConnected else { return }
            if (!pioHandshakeOut) {
                pio.transmit(pioOutBuffer)
                pioHandshakeIn = true
            } else {
                pioHandshakeIn = false
            }
        } else {
            if (!pioHandshakeOut) {
                takePIOInput()
            } else {
                pioHandshakeIn = true
            }
        }
    }

    /// Answers the TI's request with the next byte; without one the line stays high and the TI waits.
    private func takePIOInput() {
        guard let byte = ports[2].takeInputByte() else { return }
        pioInBuffer = byte
        pioHandshakeIn = false
    }

    /// The CPU reads handshake in. Before the DSR turns the port to input it waits for a high line (the
    /// other end has a byte), but before sending it waits for a low one. With the port idle and input
    /// waiting, polls alternate, so a program can do either.
    private func pollPIOHandshake() -> Bool {
        // Myarc's port idles with the direction in, and its DSR sends without an answer, so with nothing
        // connected the line stays high (busy)
        let isIdle = pioHandshakeOut && (make == .myarc || !pioDirectionIn)
        if (isIdle) {
            pioHandshakeIn = make == .myarc && !ports[2].isConnected && ports[2].pendingInputCount == 0
                || !pioHandshakeIn && ports[2].pendingInputCount > 0
        } else if (pioDirectionIn && !pioHandshakeOut && pioHandshakeIn) {
            takePIOInput()
        }
        return pioHandshakeIn
    }

    // MARK: Serial

    /// One character time at the 9902's receive rate, or 1 ms until it has one: how often a
    /// waiting byte may go to the chip.
    private func receivePeriod(_ i: Int) -> EmuTime {
        let t = uarts[i].characterTime
        return t > 0 ? t : .msec(1)
    }

    /// Delivers the next byte once the receive buffer is empty, one character time after the
    /// last. shortcut: MAME delivers regardless and overruns; holding the byte until the TI
    /// has read RBR acts like perfect flow control, so files and pipes don't lose bytes.
    private func receiveTick(_ i: Int) {
        let port = ports[i]
        let ready = port.remoteReady
        if (ready != lastRemoteReady[i]) {
            lastRemoteReady[i] = ready
            uarts[i].receiveCTS(ready)
            uarts[i].receiveDSR(ready)
        }
        let uart = uarts[i]
        if (!uart.RBRL && uart.receiveBaud > 0), let byte = port.takeInputByte() {
            uart.receiveData(byte)
        }
    }

    private func sendLineSettings(_ i: Int) {
        let u = uarts[i]
        ports[i].setLineSettings(SerialLineSettings(baud: u.receiveBaud, dataBits: u.dataBits, parity: u.parity,
                                                    stopBits: u.stopBits, rts: u.RTSout, isBreak: u.BRKout,
                                                    ctsOut: make == .myarc || latch & (i == 0 ? 0x20 : 0x40) == 0))
    }

    func uartInterrupt(_ uart: TMS9902, asserted: Bool) {
        updateInterrupt()
    }

    private func updateInterrupt() {
        // An unfitted card never drives INTA (and MemoryBus may still be building it)
        guard isEnabled else { return }
        TMS9901CRU.shared.setPeripheralInterrupt(cardIndex == 0 ? .rs232Card1 : .rs232Card2, asserted: isInterruptAsserted)
    }

    func uartTransmit(_ uart: TMS9902, _ byte: UInt8) {
        ports[uart === uarts[0] ? 0 : 1].transmit(byte)
    }

    func uartLinesChanged(_ uart: TMS9902) {
        let i = uart === uarts[0] ? 0 : 1
        sendLineSettings(i)
        receiveTimers[i].adjust(receivePeriod(i), period: receivePeriod(i))
    }

    var isInterruptAsserted: Bool { isEnabled && (!isNanoPEB || latch & 0x02 != 0) && uarts.contains { $0.INT } }

    // MARK: Reset

    override func resetCard() {
        latch = 0
        pioHandshakeIn = false
        for (i, uart) in uarts.enumerated() {
            uart.deviceReset()
            // Both DTRs are pulled up
            lastRemoteReady[i] = true
            uart.receiveCTS(true)
            uart.receiveDSR(true)
            receiveTimers[i].adjust(receivePeriod(i), period: receivePeriod(i))
        }
        if (isEnabled) {
            TMS9901CRU.shared.setPeripheralInterrupt(cardIndex == 0 ? .rs232Card1 : .rs232Card2, asserted: false)
        }
    }

    override func disable() {
        // Not at init (isEnabled = false): the 9901 singleton needs MemoryBus, which is building us
        guard !uarts.isEmpty, uarts.contains(where: \.INT) else { return }
        TMS9901CRU.shared.setPeripheralInterrupt(cardIndex == 0 ? .rs232Card1 : .rs232Card2, asserted: false)
    }

    // MARK: Saved state

    struct SavedState: Codable {
        var now: EmuTime
        var latch: UInt8
        var pioInBuffer: UInt8
        var pioOutBuffer: UInt8
        var pioHandshakeIn: Bool
        var uarts: [TMS9902.SavedState]
        var receiveTimers: [EmulatedTimerState]
    }

    var savedState: SavedState {
        SavedState(now: scheduler.now, latch: latch, pioInBuffer: pioInBuffer, pioOutBuffer: pioOutBuffer,
                   pioHandshakeIn: pioHandshakeIn, uarts: uarts.map(\.savedState), receiveTimers: receiveTimers.map(\.savedState))
    }

    func restore(_ s: SavedState) {
        scheduler.restoreNow(s.now)
        latch = s.latch
        pioInBuffer = s.pioInBuffer
        pioOutBuffer = s.pioOutBuffer
        pioHandshakeIn = s.pioHandshakeIn
        for (uart, state) in zip(uarts, s.uarts) { uart.restore(state) }
        for (timer, state) in zip(receiveTimers, s.receiveTimers) { timer.restore(state) }
        for i in 0..<2 {
            lastRemoteReady[i] = uarts[i].CTSin
            sendLineSettings(i)
        }
    }
}

//
//  TMS9902.swift
//  TiMac
//
//  The TMS9902 Asynchronous Communication Controller, ported from MAME's
//  src/devices/machine/tms9902.cpp (BSD-3-Clause, copyright Michael Zapf).
//

import Foundation

/// The chip's links to its card: the card owns the timers' clock and the serial line.
protocol TMS9902Host: AnyObject {
    /// INT* changed (true = asserted).
    func uartInterrupt(_ uart: TMS9902, asserted: Bool)
    /// A character left the transmit shift register (masked to the data bits).
    func uartTransmit(_ uart: TMS9902, _ byte: UInt8)
    /// RTS, BRK or the line format changed.
    func uartLinesChanged(_ uart: TMS9902)
}

/// One TMS9902 in emulated time. As in MAME, whole characters move at once; each takes 10 bit
/// times at the programmed rate. Runs on the CPU thread (the card's scheduler).
final class TMS9902 {
    weak var host: TMS9902Host?
    /// The card clocks the chips at 3 MHz.
    let clockRate: Double

    private var decrementerTimer: EmulatedTimer! = nil
    private var sendTimer: EmulatedTimer! = nil

    // Registers and flags, MAME's names
    private(set) var RCL: UInt8 = 0
    private(set) var STOPB: UInt8 = 0
    private(set) var CLK4M = false
    private(set) var ODDP = false
    private(set) var PENB = false
    private(set) var TMR: UInt8 = 0
    private(set) var RDR: UInt16 = 0
    private(set) var RDV8 = false
    private(set) var XDR: UInt16 = 0
    private(set) var XDV8 = false
    private(set) var RBR: UInt8 = 0
    private(set) var XBR: UInt8 = 0
    private(set) var XSR: UInt8 = 0

    private(set) var LDCTRL = true
    private(set) var LDIR = true
    private(set) var LRDR = true
    private(set) var LXDR = true
    private(set) var TSTMD = false
    private(set) var RTSON = false
    private(set) var BRKON = false
    private(set) var BRKout = false
    private(set) var RTSout = false
    private(set) var CTSin = true
    private(set) var DSRin = false
    private(set) var DSCH = false
    private(set) var DSCENB = false
    private(set) var RIENB = false
    private(set) var XBIENB = false
    private(set) var TIMENB = false
    private(set) var TIMELP = false
    private(set) var TIMERR = false
    private(set) var XBRE = true
    private(set) var XSRE = true
    private(set) var RBRL = false
    private(set) var RFER = false
    private(set) var RPER = false
    private(set) var ROVER = false
    private(set) var INT = false

    init(scheduler: EmulatedScheduler, clockRate: Double = 3_000_000) {
        self.clockRate = clockRate
        decrementerTimer = scheduler.makeTimer { [unowned self] in decrementerExpired() }
        sendTimer = scheduler.makeTimer { [unowned self] in sendTick() }
    }

    // MARK: Derived values

    private var internalClock: Double { clockRate / (CLK4M ? 4 : 3) }

    /// Bits per second; 0 until a rate is loaded.
    var receiveBaud: Double { RDR == 0 ? 0 : internalClock / (2 * (RDV8 ? 8 : 1) * Double(RDR)) }
    var transmitBaud: Double { XDR == 0 ? 0 : internalClock / (2 * (XDV8 ? 8 : 1) * Double(XDR)) }
    /// 5-8
    var dataBits: Int { 5 + Int(RCL & 3) }
    /// "N", "E" or "O"
    var parity: String { !PENB ? "N" : (ODDP ? "O" : "E") }
    /// STOPB: 0 = 1.5 bits, 1 = 2, 2 and 3 = 1
    var stopBits: String { STOPB == 0 ? "1.5" : (STOPB == 1 ? "2" : "1") }
    /// One character in nanoseconds (MAME's 10 bits) at the receive rate; 0 when no rate.
    var characterTime: EmuTime { receiveBaud > 0 ? .seconds(10 / receiveBaud) : 0 }

    // MARK: Interrupts

    private func fieldInterrupts() {
        let newInt = (DSCH && DSCENB) || (RBRL && RIENB) || (XBRE && XBIENB) || (TIMELP && TIMENB)
        if (newInt != INT) {
            INT = newInt
            host?.uartInterrupt(self, asserted: INT)
        }
    }

    // MARK: Lines in

    /// CTS* from the card (true = asserted).
    func receiveCTS(_ asserted: Bool) {
        let previous = CTSin
        CTSin = asserted
        if (CTSin != previous) {
            DSCH = true
            fieldInterrupts()
            if (asserted && RTSout) {
                if (XBRE) {
                    if (BRKON) { sendBreak(true) }
                } else if (XSRE && !BRKout) {
                    initiateTransmit()
                }
            }
        } else {
            DSCH = false
        }
    }

    func receiveDSR(_ asserted: Bool) {
        let previous = DSRin
        DSRin = asserted
        if (DSRin != previous) {
            DSCH = true
            fieldInterrupts()
        } else {
            DSCH = false
        }
    }

    /// A whole received character.
    func receiveData(_ byte: UInt8) {
        RBR = byte
        RFER = false
        RPER = false
        if (!RBRL) {
            RBRL = true
            ROVER = false
            fieldInterrupts()
        } else {
            ROVER = true
        }
    }

    // MARK: Timers

    private func decrementerExpired() {
        TIMERR = TIMELP
        TIMELP = true
        fieldInterrupts()
    }

    private func sendTick() {
        XSRE = true
        if (!XBRE && CTSin) {
            initiateTransmit()
        }
    }

    private func reloadIntervalTimer() {
        if (TMR != 0) {
            let rate = EmuTime.seconds(Double(TMR) / (internalClock / 64))
            decrementerTimer.adjust(rate, period: rate)
        } else {
            decrementerTimer.reset()
        }
    }

    private func sendBreak(_ state: Bool) {
        if (state != BRKout) {
            BRKout = state
            host?.uartLinesChanged(self)
        }
    }

    private func setRTS(_ asserted: Bool) {
        if (asserted != RTSout) {
            RTSout = asserted
            host?.uartLinesChanged(self)
        }
    }

    private func initiateTransmit() {
        if (BRKON && CTSin) {
            sendBreak(true)
        } else if (!RTSON && (!CTSin || (XBRE && !BRKout))) {
            setRTS(false)
        } else {
            XSR = XBR
            XSRE = false
            XBRE = true
            fieldInterrupts()
            host?.uartTransmit(self, XSR & (0xff >> (3 - RCL)))
            // MAME times the send at the receive rate; keep it, but fall back to the transmit rate
            let baud = receiveBaud > 0 ? receiveBaud : transmitBaud
            sendTimer.adjust(baud > 0 ? .seconds(10 / baud) : 0)
        }
    }

    // MARK: CRU

    /// Bits 0-31 of the chip.
    func cruRead(_ offset: Int) -> Bool {
        switch offset & 31 {
        case 31: return INT
        case 30: return LDCTRL || LDIR || LRDR || LXDR || BRKON
        case 29: return DSCH
        case 28: return CTSin
        case 27: return DSRin
        case 26: return RTSout
        case 25: return TIMELP
        case 24: return TIMERR
        case 23: return XSRE
        case 22: return XBRE
        case 21: return RBRL
        case 20: return DSCH && DSCENB
        case 19: return TIMELP && TIMENB
        case 17: return XBRE && XBIENB
        case 16: return RBRL && RIENB
        // 13-15 (RFBD, RSBD, RIN) read 0, as in MAME
        case 12: return RFER
        case 11: return ROVER
        case 10: return RPER
        case 9: return RPER || RFER || ROVER
        case 0...7: return (RBR >> UInt8(offset & 7)) & 1 != 0
        default: return false
        }
    }

    private static func set<T: FixedWidthInteger>(_ reg: inout T, _ mask: T, _ on: Bool) {
        if (on) { reg |= mask } else { reg &= ~mask }
    }

    func cruWrite(_ offset: Int, _ data: Bool) {
        let offset = offset & 31
        if (offset <= 10) {
            if (LDCTRL) {
                switch offset {
                case 0: Self.set(&RCL, 0x01, data)
                case 1: Self.set(&RCL, 0x02, data); host?.uartLinesChanged(self)
                case 3: CLK4M = data
                case 4: ODDP = data
                case 5: PENB = data; host?.uartLinesChanged(self)
                case 6: Self.set(&STOPB, 0x01, data)
                case 7:
                    Self.set(&STOPB, 0x02, data)
                    LDCTRL = false
                    host?.uartLinesChanged(self)
                default: break
                }
            } else if (LDIR) {
                if (offset <= 7) {
                    Self.set(&TMR, UInt8(1) << UInt8(offset), data)
                    if (offset == 7) {
                        reloadIntervalTimer()
                        LDIR = false
                    }
                }
            } else if (LRDR || LXDR) {
                if (LRDR) {
                    if (offset < 10) {
                        Self.set(&RDR, UInt16(1) << UInt16(offset), data)
                    } else {
                        RDV8 = data
                        LRDR = false
                        host?.uartLinesChanged(self)
                    }
                }
                if (LXDR) {
                    if (offset < 10) {
                        Self.set(&XDR, UInt16(1) << UInt16(offset), data)
                    } else {
                        // Not terminated by bit 10; only by clearing bit 11
                        XDV8 = data
                        host?.uartLinesChanged(self)
                    }
                }
            } else if (offset <= 7) {
                Self.set(&XBR, UInt8(1) << UInt8(offset), data)
                if (offset == 7) {
                    XBRE = false
                    if (XSRE && RTSout && CTSin && !BRKout) {
                        initiateTransmit()
                    }
                }
            }
            return
        }
        switch offset {
        case 11: LXDR = data
        case 12: LRDR = data
        case 13:
            LDIR = data
            if (!data) { reloadIntervalTimer() }
        case 14: LDCTRL = data
        case 15: TSTMD = data    // test mode not emulated
        case 16:
            if (data) {
                RTSON = true
                setRTS(true)
                if (CTSin) {
                    if (XSRE && !XBRE && !BRKout) {
                        initiateTransmit()
                    } else if (BRKON) {
                        sendBreak(true)
                    }
                }
            } else {
                RTSON = false
                if (XBRE && XSRE && !BRKout) {
                    setRTS(false)
                }
            }
        case 17:
            BRKON = data
            if (BRKout && !data) {
                BRKout = false
                host?.uartLinesChanged(self)
                if (!XBRE && CTSin) {
                    initiateTransmit()
                } else if (!RTSON) {
                    setRTS(false)
                }
            } else if (XBRE && XSRE && RTSout && CTSin) {
                sendBreak(data)
            }
        case 18:
            // Writing RIENB is the only way to clear RBRL
            RIENB = data
            RBRL = false
            fieldInterrupts()
        case 19:
            XBIENB = data
            fieldInterrupts()
        case 20:
            TIMENB = data
            TIMELP = false
            TIMERR = false
            fieldInterrupts()
        case 21:
            DSCENB = data
            DSCH = false
            fieldInterrupts()
        case 31:
            resetUART()
        default:
            break
        }
    }

    // MARK: Reset

    func resetUART() {
        DSCENB = false
        TIMENB = false
        XBIENB = false
        RIENB = false
        XBRE = true
        XSRE = true
        RBRL = false
        RTSON = false
        setRTS(false)
        LDCTRL = true
        LDIR = true
        LRDR = true
        LXDR = true
        BRKON = false
        BRKout = false
        DSCH = false
        TIMELP = false
        TMR = 0
        STOPB = 0
        RCL = 0
        XDR = 0
        RDR = 0
        RBR = 0
        XBR = 0
        XSR = 0
        decrementerTimer.reset()
        sendTimer.reset()
        // Force the INT line update, as MAME
        INT = true
        fieldInterrupts()
        host?.uartLinesChanged(self)
    }

    /// Power-up / console reset (MAME device_reset): CTS is pulled up.
    func deviceReset() {
        CTSin = true
        resetUART()
    }

    // MARK: Saved state

    struct SavedState: Codable {
        var regs: [UInt16]
        var flags: [Bool]
        var decrementerTimer: EmulatedTimerState
        var sendTimer: EmulatedTimerState
    }

    var savedState: SavedState {
        SavedState(regs: [UInt16(RCL), UInt16(STOPB), UInt16(TMR), RDR, XDR, UInt16(RBR), UInt16(XBR), UInt16(XSR)],
                   flags: [CLK4M, ODDP, PENB, RDV8, XDV8, LDCTRL, LDIR, LRDR, LXDR, TSTMD, RTSON, BRKON, BRKout,
                           RTSout, CTSin, DSRin, DSCH, DSCENB, RIENB, XBIENB, TIMENB, TIMELP, TIMERR, XBRE, XSRE,
                           RBRL, RFER, RPER, ROVER, INT],
                   decrementerTimer: decrementerTimer.savedState, sendTimer: sendTimer.savedState)
    }

    func restore(_ s: SavedState) {
        guard s.regs.count == 8, s.flags.count == 30 else { return }
        RCL = UInt8(s.regs[0]); STOPB = UInt8(s.regs[1]); TMR = UInt8(s.regs[2]); RDR = s.regs[3]; XDR = s.regs[4]
        RBR = UInt8(s.regs[5]); XBR = UInt8(s.regs[6]); XSR = UInt8(s.regs[7])
        var f = s.flags.makeIterator()
        CLK4M = f.next()!; ODDP = f.next()!; PENB = f.next()!; RDV8 = f.next()!; XDV8 = f.next()!
        LDCTRL = f.next()!; LDIR = f.next()!; LRDR = f.next()!; LXDR = f.next()!; TSTMD = f.next()!
        RTSON = f.next()!; BRKON = f.next()!; BRKout = f.next()!; RTSout = f.next()!; CTSin = f.next()!
        DSRin = f.next()!; DSCH = f.next()!; DSCENB = f.next()!; RIENB = f.next()!; XBIENB = f.next()!
        TIMENB = f.next()!; TIMELP = f.next()!; TIMERR = f.next()!; XBRE = f.next()!; XSRE = f.next()!
        RBRL = f.next()!; RFER = f.next()!; RPER = f.next()!; ROVER = f.next()!; INT = f.next()!
        decrementerTimer.restore(s.decrementerTimer)
        sendTimer.restore(s.sendTimer)
    }
}

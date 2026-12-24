//
//  NCR5380.swift
//  TiMac
//
//  The NCR 53C80 SCSI controller, as an initiator, with the bus and its targets. The registers and
//  interrupts follow MAME's src/devices/machine/ncr5380.cpp (BSD-3-Clause, copyright Patrick
//  Mackinlay). Targets answer each edge at once, so there are no bus delays to schedule. Target
//  mode, reselection and parity errors aren't emulated.
//

import Foundation

final class NCR5380 {
    // Initiator command register
    static let icmdRST: UInt8 = 0x80, icmdAIP: UInt8 = 0x40, icmdLA: UInt8 = 0x20, icmdACK: UInt8 = 0x10
    static let icmdBSY: UInt8 = 0x08, icmdSEL: UInt8 = 0x04, icmdATN: UInt8 = 0x02, icmdDBUS: UInt8 = 0x01
    private static let icmdWritable: UInt8 = 0x9f
    // Mode register
    static let modeBlock: UInt8 = 0x80, modeEOPIRQ: UInt8 = 0x08, modeBSYIRQ: UInt8 = 0x04, modeDMA: UInt8 = 0x02, modeARB: UInt8 = 0x01
    // Bus and status register
    static let basEndOfDMA: UInt8 = 0x80, basDRQ: UInt8 = 0x40, basIRQ: UInt8 = 0x10, basPhaseMatch: UInt8 = 0x08
    static let basBusyError: UInt8 = 0x04, basATN: UInt8 = 0x02, basACK: UInt8 = 0x01
    /// Target command register: last byte sent
    private static let tcmdLBS: UInt8 = 0x80

    /// The phase, numbered as the MSG, C/D and I/O lines (and the target command register) have it
    enum Phase: UInt8, Codable {
        case dataOut = 0, dataIn = 1, command = 2, status = 3, messageOut = 6, messageIn = 7
        var isIn: Bool { rawValue & 1 != 0 }
        var name: String {
            switch self {
            case .dataOut: return "data out"
            case .dataIn: return "data in"
            case .command: return "command"
            case .status: return "status"
            case .messageOut: return "message out"
            case .messageIn: return "message in"
            }
        }
    }

    enum DMA: String, Codable { case idle, send, receive }

    /// Everything a saved state needs
    struct State: Codable {
        var odata: UInt8 = 0
        var idata: UInt8 = 0
        var icmd: UInt8 = 0
        var mode: UInt8 = 0
        var tcmd: UInt8 = 0
        var selectEnable: UInt8 = 0
        /// End of DMA and busy error; the other bits are read from the lines
        var bas: UInt8 = 0
        var irq = false
        var drq = false
        var dma = DMA.idle

        // The bus, as the selected target drives it
        var target: Int?
        var phase = Phase.command
        var req = false
        /// Selected, but the initiator still holds SEL: no phase yet
        var isSelecting = false
        var lun = 0
        var cdb: [UInt8] = []
        var message: UInt8 = 0
        var transfer = SCSITransfer()
    }
    private(set) var state = State()

    /// ID 0-7 (7 is the card's)
    var devices = [SCSIDevice?](repeating: nil, count: 8)
    /// IRQ or DRQ changed
    var onLineChange: (() -> Void)?

    var irq: Bool { state.irq }
    var drq: Bool { state.drq }
    var isBusy: Bool { state.target != nil }
    private var device: SCSIDevice? { state.target.flatMap { devices[$0] } }

    // MARK: Lines

    private func setIRQ(_ on: Bool) {
        guard state.irq != on else { return }
        state.irq = on
        onLineChange?()
    }

    private func setDRQ(_ on: Bool) {
        guard state.drq != on else { return }
        state.drq = on
        onLineChange?()
    }

    private var isPhaseMatched: Bool { (isBusy ? state.phase.rawValue : 0) == state.tcmd & 7 }

    /// The byte the target puts on the bus
    private var targetByte: UInt8 {
        switch state.phase {
        case .dataIn: return state.transfer.position < state.transfer.buffer.count ? state.transfer.buffer[state.transfer.position] : 0
        case .status: return state.transfer.status
        default: return 0       // message in: COMMAND COMPLETE
        }
    }

    private var busData: UInt8 {
        if isBusy && !state.isSelecting && state.phase.isIn { return targetByte }
        let drives = state.icmd & Self.icmdDBUS != 0 || state.icmd & Self.icmdAIP != 0
        return drives ? state.odata : 0
    }

    // MARK: Registers

    func read(_ reg: Int) -> UInt8 {
        switch reg & 7 {
        case 0: return busData
        case 1: return state.icmd
        case 2: return state.mode
        case 3: return state.tcmd
        case 6: return state.idata
        case 7:
            state.bas &= ~Self.basBusyError
            setIRQ(false)
            return 0
        default: return peek(reg)
        }
    }

    /// Without side effects
    func peek(_ reg: Int) -> UInt8 {
        switch reg & 7 {
        case 0: return busData
        case 1: return state.icmd
        case 2: return state.mode
        case 3: return state.tcmd
        case 4:
            var value: UInt8 = 0
            if state.icmd & Self.icmdRST != 0 { value |= 0x80 }
            if isBusy || state.icmd & (Self.icmdBSY | Self.icmdAIP) != 0 { value |= 0x40 }
            if state.req { value |= 0x20 }
            if isBusy && !state.isSelecting { value |= state.phase.rawValue << 2 }
            if state.icmd & Self.icmdSEL != 0 { value |= 0x02 }
            return value
        case 5:
            var value = state.bas
            if state.drq { value |= Self.basDRQ }
            if state.irq { value |= Self.basIRQ }
            if isPhaseMatched { value |= Self.basPhaseMatch }
            if state.icmd & Self.icmdATN != 0 { value |= Self.basATN }
            if state.icmd & Self.icmdACK != 0 { value |= Self.basACK }
            return value
        case 6: return state.idata
        default: return 0
        }
    }

    func write(_ reg: Int, _ value: UInt8) {
        switch reg & 7 {
        case 0: state.odata = value
        case 1: writeCommand(value)
        case 2: writeMode(value)
        case 3:
            // A phase set while the target already asks is compared at once
            state.tcmd = state.tcmd & Self.tcmdLBS | value & 0x0f
        case 4: state.selectEnable = value
        case 5: startDMA(.send)
        case 7: startDMA(.receive)
        default: break          // target receive
        }
    }

    private func writeCommand(_ value: UInt8) {
        let old = state.icmd
        if value & Self.icmdRST != 0 {
            // The edge resets the chip and every device, and interrupts
            if old & Self.icmdRST == 0 {
                resetChip()
                for device in devices { device?.reset() }
                state.icmd = Self.icmdRST
                setIRQ(true)
            }
            state.icmd = value & Self.icmdWritable
            return
        }
        state.icmd = old & ~Self.icmdWritable | value & Self.icmdWritable

        let selects = value & Self.icmdSEL != 0
        if !isBusy {
            // Selection: SEL on and BSY off with the target's ID on the bus
            if selects && value & Self.icmdBSY == 0 && value & Self.icmdDBUS != 0,
               let id = (0..<7).first(where: { state.odata & (1 << UInt8($0)) != 0 && devices[$0] != nil }) {
                state.target = id
                state.isSelecting = true
                state.lun = 0
                state.cdb = []
                state.transfer = SCSITransfer()
            }
        } else if state.isSelecting && !selects {
            state.isSelecting = false
            request(value & Self.icmdATN != 0 ? .messageOut : .command)
        }
        let ack = value & Self.icmdACK != 0
        if ack != (old & Self.icmdACK != 0) { ackChanged(ack) }
    }

    private func writeMode(_ value: UInt8) {
        let old = state.mode
        state.mode = value
        if value & Self.modeBSYIRQ == 0 { state.bas &= ~Self.basBusyError }
        if old & Self.modeDMA != 0 && value & Self.modeDMA == 0 {
            stopDMA()
            state.bas &= ~Self.basEndOfDMA
            state.tcmd &= ~Self.tcmdLBS
        }
        if (old ^ value) & Self.modeARB != 0 {
            // Alone on the bus, the card wins as soon as it's free
            state.icmd &= ~(Self.icmdAIP | Self.icmdLA)
            if value & Self.modeARB != 0 && !isBusy { state.icmd |= Self.icmdAIP }
        }
    }

    /// The chip's reset; the bus is let go.
    private func resetChip() {
        let irq = state.irq, drq = state.drq
        state = State()
        if irq || drq { onLineChange?() }
    }

    /// The card's RESET line
    func reset() {
        resetChip()
        for device in devices { device?.reset() }
    }

    // MARK: The target's side

    private func request(_ phase: Phase) {
        state.phase = phase
        state.req = true
        if state.mode & Self.modeDMA != 0 { dmaRequest() }
    }

    private func ackChanged(_ ack: Bool) {
        guard isBusy, !state.isSelecting else { return }
        if ack {
            guard state.req else { return }
            state.req = false
            if !state.phase.isIn { targetTakes(state.odata) }
        } else if !state.req {
            targetAdvances()
        }
    }

    /// ACK in an out phase: the target latches the byte.
    private func targetTakes(_ byte: UInt8) {
        switch state.phase {
        case .command: state.cdb.append(byte)
        case .messageOut: state.message = byte
        case .dataOut:
            if state.transfer.position < state.transfer.buffer.count { state.transfer.buffer[state.transfer.position] = byte }
        default: break
        }
    }

    /// ACK let go: the next byte, or the next phase.
    private func targetAdvances() {
        guard let device else { return busFree() }
        switch state.phase {
        case .messageOut:
            if state.message & 0x80 != 0 { state.lun = Int(state.message & 7) }
            if state.message == 0x06 { return busFree() }       // ABORT
            if state.message == 0x0c {                          // BUS DEVICE RESET
                device.reset()
                return busFree()
            }
            request(state.icmd & Self.icmdATN != 0 ? .messageOut : .command)
        case .command:
            guard state.cdb.count >= SCSIDevice.commandLength(state.cdb[0]) else { return request(.command) }
            if state.lun == 0 { state.lun = Int(state.cdb[1] >> 5) }
            state.transfer = device.execute(state.cdb, lun: state.lun)
            switch state.transfer.direction {
            case .none: request(.status)
            case .dataIn: request(.dataIn)
            case .dataOut: request(.dataOut)
            }
        case .dataIn, .dataOut:
            state.transfer.position += 1
            if state.transfer.position < state.transfer.buffer.count { return request(state.phase) }
            let more = state.phase == .dataIn ? device.nextIn(&state.transfer) : device.nextOut(&state.transfer)
            request(more ? state.phase : .status)
        case .status:
            request(.messageIn)
        case .messageIn:
            busFree()
        }
    }

    /// The target lets go of BSY.
    private func busFree() {
        state.target = nil
        state.isSelecting = false
        state.req = false
        state.icmd &= Self.icmdRST | Self.icmdAIP
        if state.mode & Self.modeDMA != 0 {
            state.mode &= ~Self.modeDMA
            state.bas &= ~Self.basEndOfDMA
            stopDMA()
        }
        if state.mode & Self.modeBSYIRQ != 0 {
            state.bas |= Self.basBusyError
            setIRQ(true)
        }
    }

    /// The image was ejected: a transfer with it can't go on.
    func deviceRemoved(_ id: Int) {
        if state.target == id { busFree() }
    }

    // MARK: DMA

    private func startDMA(_ direction: DMA) {
        guard state.mode & Self.modeDMA != 0 else { return }
        state.dma = direction
        if direction == .send { setDRQ(true) }
        if state.req { dmaRequest() }
    }

    private func stopDMA() {
        state.dma = .idle
        setDRQ(false)
        if state.icmd & Self.icmdACK != 0 {
            state.icmd &= ~Self.icmdACK
            ackChanged(false)
        }
    }

    /// REQ in DMA mode: a byte to latch, or the end of the transfer when the phase isn't the expected one.
    private func dmaRequest() {
        guard state.req else { return }
        if !isPhaseMatched {
            // A send has already asked for its next byte, and that request stays (SP-1051 6.7)
            let wasSending = state.dma == .send
            guard state.dma != .idle || state.bas & Self.basEndOfDMA != 0 else { return }
            state.dma = .idle
            if !wasSending { setDRQ(false) }
            setIRQ(true)
        } else if state.dma == .receive && !state.drq {
            state.idata = targetByte
            setDRQ(true)
        }
    }

    /// One DACK read. `eop` is the end-of-process line during it.
    func dmaRead(eop: Bool) -> UInt8 {
        let value = state.idata
        setDRQ(false)
        guard state.dma == .receive else { return value }
        dmaCycle(eop: eop)
        return value
    }

    /// One DACK write.
    func dmaWrite(_ value: UInt8, eop: Bool) {
        setDRQ(false)
        guard state.dma == .send else { return }
        state.odata = value
        dmaCycle(eop: eop)
        if state.dma == .send { setDRQ(true) }
    }

    /// The handshake of one byte: ACK on, REQ off, ACK off, and the target's next REQ.
    private func dmaCycle(eop: Bool) {
        if eop {
            state.bas |= Self.basEndOfDMA
            if state.dma == .send { state.tcmd |= Self.tcmdLBS }
            state.dma = .idle
            if state.mode & Self.modeEOPIRQ != 0 { setIRQ(true) }
        }
        ackChanged(true)
        ackChanged(false)
    }

    /// The registers as the explorer and the MCP tool show them
    var busText: String {
        guard let target = state.target else { return state.icmd & Self.icmdRST != 0 ? "reset" : "free" }
        return "ID \(target) " + (state.isSelecting ? "selected" : state.phase.name) + (state.req ? ", REQ" : "")
    }

    func restore(_ saved: State) {
        state = saved
        // A transfer with a device that isn't there now can't go on, nor one whose numbers don't fit
        let t = state.transfer
        if let target = state.target, !(0..<7).contains(target) || devices[target] == nil || t.position < 0 || t.lba < 0
            || t.blocksLeft < 0 || (t.isBlocks && t.buffer.count != devices[target]!.blockSize) {
            state.target = nil
            state.req = false
            state.isSelecting = false
        }
        onLineChange?()
    }
}

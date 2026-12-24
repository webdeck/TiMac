//
//  UndoLog.swift
//  TiMac
//

import Foundation

/// What each instruction changed, for Step Back. While it's on, the CPU opens a step before each
/// instruction, and whatever the instruction writes first logs what was there; an interrupt taken
/// after an instruction belongs to its step. See docs/ui.md.
///
/// Every call is made with the CPU lock held.
final class UndoLog {
    static let shared = UndoLog()

    enum Kind: UInt8 {
        /// A word of CPU memory, at the address the bus uses, through the SuperAMS mapping of the time
        case memory
        case cartridgeRAM, cartridgePage, cartridgeSlot
        case vram, vdpRegister, vdpStatus, vdpAddress
        case grom, gromStep
        case cruBit, cruOutputs, cruState
        case samsRegister, samsFlags
        case gpl, pcode
    }

    /// What Step Back can't undo
    enum Device: UInt8 {
        // The CPU's side of these is undone, the chip keeps what it was sent
        case none, sound, speech, cassette
        // These can change what memory holds or where it is, so the history ends at them
        case card, cartridge, grom, f18a

        var isBarrier: Bool { rawValue >= Device.card.rawValue }

        var name: String {
            switch self {
            case .none:      return ""
            case .sound:     return "the sound chip"
            case .speech:    return "the speech synthesizer"
            case .cassette:  return "the cassette port"
            case .card:      return "an expansion card"
            case .cartridge: return "the cartridge"
            case .grom:      return "GROM"
            case .f18a:      return "the VDP's F18A or V9938 registers"
            }
        }
    }

    struct Step {
        var pc: UInt16, wp: UInt16, st: UInt16
        var skipsInterruptCheck: Bool
        var device: Device
        /// Counted from when the log was turned on, as `changeCount`
        var firstChange: Int
    }

    struct Change {
        var kind: Kind
        var address: UInt16
        var value: UInt64
    }

    /// A few seconds of a program, in 48 MB
    private static let stepCapacity = 1 << 20
    private static let changeCapacity = 1 << 21

    /// The only thing the emulator reads while the log is off
    private(set) var isOn = false
    private var steps: UnsafeMutablePointer<Step>?
    private var changes: UnsafeMutablePointer<Change>?
    private var stepCount = 0       // the next step's index; the ring holds the last `stepCapacity`
    private var firstStep = 0       // the oldest that can be undone
    private var changeCount = 0
    /// Kinds that log a whole state, already logged by this instruction
    private var logged: UInt32 = 0

    private init() {}

    /// The Geneve's and TI-99/8's CPU, mapper and memory aren't logged, so it stays off there
    func set(isOn: Bool) {
        let isOn = isOn && MemoryBus.shared.board == nil
        guard isOn != self.isOn else { return }
        if (isOn) {
            steps = .allocate(capacity: Self.stepCapacity)
            changes = .allocate(capacity: Self.changeCapacity)
        } else {
            steps?.deallocate()
            changes?.deallocate()
            (steps, changes) = (nil, nil)
        }
        self.isOn = isOn
        clear()
    }

    /// The machine changed in a way that isn't logged: a reset, a saved state, a program loaded
    func clear() {
        (stepCount, firstStep, changeCount, logged) = (0, 0, 0, 0)
    }

    /// The instructions that can be undone, at most: a card's or the like comes before some
    var count: Int { stepCount - firstStep }

    // MARK: Recording

    func begin(pc: UInt16, wp: UInt16, st: UInt16, skipsInterruptCheck: Bool) {
        steps![stepCount & (Self.stepCapacity - 1)] = Step(pc: pc, wp: wp, st: st, skipsInterruptCheck: skipsInterruptCheck,
                                                          device: .none, firstChange: changeCount)
        stepCount += 1
        logged = 0
        firstStep = max(firstStep, stepCount - Self.stepCapacity)
    }

    func add(_ kind: Kind, _ address: UInt16 = 0, _ value: UInt64) {
        guard stepCount > firstStep else { return }     // an edit before the first instruction
        changes![changeCount & (Self.changeCapacity - 1)] = Change(kind: kind, address: address, value: value)
        changeCount += 1
        // Steps whose changes were overwritten are gone
        while firstStep < stepCount, step(firstStep).firstChange < changeCount - Self.changeCapacity {
            firstStep += 1
        }
    }

    /// For a kind whose value is a whole state: whether it's still to be logged for this instruction
    func needs(_ kind: Kind) -> Bool {
        let bit = UInt32(1) << kind.rawValue
        guard (logged & bit) == 0 else { return false }
        logged |= bit
        return true
    }

    func touched(_ device: Device) {
        guard stepCount > firstStep else { return }
        let index = (stepCount - 1) & (Self.stepCapacity - 1)
        if (device.rawValue > steps![index].device.rawValue) {
            steps![index].device = device
        }
    }

    // MARK: Undoing

    private func step(_ index: Int) -> Step { steps![index & (Self.stepCapacity - 1)] }

    /// The last step, unless there is none
    var last: Step? { count > 0 ? step(stepCount - 1) : nil }

    /// Takes the last step off, giving its changes from the last to the first
    func removeLast(_ undo: (Change) -> Void) {
        guard let last = last else { return }
        while (changeCount > last.firstChange) {
            changeCount -= 1
            undo(changes![changeCount & (Self.changeCapacity - 1)])
        }
        stepCount -= 1
    }
}


extension TMS9900CPU {
    /// Undoes up to `count` instructions, while paused. It stops after one that used a chip that can't be
    /// undone, and before one a card or the like had a part in. Returns how many, and why it stopped.
    func stepBack(count: Int = 1) -> (undone: Int, note: String?) {
        guard !isRunning else { return (0, nil) }
        var undone = 0, note: String? = nil
        lock.withLock {
            let log = UndoLog.shared
            // The VDP's address takes port writes to put back, so only the last one is
            var vdpPort: UInt64? = nil
            while undone < count, let step = log.last {
                guard !step.device.isBarrier else {
                    note = "Can't step back past >\(step.pc.hex()): it used \(step.device.name)"
                    break
                }
                log.removeLast { change in
                    if (change.kind == .vdpAddress) {
                        vdpPort = change.value
                    } else {
                        memory.undo(change)
                    }
                }
                undo(to: step)
                undone += 1
                if (step.device != .none) {
                    note = ">\(step.pc.hex()) used \(step.device.name), which keeps what it was sent"
                    break
                }
            }
            if let port = vdpPort { memory.undoVDPAddress(port) }
            if (undone > 0) { decodeAfterUndo() }
        }
        if (undone < count && note == nil) {
            note = UndoLog.shared.isOn ? "No earlier instructions are recorded" : "Step Back recording is off"
        }
        if (undone > 0) {
            // Drawing a frame sets the VDP's flags
            let vdp = VDP.current, status = vdp.statusRegister
            vdp.stepFrame()
            vdp.setStatusRegister(0, status)
        }
        refreshAfterStepBack()
        return (undone, note)
    }
}

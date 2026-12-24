//
//  CRUViewModel.swift
//  TiMac
//
//  The CRU Explorer: the TMS9901, the cards that answer CRU bits, each bit, and a log of
//  CRU instructions. The MCP server's `cru` tool reads the same snapshot.
//

import Foundation

/// One CRU bit as the explorer shows it. `read` is what the CPU reads (live for console bits,
/// the last value read for card bits, nil if never read); `written` is the last value written.
struct CRUCell: Equatable {
    var bit: UInt16         // CRU bit number (R12 / 2)
    var read: Bool?
    var written: Bool
    /// False for a card bit never written since reset (`written` is then the power-on 1)
    var wasWritten = true
    var isWritable: Bool
    var name: String

    var r12: UInt16 { bit << 1 }
}

/// 16 bits, one LDCR word, starting at `r12`.
struct CRUBitRow: Equatable, Identifiable {
    var r12: UInt16
    var label: String
    var cells: [CRUCell]

    var id: UInt16 { r12 }
}

/// Everything the explorer shows except the log, taken under the CPU lock.
struct CRUSnapshot: Equatable {
    var isRunning = false
    var isTimerMode = false
    var clockRegister: UInt16 = 0
    var decrementer: UInt16 = 0
    var clockReadRegister: UInt16 = 0
    var isTimerInterruptPending = false
    var isInterruptRequested = false
    var interruptLines: UInt16 = 0
    var interruptMask: UInt16 = 0
    var keyboardColumn = 0
    /// The Geneve's joystick select, else nil
    var geneveJoystick: Int?
    var tms9995: TMS9995Display?
    var devices: [MemoryBus.CRUDevice] = []
    var rows: [CRUBitRow] = []

    /// The rows by device, in address order: the console, then each card.
    var sections: [(title: String, rows: [CRUBitRow])] {
        var sections: [(title: String, rows: [CRUBitRow])] = []
        for row in rows {
            if sections.last?.rows.first?.label == row.label {
                sections[sections.count - 1].rows.append(row)
            } else {
                sections.append((sectionTitle(row.label), [row]))
            }
        }
        return sections
    }

    /// The device's name, R12 and whether its ROM is mapped in at >4000
    private func sectionTitle(_ label: String) -> String {
        guard let device = devices.first(where: { $0.name == label }) else { return label }
        let mapped = (device.isROMMapped == true) ? ", ROM mapped" : ""
        return "\(device.name): R12 >\((device.cruBase << 1).hex())\(mapped)"
    }

    /// Console bit 0-31
    func consoleCell(_ bit: Int) -> CRUCell {
        rows[bit / 16].cells[bit % 16]
    }

    private static func cardBitName(_ device: MemoryBus.CRUDevice, _ bit: UInt16) -> String {
        let offset = Int(bit - device.cruBase)
        let meaning = (offset < device.bitNames.count) ? device.bitNames[offset] : ""
        return "\(device.name) bit \(offset)" + (meaning.isEmpty ? "" : ": \(meaning)")
    }

    static func take() -> CRUSnapshot {
        let cpu = TMS9900CPU.shared
        let cru = cpu.cru
        var snapshot = CRUSnapshot()
        cpu.lock.withLock {
            snapshot.isRunning = cpu.isRunning
            snapshot.isTimerMode = cru.isTimerMode
            snapshot.clockRegister = cru.clockRegister
            snapshot.decrementer = cru.decrementer
            snapshot.clockReadRegister = cru.clockReadRegister
            snapshot.isTimerInterruptPending = cru.isTimerInterruptPending
            snapshot.isInterruptRequested = cru.isInterruptRequested
            snapshot.interruptLines = cru.interruptLineBits
            snapshot.interruptMask = cru.interruptMask
            snapshot.keyboardColumn = cpu.memory.ti998?.keyboardColumn ?? cru.keyboardColumn()
            snapshot.geneveJoystick = cpu.memory.geneve?.joystick
            snapshot.tms9995 = cpu.tms9995.map(TMS9995Display.init)
            snapshot.devices = cpu.memory.installedCRUDevices

            for base in stride(from: UInt16(0), to: 32, by: 16) {
                let cells = (base..<base + 16).map { bit in
                    CRUCell(bit: bit, read: cru.peekBit(bit), written: cru.cruBits.getByte(bit) != 0,
                            isWritable: TMS9901CRU.isConsoleBitWritable(bit), name: TMS9901CRU.consoleBitName(bit))
                }
                snapshot.rows.append(CRUBitRow(r12: base << 1, label: "Console", cells: cells))
            }
            for device in snapshot.devices {
                for base in stride(from: device.cruBase, to: device.cruBase + device.bitCount, by: 16) {
                    let cells = (base..<base + 16).map { bit in
                        if let chip = cpu.tms9995, device.name == MemoryBus.CRUDevice.tms9995Name {
                            // On the chip, so live. INT1's, INT4's and the decrementer's can't be written
                            let flag = Int(bit - base)
                            return CRUCell(bit: bit, read: chip.flag(flag), written: chip.flag(flag), isWritable: !(2...4).contains(flag),
                                           name: Self.cardBitName(device, bit))
                        }
                        let read = cru.lastRead[Int(bit)]
                        return CRUCell(bit: bit, read: (read == TMS9901CRU.neverRead) ? nil : (read != 0),
                                       written: cru.cruBits.getByte(bit) != 0, wasWritten: cru.wasWritten[Int(bit)],
                                       isWritable: true, name: Self.cardBitName(device, bit))
                    }
                    snapshot.rows.append(CRUBitRow(r12: base << 1, label: device.name, cells: cells))
                }
            }
        }
        return snapshot
    }
}


enum CRUTab: String, CaseIterable, Identifiable {
    case tms9901 = "9901"
    case bits = "Bits"
    case log = "Log"

    var id: String { rawValue }
}


@MainActor
@Observable
final class CRUViewModel: RefreshableViewModel {
    private(set) var snapshot = CRUSnapshot()
    var selectedTab: CRUTab = .tms9901 {
        didSet { refresh() }
    }

    // The log
    private(set) var isRecording = false
    private(set) var logEntries: [CRULog.Entry] = []
    private(set) var logTotal = 0
    var hideConsole = false
    var fromR12: UInt16 = 0x0000
    var toR12: UInt16 = 0x1ffe

    /// Flips a bit through the CRU write path; does nothing while running.
    func toggle(_ cell: CRUCell) {
        TMS9900CPU.shared.writeCRUBitIfPaused(cell.bit, !cell.written)
        refresh()
    }

    func startRecording() {
        CRULog.shared.start(hideConsole: hideConsole, fromR12: fromR12, toR12: toR12)
        refresh()
    }

    func stopRecording() {
        CRULog.shared.stop()
        refresh()
    }

    func clearLog() {
        CRULog.shared.clear()
        refresh()
    }

    func refresh() {
        let log = CRULog.shared
        update(\.isRecording, to: log.isRecording)
        if log.isRecording {
            let filter = log.filter
            update(\.hideConsole, to: filter.hideConsole)
            update(\.fromR12, to: filter.fromR12)
            update(\.toR12, to: filter.toR12)
        }
        if (selectedTab == .log) {
            // Copy the entries only when there are new ones
            let total = log.total
            if (total != logTotal) || (total == 0 && !logEntries.isEmpty) {
                let (entries, newTotal) = log.snapshot()
                update(\.logEntries, to: entries)
                update(\.logTotal, to: newTotal)
            }
            update(\.snapshot.isRunning, to: TMS9900CPU.shared.isRunning)
        } else {
            update(\.snapshot, to: CRUSnapshot.take())
        }
    }
}

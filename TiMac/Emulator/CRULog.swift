//
//  CRULog.swift
//  TiMac
//
//  The CRU Explorer's access log: one entry per SBO, SBZ, TB, LDCR or STCR, recorded only
//  between Record and Stop, so the CPU thread pays one Bool test otherwise.
//

import Foundation

final class CRULog {
    static let shared = CRULog()
    static let capacity = 10_000

    struct Entry: Equatable {
        var sequence: Int
        var pc: UInt16
        var opcode: String
        var isWrite: Bool
        /// CRU bit number (R12 / 2) of the first bit
        var bitAddress: UInt16
        var count: UInt16
        var bits: UInt16

        var r12: UInt16 { bitAddress << 1 }
    }

    /// Read on the CPU thread without the lock: a stale value only records or skips one more instruction.
    private(set) var isRecording = false

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var next = 0        // where the next entry goes once the buffer is full
    private var sequence = 0    // entries recorded since the last Clear, including any overwritten
    // The filter, as R12 values; set by `start`
    private var hideConsole = false
    private var fromR12: UInt16 = 0x0000
    private var toR12: UInt16 = 0x1ffe

    /// The filter of the current or last recording, so the explorer shows one started from MCP
    var filter: (hideConsole: Bool, fromR12: UInt16, toR12: UInt16) {
        lock.withLock { (hideConsole, fromR12, toR12) }
    }

    /// Starts recording. `hideConsole` skips the 9901's bits (R12 >0000->07FE, where it repeats).
    func start(hideConsole: Bool, fromR12: UInt16, toR12: UInt16) {
        lock.withLock {
            self.hideConsole = hideConsole
            self.fromR12 = fromR12 & 0x1ffe
            self.toR12 = toR12 & 0x1ffe
            isRecording = true
        }
    }

    func stop() {
        lock.withLock { isRecording = false }
    }

    func clear() {
        lock.withLock {
            entries.removeAll(keepingCapacity: true)
            next = 0
            sequence = 0
        }
    }

    /// The entries, oldest first, and how many were recorded since Clear (more than the entries once it wraps).
    func snapshot() -> (entries: [Entry], total: Int) {
        lock.withLock {
            let ordered = (entries.count < Self.capacity) ? entries : Array(entries[next...] + entries[..<next])
            return (ordered, sequence)
        }
    }

    /// How many were recorded since Clear, for refreshes that skip copying the entries.
    var total: Int {
        lock.withLock { sequence }
    }

    func record(pc: UInt16, opcode: String, isWrite: Bool, bitAddress: UInt16, count: UInt16, bits: UInt16) {
        lock.withLock {
            guard isRecording, matches(bitAddress: bitAddress, count: count) else { return }
            sequence += 1
            let entry = Entry(sequence: sequence, pc: pc, opcode: opcode, isWrite: isWrite,
                              bitAddress: bitAddress, count: count, bits: bits)
            if (entries.count < Self.capacity) {
                entries.append(entry)
            } else {
                entries[next] = entry
                next = (next + 1) % Self.capacity
            }
        }
    }

    /// Whether any bit of the transfer is inside the filter. The CRU's 12-bit address wraps, so
    /// each bit is checked on its own.
    private func matches(bitAddress: UInt16, count: UInt16) -> Bool {
        for index in 0..<max(count, 1) {
            let r12 = ((bitAddress &+ index) & 0x0fff) << 1
            if (hideConsole && r12 < 0x0800) {
                continue
            }
            if (r12 >= fromR12) && (r12 <= toR12) {
                return true
            }
        }
        return false
    }
}

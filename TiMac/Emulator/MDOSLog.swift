//
//  MDOSLog.swift
//  TiMac
//
//  MDOS's system calls as tasks make them: a log, recorded only between Record and Stop, and the files the I/O
//  calls have open, tracked all the time. See docs/mdos-explorer.md.
//

import Foundation

final class MDOSLog {
    static let shared = MDOSLog()
    static let capacity = 10_000

    struct Entry: Equatable, Identifiable {
        var sequence: Int
        /// The header page
        var task: Int
        var taskName: String
        /// The XOP's address
        var pc: UInt16
        var call: MDOSCall
        /// Nil until the call returns, and for one that ends its task
        var result: String?
        var isError = false

        var id: Int { sequence }
    }

    /// A file or device opened by an I/O call. MDOS keeps its own buffers for these in a different place for each
    /// controller, and none for a TIPI's.
    struct OpenFile: Codable, Equatable, Identifiable {
        var task: Int
        var taskName: String
        var name: String
        var flags: UInt8
        var recordLength: UInt16
        /// The next record
        var record: UInt16 = 0
        var reads = 0
        var writes = 0
        var error: UInt8 = 0

        var id: String { "\(task) \(name)" }
        var mode: String { ["Update", "Output", "Input", "Append"][Int(flags >> 1) & 3] }
        var format: String { ((flags & 0x08) != 0 ? "INT" : "DIS") + ((flags & 0x10) == 0 ? "/FIX " : "/VAR ") + "\(recordLength)" }
    }

    /// A call that hasn't returned, one a task at most
    private struct Pending {
        var call: MDOSCall
        var wp: UInt16
        var returnPC: UInt16
        var sequence: Int?
    }

    /// Read on the CPU thread without the lock: a stale value only records or skips one more call.
    private(set) var isRecording = false

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var next = 0        // where the next entry goes once the buffer is full
    private var sequence = 0    // entries recorded since the last Clear, including any overwritten
    private var changes = 0
    private var hidesKeyboard = true
    private var pending: [Int: Pending] = [:]
    private var files: [OpenFile] = []

    var recordsKeyboard: Bool { lock.withLock { !hidesKeyboard } }

    /// Starts recording. `hideKeyboard` skips the keyboard library, which programs call all the time.
    func start(hideKeyboard: Bool) {
        lock.withLock {
            hidesKeyboard = hideKeyboard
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
            changes += 1
            for task in pending.keys { pending[task]?.sequence = nil }
        }
    }

    /// The entries, oldest first, and how many were recorded since Clear (more than the entries once it wraps).
    func snapshot() -> (entries: [Entry], total: Int) {
        lock.withLock {
            let ordered = (entries.count < Self.capacity) ? entries : Array(entries[next...] + entries[..<next])
            return (ordered, sequence)
        }
    }

    /// Changes with every entry added or completed, for refreshes that skip copying them.
    var version: Int { lock.withLock { changes } }

    /// The machine was reset: nothing is open, and no call will return.
    func reset() {
        lock.withLock {
            pending.removeAll()
            files.removeAll()
        }
    }

    var openFiles: [OpenFile] {
        get { lock.withLock { files } }
        set {
            lock.withLock {
                files = newValue
                pending.removeAll()
            }
        }
    }


    // MARK: CPU thread

    /// Whether a call to `library` needs `callStarted`: the log's, those that open and close files, and End task
    func wants(_ library: UInt8) -> Bool {
        return library == MDOSCall.ioLibrary || library == 0 || (isRecording && !(library == 5 && hidesKeyboard))
    }

    func callStarted(_ call: MDOSCall, task: Int, taskName: String, pc: UInt16, wp: UInt16, returnPC: UInt16) {
        lock.withLock {
            var entrySequence: Int?
            if (isRecording && !(call.library == 5 && hidesKeyboard)) {
                let entry = Entry(sequence: sequence, task: task, taskName: taskName, pc: pc, call: call)
                if (entries.count < Self.capacity) {
                    entries.append(entry)
                } else {
                    entries[next] = entry
                    next = (next + 1) % Self.capacity
                }
                entrySequence = sequence
                sequence += 1
                changes += 1
            }
            if (call.library == 0) {
                pending[task] = nil
                files.removeAll { $0.task == task }
            } else {
                pending[task] = Pending(call: call, wp: wp, returnPC: returnPC, sequence: entrySequence)
            }
        }
    }

    /// MDOS went back to a task, after a call or an interrupt: `wp`, `pc` and `registers` are the task's.
    func taskResumed(task: Int, taskName: @autoclosure () -> String, wp: UInt16, pc: UInt16, registers: @autoclosure () -> [UInt16],
                     read: (UInt16) -> UInt8) {
        lock.withLock {
            // Fork's child comes back one word later
            guard let done = pending[task], done.wp == wp, pc == done.returnPC || pc == done.returnPC &+ 2 else { return }
            pending[task] = nil
            let result = done.call.result(registers: registers(), read: read)
            if let number = done.sequence, sequence - number <= entries.count {
                // The ring's oldest entry is at `next`
                let index = (next + entries.count - (sequence - number)) % entries.count
                entries[index].result = result.text
                entries[index].isError = result.isError
                changes += 1
            }
            guard let pab = done.call.pab else { return }
            let after = MDOSCall.PAB(address: pab.address, read: read)
            let index = files.firstIndex { $0.task == task && $0.name == pab.name }
            switch done.call.opcode {
            case 0:
                guard !result.isError else { return }
                if let index { files.remove(at: index) }
                files.append(OpenFile(task: task, taskName: taskName(), name: pab.name, flags: pab.flags, recordLength: after.recordLength))
            case 1:
                if let index { files.remove(at: index) }
            case 2, 3, 4:
                guard let index else { return }
                files[index].record = after.record
                files[index].error = after.error
                if (done.call.opcode == 2) { files[index].reads += 1 }
                if (done.call.opcode == 3) { files[index].writes += 1 }
            default:
                break
            }
        }
    }
}

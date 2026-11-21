//
//  DiskCommandLog.swift
//  TI994A
//
//  The disk controllers' commands and their results, for the Disk Explorer's Log tab. The FD1771
//  and the HDC9234 add entries on the CPU thread; the Disk Explorer reads them on the main thread.
//

import Foundation


final class DiskCommandLog: @unchecked Sendable {
    struct Entry: Identifiable, Equatable, Sendable {
        /// Sequence number, counting every entry ever added
        let id: Int
        /// Emulated time in nanoseconds
        let time: Double
        let source: String
        let text: String
        /// A result that reported an error
        let isError: Bool
    }

    static let shared = DiskCommandLog()
    static let capacity = 2000

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var nextID = 0

    /// The sequence number the next entry will get; changes whenever an entry is added or the log is cleared
    var version: Int {
        lock.lock()
        defer { lock.unlock() }
        return nextID
    }

    func add(time: Double, source: String, _ text: String, isError: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        entries.append(Entry(id: nextID, time: time, source: source, text: text, isError: isError))
        nextID += 1
        if (entries.count > Self.capacity + Self.capacity / 4) {
            entries.removeFirst(entries.count - Self.capacity)
        }
    }

    func snapshot() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return Array(entries.suffix(Self.capacity))
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        nextID += 1
    }
}

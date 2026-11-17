//
//  MemoryPoolViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/4/24.
//

import Foundation

/// One formatted line of a memory dump. Strings are built once per change so the
/// view only has to display them.
struct MemoryRow: Identifiable, Equatable {
    let id: Int
    let address: String
    let hex: String
    let ascii: String
}


@MainActor
@Observable
final class MemoryPoolViewModel: RefreshableViewModel {
    static let size = 0x100
    static let bytesPerRow = 16

    @ObservationIgnored private let pool: MemoryPool
    @ObservationIgnored private let wordOriented: Bool
    @ObservationIgnored private var bytes = [UInt8](repeating: 0, count: MemoryPoolViewModel.size)
    @ObservationIgnored private var isRefreshing = false

    /// First address shown. Always word aligned.
    var startAddress: UInt16 {
        didSet {
            guard !isRefreshing else { return }
            // Re-align without re-entering this observer, then rebuild the rows.
            isRefreshing = true
            startAddress &= 0xfffe
            isRefreshing = false
            refresh(force: true)
        }
    }

    private(set) var rows: [MemoryRow] = []


    init(pool: MemoryPool, wordOriented: Bool, startAddress: UInt16 = 0) {
        self.pool = pool
        self.wordOriented = wordOriented
        self.startAddress = startAddress & 0xfffe
        refresh(force: true)
    }


    func refresh() {
        refresh(force: false)
    }

    /// Snapshots the visible window of memory and rebuilds the rows only if the
    /// bytes changed (or `force` is set, e.g. after the start address moved).
    private func refresh(force: Bool) {
        let capacity = pool.capacity
        let base = Int(startAddress)
        var newBytes = [UInt8](repeating: 0, count: Self.size)
        for offset in 0..<Self.size {
            newBytes[offset] = pool.getByte(UInt16((base + offset) % capacity))
        }

        guard force || newBytes != bytes else { return }
        bytes = newBytes
        rows = buildRows()
    }

    private func buildRows() -> [MemoryRow] {
        let rowCount = Self.size / Self.bytesPerRow
        return (0..<rowCount).map { row in
            let rowOffset = row * Self.bytesPerRow
            let rowAddress = UInt16(truncatingIfNeeded: Int(startAddress) + rowOffset)
            let slice = bytes[rowOffset..<(rowOffset + Self.bytesPerRow)]

            let hex: String
            if (wordOriented) {
                hex = stride(from: rowOffset, to: rowOffset + Self.bytesPerRow, by: 2)
                    .map { ((UInt16(bytes[$0]) << 8) | UInt16(bytes[$0 + 1])).hex() }
                    .joined(separator: " ")
            } else {
                hex = slice.map { $0.hex() }.joined(separator: " ")
            }

            let ascii = String(slice.map { byte -> Character in
                (byte >= 32 && byte < 127) ? Character(UnicodeScalar(byte)) : "\u{2727}"
            })

            return MemoryRow(id: row, address: ">" + rowAddress.hex() + ":", hex: hex, ascii: ascii)
        }
    }
}

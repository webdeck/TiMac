//
//  MemoryPoolViewModel.swift
//  TiMac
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
    /// The CPU is paused and at least one byte in the row can be edited.
    let isEditable: Bool
}


/// How a memory view's edits reach the memory. Both closures run on the main thread while
/// the CPU is paused; addresses are within the pool's capacity.
struct MemoryEditor {
    let canEdit: (UInt16) -> Bool
    let write: (UInt16, UInt8) -> Void

    /// VRAM, in whichever VDP is fitted.
    static let vram = MemoryEditor(canEdit: { _ in true },
                                   write: {
                                       VDP.current.pokeVRAM(Int($0), $1)
                                       Breakpoints.shared.markVRAMEdited(Int($0))
                                   })
    /// pico9918-core's debug map; the register and status windows aren't writable here.
    static let vdpDebug = MemoryEditor(canEdit: { address in
                                           VDP.current.debugRegions.contains { $0.isEditable && (($0.start..<$0.end) ~= Int(address)) }
                                       },
                                       write: { VDP.current.debugWrite(Int($0), $1) })
    static let cpu = MemoryEditor(canEdit: { MemoryBus.shared.canEditCPUByte($0) },
                                  write: { MemoryBus.shared.editCPUByte($0, $1) })
    static let grom = MemoryEditor(canEdit: { MemoryBus.shared.canEditGROMByte($0) },
                                   write: { MemoryBus.shared.editGROMByte($0, $1) })
}


/// The SuperAMS mapper as the Memory Explorer shows it.
struct SAMSStatus: Equatable {
    var isMappingEnabled = false
    var isMapperAccessEnabled = false
    /// The card's page count: 256 per megabyte.
    var pageCount = 256
    /// The page shown in each of `SAMSMemory.ramBlocks`.
    var pages: [Int] = []

    /// Hex digits in a page number: 2 up to 1 MB, 3 above.
    var pageDigits: Int { pageCount > 0x100 ? 3 : 2 }

    func pageText(_ page: Int) -> String {
        return String(format: ">%0\(pageDigits)X", page)
    }
}


@MainActor
@Observable
final class MemoryPoolViewModel: RefreshableViewModel {
    static let size = 0x100
    static let bytesPerRow = 16

    /// What the dump shows: the CPU address space, or one SAMS page by physical address.
    enum Source: Hashable {
        case cpu
        case samsPage
    }

    /// The pool is looked up on every refresh, so the VRAM view follows the VDP fitted.
    @ObservationIgnored private let poolProvider: () -> MemoryPool
    private var pool: MemoryPool { poolProvider() }
    @ObservationIgnored private let sams: SAMSMemory?
    @ObservationIgnored private let editor: MemoryEditor
    /// Whether the rows were last built for editing (CPU paused).
    @ObservationIgnored private var isEditing = false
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

    /// The SuperAMS mapper, or nil when this pool has no SAMS or the card is off.
    private(set) var samsStatus: SAMSStatus? = nil

    var source: Source = .cpu {
        didSet { if (!isRefreshing && source != oldValue) { refresh(force: true) } }
    }

    /// The SAMS page shown when `source` is `.samsPage`.
    var samsPage: UInt16 = 0 {
        didSet {
            guard !isRefreshing else { return }
            isRefreshing = true
            samsPage &= UInt16((samsStatus?.pageCount ?? SAMSMemory.maxMemorySize / SAMSMemory.pageSize) - 1)
            isRefreshing = false
            if (samsPage != oldValue) { refresh(force: true) }
        }
    }

    /// First byte shown within `samsPage`, word aligned and below >1000.
    var samsOffset: UInt16 = 0 {
        didSet {
            guard !isRefreshing else { return }
            isRefreshing = true
            samsOffset &= 0x0ffe
            isRefreshing = false
            refresh(force: true)
        }
    }

    /// This view offers a TMS9900 disassembly (CPU memory only).
    @ObservationIgnored let canDisassemble: Bool
    static let disassemblyLines = 24

    /// Shows a disassembly from the start address instead of the hex rows.
    var showsDisassembly = false {
        didSet { if (showsDisassembly != oldValue) { refresh(force: true) } }
    }

    /// A disassembled instruction and its address label, formatted like the hex rows'.
    struct DisassemblyLine: Equatable, Identifiable {
        let label: String
        let line: TMS9900Disassembler.Line
        var id: UInt16 { line.address }
    }

    private(set) var disassembly: [DisassemblyLine] = []
    /// The CPU's PC, marked in the disassembly (nil in the SAMS Page view).
    private(set) var pc: UInt16? = nil

    /// The SAMS page view is in use (it falls back to the CPU view while the card is off).
    var isShowingSAMSPage: Bool { source == .samsPage && samsStatus != nil }


    /// - Parameter sams: The SuperAMS card, for the CPU memory pool only.
    init(pool: @autoclosure @escaping () -> MemoryPool, wordOriented: Bool, startAddress: UInt16 = 0,
         sams: SAMSMemory? = nil, editor: MemoryEditor, canDisassemble: Bool = false) {
        self.poolProvider = pool
        self.canDisassemble = canDisassemble
        self.sams = sams
        self.editor = editor
        self.wordOriented = wordOriented
        self.startAddress = startAddress & 0xfffe
        refresh(force: true)
    }


    func refresh() {
        refresh(force: false)
    }

    /// Shows a SAMS page from its start (from the mapper strip's block buttons).
    func showSAMSPage(_ page: Int) {
        isRefreshing = true
        samsPage = UInt16(page)
        samsOffset = 0
        source = .samsPage
        isRefreshing = false
        refresh(force: true)
    }

    /// Snapshots the visible window of memory and rebuilds the rows only if the
    /// bytes changed (or `force` is set, e.g. after the start address moved).
    private func refresh(force: Bool) {
        var newStatus: SAMSStatus? = nil
        if let sams = sams, sams.isEnabled {
            newStatus = SAMSStatus(isMappingEnabled: sams.isMappingEnabled,
                                   isMapperAccessEnabled: sams.isMapperAccessEnabled,
                                   pageCount: sams.pageCount,
                                   pages: SAMSMemory.ramBlocks.map { sams.page(forBlock: $0) })
        }
        let wasShowingSAMSPage = isShowingSAMSPage
        let oldPageCount = samsStatus?.pageCount
        update(\.samsStatus, to: newStatus)
        let showsSAMSPage = isShowingSAMSPage
        let isPaused = !TMS9900CPU.shared.isRunning
        // A new card size changes the page labels' width
        let modeChanged = (wasShowingSAMSPage != showsSAMSPage) || (isEditing != isPaused)
            || (oldPageCount != samsStatus?.pageCount)
        isEditing = isPaused

        var newBytes = [UInt8](repeating: 0, count: Self.size)
        if showsSAMSPage, let sams = sams {
            let base = physicalBase
            for offset in 0..<Self.size {
                newBytes[offset] = sams.physicalByte(base + offset)
            }
        } else {
            let capacity = pool.capacity
            let base = Int(startAddress)
            for offset in 0..<Self.size {
                newBytes[offset] = pool.getByte(UInt16((base + offset) % capacity))
            }
        }

        if (showsDisassembly) {
            update(\.disassembly, to: buildDisassembly(showsSAMSPage: showsSAMSPage))
            update(\.pc, to: showsSAMSPage ? nil : TMS9900CPU.shared.instrPC & 0xfffe)
        }

        guard force || modeChanged || newBytes != bytes else { return }
        bytes = newBytes
        rows = buildRows()
    }

    /// Decodes plain TMS9900 (no F18A GPU opcodes). In the SAMS Page view it runs on into the next
    /// page like the hex rows; instruction addresses (and jump targets) count from the page's start.
    private func buildDisassembly(showsSAMSPage: Bool) -> [DisassemblyLine] {
        if showsSAMSPage, let sams = sams {
            let page = Int(samsPage) * SAMSMemory.pageSize
            return TMS9900Disassembler.disassemble(from: samsOffset, count: Self.disassemblyLines, f18a: false) { address in
                let a = page + Int(address)
                return UInt16(sams.physicalByte(a)) << 8 | UInt16(sams.physicalByte(a + 1))
            }.map { DisassemblyLine(label: samsLabel(page + Int($0.address)), line: $0) }
        }
        let pool = pool
        let capacity = pool.capacity
        return TMS9900Disassembler.disassemble(from: startAddress, count: Self.disassemblyLines, f18a: false) { address in
            let a = Int(address) % capacity
            return UInt16(pool.getByte(UInt16(a))) << 8 | UInt16(pool.getByte(UInt16((a + 1) % capacity)))
        }.map { DisassemblyLine(label: ">" + $0.address.hex() + ":", line: $0) }
    }

    /// A SAMS physical address as page and offset: >2A:F00:
    private func samsLabel(_ physical: Int) -> String {
        let pageCount = samsStatus?.pageCount ?? 0x100
        let pageDigits = samsStatus?.pageDigits ?? 2
        return String(format: ">%0\(pageDigits)X:%03X:", (physical >> 12) & (pageCount - 1), physical & 0xfff)
    }

    private var physicalBase: Int { Int(samsPage) * SAMSMemory.pageSize + Int(samsOffset) }

    /// The CPU address of a byte shown, within the pool.
    private func address(ofOffset offset: Int) -> UInt16 {
        return UInt16((Int(startAddress) + offset) % pool.capacity)
    }

    private func canEdit(offset: Int) -> Bool {
        return isShowingSAMSPage || editor.canEdit(address(ofOffset: offset))
    }

    /// Applies an edited row while the CPU is paused: its hex values, as shown (bytes, or words
    /// in a word-oriented view). Values that aren't hex, and bytes that can't be edited, are
    /// left as they were. Missing values at the end of the row are left alone.
    func edit(row: Int, text: String) {
        guard !TMS9900CPU.shared.isRunning, (row >= 0), (row < Self.size / Self.bytesPerRow) else { return }
        let rowOffset = row * Self.bytesPerRow
        let digits = wordOriented ? 4 : 2
        var newBytes = Array(bytes[rowOffset..<(rowOffset + Self.bytesPerRow)])
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        for (index, token) in tokens.prefix(Self.bytesPerRow / (digits / 2)).enumerated() {
            guard (token.count <= digits), let value = UInt16(token, radix: 16) else { continue }
            if (wordOriented) {
                newBytes[index * 2] = UInt8(value >> 8)
                newBytes[index * 2 + 1] = UInt8(value & 0xff)
            } else {
                newBytes[index] = UInt8(value)
            }
        }

        let showsSAMSPage = isShowingSAMSPage
        let physicalBase = self.physicalBase
        TMS9900CPU.shared.synchronized {
            for i in 0..<Self.bytesPerRow where newBytes[i] != bytes[rowOffset + i] {
                let offset = rowOffset + i
                if showsSAMSPage, let sams = sams {
                    sams.setPhysicalByte(physicalBase + offset, newBytes[i])
                } else if canEdit(offset: offset) {
                    editor.write(address(ofOffset: offset), newBytes[i])
                }
            }
        }
        refresh(force: true)
    }

    private func buildRows() -> [MemoryRow] {
        let rowCount = Self.size / Self.bytesPerRow
        let showsSAMSPage = isShowingSAMSPage
        let physicalBase = self.physicalBase
        return (0..<rowCount).map { row in
            let rowOffset = row * Self.bytesPerRow
            let rowAddress = UInt16(truncatingIfNeeded: Int(startAddress) + rowOffset)
            // A SAMS row is labeled with its physical address, page and offset: >2A:F00
            let address = showsSAMSPage ? samsLabel(physicalBase + rowOffset) : ">" + rowAddress.hex() + ":"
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

            let isEditable = isEditing && (rowOffset..<(rowOffset + Self.bytesPerRow)).contains { canEdit(offset: $0) }
            return MemoryRow(id: row, address: address, hex: hex, ascii: ascii, isEditable: isEditable)
        }
    }
}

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
    /// The bytes of the row selected (by Find, a click, or Shift-click), for drawing.
    var selected: Range<Int>? = nil
    /// Bytes in each hex value: 2 in word-oriented dumps.
    var bytesPerValue = 1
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
    static let mbx = MemoryEditor(canEdit: { MBXConsole.isRAM($0) },
                                  write: { MBX.shared.board?.poke($0, $1) })
}


/// A card's own RAM as the Memory Explorer shows it: the SuperAMS, the Myarc card, the Horizon.
struct CardRAMStatus: Equatable {
    /// "SAMS", "Myarc", "Horizon": the strip's label and the source picker's
    var name: String
    /// Its mapping mode, for the strip
    var mode: String
    var pageSize: Int
    var pageCount: Int
    /// The CPU addresses that show a page, and the page each shows now (nil: past the RAM)
    var blocks: [String]
    var pages: [Int?]
    /// A card's DSR (ROM banks and RAM), not RAM pages
    var isDSR = false
    /// Disassembled as p-code, from any byte (the P-Code card's GROMs)
    var isPCode = false

    /// Hex digits in a page number (at least 2: >2A) and in an offset within a page (>F00).
    var pageDigits: Int { max(2, String(max(pageCount - 1, 0), radix: 16).count) }
    var offsetDigits: Int { String(pageSize - 1, radix: 16).count }

    func pageText(_ page: Int) -> String {
        return String(format: ">%0\(pageDigits)X", page)
    }
}


@MainActor
@Observable
final class MemoryPoolViewModel: RefreshableViewModel, HexEditable {
    static let size = 0x100
    static let bytesPerRow = 16

    /// What the dump shows: the CPU address space, or one page of a card's RAM (by its name).
    enum Source: Hashable {
        case cpu
        case cardPage(String)
    }

    /// The pool is looked up on every refresh, so the VRAM view follows the VDP fitted.
    @ObservationIgnored private let poolProvider: () -> MemoryPool
    private var pool: MemoryPool { poolProvider() }
    /// The fitted cards with RAM of their own (CPU pool only), looked up on every refresh
    @ObservationIgnored private let cardsProvider: (() -> [PagedCardRAM])?
    /// The card whose page is shown, from the last refresh
    @ObservationIgnored private var shownCard: PagedCardRAM? = nil
    @ObservationIgnored private let editor: MemoryEditor
    /// Whether the rows were last built for editing (CPU paused).
    @ObservationIgnored private var isEditing = false
    @ObservationIgnored private let wordOriented: Bool
    @ObservationIgnored private var bytes = [UInt8](repeating: 0, count: MemoryPoolViewModel.size)
    @ObservationIgnored private var isRefreshing = false

    /// First address shown. Word aligned in word-oriented views.
    var startAddress: UInt16 {
        didSet {
            guard !isRefreshing else { return }
            if (startAddress != oldValue) { disassemblyHistory.removeAll() }
            // Re-align without re-entering this observer, then rebuild the rows.
            isRefreshing = true
            // GPL instructions can start at any byte
            startAddress &= wordOriented ? 0xfffe : 0xffff
            // Rows past the end would wrap around to the start under higher labels
            if (!showsDisassembly) { startAddress = min(startAddress, lastHexStart) }
            isRefreshing = false
            refresh(force: true)
        }
    }

    private(set) var rows: [MemoryRow] = []

    @ObservationIgnored let hexEdit = HexEditState()
    var selection: Range<Int>? = nil {
        didSet {
            if (selection != oldValue) { rows = buildRows() }
        }
    }

    /// The fitted cards' RAM, empty when this pool has none.
    private(set) var cardStatuses: [CardRAMStatus] = []

    /// The card whose page view is chosen, while it's fitted.
    var cardStatus: CardRAMStatus? {
        guard case .cardPage(let name) = source else { return nil }
        return cardStatuses.first { $0.name == name }
    }

    private var cardPageSize: Int { cardStatus?.pageSize ?? 0x1000 }

    /// The Grommy2's state, or nil when this isn't the GROM pool or the board is off.
    private(set) var grommy2Status: String? = nil

    /// The Grommy2 bank shown at >0000->5FFF; nil shows what the console reads.
    var grommy2View: Grommy2.View? = nil {
        didSet {
            if (!isRefreshing && grommy2View != oldValue) {
                refresh(force: true)
            }
        }
    }

    /// A Grommy2 bank other than the console's view is shown below >6000 (read-only).
    private func showsGrommy2View(_ address: UInt16) -> Bool {
        return grommy2View != nil && grommy2Status != nil && address < 0x6000
    }

    private func poolByte(_ pool: MemoryPool, _ address: UInt16) -> UInt8 {
        if showsGrommy2View(address), let view = grommy2View {
            return TMS9900CPU.shared.synchronized { Grommy2.shared.inspect(view, address) }
        }
        return pool.getByte(address)
    }

    var source: Source = .cpu {
        didSet {
            if (!isRefreshing && source != oldValue) {
                disassemblyHistory.removeAll()
                resetHexEditing()
                refresh(force: true)
            }
        }
    }

    /// The card page shown when `source` is `.cardPage`.
    var cardPage: UInt16 = 0 {
        didSet {
            guard !isRefreshing else { return }
            isRefreshing = true
            cardPage &= cardPageMask
            isRefreshing = false
            if (cardPage != oldValue) {
                disassemblyHistory.removeAll()
                refresh(force: true)
            }
        }
    }

    /// P-code instructions start at any byte; hex rows and TMS9900 code at even ones.
    private var cardOffsetAlignment: UInt16 { showsDisassembly && cardStatus?.isPCode == true ? 0xffff : 0xfffe }

    /// First byte shown within `cardPage`, word aligned and within the page.
    var cardOffset: UInt16 = 0 {
        didSet {
            guard !isRefreshing else { return }
            if (cardOffset != oldValue) { disassemblyHistory.removeAll() }
            isRefreshing = true
            cardOffset &= UInt16(truncatingIfNeeded: cardPageSize - 1) & cardOffsetAlignment
            isRefreshing = false
            refresh(force: true)
        }
    }

    /// What a view's disassembly decodes: TMS9900 for CPU memory, GPL for GROM, 6809 for the MBX.
    enum Disassembler {
        case tms9900
        case gpl
        case m6809
    }

    @ObservationIgnored let disassembler: Disassembler?
    /// Hex paging stays inside banks of this size (the GROM Explorer's 8K GROMs).
    @ObservationIgnored private let hexPageBank: Int?
    var canDisassemble: Bool { disassembler != nil }
    static let disassemblyLines = 24

    /// Shows a disassembly from the start address instead of the hex rows.
    var showsDisassembly = false {
        didSet {
            if (showsDisassembly != oldValue) {
                disassemblyHistory.removeAll()
                isRefreshing = true
                if (!showsDisassembly && startAddress > lastHexStart) {
                    startAddress = lastHexStart
                }
                cardOffset &= cardOffsetAlignment
                isRefreshing = false
                refresh(force: true)
            }
        }
    }

    /// Shows the listing's source lines, where one is loaded, in the disassembly
    var showsListing = false {
        didSet {
            if (showsListing != oldValue) {
                refresh(force: true)
            }
        }
    }
    /// A listing of what this view shows is loaded
    private(set) var hasListing = false
    var isListing: Bool { showsDisassembly && showsListing && hasListing }

    /// Start positions left by the forward arrow, for the back arrow: a CPU address, or a card's
    /// physical address in the card page view. Any other change of start empties it.
    private(set) var disassemblyHistory: [Int] = []

    /// The arrows. In the disassembly, forward continues after the last line and back retraces
    /// forward's steps. In hex they move 256 bytes, stopping at the first and last full window
    /// (of the pool, the card's RAM, or the GROM bank holding the start).
    var canPageBack: Bool {
        showsDisassembly ? !disassemblyHistory.isEmpty : position > hexBounds.lowerBound
    }
    var canPageForward: Bool {
        showsDisassembly ? true : position < hexBounds.upperBound
    }

    func pageForward() {
        guard showsDisassembly else {
            show(at: min(position + Self.size, hexBounds.upperBound))
            return
        }
        guard let last = disassembly.last else { return }
        let next = Int(last.address) + last.length
        disassemblyHistory.append(position)
        // Card page lines count from the page shown and may run on into the next page
        show(at: isShowingCardPage ? Int(cardPage) * cardPageSize + next : next)
    }

    func pageBack() {
        guard showsDisassembly else {
            show(at: max(position - Self.size, hexBounds.lowerBound))
            return
        }
        guard let previous = disassemblyHistory.popLast() else { return }
        show(at: previous)
    }

    /// The start: a CPU address, or a card's physical address in the card page view.
    private var position: Int {
        isShowingCardPage ? physicalBase : Int(startAddress)
    }

    /// First and last start of a full hex window.
    private var hexBounds: ClosedRange<Int> {
        if let status = cardStatus {
            return 0...max(0, status.pageCount * status.pageSize - Self.size)
        }
        if let bank = hexPageBank {
            let first = Int(startAddress) & ~(bank - 1)
            return first...(first + bank - Self.size)
        }
        return 0...Int(lastHexStart)
    }

    /// The start of the pool's last full hex window (>3F00 for 16K of VRAM).
    private var lastHexStart: UInt16 {
        UInt16(min(pool.capacity, 0x10000) - Self.size)
    }

    /// Moves the start without the observers, which would empty the history.
    private func show(at position: Int) {
        isRefreshing = true
        if (isShowingCardPage) {
            cardPage = UInt16(truncatingIfNeeded: position / cardPageSize) & cardPageMask
            cardOffset = UInt16(position % cardPageSize) & cardOffsetAlignment
        } else {
            startAddress = UInt16(truncatingIfNeeded: position) & (wordOriented ? 0xfffe : 0xffff)
        }
        isRefreshing = false
        refresh(force: true)
    }

    /// Page numbers wrap at the card's size (counts are powers of two, but for a Horizon's).
    private var cardPageMask: UInt16 {
        guard let count = cardStatus?.pageCount else { return 0xffff }
        return UInt16(truncatingIfNeeded: (1 << (Int.bitWidth - (count - 1).leadingZeroBitCount)) - 1)
    }

    /// A disassembled instruction and its address label, formatted like the hex rows'.
    struct DisassemblyLine: Equatable, Identifiable {
        let label: String
        let address: UInt16
        /// The instruction's words or bytes, in hex
        let code: String
        let text: String
        /// Bytes in the instruction
        private(set) var length: Int
        /// The loaded program's label at the address, empty for none; nil in views without labels
        var symbol: String? = nil
        /// The listing's own line, in place of `text`, and the comments and other lines before it
        private(set) var source: String? = nil
        private(set) var above: [String] = []
        var id: UInt16 { address }
        /// What Find looks in
        var searchText: String { ([label, code, symbol ?? "", source ?? text] + above).joined(separator: " ") }

        private init(_ line: SymbolFile.SourceLine, at address: UInt16, read: (UInt16) -> UInt8) {
            label = ">" + address.hex() + ":"
            self.address = address
            length = max(1, line.length)
            code = (0..<min(7, length)).map { read(address &+ UInt16($0)).hex() }.joined() + (length > 7 ? "…" : "")
            text = line.text
            source = line.text
            above = line.above
        }

        /// The listing from `start` in up to `rows` rows, one for each source line. What no listing has, or no
        /// longer matches, is disassembled by `line`.
        static func listing(from start: UInt16, rows: Int, symbols: SymbolTable, wordAligned: Bool,
                            read: (UInt16) -> UInt8, line: (UInt16) -> DisassemblyLine?) -> [DisassemblyLine] {
            var result: [DisassemblyLine] = []
            var address = Int(start), left = rows
            while (left > 0 && address <= 0xffff) {
                let at = UInt16(address)
                var entry: DisassemblyLine
                if let source = symbols.sourceLine(at: at, read: read) {
                    entry = DisassemblyLine(source, at: at, read: read)
                } else {
                    guard let decoded = line(at) else { break }
                    entry = decoded
                    // Data that decodes as an instruction can run into the next statement
                    entry.length = (1..<max(1, entry.length)).first { symbols.sourceLine(at: at &+ UInt16($0), read: read) != nil } ?? max(1, entry.length)
                }
                // An EVEN after BYTE or TEXT
                if (wordAligned && (address + entry.length) & 1 != 0 && symbols.sourceLine(at: at &+ UInt16(entry.length), read: read) == nil) {
                    entry.length += 1
                }
                if (entry.above.count >= left) {
                    guard result.isEmpty else { break }
                    entry.above = entry.above.suffix(left - 1)
                }
                result.append(entry)
                left -= entry.above.count + 1
                address += entry.length
            }
            return result
        }

        init(label: String, line: TMS9900Disassembler.Line, symbol: String? = nil) {
            self.label = label
            self.symbol = symbol
            address = line.address
            code = line.words.map { $0.hex() }.joined(separator: " ")
            text = line.text
            length = line.words.count * 2
        }

        init(label: String, line: M6809Disassembler.Line) {
            self.label = label
            address = line.address
            code = line.bytes.map { $0.hex() }.joined()
            text = line.text
            length = line.bytes.count
        }

        /// Bytes run together like an assembler listing; a long MOVE or FMT text is cut short.
        init(label: String, line: GPLDisassembler.Line, symbol: String? = nil) {
            self.label = label
            self.symbol = symbol
            address = line.address
            code = line.bytes.prefix(7).map { $0.hex() }.joined() + (line.bytes.count > 7 ? "…" : "")
            text = line.text
            length = line.bytes.count
        }

        init(label: String, line: PCodeDisassembler.Line) {
            self.label = label
            address = UInt16(truncatingIfNeeded: line.address)
            code = line.bytes.map { $0.hex() }.joined()
            text = line.text
            length = line.bytes.count
        }
    }

    private(set) var disassembly: [DisassemblyLine] = []
    /// Find in the disassembly: `found` is the address (or card page offset) of the line found
    @ObservationIgnored let disassemblyFinder = TextFinder()
    /// The CPU's PC, marked in the disassembly (nil in the card page and GPL views).
    private(set) var pc: UInt16? = nil

    /// A card page view is in use (it falls back to the CPU view while the card is off).
    var isShowingCardPage: Bool { cardStatus != nil }


    /// Only this card's pages are shown, and the pool never is (the V9938's VRAM)
    @ObservationIgnored let onlyCard: String?

    /// - Parameter cards: The fitted cards with RAM of their own, for the CPU memory pool, or for `onlyCard`.
    init(pool: @autoclosure @escaping () -> MemoryPool, wordOriented: Bool, startAddress: UInt16 = 0, onlyCard: String? = nil,
         cards: (() -> [PagedCardRAM])? = nil, editor: MemoryEditor, disassembler: Disassembler? = nil, hexPageBank: Int? = nil) {
        self.poolProvider = pool
        self.disassembler = disassembler
        self.hexPageBank = hexPageBank
        self.cardsProvider = cards
        self.editor = editor
        self.wordOriented = wordOriented
        self.onlyCard = onlyCard
        if let onlyCard { source = .cardPage(onlyCard) }
        self.startAddress = startAddress & 0xfffe
        self.startAddress = min(self.startAddress, lastHexStart)
        refresh(force: true)
        disassemblyFinder.search = { [weak self] text, forward in self?.searchDisassembly(text, forward: forward) }
    }


    func refresh() {
        hexEdit.expireUndo()   // the history ends when the program runs
        refresh(force: false)
    }

    /// Shows a card's page from its start (from the mapper strip's page buttons).
    func showCardPage(_ card: String, _ page: Int) {
        disassemblyHistory.removeAll()
        if (source != .cardPage(card)) { resetHexEditing() }
        isRefreshing = true
        source = .cardPage(card)
        cardPage = UInt16(truncatingIfNeeded: page)
        cardOffset = 0
        isRefreshing = false
        refresh(force: true)
    }

    /// Snapshots the visible window of memory and rebuilds the rows only if the
    /// bytes changed (or `force` is set, e.g. after the start address moved).
    private func refresh(force: Bool) {
        let cards = cardsProvider?() ?? []
        let wasShowingCardPage = isShowingCardPage
        let oldPageCount = cardStatus?.pageCount
        update(\.cardStatuses, to: cards.map { $0.cardRAMStatus })
        shownCard = cardStatus.flatMap { status in cards.first { $0.cardRAMStatus.name == status.name } }
        // Positions now count in another space
        if (wasShowingCardPage != isShowingCardPage) || (isShowingCardPage && oldPageCount != cardStatus?.pageCount) {
            resetHexEditing()
        }
        update(\.grommy2Status, to: (pool is GromMemoryPool && Grommy2.shared.isEnabled)
               ? TMS9900CPU.shared.synchronized { Grommy2.shared.statusText } : nil)
        let showsCardPage = isShowingCardPage
        let isPaused = !TMS9900CPU.shared.isRunning
        // A new card size changes the page labels' width
        let modeChanged = (wasShowingCardPage != showsCardPage) || (isEditing != isPaused)
            || (oldPageCount != cardStatus?.pageCount)
        isEditing = isPaused

        var newBytes = [UInt8](repeating: 0, count: Self.size)
        if showsCardPage, let card = shownCard {
            let base = physicalBase
            for offset in 0..<Self.size {
                newBytes[offset] = card.physicalByte(base + offset)
            }
        } else {
            let capacity = pool.capacity
            let base = Int(startAddress)
            for offset in 0..<Self.size {
                newBytes[offset] = poolByte(pool, UInt16((base + offset) % capacity))
            }
        }

        if (showsDisassembly) {
            update(\.hasListing, to: hasSource(showsCardPage: showsCardPage))
            update(\.disassembly, to: buildDisassembly(showsCardPage: showsCardPage))
            if (disassembler == .m6809) {
                update(\.pc, to: TMS9900CPU.shared.synchronized { MBX.shared.board?.cpu.r.pc })
            } else {
                update(\.pc, to: (showsCardPage || disassembler == .gpl) ? nil : TMS9900CPU.shared.instrPC & 0xfffe)
            }
        }

        guard force || modeChanged || newBytes != bytes else { return }
        bytes = newBytes
        rows = buildRows()
    }

    private func hasSource(showsCardPage: Bool) -> Bool {
        switch disassembler {
        case .gpl: return SymbolTable.currentGPL.hasSource
        case .m6809, nil: return false
        default: return !showsCardPage && SymbolTable.current.hasSource
        }
    }

    /// Decodes plain TMS9900 (no F18A GPU opcodes). In a card page view it runs on into the next
    /// page like the hex rows; instruction addresses (and jump targets) count from the page's start.
    private func buildDisassembly(showsCardPage: Bool) -> [DisassemblyLine] {
        disassemble(from: showsCardPage ? cardOffset : startAddress, count: Self.disassemblyLines, showsCardPage: showsCardPage)
    }

    /// Finds text in the disassembly, from the line found (or the first shown) on through the
    /// space, then round from its start: the CPU or GROM space, or the card page shown. Forward
    /// keeps the lines' alignment; backward decodes from the start of the space. Brings the line
    /// found into view.
    private func searchDisassembly(_ text: String, forward: Bool) -> (found: AnyHashable, wrapped: Bool)? {
        let showsCardPage = isShowingCardPage
        let end = showsCardPage ? min(cardPageSize, 0x10000) : min(pool.capacity, 0x10000)
        let viewStart = Int(showsCardPage ? cardOffset : startAddress)
        let found = disassemblyFinder.found as? Int

        /// The first (or last) matching line starting in from..<to
        func scan(_ from: Int, _ to: Int, last: Bool) -> Int? {
            var address = from
            var hit: Int? = nil
            while (address < to) {
                for line in disassemble(from: UInt16(truncatingIfNeeded: address), count: 512, showsCardPage: showsCardPage) {
                    guard address < to else { break }
                    if line.searchText.localizedCaseInsensitiveContains(text) {
                        hit = address
                        if (!last) { return hit }
                    }
                    address += max(1, line.length)
                }
            }
            return hit
        }

        var hit: Int?
        var wrapped = false
        if (forward) {
            let from = found.map { $0 + max(1, disassemble(from: UInt16(truncatingIfNeeded: $0), count: 1, showsCardPage: showsCardPage).first?.length ?? 1) } ?? viewStart
            hit = scan(min(from, end), end, last: false)
            if (hit == nil) {
                hit = scan(0, min(from, end), last: false)
                wrapped = true
            }
        } else {
            let before = min(found ?? viewStart, end)
            hit = scan(0, before, last: true)
            if (hit == nil) {
                hit = scan(before, end, last: true)
                wrapped = true
            }
        }
        guard let hit else { return nil }
        if (!disassembly.contains { Int($0.address) == hit }) {
            // Back returns to where the search began
            disassemblyHistory.append(position)
            show(at: showsCardPage ? Int(cardPage) * cardPageSize + hit : hit)
        }
        return (hit, wrapped)
    }

    /// `count` lines from `start`: a CPU or GROM address, or an offset in the card page shown.
    private func disassemble(from start: UInt16, count: Int, showsCardPage: Bool) -> [DisassemblyLine] {
        if (disassembler == .gpl) {
            let pool = pool
            let capacity = pool.capacity
            let symbols = SymbolTable.currentGPL
            func read(_ address: UInt16) -> UInt8 { poolByte(pool, UInt16(Int(address) % capacity)) }
            func decode(_ start: UInt16, _ count: Int) -> [DisassemblyLine] {
                GPLDisassembler.disassemble(from: start, count: count,
                                            symbol: { symbols.gplOperand($0, $1, at: $2, read: read) }, read: read)
                    .map { DisassemblyLine(label: ">" + $0.address.hex() + ":", line: $0,
                                           symbol: symbols.isEmpty ? nil : symbols.gplLabel(at: $0.address, read: read) ?? "") }
            }
            return showsListing && symbols.hasSource
                ? DisassemblyLine.listing(from: start, rows: count, symbols: symbols, wordAligned: false, read: read) { decode($0, 1).first }
                : decode(start, count)
        }
        if (disassembler == .m6809) {
            let pool = pool
            return M6809Disassembler.disassemble(from: start, count: count) { pool.getByte($0) }
                .map { DisassemblyLine(label: ">" + $0.address.hex() + ":", line: $0) }
        }
        if showsCardPage, let card = shownCard {
            if (cardStatus?.isPCode == true) {
                return PCodeDisassembler.disassemble(from: Int(start), count: count) { card.physicalByte($0) }
                    .map { DisassemblyLine(label: String(format: ">%04X:", $0.address), line: $0) }
            }
            let page = Int(cardPage) * cardPageSize
            return TMS9900Disassembler.disassemble(from: start, count: count, f18a: false) { address in
                let a = page + Int(address)
                return UInt16(card.physicalByte(a)) << 8 | UInt16(card.physicalByte(a + 1))
            }.map { DisassemblyLine(label: cardLabel(page + Int($0.address)), line: $0) }
        }
        let pool = pool
        let capacity = pool.capacity
        let symbols = SymbolTable.current
        func read(_ address: UInt16) -> UInt8 { pool.getByte(UInt16(Int(address) % capacity)) }
        func decode(_ start: UInt16, _ count: Int) -> [DisassemblyLine] {
            TMS9900Disassembler.disassemble(from: start, count: count, f18a: false, symbol: symbols.operand) { address in
                UInt16(read(address)) << 8 | UInt16(read(address &+ 1))
            }.map { DisassemblyLine(label: ">" + $0.address.hex() + ":", line: $0,
                                    symbol: symbols.isEmpty ? nil : symbols.label(at: $0.address) ?? "") }
        }
        return showsListing && symbols.hasSource
            ? DisassemblyLine.listing(from: start, rows: count, symbols: symbols, wordAligned: true, read: read) { decode($0, 1).first }
            : decode(start, count)
    }

    /// A card's physical address as page and offset: >2A:F00: (SAMS), >0F:7FE0: (Myarc)
    private func cardLabel(_ physical: Int) -> String {
        guard let status = cardStatus else { return ">" }
        let page = (physical / status.pageSize) % max(status.pageCount, 1)
        return String(format: ">%0\(status.pageDigits)X:%0\(status.offsetDigits)X:", page, physical % status.pageSize)
    }

    private var physicalBase: Int { Int(cardPage) * cardPageSize + Int(cardOffset) }

    /// The CPU address of a byte shown, within the pool.
    private func address(ofOffset offset: Int) -> UInt16 {
        return UInt16((Int(startAddress) + offset) % pool.capacity)
    }

    private func canEdit(offset: Int) -> Bool {
        return isShowingCardPage || (editor.canEdit(address(ofOffset: offset)) && !showsGrommy2View(address(ofOffset: offset)))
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

        apply(position + rowOffset, newBytes, actionName: "Typing", select: false)
    }

    private func buildRows() -> [MemoryRow] {
        let rowCount = Self.size / Self.bytesPerRow
        let showsCardPage = isShowingCardPage
        let physicalBase = self.physicalBase
        return (0..<rowCount).map { row in
            let rowOffset = row * Self.bytesPerRow
            let rowAddress = UInt16(truncatingIfNeeded: Int(startAddress) + rowOffset)
            // A card page row is labeled with its physical address, page and offset: >2A:F00
            let address = showsCardPage ? cardLabel(physicalBase + rowOffset) : ">" + rowAddress.hex() + ":"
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
            return MemoryRow(id: row, address: address, hex: hex, ascii: ascii, isEditable: isEditable,
                             selected: selectedColumns(rowStart: position + rowOffset, count: Self.bytesPerRow),
                             bytesPerValue: wordOriented ? 2 : 1)
        }
    }

    // MARK: HexEditable

    var hexSpaceSize: Int {
        cardStatus.map { $0.pageCount * $0.pageSize } ?? min(pool.capacity, 0x10000)
    }

    var hexViewStart: Int { position }

    func hexPosition(row: Int, column: Int) -> Int? {
        let p = position + row * Self.bytesPerRow + column
        return (p < hexSpaceSize) ? p : nil
    }

    func readBytes(_ range: Range<Int>) -> [UInt8] {
        if isShowingCardPage, let card = shownCard {
            return range.map { card.physicalByte($0) }
        }
        let pool = self.pool
        return range.map { poolByte(pool, UInt16(truncatingIfNeeded: $0)) }
    }

    /// Only bytes that change are written (a VRAM edit marks the byte for its breakpoints).
    func writeBytes(_ position: Int, _ newBytes: [UInt8]) -> Bool {
        let old = readBytes(position..<(position + newBytes.count))
        let card = isShowingCardPage ? shownCard : nil
        TMS9900CPU.shared.synchronized {
            for (i, byte) in newBytes.enumerated() where byte != old[i] {
                if let card {
                    card.setPhysicalByte(position + i, byte)
                } else {
                    let address = UInt16(truncatingIfNeeded: position + i)
                    if (editor.canEdit(address) && !showsGrommy2View(address)) {
                        editor.write(address, byte)
                    }
                }
            }
        }
        refresh(force: true)
        return true
    }

    func revealHex(_ target: Int) {
        if (showsDisassembly) {
            showsDisassembly = false
        }
        guard !(position..<(position + Self.size)).contains(target) else { return }
        var start = target & ~(Self.bytesPerRow - 1)
        if let bank = hexPageBank, !isShowingCardPage {
            start = min(start, (start & ~(bank - 1)) + bank - Self.size)
        }
        show(at: min(max(start, 0), hexSpaceSize - Self.size))
    }
}

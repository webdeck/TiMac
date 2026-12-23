//
//  HeatMapViewModel.swift
//  TiMac
//
//  The Heat Map window: a minimap of a whole space (HeatMap) and a detail view of the rows
//  chosen on it, one pixel per byte, drawn as images. Reads green, writes red, execute blue.
//

import AppKit
import Foundation

struct HeatPixel: Equatable {
    var r: UInt8
    var g: UInt8
    var b: UInt8
}

enum HeatTab: String, CaseIterable, Identifiable {
    case cpu = "CPU"
    case vram = "VRAM"
    case grom = "GROM"
    // Last, next to its space picker
    case banked = "Banked"

    var id: String { rawValue }
}

@MainActor
@Observable
final class HeatMapViewModel: RefreshableViewModel {
    static let minimapWidth = 256
    static let maxDetailBytes = 0x4000
    static let defaultDetailBytes = 0x1000

    var selectedTab: HeatTab = .cpu { didSet { spaceChanged() } }
    /// The banked space shown (a HeatSpace name)
    var selectedBanked: String? = nil { didSet { spaceChanged() } }
    private(set) var bankedNames: [String] = []

    var showsRead = true { didSet { redraw() } }
    var showsWrite = true { didSet { redraw() } }
    var showsExecute = true { didSet { redraw() } }
    var mode: HeatMode = .count { didSet { refresh() } }
    var isLogScale = true { didSet { redraw() } }
    /// 1-60 s
    var rangeSeconds: Double = 10 { didSet { applyRange() } }
    var isSinceReset = false { didSet { applyRange() } }
    /// The detail's row; the view fits the cells to its width
    let bytesPerRow = 32

    // The space shown
    private(set) var spaceSize = 0x10000
    private(set) var bytesPerPixel = 1
    private(set) var minimapRows = 256
    private(set) var minimapImage: CGImage? = nil
    /// Spaces over 64K (SAMS, card RAM, GROM bases): the 4K chunks used, which are all the minimap
    /// shows, end to end. Empty: the minimap is the whole space.
    private(set) var usedChunks: [Int] = []
    /// Bytes the minimap shows: the used chunks, or the whole space
    private(set) var minimapSize = 0x10000
    /// Minimap rows where used chunks resume after a gap
    private(set) var minimapBreaks: [Int] = []
    /// The detail's rows: a byte range, whole minimap rows
    private(set) var detail: Range<Int> = 0x8000..<0x9000
    /// The detail's colors, a byte each
    private(set) var detailPixels: [HeatPixel] = []
    private(set) var elapsed = 0.0
    private(set) var isRecording = false

    @ObservationIgnored private var minimapValues: [HeatValue] = []
    @ObservationIgnored private var detailValues: [HeatValue] = []
    @ObservationIgnored private var spaceMax = HeatValue()
    @ObservationIgnored private var detailFor: [String: Range<Int>] = [:]

    init() {
        rangeSeconds = Double(HeatMap.shared.rangeSeconds)
    }

    var space: HeatSpace? {
        let map = HeatMap.shared
        switch selectedTab {
        case .cpu: return map.cpu
        case .vram: return map.vram
        case .grom: return map.grom
        case .banked:
            let spaces = map.bankedSpaces
            return spaces.first { $0.name == selectedBanked }
        }
    }

    /// Bytes in one minimap row
    var minimapRowBytes: Int { Self.minimapWidth * bytesPerPixel }

    private func applyRange() {
        HeatMap.shared.rangeSeconds = isSinceReset ? 0 : Int(rangeSeconds.rounded())
        refresh()
    }

    private func spaceChanged() {
        refresh()
    }

    func reset() {
        HeatMap.shared.reset()
        refresh()
    }

    func refresh() {
        let map = HeatMap.shared
        update(\.isRecording, to: map.isRecording)
        update(\.elapsed, to: (map.elapsedSeconds * 10).rounded() / 10)
        var names = map.bankedSpaces.map(\.name)
        // A space a reset cleared stays chosen (empty) until it's used again
        if let chosen = selectedBanked, !names.contains(chosen) {
            names = (names + [chosen]).sorted()
        }
        update(\.bankedNames, to: names)
        if (selectedTab == .banked && selectedBanked == nil && !names.isEmpty) {
            selectedBanked = names.first   // refreshes again
            return
        }
        guard let space = space else {
            minimapImage = nil
            detailPixels = []
            update(\.usedChunks, to: [])
            update(\.minimapBreaks, to: [])
            return
        }
        let size = space.size
        let chunks = size > 0x10000 ? map.usedChunks(space) : []
        let shown = chunks.isEmpty ? size : chunks.count * HeatSpace.chunkSize
        var bpp = 1
        while (shown > Self.minimapWidth * Self.minimapWidth * bpp) { bpp *= 2 }
        update(\.spaceSize, to: size)
        update(\.usedChunks, to: chunks)
        update(\.minimapSize, to: shown)
        update(\.bytesPerPixel, to: bpp)
        update(\.minimapRows, to: max(1, (shown + Self.minimapWidth * bpp - 1) / (Self.minimapWidth * bpp)))
        let breaks = chunks.indices.dropFirst().filter { chunks[$0] != chunks[$0 - 1] + 1 }
            .map { $0 * HeatSpace.chunkSize / bpp / Self.minimapWidth }
        update(\.minimapBreaks, to: breaks)

        // The default isn't kept, so it follows the first use until rows are chosen
        let clamped = clampDetail(detailFor[space.name] ?? defaultDetail(for: space))
        if (clamped != detail) { detail = clamped }

        if (chunks.isEmpty) {
            let mini = map.sample(space, start: 0, cells: minimapRows * Self.minimapWidth, bytesPerCell: bpp, mode: mode)
            minimapValues = mini.values
            spaceMax = mini.max
        } else {
            var values: [HeatValue] = []
            var top = HeatValue()
            for c in chunks {
                let part = map.sample(space, start: c * HeatSpace.chunkSize, cells: HeatSpace.chunkSize / bpp, bytesPerCell: bpp, mode: mode)
                values += part.values
                top.formMax(part.max)
            }
            values += [HeatValue](repeating: HeatValue(), count: max(0, minimapRows * Self.minimapWidth - values.count))
            minimapValues = values
            spaceMax = top
        }
        detailValues = map.sample(space, start: detail.lowerBound, cells: detail.count, bytesPerCell: 1, mode: mode).values
        redraw()
    }

    /// Until rows are chosen: the scratchpad for the CPU, otherwise the first 4K used (an 8 MB
    /// SAMS starts at page >0A in XB, a sliver of the minimap).
    private func defaultDetail(for space: HeatSpace) -> Range<Int> {
        let start = (space === HeatMap.shared.cpu) ? 0x8000 : (HeatMap.shared.firstUsed(space) ?? 0) & ~(Self.defaultDetailBytes - 1)
        return start..<(start + Self.defaultDetailBytes)
    }

    private func clampDetail(_ range: Range<Int>) -> Range<Int> {
        let row = bytesPerRow
        var start = max(0, range.lowerBound) & ~(row - 1)
        var count = min(max(range.count, row), Self.maxDetailBytes, spaceSize)
        count = (count + row - 1) & ~(row - 1)
        start = min(start, max(0, spaceSize - count))
        return start..<(start + count)
    }

    /// The space offset of a minimap byte (the used chunks are end to end).
    private func offset(ofMinimap position: Int) -> Int {
        guard !usedChunks.isEmpty else { return position }
        let i = min(max(position, 0) / HeatSpace.chunkSize, usedChunks.count - 1)
        return usedChunks[i] * HeatSpace.chunkSize + position % HeatSpace.chunkSize
    }

    /// Where a space offset is on the minimap, or nil in a chunk it leaves out.
    func minimapPosition(_ offset: Int) -> Int? {
        guard !usedChunks.isEmpty else { return offset }
        guard let i = usedChunks.firstIndex(of: offset / HeatSpace.chunkSize) else { return nil }
        return i * HeatSpace.chunkSize + offset % HeatSpace.chunkSize
    }

    /// Chooses the detail rows from a drag on the minimap (pixel rows, top to bottom): from the
    /// first byte dragged, as many bytes as the rows hold (16K at most).
    func selectMinimapRows(_ from: Int, _ to: Int) {
        let first = max(0, min(from, to))
        let last = min(minimapRows - 1, max(from, to))
        let start = offset(ofMinimap: first * minimapRowBytes)
        setDetail(start..<(start + min((last - first + 1) * minimapRowBytes, Self.maxDetailBytes)))
    }

    /// Centers the default-sized detail on a minimap pixel (a click).
    func selectMinimapPoint(row: Int, column: Int) {
        let offset = offset(ofMinimap: row * minimapRowBytes + column * bytesPerPixel)
        let count = max(Self.defaultDetailBytes, min(minimapRowBytes, Self.maxDetailBytes))
        setDetail((offset - count / 2)..<(offset + count / 2))
    }

    private func setDetail(_ range: Range<Int>) {
        guard let space = space else { return }
        detailFor[space.name] = clampDetail(range)
        refresh()
    }

    // MARK: Drawing

    private func intensity(_ v: Float, _ top: Float) -> Float {
        guard v > 0, top > 0 else { return 0 }
        // Anything used stays visible next to a busy loop
        let floor: Float = 0.2
        if (mode == .recency) { return v }
        return max(floor, isLogScale ? log1p(v) / log1p(top) : v / top)
    }

    private func pixel(_ v: HeatValue) -> HeatPixel {
        func byte(_ on: Bool, _ value: Float, _ top: Float) -> UInt8 {
            on ? UInt8(min(255, (intensity(value, top) * 255).rounded())) : 0
        }
        return HeatPixel(r: byte(showsWrite, v.write, spaceMax.write),
                         g: byte(showsRead, v.read, spaceMax.read),
                         b: byte(showsExecute, v.execute, spaceMax.execute))
    }

    private func image(_ values: [HeatValue], width: Int) -> CGImage? {
        let height = values.count / width
        guard height > 0 else { return nil }
        var data = [UInt8](repeating: 255, count: width * height * 4)
        for (i, v) in values.prefix(width * height).enumerated() {
            let p = pixel(v)
            data[4 * i] = p.r
            data[4 * i + 1] = p.g
            data[4 * i + 2] = p.b
        }
        guard let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private func redraw() {
        minimapImage = image(minimapValues, width: Self.minimapWidth)
        update(\.detailPixels, to: detailValues.map(pixel))
    }

    // MARK: A byte

    /// The address label of an offset in the space shown.
    var spaceName: String? { space?.name }

    func label(_ offset: Int) -> String {
        guard let space = space else { return "" }
        switch space.name {
        case "Cartridge ROM":
            return String(format: "bank %d >%04X", offset / Module.bankSize, 0x6000 + offset % Module.bankSize)
        case "GROM bases":
            return String(format: "base %d >%04X", offset >> 16, offset & 0xffff)
        default:
            if let card = card(for: space) {
                let size = card.cardRAMStatus.pageSize
                if (card.cardRAMStatus.pageCount == 1) { return String(format: ">%04X", offset) }
                return String(format: "page >%X +>%04X", offset / size, offset % size)
            }
            return String(format: spaceSize > 0x10000 ? ">%05X" : ">%04X", offset)
        }
    }

    /// The tooltip for a byte of the detail.
    func tooltip(_ offset: Int) -> String {
        guard let space = space else { return "" }
        let d = HeatMap.shared.detail(space, offset)
        var lines = [label(offset)]
        let rangeName = isSinceReset ? "since reset" : "in \(Int(rangeSeconds.rounded())) s"
        for layer in HeatLayer.allCases {
            let name = ["Read", "Write", "Execute"][layer.rawValue]
            var line = "\(name): \(d.windowCounts[layer.rawValue]) \(rangeName), \(d.totals[layer.rawValue]) total"
            if let age = d.ageSeconds[layer.rawValue] {
                line += String(format: ", last %.1f s ago", age)
            }
            lines.append(line)
        }
        if let pc = d.lastPC {
            lines.append(String(format: "Last by PC >%04X", pc))
        }
        return lines.joined(separator: "\n")
    }

    /// The Memory Explorer's view of a banked space: a card's RAM pages, or a card's DSR.
    private func card(for space: HeatSpace) -> PagedCardRAM? {
        MemoryBus.shared.pagedCards.first { "\($0.cardRAMStatus.name) RAM" == space.name }
            ?? MemoryBus.shared.dsrViews.first { $0.cardRAMStatus.name == space.name }
    }

    /// Opens the Module Explorer on the ROM bank holding a "Cartridge ROM" offset (bank * 8K +
    /// address - >6000): the bank at that offset in the ROM image, else the one mapped at the address.
    private func revealCartridgeROM(_ offset: Int) {
        let app = AppModel.shared
        let explorer = app.moduleExplorerViewModel
        explorer.refresh(force: true)   // its banks, if the window hasn't been open
        let roms = explorer.banks.filter { !$0.isGROM && !$0.isWritable }
        let address = 0x6000 + offset % Module.bankSize
        if let bank = roms.first(where: { ($0.offset..<($0.offset + $0.size)).contains(offset) && ($0.address..<($0.address + $0.size)).contains(address) })
            ?? roms.first(where: { explorer.mappedBankIDs.contains($0.id) && ($0.address..<($0.address + $0.size)).contains(address) }) {
            explorer.selectedBankID = bank.id
            explorer.revealHex(address - bank.address)
        }
        app.openWindowAction?(.moduleExplorer)
    }

    /// Whether a click on the detail opens an explorer for this space.
    var canReveal: Bool {
        guard let space = space else { return false }
        return selectedTab != .banked || space.name == "GROM bases" || space.name == "Cartridge ROM" || card(for: space) != nil
    }

    /// Opens the explorer showing the byte (the Memory Explorer's card page for card RAM).
    func reveal(_ offset: Int) {
        guard let space = space else { return }
        let app = AppModel.shared
        switch selectedTab {
        case .cpu:
            app.cpuMemoryViewModel.source = .cpu
            app.cpuMemoryViewModel.revealHex(offset)
            app.openWindowAction?(.memoryExplorer)
        case .vram:
            app.vdpViewModel.selectedTab = .vram
            if (VDP.current.v9938State != nil) {
                app.v9938MemoryViewModel.showCardPage(V9938VRAMPages.name, offset / V9938VRAMPages.pageSize)
                app.v9938MemoryViewModel.revealHex(offset)
            } else {
                app.vdpMemoryViewModel.revealHex(offset)
            }
            app.openWindowAction?(.vdpExplorer)
        case .grom:
            app.gromMemoryViewModel.revealHex(offset)
            app.openWindowAction?(.gromExplorer)
        case .banked:
            if (space.name == "GROM bases") {
                app.gromMemoryViewModel.revealHex(offset & 0xffff)
                app.openWindowAction?(.gromExplorer)
            } else if (space.name == "Cartridge ROM") {
                revealCartridgeROM(offset)
            } else if let card = card(for: space) {
                let status = card.cardRAMStatus
                app.cpuMemoryViewModel.showCardPage(status.name, offset / status.pageSize)
                app.cpuMemoryViewModel.revealHex(offset)
                app.openWindowAction?(.memoryExplorer)
            }
        }
    }
}

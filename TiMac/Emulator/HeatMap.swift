//
//  HeatMap.swift
//  TiMac
//
//  The Heat Map window's store: CPU reads, writes and instruction fetches per byte, in the CPU's
//  address space, banked memory (SAMS, card RAM, cartridge ROM banks, GROM bases, DSR spaces),
//  VRAM and GROM. Recorded only while the window is open or the MCP `heatmap` tool asks, so the
//  CPU thread pays one Bool test otherwise. Time is emulated: CPU cycles, 60 ticks a second.
//
//  Counts over a time range: each emulated second's counts become a sparse list of deltas in a
//  ring of the last 60 seconds; `window` holds the sum over the chosen range and is rebuilt from
//  the ring when the range changes. Memory is allocated per 4K chunk on first touch, so an 8 MB
//  SAMS costs only where it's used.
//

import Foundation

enum HeatLayer: Int, CaseIterable {
    case read, write, execute
}

/// One address space of the heat map.
final class HeatSpace {
    static let chunkBits = 12
    static let chunkSize = 1 << chunkBits
    static let chunkMask = chunkSize - 1
    private static let layers = HeatLayer.allCases.count

    let name: String
    /// The address space's size; grows to cover the highest offset touched.
    fileprivate(set) var size: Int

    fileprivate final class Chunk {
        // Per layer, `layer * chunkSize + offset`
        var current = [UInt32](repeating: 0, count: HeatSpace.layers * HeatSpace.chunkSize)
        var window = [UInt32](repeating: 0, count: HeatSpace.layers * HeatSpace.chunkSize)
        var total = [UInt32](repeating: 0, count: HeatSpace.layers * HeatSpace.chunkSize)
        var lastTick = [UInt32](repeating: 0, count: HeatSpace.layers * HeatSpace.chunkSize)
        var lastPC = [UInt16](repeating: 0, count: HeatSpace.chunkSize)
        /// Offsets in the chunk with a count this second
        var touched: [Int32] = []
    }

    fileprivate var chunks: [Chunk?] = []
    fileprivate var touchedChunks: [Int] = []
    /// Per second, packed deltas: offset << 32 | layer << 30 | count
    fileprivate var ring = [[UInt64]](repeating: [], count: HeatMap.retainedSeconds)
    /// The second each ring slot holds, -1 when empty
    fileprivate var ringSecond = [Int](repeating: -1, count: HeatMap.retainedSeconds)

    init(name: String, size: Int) {
        self.name = name
        self.size = size
    }

    fileprivate func record(_ offset: Int, _ layer: HeatLayer, tick: UInt32, pc: UInt16) {
        let c = offset >> Self.chunkBits
        if (c >= chunks.count) {
            chunks += [Chunk?](repeating: nil, count: c + 1 - chunks.count)
        }
        let chunk: Chunk
        if let existing = chunks[c] {
            chunk = existing
        } else {
            chunk = Chunk()
            chunks[c] = chunk
            size = max(size, (c + 1) << Self.chunkBits)
        }
        let o = offset & Self.chunkMask
        let i = layer.rawValue * Self.chunkSize + o
        if (chunk.current[o] == 0 && chunk.current[Self.chunkSize + o] == 0 && chunk.current[2 * Self.chunkSize + o] == 0) {
            if (chunk.touched.isEmpty) {
                touchedChunks.append(c)
            }
            chunk.touched.append(Int32(o))
        }
        chunk.current[i] &+= 1
        if (chunk.total[i] != .max) {
            chunk.total[i] += 1
        }
        chunk.lastTick[i] = tick
        chunk.lastPC[o] = pc
    }

    /// Ends a second: its counts go into the ring (slot `second % 60`) and, with a range, the
    /// window, which drops the second that ages out.
    fileprivate func closeSecond(_ second: Int, range: Int) {
        let slot = second % HeatMap.retainedSeconds
        let oldSecond = second - range
        if (range > 0 && oldSecond >= 0 && ringSecond[oldSecond % HeatMap.retainedSeconds] == oldSecond) {
            apply(ring[oldSecond % HeatMap.retainedSeconds], sign: -1)
        }
        var deltas: [UInt64] = []
        for c in touchedChunks {
            guard let chunk = chunks[c] else { continue }
            for o32 in chunk.touched {
                let o = Int(o32)
                for layer in 0..<Self.layers {
                    let i = layer * Self.chunkSize + o
                    let count = chunk.current[i]
                    if (count != 0) {
                        deltas.append(UInt64((c << Self.chunkBits) | o) << 32 | UInt64(layer) << 30 | UInt64(min(count, 0x3fff_ffff)))
                        if (range > 0) {
                            chunk.window[i] &+= count
                        }
                        chunk.current[i] = 0
                    }
                }
            }
            chunk.touched.removeAll(keepingCapacity: true)
        }
        touchedChunks.removeAll(keepingCapacity: true)
        ring[slot] = deltas
        ringSecond[slot] = second
    }

    private func apply(_ deltas: [UInt64], sign: Int) {
        for d in deltas {
            let offset = Int(d >> 32)
            let layer = Int((d >> 30) & 3)
            let count = UInt32(d & 0x3fff_ffff)
            guard let chunk = chunks[offset >> Self.chunkBits] else { continue }
            let i = layer * Self.chunkSize + (offset & Self.chunkMask)
            chunk.window[i] = (sign > 0) ? chunk.window[i] &+ count : chunk.window[i] &- count
        }
    }

    /// The window as the sum of the closed seconds after `lastClosed - range`.
    fileprivate func rebuildWindow(lastClosed: Int, range: Int) {
        for chunk in chunks {
            guard let chunk = chunk else { continue }
            for i in chunk.window.indices { chunk.window[i] = 0 }
        }
        guard range > 0 else { return }
        for slot in 0..<HeatMap.retainedSeconds where ringSecond[slot] > lastClosed - range && ringSecond[slot] >= 0 {
            apply(ring[slot], sign: 1)
        }
    }
}

/// How the heat map turns an address's history into a value.
enum HeatMode: String, CaseIterable {
    /// Accesses in the range (or since reset)
    case count
    /// 1 at the last access, fading to 0 over the range
    case recency
}

/// What a byte of a space shows: per layer, a count or a recency (0-1).
struct HeatValue: Equatable {
    var read: Float = 0
    var write: Float = 0
    var execute: Float = 0

    subscript(layer: HeatLayer) -> Float {
        get { [read, write, execute][layer.rawValue] }
        set {
            switch layer {
            case .read: read = newValue
            case .write: write = newValue
            case .execute: execute = newValue
            }
        }
    }

    mutating func formMax(_ other: HeatValue) {
        read = max(read, other.read)
        write = max(write, other.write)
        execute = max(execute, other.execute)
    }
}

/// One byte's history, for the detail view's tooltip and the MCP tool.
struct HeatDetail {
    var windowCounts: [UInt32]   // per layer: in the range, with the open second
    var totals: [UInt32]         // per layer: since reset
    var ageSeconds: [Double?]    // per layer: since the last access, nil if never
    var lastPC: UInt16?
}

final class HeatMap {
    static let shared = HeatMap()
    static let ticksPerSecond = 60
    static let cyclesPerTick = 3_000_000 / ticksPerSecond
    static let retainedSeconds = 60

    /// Read on the CPU thread without the lock: a stale value only records or skips one more access.
    private(set) var isRecording = false
    /// The Heat Map window is open
    var isWindowOpen = false { didSet { updateRecording() } }
    /// The MCP tool's record/stop
    var isRecordRequested = false { didSet { updateRecording() } }

    private let lock = NSLock()
    let cpu = HeatSpace(name: "CPU", size: 0x10000)
    let vram = HeatSpace(name: "VRAM", size: 0x4000)
    let grom = HeatSpace(name: "GROM", size: 0x10000)
    private var banked: [String: HeatSpace] = [:]

    /// 1-60 seconds, or 0 for since reset
    private var range = 10
    private var tick: UInt32 = 1          // 0 means never
    private var resetTick: UInt32 = 1
    private var cycles = 0
    private var second = 0                // the open second

    private func updateRecording() {
        isRecording = isWindowOpen || isRecordRequested
    }

    private var allSpaces: [HeatSpace] { [cpu, vram, grom] + banked.values }

    /// The banked spaces touched since reset, by name.
    var bankedSpaces: [HeatSpace] {
        lock.withLock { banked.values.sorted { $0.name < $1.name } }
    }

    /// The range in seconds (1-60), or 0 for since reset.
    var rangeSeconds: Int {
        get { lock.withLock { range } }
        set {
            let r = min(max(newValue, 0), Self.retainedSeconds)
            lock.withLock {
                guard r != range else { return }
                range = r
                for space in allSpaces {
                    space.rebuildWindow(lastClosed: second - 1, range: r)
                }
            }
        }
    }

    /// Emulated seconds recorded since reset (while recording).
    var elapsedSeconds: Double {
        lock.withLock { Double(tick - resetTick) / Double(Self.ticksPerSecond) }
    }

    func reset() {
        lock.withLock {
            for space in [cpu, vram, grom] {
                space.chunks = []
                space.touchedChunks = []
                space.ring = [[UInt64]](repeating: [], count: Self.retainedSeconds)
                space.ringSecond = [Int](repeating: -1, count: Self.retainedSeconds)
            }
            cpu.size = 0x10000
            vram.size = 0x4000
            grom.size = 0x10000
            banked = [:]
            resetTick = tick
        }
    }

    // MARK: Recording (CPU thread)

    /// Emulated time: the CPU's cycles. Called only while recording.
    func advance(cycles count: Int) {
        cycles += count
        guard cycles >= Self.cyclesPerTick else { return }
        lock.withLock {
            while (cycles >= Self.cyclesPerTick) {
                cycles -= Self.cyclesPerTick
                tick &+= 1
                if (Int(tick - resetTick) % Self.ticksPerSecond == 0) {
                    for space in allSpaces {
                        space.closeSecond(second, range: range)
                    }
                    second += 1
                }
            }
        }
    }

    /// Bytes of one access in one space, and optionally one banked location (same layer).
    func record(_ space: HeatSpace, _ offset: Int, count: Int = 1, _ layer: HeatLayer, pc: UInt16,
                banked: (name: String, size: Int, offset: Int)? = nil) {
        lock.withLock {
            for i in 0..<count {
                space.record(offset + i, layer, tick: tick, pc: pc)
            }
            if let b = banked {
                let s = bankedSpace(b.name, size: b.size)
                for i in 0..<count {
                    s.record(b.offset + i, layer, tick: tick, pc: pc)
                }
            }
        }
    }

    /// A byte of a space the CPU and console GROM maps don't have (the P-Code card's GROMs).
    func recordBanked(_ name: String, size: Int, offset: Int, _ layer: HeatLayer, pc: UInt16) {
        lock.withLock { bankedSpace(name, size: size).record(offset, layer, tick: tick, pc: pc) }
    }

    private func bankedSpace(_ name: String, size: Int) -> HeatSpace {
        if let s = banked[name] { return s }
        let s = HeatSpace(name: name, size: size)
        banked[name] = s
        return s
    }

    // MARK: Reading (main thread)

    private func value(_ chunk: HeatSpace.Chunk, _ o: Int, mode: HeatMode) -> HeatValue {
        var v = HeatValue()
        let span = (range > 0) ? Float(range * Self.ticksPerSecond) : Float(max(tick - resetTick, 1))
        for layer in HeatLayer.allCases {
            let i = layer.rawValue * HeatSpace.chunkSize + o
            switch mode {
            case .count:
                v[layer] = Float(range > 0 ? chunk.window[i] &+ chunk.current[i] : chunk.total[i])
            case .recency:
                let last = chunk.lastTick[i]
                if (last != 0) {
                    v[layer] = max(0, 1 - Float(tick - last) / span)
                }
            }
        }
        return v
    }

    /// `cells` values from `start`, each the maximum over `bytesPerCell` bytes, and the maximum
    /// over all of them. Locks one 4K chunk at a time, so the CPU thread never waits long.
    func sample(_ space: HeatSpace, start: Int, cells: Int, bytesPerCell: Int, mode: HeatMode) -> (values: [HeatValue], max: HeatValue) {
        var values = [HeatValue](repeating: HeatValue(), count: cells)
        let end = start + cells * bytesPerCell
        var c = start >> HeatSpace.chunkBits
        while (c << HeatSpace.chunkBits < end) {
            let more: Bool = lock.withLock {
                guard c < space.chunks.count else { return false }
                if let chunk = space.chunks[c] {
                    let from = max(start, c << HeatSpace.chunkBits)
                    let to = min(end, (c + 1) << HeatSpace.chunkBits)
                    for a in from..<to {
                        values[(a - start) / bytesPerCell].formMax(value(chunk, a & HeatSpace.chunkMask, mode: mode))
                    }
                }
                return true
            }
            guard more else { break }
            c += 1
        }
        var top = HeatValue()
        for v in values { top.formMax(v) }
        return (values, top)
    }

    /// The 4K chunks with any history, in order.
    func usedChunks(_ space: HeatSpace) -> [Int] {
        lock.withLock { space.chunks.indices.filter { space.chunks[$0] != nil } }
    }

    /// The lowest offset with any history, or nil for an unused space.
    func firstUsed(_ space: HeatSpace) -> Int? {
        lock.withLock {
            guard let c = space.chunks.firstIndex(where: { $0 != nil }), let chunk = space.chunks[c] else { return nil }
            let n = HeatSpace.chunkSize
            let o = (0..<n).first { chunk.total[$0] != 0 || chunk.total[n + $0] != 0 || chunk.total[2 * n + $0] != 0 } ?? 0
            return (c << HeatSpace.chunkBits) | o
        }
    }

    func detail(_ space: HeatSpace, _ offset: Int) -> HeatDetail {
        lock.withLock {
            let none = HeatDetail(windowCounts: [0, 0, 0], totals: [0, 0, 0], ageSeconds: [nil, nil, nil], lastPC: nil)
            let c = offset >> HeatSpace.chunkBits
            guard c < space.chunks.count, let chunk = space.chunks[c] else { return none }
            let o = offset & HeatSpace.chunkMask
            var d = none
            for layer in HeatLayer.allCases {
                let i = layer.rawValue * HeatSpace.chunkSize + o
                d.windowCounts[layer.rawValue] = range > 0 ? chunk.window[i] &+ chunk.current[i] : chunk.total[i]
                d.totals[layer.rawValue] = chunk.total[i]
                if (chunk.lastTick[i] != 0) {
                    d.ageSeconds[layer.rawValue] = Double(tick - chunk.lastTick[i]) / Double(Self.ticksPerSecond)
                }
            }
            if (d.totals.contains { $0 > 0 }) {
                d.lastPC = chunk.lastPC[o]
            }
            return d
        }
    }

    /// The `limit` hottest bytes of a space for the chosen layers (count mode), hottest first.
    func top(_ space: HeatSpace, layers: [HeatLayer], limit: Int) -> [(offset: Int, count: UInt32)] {
        var found: [(offset: Int, count: UInt32)] = []
        var c = 0
        while (lock.withLock({ c < space.chunks.count })) {
            lock.withLock {
                guard let chunk = space.chunks[c] else { return }
                for o in 0..<HeatSpace.chunkSize {
                    var sum: UInt32 = 0
                    for layer in layers {
                        let i = layer.rawValue * HeatSpace.chunkSize + o
                        sum &+= range > 0 ? chunk.window[i] &+ chunk.current[i] : chunk.total[i]
                    }
                    if (sum > 0) {
                        found.append(((c << HeatSpace.chunkBits) | o, sum))
                    }
                }
            }
            c += 1
        }
        return Array(found.sorted { $0.count > $1.count || ($0.count == $1.count && $0.offset < $1.offset) }.prefix(limit))
    }
}

// MARK: The bus's side: where an access lands

extension MemoryBus {
    /// A CPU read, write or fetch of a byte or word at `address`: the CPU space, and the banked
    /// memory behind it. Ports (>8400->9FFF), the SAMS mapper registers and card registers aren't memory.
    func recordHeat(_ address: UInt16, isByte: Bool, _ layer: HeatLayer) {
        var addr = isByte ? address : (address & 0xfffe)
        let count = isByte ? 1 : 2
        var cpuAddr = addr
        let pc = TMS9900CPU.shared.instrPC
        var banked: (name: String, size: Int, offset: Int)? = nil
        if let board {
            switch board.place(addr, isRead: layer != .write) {
            case .register:
                return
            case .onChip, .other:
                HeatMap.shared.record(HeatMap.shared.cpu, Int(addr), count: count, layer, pc: pc)
                return
            case .memory(let offset):
                HeatMap.shared.record(HeatMap.shared.cpu, Int(addr), count: count, layer, pc: pc, banked: Self.boardHeat(board, offset))
                return
            case .box(let address):
                // Beside the cards' memory there are only registers
                guard address >= 0x4000 && address < 0x8000 else { return }
                addr = address
            }
        } else if (addr >= 0x8400 && addr < 0xa000) {
            return
        } else if (addr >= 0x8000 && addr < 0x8400 && !sgcpu.isEnabled) {
            cpuAddr = 0x8300 | (addr & 0x00ff)   // the scratchpad mirrors
        }
        func cardRAM(_ card: PagedCardRAM) -> (name: String, size: Int, offset: Int)? {
            guard let offset = card.ramHeatOffset(addr) else { return nil }
            let status = card.cardRAMStatus
            return ("\(status.name) RAM", status.pageSize * status.pageCount, offset)
        }
        if (addr >= 0x4000 && addr < 0x6000) {
            if (sams.isEnabled && sams.isMapperAccessEnabled) {
                return
            }
            guard let dsr = activeDSRMemory else {
                return
            }
            if let card = dsr as? PagedCardRAM, let ram = cardRAM(card) {
                banked = ram   // the Horizon's RAM disk pages
            } else if let offset = dsr.heatOffset(addr - DSRMemoryPool.dsrMemoryOffset) {
                banked = (dsr.dsrViewName, DSRMemoryPool.dsrMemorySize, offset)
            } else {
                return   // a card register
            }
        } else if (addr >= 0x6000 && addr < 0x8000) {
            if horizon.isEnabled, let ram = cardRAM(horizon) {
                banked = ram   // RAMBO
            } else if let m = module {
                banked = ("Cartridge ROM", Module.bankSize, m.currentRomBank * Module.bankSize + Int(addr - 0x6000))
            }
        } else if (SAMSMemory.isRAMAddress(addr)) {
            if (sams.isEnabled) {
                banked = cardRAM(sams)
            } else if let card = mainMemory.cardRAM as? PagedCardRAM {
                banked = cardRAM(card)
            }
        }
        HeatMap.shared.record(HeatMap.shared.cpu, Int(cpuAddr), count: count, layer, pc: pc, banked: banked)
    }

    private static func boardHeat(_ board: ComputerBoard, _ offset: Int) -> (name: String, size: Int, offset: Int) {
        ("\(board.cardRAMStatus.name) RAM", board.physicalSize, offset)
    }

    /// A GROM port read or write at `gromAddress`, through GROM base `base` (0-15).
    func recordGROMHeat(_ gromAddress: UInt16, base: Int, _ layer: HeatLayer) {
        let pc = TMS9900CPU.shared.instrPC
        HeatMap.shared.record(HeatMap.shared.grom, Int(gromAddress), layer, pc: pc,
                              banked: geneve.map { Self.boardHeat($0, GeneveBoard.physicalGROMOffset(gromAddress)) }
                                  ?? ("GROM bases", 0x10000 * 16, base * 0x10000 + Int(gromAddress)))
    }

    /// A VRAM read or write through the VDP ports.
    func recordVRAMHeat(_ vramAddress: Int, _ layer: HeatLayer) {
        HeatMap.shared.record(HeatMap.shared.vram, vramAddress, layer, pc: TMS9900CPU.shared.instrPC)
    }
}

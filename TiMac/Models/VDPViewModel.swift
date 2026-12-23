//
//  VDPViewModel.swift
//  TiMac
//
//  Created by Mike Riccio on 2/11/24.
//

import Foundation
import CoreGraphics


@MainActor
@Observable
final class VDPViewModel: RefreshableViewModel {
    /// The VDP fitted, which Settings can change.
    private var vdp: VideoDisplayProcessor { VDP.current }
    @ObservationIgnored private let cpu = TMS9900CPU.shared

    /// True while `refresh()` is writing values read from the VDP. The editable
    /// properties below only forward user edits to the VDP when this is false.
    @ObservationIgnored private var isRefreshing = false

    // MARK: Editable fields (writes are honoured only while the CPU is paused)

    var vdpAddress: UInt16 = 0 {
        didSet { applyEdit { vdp.address = vdpAddress } }
    }

    var reg0: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(0, reg0) } }
    }

    var reg1: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(1, reg1) } }
    }

    var reg2: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(2, reg2) } }
    }

    var reg3: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(3, reg3) } }
    }

    var reg4: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(4, reg4) } }
    }

    var reg5: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(5, reg5) } }
    }

    var reg6: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(6, reg6) } }
    }

    var reg7: UInt8 = 0 {
        didSet { applyEdit { vdp.setRegister(7, reg7) } }
    }

    var debug: Bool = SettingsModel.getDebugVDP() {
        didSet {
            guard !isRefreshing else { return }
            vdp.debug = debug
        }
    }

    /// Layers left out of the picture; nil for the built-in VDP. A view setting, so it can be
    /// changed while running.
    var layerMask: VDPLayerMask? = nil {
        didSet {
            guard !isRefreshing else { return }
            vdp.layerMask = layerMask
        }
    }

    /// The tab shown. Table images and the disassembly are only built for their own tab.
    var selectedTab: VDPTab = .registers {
        didSet { refresh() }
    }

    // MARK: Read-only fields

    /// Register edits only take effect while the CPU is paused.
    private(set) var isCPURunning = false

    /// The VDP alone sets and clears its status, so it isn't editable.
    private(set) var statusReg: UInt8 = 0

    private(set) var chipName = ""
    private(set) var chipType = VDPType.tms9918a
    /// The pre-A part: no Graphics II (M3 isn't decoded) and so no bitmap modes.
    var isTMS9918: Bool { chipType == .tms9918 }
    private(set) var isUnlocked = false
    private(set) var mode: TMS9918AVDPMode = .graphics1

    private(set) var screenBaseAddr: UInt16 = 0
    private(set) var screenLastAddr: UInt16 = 0
    private(set) var colorBaseAddr: UInt16 = 0
    private(set) var colorLastAddr: UInt16 = 0
    private(set) var characterPatternBaseAddr: UInt16 = 0
    private(set) var characterPatternLastAddr: UInt16 = 0
    private(set) var spriteAttributeBaseAddr: UInt16 = 0
    private(set) var spriteAttributeLastAddr: UInt16 = 0
    private(set) var spritePatternBaseAddr: UInt16 = 0
    private(set) var spritePatternLastAddr: UInt16 = 0

    private(set) var numActiveSprites = 0
    private(set) var fifthSpriteNumber: String = "  "

    // MARK: F18A (an F18A-class chip, unlocked)
    //
    // Kept apart so each part of the F18A panel re-renders only when its own values change:
    // the status counters change on every refresh, the palette rarely.

    /// The F18A panel is shown (and the window is wider).
    private(set) var hasF18A = false
    private(set) var f18aRegisters = [UInt8](repeating: 0, count: 64)
    private(set) var f18aStatus = [UInt8](repeating: 0, count: 16)
    private(set) var f18aPalette = [UInt16](repeating: 0, count: 64)
    private(set) var gpu = F18AGPUState()
    private(set) var disassembly: [TMS9900Disassembler.Line] = []
    private(set) var memoryRegions: [VDPDebugRegion] = []
    private(set) var configBytes: [UInt8]? = nil

    // MARK: V9938, split up for the same reason

    /// Nil unless a V9938 answers
    private(set) var v9938: V9938Registers? = nil
    private(set) var v9938Status = [UInt8](repeating: 0, count: 10)
    private(set) var v9938Palette = [UInt16](repeating: 0, count: 16)
    private(set) var v9938Command = V9938State.Command()
    private(set) var v9938Address = 0
    /// Graphic 4 to 7's pages, for the Tables tab
    private(set) var pageImages: [CGImage] = []

    // MARK: Tables and Sprites tabs

    private(set) var nameTableImage: CGImage? = nil
    private(set) var patternTableImage: CGImage? = nil
    private(set) var sprites: [VDPSpriteRow] = []
    /// What the images were last drawn from, so unchanged VRAM isn't redrawn 20 times a second.
    @ObservationIgnored private var drawnFrom: (vram: [UInt8], registers: [UInt8], palette: [UInt16], tab: VDPTab)? = nil

    /// The tabs this chip has: the F18A's only while it's unlocked, the configuration only on a PICO9918.
    var tabs: [VDPTab] {
        if (v9938 != nil) { return [.registers, .command, .palette, .status, .tables, .sprites, .vram] }
        var tabs: [VDPTab] = [.registers]
        if (hasF18A) {
            tabs += [.enhanced, .palette, .status, .gpu]
        }
        tabs += [.tables, .sprites, hasF18A ? .memory : .vram]
        if (configBytes != nil) {
            tabs.append(.config)
        }
        return tabs
    }

    /// The colours tables are drawn in: the live palette while unlocked, else the TMS9918A's.
    var drawingPalette: [UInt16] {
        hasF18A ? Array(f18aPalette.prefix(16)) : VDPTileRenderer.classicPalette
    }


    /// Forwards a user edit to the VDP when the CPU is paused, then re-reads so the
    /// field shows the value that actually took effect.
    private func applyEdit(_ write: () -> Void) {
        guard !isRefreshing, !cpu.isRunning else { return }
        write()
        refresh()
    }

    /// An F18A (VR0–VR63) or V9938 (R#0–R#46) register edit, while paused.
    func setRegister(_ register: Int, _ value: UInt8) {
        applyEdit { vdp.setRegister(register, value) }
    }

    func setStatusRegister(_ register: Int, _ value: UInt8) {
        applyEdit { vdp.setStatusRegister(register, value) }
    }

    func setPaletteEntry(_ index: Int, _ rgb: UInt16) {
        applyEdit { vdp.setPaletteEntry(index, rgb) }
    }

    func setGPUPC(_ value: UInt16) { applyEdit { vdp.setGPUPC(value) } }
    func setGPUStatus(_ value: UInt16) { applyEdit { vdp.setGPUStatus(value) } }
    func setGPURegister(_ register: Int, _ value: UInt16) { applyEdit { vdp.setGPURegister(register, value) } }

    /// Runs `count` GPU instructions, while paused.
    func stepGPU(_ count: Int) {
        applyEdit { vdp.stepGPU(count) }
    }

    func refresh() {
        isRefreshing = true
        defer { isRefreshing = false }

        let vdp = self.vdp
        let status = vdp.statusRegister
        let registers = vdp.registers
        // A TMS9918 doesn't decode M3, so its tables and mode are read as if it were clear
        var decoded = registers
        if (VDP.currentType == .tms9918) {
            decoded[0] &= ~0x02
        }
        let tables = VDPRegisterTables(registers: decoded)

        update(\.isCPURunning, to: cpu.isRunning)
        update(\.vdpAddress, to: vdp.address)
        update(\.reg0, to: registers[0])
        update(\.reg1, to: registers[1])
        update(\.reg2, to: registers[2])
        update(\.reg3, to: registers[3])
        update(\.reg4, to: registers[4])
        update(\.reg5, to: registers[5])
        update(\.reg6, to: registers[6])
        update(\.reg7, to: registers[7])
        update(\.statusReg, to: status)
        update(\.debug, to: vdp.debug)
        update(\.chipName, to: vdp.chipName)
        update(\.chipType, to: VDP.currentType)
        update(\.layerMask, to: vdp.layerMask)
        update(\.configBytes, to: vdp.configBytes)
        update(\.isUnlocked, to: vdp.isUnlocked)
        update(\.mode, to: tables.mode)
        update(\.screenBaseAddr, to: tables.screenBaseAddr)
        update(\.screenLastAddr, to: tables.screenLastAddr)
        update(\.colorBaseAddr, to: tables.colorBaseAddr)
        update(\.colorLastAddr, to: tables.colorLastAddr)
        update(\.characterPatternBaseAddr, to: tables.characterPatternBaseAddr)
        update(\.characterPatternLastAddr, to: tables.characterPatternLastAddr)
        update(\.spriteAttributeBaseAddr, to: tables.spriteAttributeBaseAddr)
        update(\.spriteAttributeLastAddr, to: tables.spriteAttributeLastAddr)
        update(\.spritePatternBaseAddr, to: tables.spritePatternBaseAddr)
        update(\.spritePatternLastAddr, to: tables.spritePatternLastAddr)
        update(\.numActiveSprites, to: vdp.numActiveSprites)
        update(\.fifthSpriteNumber, to: String(status & 0x1f).leftPad(toLength: 2))

        let v9938 = vdp.v9938State
        update(\.v9938, to: v9938?.registers)
        if let v9938 {
            update(\.v9938Status, to: v9938.status)
            update(\.v9938Palette, to: v9938.palette)
            update(\.v9938Command, to: v9938.command)
            update(\.v9938Address, to: v9938.address)
        }

        let f18a = vdp.f18aState
        update(\.hasF18A, to: f18a != nil)
        if let f18a = f18a {
            update(\.f18aRegisters, to: f18a.registers)
            update(\.f18aStatus, to: f18a.status)
            update(\.f18aPalette, to: f18a.palette)
            update(\.gpu, to: F18AGPUState(isRunning: f18a.isGPURunning, isArmed: f18a.isGPUArmed, pc: f18a.gpuPC,
                                           status: f18a.gpuStatus, registers: f18a.gpuRegisters))
            update(\.memoryRegions, to: vdp.debugRegions)
        }
        if (selectedTab == .gpu), let map = vdp.debugMemory {
            let bytes = map.bytes
            update(\.disassembly, to: TMS9900Disassembler.disassemble(from: f18a?.gpuPC ?? 0, count: 24) { address in
                let a = Int(address) % bytes.count
                return (UInt16(bytes[a]) << 8) | UInt16(bytes[(a + 1) % bytes.count])
            })
        }
        if (!tabs.contains(selectedTab)) {
            selectedTab = .registers
        }
        refreshTables(registers: decoded)
    }

    /// The character at a cell of the name table, for the Tables tab's hover.
    func nameTableEntry(row: Int, column: Int) -> (address: UInt16, name: UInt8) {
        let columns = VDPTileRenderer.columns(mode)
        let address = (Int(screenBaseAddr) + row * columns + column) & 0x3fff
        return (UInt16(address), vdp.vram.bytes[address % vdp.vram.capacity])
    }

    /// Redraws the Tables or Sprites tab when it's shown and VRAM, R0–R7 or the palette changed.
    private func refreshTables(registers: [UInt8]) {
        guard selectedTab == .tables || selectedTab == .sprites else { return }
        if let v9938 {
            refreshTables(v9938)
            return
        }
        let vram = Array(vdp.vram.bytes)
        let palette = drawingPalette
        // The enhanced registers too: VR51 and VR49 change which sprites are drawn
        let key = registers + (hasF18A ? f18aRegisters : [])
        if let drawn = drawnFrom, drawn.tab == selectedTab, drawn.vram == vram,
           drawn.registers == key, drawn.palette == palette {
            return
        }
        drawnFrom = (vram, key, palette, selectedTab)
        if (selectedTab == .tables) {
            nameTableImage = VDPTileRenderer.nameTable(vram: vram, registers: registers, palette: palette)
            patternTableImage = VDPTileRenderer.patternTable(vram: vram, registers: registers, palette: palette)
        } else {
            // Rows that didn't change keep their old value (and image), so SwiftUI skips them:
            // any VRAM write redraws all 32, and a new image made every row look changed
            let rows = VDPSpriteRow.rows(vram: vram, registers: registers,
                                         enhanced: hasF18A ? f18aRegisters : nil, palette: palette)
            show(rows)
        }
    }

    private func show(_ rows: [VDPSpriteRow]) {
        let old = sprites
        update(\.sprites, to: rows.indices.map { (($0 < old.count) && (old[$0] == rows[$0])) ? old[$0] : rows[$0] })
    }

    private func refreshTables(_ registers: V9938Registers) {
        let vram = Array(PICO9918VDP.shared.v9938VRAM.bytes.prefix(0x20000))
        // Without those that programs change all the time and that select no table: R#14 to R#17, the commands'
        let key = Array(registers.bytes[0..<14]) + [registers[23]]
        if let drawn = drawnFrom, drawn.tab == selectedTab, drawn.vram == vram,
           drawn.registers == key, drawn.palette == v9938Palette {
            return
        }
        drawnFrom = (vram, key, v9938Palette, selectedTab)
        let renderer = V9938TableRenderer(vram: vram, registers: registers, palette: v9938Palette)
        if (selectedTab == .sprites) {
            show(renderer.sprites())
        } else if (registers.isBitmap) {
            pageImages = (0..<registers.pageCount).compactMap { renderer.page($0) }
        } else {
            nameTableImage = renderer.nameTable()
            patternTableImage = renderer.patternTable()
        }
    }

    /// A byte of the V9938's VRAM by the address the CPU uses, for the Tables tab's hover.
    func v9938Byte(_ address: Int) -> UInt8 {
        PICO9918VDP.shared.v9938VRAM.bytes[v9938?.physical(address) ?? 0]
    }
}


/// The VDP Explorer's tabs.
enum VDPTab: String, CaseIterable, Identifiable {
    case registers = "Registers"
    case enhanced = "Enhanced"
    case command = "Command"
    case palette = "Palette"
    case status = "Status"
    case gpu = "GPU"
    case tables = "Tables"
    case sprites = "Sprites"
    case vram = "VRAM"
    case memory = "Memory"
    case config = "Config"

    var id: String { rawValue }
}


/// One entry of the sprite attribute table.
struct VDPSpriteRow: Identifiable, Equatable {
    let number: Int
    let y: UInt8
    let x: UInt8
    let pattern: UInt8
    let color: UInt8
    /// Why the chip skips this entry, or nil when it draws it.
    let skipReason: String?
    let image: CGImage?
    /// A V9938's colors and flags, which mode 2 sets for each row; nil decodes `color`
    var rowColors: String? = nil
    var flags: String? = nil
    var id: Int { number }

    /// Early clock: the sprite is drawn 32 pixels to the left.
    var isEarlyClock: Bool { (color & 0x80) != 0 }

    /// Images compare by their pixels: every refresh draws new ones
    static func == (lhs: VDPSpriteRow, rhs: VDPSpriteRow) -> Bool {
        guard lhs.number == rhs.number, lhs.y == rhs.y, lhs.x == rhs.x, lhs.pattern == rhs.pattern,
              lhs.color == rhs.color, lhs.skipReason == rhs.skipReason,
              lhs.rowColors == rhs.rowColors, lhs.flags == rhs.flags else {
            return false
        }
        if (lhs.image === rhs.image) {
            return true
        }
        guard let left = lhs.image, let right = rhs.image, left.width == right.width, left.height == right.height else {
            return false
        }
        return (left.dataProvider?.data as Data?) == (right.dataProvider?.data as Data?)
    }

    /// Why each of the 32 entries isn't drawn (nil when it is), walking the list as pico9918-core's
    /// collectSpriteRows does: VR51 caps the walk, >D0 ends it outside 30-row mode (VR49 bit >40),
    /// and an unlocked chip skips all-zero entries. The built-in TMS9918A passes VR51 = 32, VR49 = 0.
    static func skipReasons(base: Int, vr49: UInt8, vr51: UInt8, isUnlocked: Bool,
                            byte: (Int) -> UInt8) -> [String?] {
        let limit = min(Int(vr51), 32)
        let isRow30 = isUnlocked && (vr49 & 0x40) != 0
        var isTerminated = false
        return (0..<32).map { number in
            let at = base + number * 4
            if (number >= limit) {
                return "Past VR51's count of \(limit): not drawn"
            }
            if (!isRow30 && byte(at) == 0xd0) {
                isTerminated = true
            }
            if (isTerminated) {
                return "After the >D0 terminator: not drawn"
            }
            if (isUnlocked && (0..<4).allSatisfy({ byte(at + $0) == 0 })) {
                return "All-zero entry: an unlocked chip skips it"
            }
            return nil
        }
    }

    static func rows(vram: [UInt8], registers: [UInt8], enhanced: [UInt8]?, palette: [UInt16]) -> [VDPSpriteRow] {
        let base = Int(VDPRegisterTables(registers: registers).spriteAttributeBaseAddr)
        func byte(_ address: Int) -> UInt8 { vram[address & (vram.count - 1)] }
        // Enhanced registers are only visible unlocked; locked, VR51 is taken as its reset value
        let reasons = skipReasons(base: base, vr49: enhanced?[49] ?? 0, vr51: enhanced?[51] ?? 32,
                                  isUnlocked: enhanced != nil, byte: byte)
        return (0..<32).map { number in
            let at = base + number * 4
            let image = VDPTileRenderer.sprite(vram: vram, registers: registers, palette: palette,
                                               pattern: Int(byte(at + 2)), color: Int(byte(at + 3) & 0x0f))
            return VDPSpriteRow(number: number, y: byte(at), x: byte(at + 1), pattern: byte(at + 2),
                                color: byte(at + 3), skipReason: reasons[number], image: image)
        }
    }
}


/// The F18A GPU as the VDP Explorer shows it.
struct F18AGPUState: Equatable {
    var isRunning = false
    var isArmed = false
    var pc: UInt16 = 0
    var status: UInt16 = 0
    var registers = [UInt16](repeating: 0, count: 16)
}

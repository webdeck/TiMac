//
//  BasicViewModel.swift
//  TiMac
//
//  The TI BASIC Explorer's state: the program, variables, value stack, PABs and pointers read by
//  `BasicReader`, plus BASIC stepping and line/variable breakpoints. See docs/basic-explorer.md.
//

import Foundation


@MainActor
@Observable
final class BasicViewModel: RefreshableViewModel {
    @ObservationIgnored private let cpu = TMS9900CPU.shared
    @ObservationIgnored private var dialect = BasicDialect.tiBasic

    // The listing is rebuilt only when the program's bytes (line table to top of memory) change
    @ObservationIgnored private var programBytes: [UInt8] = []
    @ObservationIgnored private var programLines: [BasicLine] = []

    private(set) var isRunning = false
    /// The scratchpad pointers describe a TI BASIC program
    private(set) var isActive = false
    /// The BASIC's ROM has the line loop Step Line and line breakpoints need
    private(set) var hasLineStart = BasicDialect.lineStartPC != nil
    /// Extended BASIC is in use: the Sprites and Links tabs apply
    private(set) var isExtended = false
    /// The TI-99/8's Extended BASIC II is in use: no Links tab
    private(set) var isBasicII = false
    /// The Geneve's ABASIC is in use: also Step Statement and the Status tab
    private(set) var isABasic = false
    /// The Geneve runs its own programs, not the TI's
    private(set) var isNativeMode = false
    private(set) var isAtLineStart = false
    /// Paused where the ROM has finished a line (a variable write breakpoint stops there);
    /// `snapshot.currentLine` is then the line that runs next, nil if the program ends
    private(set) var isAtLineDone = false
    private(set) var snapshot = BasicSnapshot()

    /// A TI BASIC program is running (its run flag is set), so Play and Step Line apply
    var isProgramRunning: Bool { isActive && snapshot.isRunning }

    /// Paused at the start of a line with a GOSUB in it
    var canStepOver: Bool {
        guard !isRunning, isAtLineStart, let current = snapshot.currentLine else { return false }
        return snapshot.lines.first { $0.number == current }?.hasGosub == true
    }


    func refresh() {
        let (native, abasic) = cpu.lock.withLock { () -> (Bool, ABasicReader?) in
            guard MemoryBus.shared.geneve?.isNativeMode == true else { return (false, nil) }
            let reader = cpu.currentABasicReader()
            if let reader = reader {
                refreshABasic(reader)
            }
            return (true, reader)
        }
        update(\.isNativeMode, to: native)
        update(\.isABasic, to: abasic != nil)
        if (abasic != nil) {
            return
        }

        var newIsActive = false
        var newIsAtLineStart = false
        var newIsAtLineDone = false
        var newSnapshot = BasicSnapshot()
        cpu.lock.withLock {
            let newDialect = BasicDialect.active(pc: cpu.pc)
            let memory = BasicMemory.live(newDialect)
            if (newDialect.name != dialect.name || newDialect.lineStart != dialect.lineStart || snapshot.dialect == ABasicReader.dialectName) {
                dialect = newDialect
                programBytes = []
            }
            newIsAtLineStart = !cpu.isRunning && cpu.isAtBasicLineStart
            newIsActive = !native && BasicReader.isActive(dialect, memory)
            guard newIsActive else { return }
            // XB with 32K: the line table and program text run from the table up to >FFFF
            let inCPU = dialect.programInCPU(memory)
            let start = memory.cpuWord(dialect.lineTableStart)
            let end = inCPU ? 0x10000 : Int(memory.cpuWord(dialect.memoryTop))
            let bytes = memory.bytes(start, end - Int(start), cpu: inCPU)
            if (bytes != programBytes) {
                programBytes = bytes
                programLines = BasicReader.lines(dialect, memory)
            }
            newSnapshot = BasicReader.snapshot(dialect, memory, lines: programLines, pc: cpu.pc)
            newIsAtLineDone = !cpu.isRunning && dialect.lineDone != nil && cpu.pc == dialect.lineDone
                && newSnapshot.currentLine != nil
            if (newIsAtLineDone) {
                newSnapshot.currentLine = BasicReader.nextLineNumber(dialect, memory)
            }
        }
        update(\.isRunning, to: cpu.isRunning)
        update(\.isActive, to: newIsActive)
        update(\.hasLineStart, to: dialect.lineStart != nil)
        update(\.isExtended, to: dialect.isExtended)
        update(\.isBasicII, to: dialect.isBasicII)
        update(\.isAtLineStart, to: newIsAtLineStart)
        update(\.isAtLineDone, to: newIsAtLineDone)
        update(\.snapshot, to: newSnapshot)
    }


    /// The Geneve's ABASIC, under the lock
    private func refreshABasic(_ reader: ABasicReader) {
        let bytes = reader.programBytes
        if (bytes != programBytes || !isABasic) {
            programBytes = bytes
            programLines = reader.lines()
        }
        var newSnapshot = reader.snapshot(lines: programLines)
        newSnapshot.sprites = geneveSprites()
        update(\.isRunning, to: cpu.isRunning)
        update(\.isActive, to: true)
        update(\.hasLineStart, to: true)
        update(\.isExtended, to: true)
        update(\.isAtLineStart, to: !cpu.isRunning && (reader.hook == .lineStart || reader.hook == .statement))
        update(\.isAtLineDone, to: !cpu.isRunning && reader.hook == .lineDone && reader.isProgramRunning)
        update(\.snapshot, to: newSnapshot)
    }

    /// ABASIC draws sprites through MDOS, at the V9938's sprite of the same number. A deleted one is at row >D4.
    private func geneveSprites() -> [BasicSprite] {
        guard let r = VDP.current.v9938State?.registers, r.hasSprites else { return [] }
        let vram = PICO9918VDP.shared.v9938VRAM.bytes, motion = cpu.mdosReader?.spriteMotion
        let scale = r.pageWidth == 512 ? 2 : 1
        return (0..<32).compactMap { n in
            let attributes = (0..<4).map { r.physical(r.spriteAttributes(n) + $0) }
            let colors = r.isSpriteMode2 ? (0..<16).map { r.physical(r.spriteColor(n, row: $0)) } : [attributes[3]]
            let y = vram[attributes[0]]
            guard y != 0xd4 else { return nil }
            let velocity = motion.map { m in (0..<2).map { Int(Int8(bitPattern: MemoryBus.shared.geneve?.physicalByte(m.sprites[n] + $0) ?? 0)) } }
            return BasicSprite(number: n, character: Int(vram[attributes[2]]), color: Int(vram[colors[0]] & 0x0f) + 1, row: Int(y &+ 1) + 1,
                               column: Int(vram[attributes[1]]) * scale + 1, rowVelocity: velocity?[0] ?? 0, columnVelocity: velocity?[1] ?? 0,
                               attributes: 0, motion: 0,
                               geneve: GeneveSprite(attributes: attributes, colors: colors, motion: motion?.sprites[n], moving: motion?.active, columnScale: scale))
        }
    }


    // MARK: Running

    func pause() {
        cpu.pause()
        update(\.isRunning, to: false)
    }

    func resume() {
        cpu.resume()
        update(\.isRunning, to: true)
    }

    func stepLine() {
        guard isProgramRunning else { return }
        if (isABasic) {
            cpu.stepABasic(.line)
        } else {
            cpu.stepBasicLine()
        }
        update(\.isRunning, to: cpu.isRunning)
    }

    func stepStatement() {
        guard isProgramRunning, isABasic else { return }
        cpu.stepABasic(.statement)
        update(\.isRunning, to: cpu.isRunning)
    }

    func stepOver() {
        guard canStepOver else { return }
        if (isABasic) {
            cpu.stepABasic(.over)
        } else {
            cpu.stepBasicLine(over: true)
        }
        update(\.isRunning, to: cpu.isRunning)
    }


    // MARK: Breakpoints (through the Breakpoints window's model, so they show and save there)

    private var breakpoints: BreakpointsViewModel { AppModel.shared.breakpointsViewModel }

    func hasLineBreakpoint(_ line: Int) -> Bool {
        breakpoints.breakpoints.contains { $0.kind == .basicLine && Int($0.address) == line && $0.isEnabled }
    }

    func toggleLineBreakpoint(_ line: Int) {
        if (hasLineBreakpoint(line)) {
            breakpoints.breakpoints.removeAll { $0.kind == .basicLine && Int($0.address) == line }
        } else {
            breakpoints.breakpoints.append(Breakpoint(kind: .basicLine, address: UInt32(line)))
        }
    }

    func addVariableBreakpoint(_ breakpoint: Breakpoint) {
        breakpoints.breakpoints.append(breakpoint)
    }


    // MARK: Edits (paused)

    /// A number written to its 8 bytes; ignored if the text isn't a number.
    func setNumber(_ variable: BasicVariable, _ text: String) {
        if (variable.cells.count == 2) {
            guard let value = Int16(text.trimmingCharacters(in: .whitespaces)) else { return }
            pokePhysical(variable.cells, [UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
            return
        }
        guard let address = variable.valueAddress, !variable.isString,
              let bytes = TISectorDecoder.radix100Bytes(text) else { return }
        guard variable.cells.isEmpty else { return pokePhysical(variable.cells, bytes) }
        poke(address, bytes, cpu: variable.inCPU)
    }

    /// A string's characters replaced in place; only the same length (quotes optional), since each
    /// string in string space has its length before and after it.
    func setString(_ variable: BasicVariable, _ text: String) {
        var text = text
        if (text.count >= 2 && text.hasPrefix("\"") && text.hasSuffix("\"")) {
            text = String(text.dropFirst().dropLast())
        }
        guard let address = variable.stringAddress, text.count == variable.stringLength,
              text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0x7f }) else { return }
        let bytes = text.unicodeScalars.map { UInt8($0.value) }
        guard variable.stringCells.isEmpty else { return pokePhysical(variable.stringCells, bytes) }
        poke(address, bytes)
    }

    /// A sprite field set in CALL SPRITE's terms (`row`, `column`, `character`, `color`,
    /// `rowVelocity`, `columnVelocity`); ignored if out of range.
    func setSprite(_ sprite: BasicSprite, _ field: WritableKeyPath<BasicSprite.Fields, Int>, _ text: String) {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)) else { return }
        if let geneve = sprite.geneve {
            setGeneveSprite(geneve, sprite.number, field, value)
            return
        }
        var fields = BasicSprite.Fields(sprite)
        fields[keyPath: field] = value
        guard let bytes = fields.bytes else { return }
        poke(sprite.attributes, bytes.attributes)
        poke(sprite.motion, bytes.motion)
    }

    /// Writes only the field's bytes: the rows' colors all get one color
    private func setGeneveSprite(_ sprite: GeneveSprite, _ number: Int, _ field: WritableKeyPath<BasicSprite.Fields, Int>, _ value: Int) {
        func vram(_ addresses: [Int], _ byte: (UInt8) -> UInt8) {
            cpu.lock.withLock {
                guard !cpu.isRunning else { return }
                for address in addresses {
                    VDP.current.pokeVRAM(address, byte(PICO9918VDP.shared.v9938VRAM.bytes[address]))
                }
            }
            refresh()
        }
        switch field {
        case \.row where (1...256).contains(value) && value != 214:    // >D4 is a deleted sprite
            vram([sprite.attributes[0]]) { _ in UInt8(truncatingIfNeeded: value - 2) }
        case \.column where (1...(256 * sprite.columnScale)).contains(value):
            vram([sprite.attributes[1]]) { _ in UInt8((value - 1) / sprite.columnScale) }
        case \.character where (0...255).contains(value):
            vram([sprite.attributes[2]]) { _ in UInt8(value) }
        case \.color where (1...16).contains(value):
            vram(sprite.colors) { $0 & 0xf0 | UInt8(value - 1) }
        case \.rowVelocity, \.columnVelocity:
            guard (-128...127).contains(value), let motion = sprite.motion, let moving = sprite.moving, let board = MemoryBus.shared.geneve else { return }
            pokePhysical([motion + (field == \.columnVelocity ? 1 : 0)], [UInt8(bitPattern: Int8(value))])
            // MDOS moves the sprites up to the last one with a velocity
            if (value != 0 && board.physicalByte(moving) == 0 && Int(board.physicalByte(moving + 1)) <= number) {
                pokePhysical([moving + 1], [UInt8(number + 1)])
            }
        default:
            break
        }
    }

    private func pokePhysical(_ cells: [Int], _ bytes: [UInt8]) {
        cpu.lock.withLock {
            guard !cpu.isRunning, let board = MemoryBus.shared.board else { return }
            for (cell, byte) in zip(cells, bytes) {
                board.setPhysicalByte(cell, byte)
            }
        }
        refresh()
    }

    private func poke(_ address: UInt16, _ bytes: [UInt8], cpu inCPU: Bool = false) {
        cpu.lock.withLock {
            guard !cpu.isRunning else { return }
            for (i, byte) in bytes.enumerated() {
                let a = Int(address) + i
                if (inCPU) {
                    MemoryBus.shared.editCPUByte(UInt16(truncatingIfNeeded: a), byte)
                } else {
                    VDP.current.pokeVRAM(a, byte)
                    Breakpoints.shared.markVRAMEdited(a)
                }
            }
        }
        refresh()
    }
}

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
        var newIsActive = false
        var newIsAtLineStart = false
        var newIsAtLineDone = false
        var newSnapshot = BasicSnapshot()
        cpu.lock.withLock {
            let memory = BasicMemory.live
            let newDialect = BasicDialect.active(pc: cpu.pc)
            if (newDialect.name != dialect.name) {
                dialect = newDialect
                programBytes = []
            }
            newIsAtLineStart = !cpu.isRunning && cpu.isAtBasicLineStart
            newIsActive = BasicReader.isActive(dialect, memory)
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
        update(\.isAtLineStart, to: newIsAtLineStart)
        update(\.isAtLineDone, to: newIsAtLineDone)
        update(\.snapshot, to: newSnapshot)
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
        cpu.stepBasicLine()
        update(\.isRunning, to: cpu.isRunning)
    }

    func stepOver() {
        guard canStepOver else { return }
        cpu.stepBasicLine(over: true)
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
        guard let address = variable.valueAddress, !variable.isString,
              let bytes = TISectorDecoder.radix100Bytes(text) else { return }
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
        poke(address, text.unicodeScalars.map { UInt8($0.value) })
    }

    /// A sprite field set in CALL SPRITE's terms (`row`, `column`, `character`, `color`,
    /// `rowVelocity`, `columnVelocity`); ignored if out of range.
    func setSprite(_ sprite: BasicSprite, _ field: WritableKeyPath<BasicSprite.Fields, Int>, _ text: String) {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)) else { return }
        var fields = BasicSprite.Fields(sprite)
        fields[keyPath: field] = value
        guard let bytes = fields.bytes else { return }
        poke(sprite.attributes, bytes.attributes)
        poke(sprite.motion, bytes.motion)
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

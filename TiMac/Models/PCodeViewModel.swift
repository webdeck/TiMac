//
//  PCodeViewModel.swift
//  TiMac
//
//  The p-Code Explorer's state: the p-System's interpreter, read from the CPU (the p-code
//  instruction it tracks at `PME.fetchPC`) and the interpreter's workspace. See docs/pcode-card.md.
//

import Foundation


/// Display-ready strings for one p-code instruction.
struct PCodeInstructionDisplay: Equatable, Identifiable {
    let id: Int
    let address: String
    let bytes: String
    let text: String

    init(_ line: PCodeDisassembler.Line) {
        id = line.address
        address = UInt16(truncatingIfNeeded: line.address).hex()
        bytes = line.bytes.map { $0.hex() }.joined(separator: " ").padding(toLength: 18, withPad: " ", startingAt: 0)
        text = line.text
    }
}


@MainActor
@Observable
final class PCodeViewModel: RefreshableViewModel {
    @ObservationIgnored private let cpu = TMS9900CPU.shared

    static let followingLines = 10
    static let stackWords = 16

    private(set) var isRunning = false
    /// Paused where the interpreter is about to fetch the next p-code instruction
    private(set) var isAtFetch = false
    private(set) var isCardOn = false
    /// At the fetch of a call
    private(set) var canStepOver = false
    private(set) var memoryName = ""
    /// "FILEOPS procedure 3, >0E10"
    private(set) var procedure = ""
    private(set) var previousInstruction: PCodeInstructionDisplay?
    private(set) var currentInstruction: PCodeInstructionDisplay?
    private(set) var following: [PCodeInstructionDisplay] = []
    private(set) var registers = [UInt16](repeating: 0, count: 16)
    /// Words from the p-System's stack pointer up: the top of stack first
    private(set) var stack: [UInt16] = []

    func pause() {
        cpu.pause()
        update(\.isRunning, to: false)
    }

    func resume() {
        cpu.resume()
        update(\.isRunning, to: true)
    }

    func step() {
        cpu.stepPCode()
        update(\.isRunning, to: cpu.isRunning)
    }

    func stepOver() {
        cpu.stepOverPCode()
        update(\.isRunning, to: cpu.isRunning)
    }

    func refresh() {
        var isAtFetch = false, isCardOn = false, canStepOver = false
        var memoryName = "", procedure = ""
        var previous: PCodeInstructionDisplay?
        var lines: [PCodeInstructionDisplay] = []
        var registers = [UInt16](repeating: 0, count: 16)
        var stack: [UInt16] = []
        let memory = cpu.memory

        cpu.lock.withLock {
            func word(_ address: UInt16) -> UInt16 { memory.readWord(address & 0xfffe, ignoreSideEffects: true) }
            isCardOn = memory.pcodeCard.isEnabled
            isAtFetch = !cpu.isRunning && cpu.isAtPCodeFetch
            canStepOver = isAtFetch && cpu.isPCodeCallAtFetch
            guard isCardOn, let current = cpu.currentPCode else { return }
            let read = current.reader()
            memoryName = current.memory.name
            lines = PCodeDisassembler.disassemble(from: Int(current.address), count: Self.followingLines + 1, read: read)
                .map { PCodeInstructionDisplay($0) }
            if let found = PCodeSegment.containing(Int(current.address), read: read) {
                procedure = "\(found.segment.name) procedure \(found.procedure.number), >"
                    + UInt16(truncatingIfNeeded: Int(current.address) - found.base).hex()
            }
            if let last = isAtFetch ? cpu.pcode : cpu.previousPCode {
                previous = PCodeInstructionDisplay(PCodeDisassembler.line(at: Int(last.address), read: last.reader()))
            }
            for i in 0..<16 { registers[i] = word(PME.workspace + UInt16(i * 2)) }
            stack = (0..<Self.stackWords).map { word(registers[10] &+ UInt16($0 * 2)) }
        }

        update(\.isRunning, to: cpu.isRunning)
        update(\.isAtFetch, to: isAtFetch)
        update(\.isCardOn, to: isCardOn)
        update(\.canStepOver, to: canStepOver)
        update(\.memoryName, to: memoryName)
        update(\.procedure, to: procedure)
        update(\.previousInstruction, to: previous)
        update(\.currentInstruction, to: lines.first)
        update(\.following, to: Array(lines.dropFirst()))
        update(\.registers, to: registers)
        update(\.stack, to: stack)
    }
}

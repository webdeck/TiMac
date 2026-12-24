//
//  AT29C040A.swift
//  TiMac
//
//  The 512K flash chip on the HSGPL card, ported from MAME's machine/at29x.cpp (BSD-3-Clause,
//  Raphael Nabet, Michael Zapf).
//

import Foundation

final class AT29C040A {
    static let size = 0x80000
    private static let sectorSize = 256
    private static let header = 2

    /// MAME's nvram layout: a version byte, the lock flags, the memory
    private(set) var file: [UInt8]
    private(set) var isModified = false
    var memory: ArraySlice<UInt8> { file[Self.header...] }

    struct State: Codable {
        var command = 0
        var isLongSequence = false
        var isIdentifying = false
        /// 0 idle, 1 unlocked, 2 taking bytes, 3 programming
        var programming = 0
        var enablesProtection = false, disablesProtection = false
        var locksBootBlock = false
        var toggle = false
        var last = 0
        var buffer = [UInt8](repeating: 0xff, count: 256)
        /// CPU cycles until the next step; 0 is none
        var timer = 0
    }
    var state = State()

    init() {
        file = [UInt8](repeating: 0xff, count: Self.size + Self.header)
        file[0] = 0
        file[1] = 0
    }

    private func flag(_ bit: UInt8) -> Bool { file[1] & bit != 0 }
    private func setFlag(_ bit: UInt8, _ on: Bool) { file[1] = on ? file[1] | bit : file[1] & ~bit; isModified = true }

    /// A chip image, with or without MAME's two bytes before it
    func load(_ data: Data) -> Bool {
        guard data.count == Self.size || data.count == Self.size + Self.header else { return false }
        file = (data.count == Self.size ? [0, 0] : []) + [UInt8](data)
        state = State()
        isModified = true
        return true
    }

    /// Puts `data` in an erased area, leaving one with anything in it alone
    func fillBlank(_ address: Int, count: Int, with data: Data) {
        let start = address + Self.header
        guard data.count <= count, file[start..<(start + count)].allSatisfy({ $0 == 0xff }) else { return }
        file.replaceSubrange(start..<(start + data.count), with: data)
        isModified = true
    }

    func takeFile() -> Data {
        isModified = false
        return Data(file)
    }

    func peek(_ address: Int) -> UInt8 { file[(address & (Self.size - 1)) + Self.header] }

    func read(_ address: Int) -> UInt8 {
        let address = address & (Self.size - 1)
        guard state.command != 0 || state.programming != 0 || state.isIdentifying || state.isLongSequence else {
            return file[address + Self.header]
        }
        state.command = 0
        state.isLongSequence = false
        if (state.programming == 1) { cancel() }
        if (state.isIdentifying) {
            switch address {
            case 0x00002: return flag(0x04) ? 0xff : 0xfe
            case 0x7fff2: return flag(0x02) ? 0xff : 0xfe
            default: return address % Self.sectorSize == 0 ? 0x1f : address % Self.sectorSize == 1 ? 0xa4 : 0
            }
        }
        guard state.programming >= 2 else { return file[address + Self.header] }
        if (state.programming == 2) { startProgramming() }
        var reply: UInt8 = state.toggle ? 0x02 : 0x00
        state.toggle.toggle()
        if (address == state.last) {
            reply |= ~state.buffer[address & 0xff] & 0x01
        }
        return reply
    }

    func write(_ address: Int, _ value: UInt8) {
        let address = address & (Self.size - 1), commandAddress = address & 0x7fff
        if (state.locksBootBlock) {
            state.locksBootBlock = false
            if (address == 0 && value == 0) { setFlag(0x04, true); return }
            if (address == Self.size - 1 && value == 0xff) { setFlag(0x02, true); return }
        }
        switch (state.command, commandAddress, value) {
        case (0, 0x5555, 0xaa): state.command = 1; return
        case (1, 0x2aaa, 0x55): state.command = 2; return
        case (2, 0x5555, _):
            cancel()
            command(value)
            state.command = 0
            state.isLongSequence = (value == 0x80)
            return
        default:
            state.command = 0
            state.isLongSequence = false
        }
        if (state.programming == 2 && address >> 8 != state.last >> 8) { cancel() }
        if (state.programming == 0 && !flag(0x01)) || state.programming == 1 {
            if (address < 0x4000 && flag(0x04)) || (address >= Self.size - 0x4000 && flag(0x02)) {
                cancel()
            } else {
                state.buffer = [UInt8](repeating: 0xff, count: Self.sectorSize)
                state.programming = 2
            }
        }
        if (state.programming == 2) {
            state.buffer[address & 0xff] = value
            state.last = address
            state.timer = 450       // 150 us for the next byte
        }
    }

    private func command(_ value: UInt8) {
        switch value {
        case 0x10 where state.isLongSequence && file[1] & 0x06 == 0:
            for i in Self.header..<file.count { file[i] = 0xff }
            isModified = true
        case 0x20 where state.isLongSequence:
            state.programming = 1
            state.disablesProtection = true
        case 0x40 where state.isLongSequence: state.locksBootBlock = true
        case 0x90: state.isIdentifying = true
        case 0xa0:
            state.programming = 1
            state.enablesProtection = true
        case 0xf0: state.isIdentifying = false
        default: break
        }
    }

    private func cancel() {
        state.programming = 0
        state.enablesProtection = false
        state.disablesProtection = false
        state.timer = 0
    }

    private func startProgramming() {
        state.programming = 3
        state.timer = 21_000        // 7 ms, 70% of the longest, as MAME
    }

    @inline(__always)
    func advance(cycles: Int) {
        guard state.timer > 0 else { return }
        state.timer -= cycles
        guard state.timer <= 0 else { return }
        state.timer = 0
        if (state.programming == 2) {
            startProgramming()
        } else if (state.programming == 3) {
            let start = Self.header + (state.last & ~0xff)
            file.replaceSubrange(start..<(start + Self.sectorSize), with: state.buffer)
            isModified = true
            if (state.enablesProtection) { setFlag(0x01, true) }
            if (state.disablesProtection) { setFlag(0x01, false) }
            cancel()
        }
    }
}

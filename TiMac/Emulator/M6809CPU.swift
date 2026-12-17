//
//  M6809CPU.swift
//  TiMac
//
//  The Motorola 6809 in the Milton Bradley MBX, written from the programming manual.
//  Undocumented opcodes run as two-cycle no-ops.
//

import Foundation

final class M6809CPU {
    struct State: Codable, Equatable {
        var a: UInt8 = 0, b: UInt8 = 0, dp: UInt8 = 0, cc: UInt8 = 0x50
        var x: UInt16 = 0, y: UInt16 = 0, u: UInt16 = 0, s: UInt16 = 0, pc: UInt16 = 0
        /// CWAI has already stacked the registers
        var isWaiting = false
        var isSyncing = false
    }

    private enum Flag {
        static let c: UInt8 = 0x01, v: UInt8 = 0x02, z: UInt8 = 0x04, n: UInt8 = 0x08
        static let i: UInt8 = 0x10, h: UInt8 = 0x20, f: UInt8 = 0x40, e: UInt8 = 0x80
    }

    private enum Mode { case immediate, direct, indexed, extended }

    var r = State()
    /// Levels of the interrupt inputs (true = asserted)
    var irq = false
    var firq = false

    private unowned(unsafe) let bus: MBXConsole
    private var cycles = 0

    init(bus: MBXConsole) {
        self.bus = bus
    }

    func reset() {
        r = State()
        r.pc = read16(0xfffe)
    }

    /// Runs one instruction, or takes an interrupt. Returns the E cycles used.
    func step() -> Int {
        cycles = 0
        if (firq || irq) {
            r.isSyncing = false
        }
        if (firq && (r.cc & Flag.f) == 0) {
            interrupt(vector: 0xfff6, entire: false, mask: Flag.i | Flag.f)
            return cycles
        }
        if (irq && (r.cc & Flag.i) == 0) {
            interrupt(vector: 0xfff8, entire: true, mask: Flag.i)
            return cycles
        }
        if (r.isWaiting || r.isSyncing) {
            return 2
        }
        execute()
        return cycles
    }

    private func interrupt(vector: UInt16, entire: Bool, mask: UInt8) {
        if (r.isWaiting) {
            r.isWaiting = false
            cycles += 7
        }
        else {
            if (entire) {
                r.cc |= Flag.e
                r.s = push(r.s, 0xff, other: r.u)
                cycles += 19
            }
            else {
                r.cc &= ~Flag.e
                r.s = push(r.s, 0x81, other: r.u)
                cycles += 10
            }
        }
        r.cc |= mask
        r.pc = read16(vector)
    }

    // MARK: Bus

    @inline(__always) private func read(_ address: UInt16) -> UInt8 {
        let value = bus.read(address)
        if (Breakpoints.shared.isArmed) {
            Breakpoints.shared.mbxRead(address, value)
        }
        return value
    }

    @inline(__always) private func write(_ address: UInt16, _ value: UInt8) {
        bus.write(address, value)
        if (Breakpoints.shared.isArmed) {
            Breakpoints.shared.mbxWrite(address, value)
        }
    }

    private func read16(_ address: UInt16) -> UInt16 {
        let high = read(address)
        return (UInt16(high) << 8) | UInt16(read(address &+ 1))
    }

    private func write16(_ address: UInt16, _ value: UInt16) {
        write(address, UInt8(value >> 8))
        write(address &+ 1, UInt8(value & 0xff))
    }

    private func fetch() -> UInt8 {
        // Not `read`: breakpoints count only data
        let value = bus.read(r.pc)
        r.pc &+= 1
        return value
    }

    private func fetch16() -> UInt16 {
        let high = fetch()
        return (UInt16(high) << 8) | UInt16(fetch())
    }

    private func signed(_ value: UInt8) -> UInt16 { UInt16(bitPattern: Int16(Int8(bitPattern: value))) }

    private var d: UInt16 {
        get { (UInt16(r.a) << 8) | UInt16(r.b) }
        set {
            r.a = UInt8(newValue >> 8)
            r.b = UInt8(newValue & 0xff)
        }
    }

    // MARK: Addressing

    private func address(_ mode: Mode) -> UInt16 {
        switch mode {
        case .immediate: return r.pc
        case .direct: return (UInt16(r.dp) << 8) | UInt16(fetch())
        case .indexed: return indexedAddress()
        case .extended: return fetch16()
        }
    }

    private func indexedAddress() -> UInt16 {
        let post = fetch()
        let select = (post >> 5) & 3
        var base: UInt16
        switch select {
        case 0: base = r.x
        case 1: base = r.y
        case 2: base = r.u
        default: base = r.s
        }
        if ((post & 0x80) == 0) {
            cycles += 1
            let offset = (post & 0x10) != 0 ? UInt16(post & 0x0f) | 0xfff0 : UInt16(post & 0x0f)
            return base &+ offset
        }
        var result: UInt16
        var step: UInt16 = 0
        switch post & 0x0f {
        case 0x0: result = base; step = 1; cycles += 2
        case 0x1: result = base; step = 2; cycles += 3
        case 0x2: base &-= 1; result = base; step = 0xffff; cycles += 2
        case 0x3: base &-= 2; result = base; step = 0xfffe; cycles += 3
        case 0x4: result = base
        case 0x5: result = base &+ signed(r.b); cycles += 1
        case 0x6: result = base &+ signed(r.a); cycles += 1
        case 0x8: result = base &+ signed(fetch()); cycles += 1
        case 0x9: result = base &+ fetch16(); cycles += 4
        case 0xb: result = base &+ d; cycles += 4
        case 0xc:
            let offset = signed(fetch())
            result = r.pc &+ offset
            cycles += 1
        case 0xd:
            let offset = fetch16()
            result = r.pc &+ offset
            cycles += 5
        case 0xf: result = fetch16(); cycles += 2
        default: result = base
        }
        if (step != 0) {
            // Pre-decrements have already moved `base`
            let updated = (step & 0x8000) != 0 ? base : base &+ step
            switch select {
            case 0: r.x = updated
            case 1: r.y = updated
            case 2: r.u = updated
            default: r.s = updated
            }
        }
        if ((post & 0x10) != 0) {
            result = read16(result)
            cycles += 3
        }
        return result
    }

    private func operand(_ mode: Mode) -> UInt8 {
        (mode == .immediate) ? fetch() : read(address(mode))
    }

    private func operand16(_ mode: Mode) -> UInt16 {
        (mode == .immediate) ? fetch16() : read16(address(mode))
    }

    // MARK: Flags and arithmetic

    @inline(__always) private func set(_ flag: UInt8, _ on: Bool) {
        if (on) { r.cc |= flag } else { r.cc &= ~flag }
    }

    private func flagsNZ(_ value: UInt8) {
        set(Flag.n, (value & 0x80) != 0)
        set(Flag.z, value == 0)
    }

    private func flagsNZ0(_ value: UInt8) {
        flagsNZ(value)
        r.cc &= ~Flag.v
    }

    private func flagsNZ016(_ value: UInt16) {
        set(Flag.n, (value & 0x8000) != 0)
        set(Flag.z, value == 0)
        r.cc &= ~Flag.v
    }

    private func add(_ left: UInt8, _ right: UInt8, carry: Bool = false) -> UInt8 {
        let sum = UInt16(left) + UInt16(right) + (carry ? 1 : 0)
        let result = UInt8(truncatingIfNeeded: sum)
        set(Flag.h, ((left ^ right ^ result) & 0x10) != 0)
        set(Flag.v, ((left ^ result) & (right ^ result) & 0x80) != 0)
        set(Flag.c, sum > 0xff)
        flagsNZ(result)
        return result
    }

    private func subtract(_ left: UInt8, _ right: UInt8, borrow: Bool = false) -> UInt8 {
        let difference = Int(left) - Int(right) - (borrow ? 1 : 0)
        let result = UInt8(truncatingIfNeeded: difference)
        set(Flag.v, ((left ^ right) & (left ^ result) & 0x80) != 0)
        set(Flag.c, difference < 0)
        flagsNZ(result)
        return result
    }

    private func add16(_ left: UInt16, _ right: UInt16) -> UInt16 {
        let sum = UInt32(left) + UInt32(right)
        let result = UInt16(truncatingIfNeeded: sum)
        flagsNZ016(result)
        set(Flag.v, ((left ^ result) & (right ^ result) & 0x8000) != 0)
        set(Flag.c, sum > 0xffff)
        return result
    }

    @discardableResult
    private func subtract16(_ left: UInt16, _ right: UInt16) -> UInt16 {
        let result = left &- right
        flagsNZ016(result)
        set(Flag.v, ((left ^ right) & (left ^ result) & 0x8000) != 0)
        set(Flag.c, right > left)
        return result
    }

    /// The read-modify-write group (low nibble of >0x, >4x->7x). Returns nil when nothing is stored.
    private func modify(_ operation: UInt8, _ value: UInt8) -> UInt8? {
        let carry = r.cc & Flag.c
        var result: UInt8
        switch operation {
        case 0x0: return subtract(0, value)
        case 0x3:
            result = ~value
            flagsNZ0(result)
            r.cc |= Flag.c
        case 0x4:
            result = value >> 1
            set(Flag.c, (value & 1) != 0)
            flagsNZ(result)
        case 0x6:
            result = (value >> 1) | (carry << 7)
            set(Flag.c, (value & 1) != 0)
            flagsNZ(result)
        case 0x7:
            result = (value >> 1) | (value & 0x80)
            set(Flag.c, (value & 1) != 0)
            flagsNZ(result)
        case 0x8, 0x9:
            result = (value << 1) | (operation == 0x9 ? carry : 0)
            set(Flag.c, (value & 0x80) != 0)
            set(Flag.v, ((value ^ (value << 1)) & 0x80) != 0)
            flagsNZ(result)
        case 0xa:
            result = value &- 1
            set(Flag.v, value == 0x80)
            flagsNZ(result)
        case 0xc:
            result = value &+ 1
            set(Flag.v, value == 0x7f)
            flagsNZ(result)
        case 0xd:
            flagsNZ0(value)
            return nil
        case 0xf:
            r.cc = (r.cc & ~(Flag.n | Flag.v | Flag.c)) | Flag.z
            return 0
        default:
            return nil
        }
        return result
    }

    private func condition(_ code: UInt8) -> Bool {
        let c = (r.cc & Flag.c) != 0, v = (r.cc & Flag.v) != 0
        let z = (r.cc & Flag.z) != 0, n = (r.cc & Flag.n) != 0
        let result: Bool
        switch code >> 1 {
        case 0: result = true
        case 1: result = !(c || z)
        case 2: result = !c
        case 3: result = !z
        case 4: result = !v
        case 5: result = !n
        case 6: result = (n == v)
        default: result = !z && (n == v)
        }
        return (code & 1) != 0 ? !result : result
    }

    // MARK: Stack

    /// Returns the new stack pointer.
    private func push(_ stack: UInt16, _ mask: UInt8, other: UInt16) -> UInt16 {
        var pointer = stack
        func byte(_ value: UInt8) {
            pointer &-= 1
            write(pointer, value)
        }
        func word(_ value: UInt16) {
            byte(UInt8(value & 0xff))
            byte(UInt8(value >> 8))
        }
        if ((mask & 0x80) != 0) { word(r.pc) }
        if ((mask & 0x40) != 0) { word(other) }
        if ((mask & 0x20) != 0) { word(r.y) }
        if ((mask & 0x10) != 0) { word(r.x) }
        if ((mask & 0x08) != 0) { byte(r.dp) }
        if ((mask & 0x04) != 0) { byte(r.b) }
        if ((mask & 0x02) != 0) { byte(r.a) }
        if ((mask & 0x01) != 0) { byte(r.cc) }
        return pointer
    }

    /// Returns the new stack pointer, and the other one when the mask pulls it.
    private func pull(_ stack: UInt16, _ mask: UInt8) -> (stack: UInt16, other: UInt16?) {
        var pointer = stack
        func byte() -> UInt8 {
            let value = read(pointer)
            pointer &+= 1
            return value
        }
        func word() -> UInt16 {
            let high = byte()
            return (UInt16(high) << 8) | UInt16(byte())
        }
        var other: UInt16?
        if ((mask & 0x01) != 0) { r.cc = byte() }
        if ((mask & 0x02) != 0) { r.a = byte() }
        if ((mask & 0x04) != 0) { r.b = byte() }
        if ((mask & 0x08) != 0) { r.dp = byte() }
        if ((mask & 0x10) != 0) { r.x = word() }
        if ((mask & 0x20) != 0) { r.y = word() }
        if ((mask & 0x40) != 0) { other = word() }
        if ((mask & 0x80) != 0) { r.pc = word() }
        return (pointer, other)
    }

    private func pushS(_ value: UInt16) {
        r.s &-= 2
        write16(r.s, value)
    }

    private static func stackCycles(_ mask: UInt8) -> Int {
        (mask & 0x0f).nonzeroBitCount + 2 * (mask & 0xf0).nonzeroBitCount
    }

    private func register(_ code: UInt8) -> UInt16 {
        switch code {
        case 0x0: return d
        case 0x1: return r.x
        case 0x2: return r.y
        case 0x3: return r.u
        case 0x4: return r.s
        case 0x5: return r.pc
        case 0x8: return 0xff00 | UInt16(r.a)
        case 0x9: return 0xff00 | UInt16(r.b)
        case 0xa: return 0xff00 | UInt16(r.cc)
        case 0xb: return 0xff00 | UInt16(r.dp)
        default: return 0xffff
        }
    }

    private func setRegister(_ code: UInt8, _ value: UInt16) {
        let low = UInt8(value & 0xff)
        switch code {
        case 0x0: d = value
        case 0x1: r.x = value
        case 0x2: r.y = value
        case 0x3: r.u = value
        case 0x4: r.s = value
        case 0x5: r.pc = value
        case 0x8: r.a = low
        case 0x9: r.b = low
        case 0xa: r.cc = low
        case 0xb: r.dp = low
        default: break
        }
    }

    // MARK: Instructions

    private static let baseCycles: [UInt8] = [
        6, 2, 2, 6, 6, 2, 6, 6, 6, 6, 6, 2, 6, 6, 3, 6,
        0, 0, 2, 4, 2, 2, 5, 9, 2, 2, 3, 2, 3, 2, 8, 6,
        3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
        4, 4, 4, 4, 5, 5, 5, 5, 2, 5, 3, 6, 20, 11, 2, 19,
        2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
        2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
        6, 2, 2, 6, 6, 2, 6, 6, 6, 6, 6, 2, 6, 6, 3, 6,
        7, 2, 2, 7, 7, 2, 7, 7, 7, 7, 7, 2, 7, 7, 4, 7,
        2, 2, 2, 4, 2, 2, 2, 2, 2, 2, 2, 2, 4, 7, 3, 2,
        4, 4, 4, 6, 4, 4, 4, 4, 4, 4, 4, 4, 6, 7, 5, 5,
        4, 4, 4, 6, 4, 4, 4, 4, 4, 4, 4, 4, 6, 7, 5, 5,
        5, 5, 5, 7, 5, 5, 5, 5, 5, 5, 5, 5, 7, 8, 6, 6,
        2, 2, 2, 4, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 3, 2,
        4, 4, 4, 6, 4, 4, 4, 4, 4, 4, 4, 4, 5, 5, 5, 5,
        4, 4, 4, 6, 4, 4, 4, 4, 4, 4, 4, 4, 5, 5, 5, 5,
        5, 5, 5, 7, 5, 5, 5, 5, 5, 5, 5, 5, 6, 6, 6, 6
    ]

    private func execute() {
        let opcode = fetch()
        if (opcode == 0x10 || opcode == 0x11) {
            executePrefixed(opcode)
            return
        }
        cycles += Int(Self.baseCycles[Int(opcode)])
        if (opcode >= 0x80) {
            executeAccumulator(opcode)
            return
        }
        switch opcode >> 4 {
        case 0x0, 0x6, 0x7:
            let mode: Mode = (opcode < 0x10) ? .direct : ((opcode < 0x70) ? .indexed : .extended)
            let operation = opcode & 0x0f
            if (operation == 1 || operation == 2 || operation == 5 || operation == 0xb) {
                return
            }
            let target = address(mode)
            if (operation == 0xe) {
                r.pc = target
            }
            else if let result = modify(operation, read(target)) {
                write(target, result)
            }
        case 0x4:
            if let result = modify(opcode & 0x0f, r.a) { r.a = result }
        case 0x5:
            if let result = modify(opcode & 0x0f, r.b) { r.b = result }
        case 0x2:
            let offset = signed(fetch())
            if (condition(opcode & 0x0f)) {
                r.pc &+= offset
            }
        default:
            executeMisc(opcode)
        }
    }

    private func executeMisc(_ opcode: UInt8) {
        switch opcode {
        case 0x13:
            r.isSyncing = true
        case 0x16, 0x17:
            let offset = fetch16()
            if (opcode == 0x17) {
                pushS(r.pc)
            }
            r.pc &+= offset
        case 0x19:
            var correction: UInt8 = 0
            let low = r.a & 0x0f, high = r.a & 0xf0
            if (low > 9 || (r.cc & Flag.h) != 0) { correction |= 0x06 }
            if (high > 0x90 || (r.cc & Flag.c) != 0 || (high > 0x80 && low > 9)) { correction |= 0x60 }
            let sum = UInt16(r.a) + UInt16(correction)
            r.a = UInt8(truncatingIfNeeded: sum)
            flagsNZ0(r.a)
            if (sum > 0xff) { r.cc |= Flag.c }
        case 0x1a: r.cc |= fetch()
        case 0x1c: r.cc &= fetch()
        case 0x1d:
            r.a = (r.b & 0x80) != 0 ? 0xff : 0
            set(Flag.n, (d & 0x8000) != 0)
            set(Flag.z, d == 0)
        case 0x1e:
            let post = fetch()
            let first = register(post >> 4), second = register(post & 0x0f)
            setRegister(post >> 4, second)
            setRegister(post & 0x0f, first)
        case 0x1f:
            let post = fetch()
            setRegister(post & 0x0f, register(post >> 4))
        case 0x30:
            r.x = indexedAddress()
            set(Flag.z, r.x == 0)
        case 0x31:
            r.y = indexedAddress()
            set(Flag.z, r.y == 0)
        case 0x32: r.s = indexedAddress()
        case 0x33: r.u = indexedAddress()
        case 0x34:
            let mask = fetch()
            cycles += Self.stackCycles(mask)
            r.s = push(r.s, mask, other: r.u)
        case 0x35:
            let mask = fetch()
            cycles += Self.stackCycles(mask)
            let result = pull(r.s, mask)
            r.s = result.stack
            if let other = result.other { r.u = other }
        case 0x36:
            let mask = fetch()
            cycles += Self.stackCycles(mask)
            r.u = push(r.u, mask, other: r.s)
        case 0x37:
            let mask = fetch()
            cycles += Self.stackCycles(mask)
            let result = pull(r.u, mask)
            r.u = result.stack
            if let other = result.other { r.s = other }
        case 0x39:
            r.pc = read16(r.s)
            r.s &+= 2
        case 0x3a: r.x &+= UInt16(r.b)
        case 0x3b:
            r.s = pull(r.s, 0x01).stack
            let isEntire = (r.cc & Flag.e) != 0
            let result = pull(r.s, isEntire ? 0xfe : 0x80)
            r.s = result.stack
            if let other = result.other { r.u = other }
            cycles += isEntire ? 9 : 0
        case 0x3c:
            r.cc &= fetch()
            r.cc |= Flag.e
            r.s = push(r.s, 0xff, other: r.u)
            r.isWaiting = true
        case 0x3d:
            d = UInt16(r.a) * UInt16(r.b)
            set(Flag.z, d == 0)
            set(Flag.c, (r.b & 0x80) != 0)
        case 0x3f:
            softwareInterrupt(vector: 0xfffa, mask: Flag.i | Flag.f)
        default:
            break
        }
    }

    private func softwareInterrupt(vector: UInt16, mask: UInt8) {
        r.cc |= Flag.e
        r.s = push(r.s, 0xff, other: r.u)
        r.cc |= mask
        r.pc = read16(vector)
    }

    private func executeAccumulator(_ opcode: UInt8) {
        let usesB = (opcode & 0x40) != 0
        let mode: Mode
        switch (opcode >> 4) & 3 {
        case 0: mode = .immediate
        case 1: mode = .direct
        case 2: mode = .indexed
        default: mode = .extended
        }
        let left = usesB ? r.b : r.a
        var result: UInt8?
        switch opcode & 0x0f {
        case 0x0: result = subtract(left, operand(mode))
        case 0x1: _ = subtract(left, operand(mode))
        case 0x2: result = subtract(left, operand(mode), borrow: (r.cc & Flag.c) != 0)
        case 0x3:
            let value = operand16(mode)
            d = usesB ? add16(d, value) : subtract16(d, value)
        case 0x4: result = left & operand(mode); flagsNZ0(result!)
        case 0x5: flagsNZ0(left & operand(mode))
        case 0x6: result = operand(mode); flagsNZ0(result!)
        case 0x7:
            guard (mode != .immediate) else { return }
            write(address(mode), left)
            flagsNZ0(left)
        case 0x8: result = left ^ operand(mode); flagsNZ0(result!)
        case 0x9: result = add(left, operand(mode), carry: (r.cc & Flag.c) != 0)
        case 0xa: result = left | operand(mode); flagsNZ0(result!)
        case 0xb: result = add(left, operand(mode))
        case 0xc:
            if (usesB) {
                d = operand16(mode)
                flagsNZ016(d)
            }
            else {
                subtract16(r.x, operand16(mode))
            }
        case 0xd:
            if (usesB) {
                guard (mode != .immediate) else { return }
                write16(address(mode), d)
                flagsNZ016(d)
            }
            else if (mode == .immediate) {
                let offset = signed(fetch())
                pushS(r.pc)
                r.pc &+= offset
            }
            else {
                let target = address(mode)
                pushS(r.pc)
                r.pc = target
            }
        case 0xe:
            let value = operand16(mode)
            if (usesB) { r.u = value } else { r.x = value }
            flagsNZ016(value)
        default:
            guard (mode != .immediate) else { return }
            let value = usesB ? r.u : r.x
            write16(address(mode), value)
            flagsNZ016(value)
        }
        if let result {
            if (usesB) { r.b = result } else { r.a = result }
        }
    }

    private func executePrefixed(_ prefix: UInt8) {
        let opcode = fetch()
        if (prefix == 0x10 && (opcode >> 4) == 2) {
            let offset = fetch16()
            cycles += 5
            if (condition(opcode & 0x0f)) {
                r.pc &+= offset
                cycles += 1
            }
            return
        }
        if (opcode == 0x3f) {
            cycles += 20
            softwareInterrupt(vector: (prefix == 0x10) ? 0xfff4 : 0xfff2, mask: 0)
            return
        }
        guard (opcode >= 0x80) else {
            cycles += 2
            return
        }
        cycles += Int(Self.baseCycles[Int(opcode)]) + 1
        let mode: Mode
        switch (opcode >> 4) & 3 {
        case 0: mode = .immediate
        case 1: mode = .direct
        case 2: mode = .indexed
        default: mode = .extended
        }
        switch (prefix, opcode & 0xcf) {
        case (0x10, 0x83): subtract16(d, operand16(mode))
        case (0x10, 0x8c): subtract16(r.y, operand16(mode))
        case (0x11, 0x83): subtract16(r.u, operand16(mode))
        case (0x11, 0x8c): subtract16(r.s, operand16(mode))
        case (0x10, 0x8e):
            r.y = operand16(mode)
            flagsNZ016(r.y)
        case (0x10, 0xce):
            r.s = operand16(mode)
            flagsNZ016(r.s)
        case (0x10, 0x8f) where mode != .immediate:
            write16(address(mode), r.y)
            flagsNZ016(r.y)
        case (0x10, 0xcf) where mode != .immediate:
            write16(address(mode), r.s)
            flagsNZ016(r.s)
        default: break
        }
    }
}

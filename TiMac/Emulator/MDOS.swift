//
//  MDOS.swift
//  TiMac
//
//  Reads a running MDOS (the Geneve's operating system) out of physical memory: its task table, page lists,
//  drives and spoolers, and what its system calls mean. From the MDOS source (HEAD, L7, L8), whose kernel
//  tables are at the same addresses in 6.50, 6.70 and 7.46.
//  Pure: everything comes through `byte`, so it reads live memory or a test image. See docs/mdos-explorer.md.
//

import Foundation


/// The kernel's fixed addresses
enum MDOS {
    static let pageSize = 0x2000

    // Every task's header page has the same code at its start: a call (XOP 0) enters at `callPC`, an interrupt
    // skips its first instructions, and both leave by the RTWP at `returnPC`
    static let callPC: UInt16 = 0x0080
    static let returnPC: UInt16 = 0x00aa
    static let callWP: UInt16 = 0xf0a0

    // The kernel's page, >00
    static let taskListHead = 0x0028
    static let taskListTail = 0x002a
    static let currentTask = 0x002c
    static let libraries = 0x0400

    // A task's header page
    static let parentPage = 0x00e9
    static let state = 0x0102
    static let slice = 0x0103
    static let name = 0x0104
    static let wp = 0x010c
    static let pc = 0x010e
    static let st = 0x0110
    static let pageList = 0x0112
    static let map = 0x0114
    static let currentDrive = 0x011c
    static let path = 0x011e
    static let prompt = 0x0124
    static let commandLine = 0x0128
    static let aliases = 0x012a
    static let handles = 0x016a
    /// >F000->F07F of a task that isn't running
    static let savedPad = 0x0180

    // The memory manager's page, whose addresses are >2000 up
    static let pageCount = 0x200e
    static let freeCount = 0x2010
    static let firstSlow = 0x2012
    static let lastSlow = 0x2014
    static let fastFreeCount = 0x2016
    static let firstFast = 0x2018
    static let lastFast = 0x201a
    static let sharedPages = 0x2020
}


struct MDOSReader {
    /// A byte of the Geneve's 2 MB of physical memory
    let byte: (Int) -> UInt8

    func word(_ offset: Int) -> UInt16 { UInt16(byte(offset)) << 8 | UInt16(byte(offset + 1)) }

    private func text(_ offset: Int, _ count: Int) -> String {
        String(decoding: (0..<count).map { byte(offset + $0) }.map { (0x20..<0x7f).contains($0) ? $0 : UInt8(ascii: ".") }, as: UTF8.self)
    }


    // MARK: The kernel

    /// Four pages, then the entry point for calls and the one for interrupts
    private func libraryPage(_ library: Int, _ block: Int) -> Int { Int(byte(MDOS.libraries + library * 8 + block)) }

    var memoryPage: Int { libraryPage(7, 1) }

    /// MDOS is in memory and its kernel's tables make sense.
    var isPresent: Bool {
        return word(0x0020) == MDOS.libraries && word(MDOS.libraries + 5 * 8 + 4) == 0x200a && word(MDOS.libraries + 7 * 8 + 4) == 0x2002
            && libraryPage(5, 0) == 0 && memoryPage != 0 && !tasks.isEmpty
    }


    /// Where the video library's interrupt code keeps sprite velocities (`SPRMTB`): four bytes a sprite, the row's
    /// velocity, the column's and what's left of each move. Found by the code of X$SMOTION, as each version has it elsewhere.
    /// `active` is the word before it, how many sprites the interrupt moves.
    var spriteMotion: (sprites: [Int], active: Int)? {
        func offset(_ address: Int) -> Int { libraryPage(5, address >> 13) * MDOS.pageSize + address % MDOS.pageSize }
        for block in 0..<4 {
            let page = libraryPage(5, block) * MDOS.pageSize
            guard page < 0xf0 * MDOS.pageSize else { continue }
            // SLA R2,2; MOV *R1+,R3; SLA R3,8; MOVB R3,@SPRMTB(R2); the same with SPRMTB+1; CLR @SPRMTB+2(R2)
            for at in stride(from: page, to: page + MDOS.pageSize - 22, by: 2) where byte(at) == 0x0a && byte(at + 1) == 0x22 {
                let table = word(at + 8)
                guard word(at + 2) == 0xc0f1, word(at + 4) == 0x0a83, word(at + 6) == 0xd883, word(at + 10) == 0xc0f1, word(at + 12) == 0x0a83,
                      word(at + 14) == 0xd883, word(at + 16) == table &+ 1, word(at + 18) == 0x04e2, word(at + 20) == table &+ 2,
                      (2..<0x7f80).contains(table) else { continue }
                return ((0..<32).map { offset(Int(table) + $0 * 4) }, offset(Int(table) - 2))
            }
        }
        return nil
    }


    // MARK: Tasks

    struct Task: Equatable, Identifiable {
        /// The header page, which is also what MDOS calls the task by
        var page: Int
        var state: UInt8
        /// Video interrupts left in this turn, and in each
        var slice: UInt8
        var slices: UInt8
        var name: String
        var wp: UInt16
        var pc: UInt16
        var st: UInt16
        var map: [UInt8]
        var parent: Int
        var isCurrent: Bool

        var id: Int { page }

        var stateName: String { MDOSReader.stateName(state) }
        var displayName: String {
            let name = name.trimmingCharacters(in: .whitespaces)
            return !name.isEmpty ? name : state == 0xfe || state == 0xff ? "CLI" : "(no name)"
        }
    }

    static func stateName(_ state: UInt8) -> String {
        switch state {
        case 0x00: return "Ready"
        case 0x01: return "Waiting for keyboard"
        case 0xff: return "Command line"
        case 0xfe: return "Running a command"
        default: return state >= 0xfd ? "Suspended" : "Waiting"
        }
    }

    /// Where the list's entries are, in its order. Empty when it's broken, as while MDOS loads.
    private var taskEntries: [Int] {
        let head = Int(word(MDOS.taskListHead))
        var entries: [Int] = []
        var entry = head
        repeat {
            guard (0x1d00..<0x1f00).contains(entry), entry % 4 == 0, !entries.contains(entry) else { return [] }
            entries.append(entry)
            entry = Int(word(entry))
        } while entry != head
        return entries
    }

    var currentTaskPage: Int? {
        let current = Int(word(MDOS.currentTask))
        return taskEntries.contains(current) ? Int(byte(current + 3)) : nil
    }

    var tasks: [Task] {
        let current = Int(word(MDOS.currentTask))
        return taskEntries.map { entry in
            let page = Int(byte(entry + 3)), base = page * MDOS.pageSize
            return Task(page: page, state: byte(base + MDOS.state), slice: byte(base + MDOS.slice), slices: byte(entry + 2),
                        name: text(base + MDOS.name, 8), wp: word(base + MDOS.wp), pc: word(base + MDOS.pc), st: word(base + MDOS.st),
                        map: (0..<8).map { byte(base + MDOS.map + $0) }, parent: Int(byte(base + MDOS.parentPage)), isCurrent: entry == current)
        }
    }

    /// Where a task's list entry has its slices per turn
    func slicesOffset(of page: Int) -> Int? { taskEntries.first { Int(byte($0 + 3)) == page }.map { $0 + 2 } }

    /// Where a swapped-out task's register is: >F000->F07F are saved in its header page, the rest is in its memory.
    func registerOffset(_ task: Task, _ register: Int) -> Int? {
        let address = Int(task.wp &+ UInt16(register * 2)) & 0xfffe
        if (0xf000..<0xf080).contains(address) { return task.page * MDOS.pageSize + MDOS.savedPad + address - 0xf000 }
        guard address < 0xf000 else { return nil }
        let page = Int(task.map[address >> 13])
        return page == 0xff ? nil : page * MDOS.pageSize + address % MDOS.pageSize
    }


    // MARK: Strings

    /// A string kept in 8-byte nodes, each starting with the next one's address: the first then has the length and
    /// 5 characters, the others 6.
    struct NodeString: Equatable {
        var text = ""
        /// Where each character is
        var offsets: [Int] = []
    }

    func string(at pointer: UInt16, in page: Int) -> NodeString? {
        guard pointer != 0 else { return nil }
        var string = NodeString()
        var bytes: [UInt8] = []
        var node = Int(pointer)
        guard node < MDOS.pageSize - 8 else { return nil }
        let base = page * MDOS.pageSize
        let count = Int(byte(base + node + 2))
        var isFirst = true
        while string.offsets.count < count {
            // A length of 255 takes 43 nodes, so this ends even if the list is a circle
            guard isFirst || node != 0, node < MDOS.pageSize - 8 else { return nil }
            for offset in (base + node + (isFirst ? 3 : 2))..<(base + node + 8) where string.offsets.count < count {
                string.offsets.append(offset)
                bytes.append(byte(offset))
            }
            node = Int(word(base + node))
            isFirst = false
        }
        string.text = String(decoding: bytes.map { (0x20..<0x7f).contains($0) ? $0 : UInt8(ascii: ".") }, as: UTF8.self)
        return string
    }

    struct Environment: Equatable {
        struct Alias: Equatable, Identifiable {
            var letter: String
            var device: NodeString
            var directory: NodeString?
            var id: String { letter }
        }
        var currentDrive = ""
        var aliases: [Alias] = []
        var path: NodeString?
        var prompt: NodeString?
        var commandLine: NodeString?
        /// 0 is the keyboard for input and the screen for output
        var handles: [UInt16] = []
    }

    func environment(of page: Int) -> Environment {
        let base = page * MDOS.pageSize
        func pointer(_ address: Int) -> NodeString? { string(at: word(base + address), in: page) }
        var environment = Environment()
        let current = Int(word(base + MDOS.currentDrive)) - MDOS.aliases
        if (0..<64).contains(current), current % 4 == 0 { environment.currentDrive = Self.letter(current / 4) }
        environment.aliases = (0..<16).compactMap { i in
            pointer(MDOS.aliases + i * 4).map {
                Environment.Alias(letter: Self.letter(i), device: $0, directory: pointer(MDOS.aliases + i * 4 + 2))
            }
        }
        environment.path = pointer(MDOS.path)
        environment.prompt = pointer(MDOS.prompt)
        environment.commandLine = pointer(MDOS.commandLine)
        environment.handles = (0..<11).map { word(base + MDOS.handles + $0 * 2) }
        return environment
    }

    private static func letter(_ index: Int) -> String { String(UnicodeScalar(UInt8(0x41 + index))) }


    // MARK: Pages

    enum Owner: Equatable {
        case freeFast, freeSlow
        case task(page: Int, local: Int)
        case shared(type: UInt8, users: Int)
        case system(String)
        case ramDisk, spooler
        /// Neither free nor in any list
        case reserved
    }

    /// A page list's node, at an address of the memory manager's page: next (2), type, page
    private func nodeOffset(_ address: UInt16) -> Int? {
        guard (0x2000..<0x4000).contains(address), address % 2 == 0 else { return nil }
        return memoryPage * MDOS.pageSize + Int(address) - 0x2000
    }

    private func managerWord(_ address: Int) -> UInt16 { word(memoryPage * MDOS.pageSize + address - 0x2000) }

    /// The nodes from `address` on, up to the one at `last`. At most 512: the pool has 480.
    private func nodes(from address: UInt16, through last: UInt16? = nil) -> [(type: UInt8, page: Int)] {
        var nodes: [(type: UInt8, page: Int)] = []
        var address = address
        while nodes.count < 512, let offset = nodeOffset(address) {
            nodes.append((byte(offset + 2), Int(byte(offset + 3))))
            if (address == last) { break }
            address = word(offset)
        }
        return nodes
    }

    var pageCounts: (total: Int, free: Int, fastFree: Int) {
        (Int(managerWord(MDOS.pageCount)), Int(managerWord(MDOS.freeCount)), Int(managerWord(MDOS.fastFreeCount)))
    }

    /// A task's pages in local order, its header page first. Nil is a gap.
    func localPages(of page: Int) -> [(type: UInt8, page: Int)?] {
        nodes(from: word(page * MDOS.pageSize + MDOS.pageList)).map { $0.page == 0xff ? nil : $0 }
    }

    /// Who has each physical page, as far as MDOS's lists say.
    var owners: [Owner] {
        var owners = [Owner](repeating: .reserved, count: 256)
        for (page, name) in systemPages { owners[page] = .system(name) }
        for page in spoolerPages { owners[page] = .spooler }
        for page in ramDisk?.pages ?? [] { owners[page] = .ramDisk }
        for node in nodes(from: managerWord(MDOS.firstSlow), through: managerWord(MDOS.lastSlow)) { owners[node.page] = .freeSlow }
        for node in nodes(from: managerWord(MDOS.firstFast), through: managerWord(MDOS.lastFast)) { owners[node.page] = .freeFast }
        // Each shared type: a header node, whose data is the address of a node with the count of users, then its pages
        var header = managerWord(MDOS.sharedPages)
        var count = 0
        while count < 256, let offset = nodeOffset(header) {
            if let counter = nodeOffset(word(offset + 2)) {
                for node in nodes(from: word(counter)) where node.page != 0xff {
                    owners[node.page] = .shared(type: node.type, users: Int(word(counter + 2)))
                }
            }
            header = word(offset)
            count += 1
        }
        for task in tasks {
            for (local, node) in localPages(of: task.page).enumerated() {
                if let node, node.type == 0 { owners[node.page] = .task(page: task.page, local: local) }
            }
        }
        return owners
    }

    private var systemPages: [Int: String] {
        // Pages no table has, from the source's PAGENUMS
        var pages = [0x03: "TI mode", 0x13: "Debugger", 0x0d: "I/O buffers 1", 0x0e: "I/O buffers 2", 0x12: "SCSI code", 0x14: "HFDC code 1",
                     0x15: "HFDC code 2", 0xe8: "SCSI buffers"]
        for (library, block, name) in [(12, 1, "TIPI code"), (10, 1, "Math library"), (8, 1, "I/O library 1"), (8, 2, "I/O library 2"), (8, 3, "I/O library 3"),
                                       (5, 1, "Video and keyboard 1"), (5, 2, "Video and keyboard 2"), (5, 3, "Video and keyboard 3"),
                                       (7, 1, "Memory manager"), (7, 0, "Kernel")] {
            let page = libraryPage(library, block)
            if (page != 0xff && (page != 0 || library == 7)) { pages[page] = name }
        }
        return pages
    }


    // MARK: Drives

    /// The I/O library's code points at its tables at >200A up, so their addresses can differ between versions
    private enum Table: Int {
        case stepRates, driveMap, verify, ramDiskPage, spoolerPages, spoolers, portMap, portSettings, trackCounts, lastDrive, tracks, controller, controllerCRU
    }

    /// An address in the I/O library, as it maps its pages
    private func ioOffset(_ address: Int) -> Int? {
        switch address >> 13 {
        case 1...3: return libraryPage(8, address >> 13) * MDOS.pageSize + address % MDOS.pageSize
        case 5, 6: return (0x0d + (address >> 13) - 5) * MDOS.pageSize + address % MDOS.pageSize
        default: return nil
        }
    }

    private func offset(of table: Table) -> Int? {
        ioOffset(0x200a + table.rawValue * 2).flatMap { ioOffset(Int(word($0))) }
    }

    struct Drive: Equatable, Identifiable {
        var number: Int
        var mapping: UInt8
        var id: Int { number }
        var name: String { "DSK\(number)" }
        var deviceName: String { MDOSReader.driveNames[Int(mapping)] ?? "None" }
    }

    /// The numbers MDOS's REMAP command takes
    static let driveNames: [Int: String] = {
        var names = [5: "Internal RAM disk", 6: "Horizon at >1400 (8-bit)", 7: "Horizon at >1600 (8-bit)", 9: "HFDC emulated drive",
                     14: "Horizon at >1400 (16-bit)", 15: "Horizon at >1600 (16-bit)", 16: "Horizon at >1000 (16-bit)", 17: "Horizon at >1700 (16-bit)",
                     20: "PFM flash disk 1", 21: "PFM flash disk 2"]
        for drive in 1...4 {
            names[drive] = "Floppy controller, drive \(drive)"
            names[9 + drive] = "HFDC, drive \(drive)"
            names[22 + drive] = "TIPI, DSK\(drive)"
        }
        return names
    }()

    var drives: [Drive] {
        guard let map = offset(of: .driveMap) else { return [] }
        return (1...9).map { Drive(number: $0, mapping: byte(map + $0)) }
    }

    struct HardDisk: Equatable, Identifiable {
        var name: String
        var deviceName: String
        var id: String { name }
    }

    /// The HFDC's drives, the SCSI, IDE and Horizon disks SCSMAP has set, and the TIPI
    var hardDisks: [HardDisk] {
        var disks: [HardDisk] = []
        func card(_ cru: UInt16) -> String? { (0x1000...0x1f00).contains(cru) ? "at >\(cru.hex())" : nil }
        // The second HFDC code page's header, "HD", has the CRU addresses of the cards MDOS found, 0 for none.
        // MDOS clears the "HD" when there is no HFDC
        let hfdcPage = 0x15 * 0x2000, scsiPage = 0x12 * 0x2000 + 0x400
        guard [0x4844, 0].contains(word(hfdcPage)) else { return [] }
        let hfdc = card(word(hfdcPage + 0x16)), scsi = card(word(hfdcPage + 0x18))
        for drive in 1...3 {
            disks.append(HardDisk(name: "HDS\(drive)", deviceName: hfdc.map { "HFDC \($0), drive \(drive)" } ?? "No HFDC found"))
        }
        // "SCSI V7.42", then SCSMAP's table, a word for each SCSn. MDOS 6.x takes SCS1 to SCS3
        if (word(scsiPage) == 0x5343 && word(scsiPage + 2) == 0x5349) {
            for drive in 1...(byte(scsiPage + 6) >= 0x37 ? 6 : 3) {
                let unit = Int(word(scsiPage + 0x0a + (drive - 1) * 2)), device: String
                switch unit {
                case 0...6:   device = "SCSI " + (scsi.map { "\($0), ID \(unit)" } ?? "ID \(unit), no card found")
                case 7:       device = "IDE, IDE1"
                case 8:       device = "Horizon at >1400"
                case 9:       device = "Horizon at >1600"
                case 17...24: device = "IDE, IDE\(unit - 16)"
                default:      device = "None"
                }
                disks.append(HardDisk(name: "SCS\(drive)", deviceName: device))
            }
        }
        // The TIPI code page's header: a jump, the enabled flag, two entries and the CRU address. MDOS 6.x has none
        let tipi = libraryPage(12, 1) * 0x2000
        if (tipi != 0 && tipi != 0xff * 0x2000) {
            disks.append(HardDisk(name: "TIP1", deviceName: card(word(tipi + 8)).map { "TIPI \($0)" + (word(tipi + 2) == 0 ? ", disabled" : "") } ?? "No TIPI found"))
        }
        return disks
    }

    struct Floppy: Equatable, Identifiable {
        var number: Int
        var track: UInt8
        var tracks: UInt8
        var stepRate: UInt8
        var id: Int { number }
    }

    /// The floppy controller's drives
    var floppies: [Floppy] {
        guard let tracks = offset(of: .tracks), let counts = offset(of: .trackCounts), let rates = offset(of: .stepRates) else { return [] }
        return (0..<4).map { Floppy(number: $0 + 1, track: byte(tracks + $0), tracks: byte(counts + $0), stepRate: byte(rates + $0)) }
    }

    struct RAMDisk: Equatable {
        var name: String
        var sectors: Int
        var pages: [Int]
    }

    /// Its first page starts with a marker and the pages it has; sector 0 follows.
    var ramDisk: RAMDisk? {
        guard let page = offset(of: .ramDiskPage).map({ Int(byte($0)) }), page != 0, page != 0xff else { return nil }
        let base = page * MDOS.pageSize
        guard word(base) == 0xbb99 else { return nil }
        let sectors = Int(word(base + 0x10a))
        // 32 sectors to a page, the first of which is the list
        let count = min((sectors + 32) / 32, 0xfe)
        return RAMDisk(name: text(base + 0x100, 10).trimmingCharacters(in: .whitespaces), sectors: sectors,
                       pages: (0..<count).map { Int(byte(base + 2 + $0)) }.filter { $0 != 0xff })
    }

    struct Spooler: Equatable, Identifiable {
        var name: String
        var size: Int
        var queued: Int
        var id: String { name }
    }

    private static let spoolerNames = ["RS232/1 out", "RS232/1 in", "RS232/2 out", "RS232/2 in", "PIO/1 out", nil,
                                       "RS232/3 out", "RS232/3 in", "RS232/4 out", "RS232/4 in", "PIO/2 out"]

    /// Each a buffer record: its start, end, next byte to take and next free byte, as 4-byte offsets in the spooler's pages
    private var spoolerRecords: [(name: String, start: Int, end: Int, get: Int, put: Int)] {
        guard let table = offset(of: .spoolers) else { return [] }
        return Self.spoolerNames.enumerated().compactMap { i, name in
            guard let name, let record = ioOffset(Int(word(table + i * 2))) else { return nil }
            func value(_ n: Int) -> Int { Int(word(record + n * 4)) << 16 | Int(word(record + n * 4 + 2)) }
            let (start, end, get, put) = (value(0), value(1), value(2), value(3))
            guard start <= end, end < 0x100000, start...end ~= get, start...end ~= put else { return nil }
            return (name, start, end, get, put)
        }
    }

    var spoolers: [Spooler] {
        spoolerRecords.map {
            let size = $0.end - $0.start + 1
            return Spooler(name: $0.name, size: size, queued: ($0.put - $0.get + size) % size)
        }
    }

    private var spoolerPages: [Int] {
        guard let list = offset(of: .spoolerPages), let end = spoolerRecords.map(\.end).max() else { return [] }
        return (0...(end / MDOS.pageSize)).map { Int(byte(list + $0)) }.filter { $0 != 0 && $0 != 0xff }
    }


    // MARK: Version

    /// "7.46", from the text the CLI's VER shows. Reads up to 40K, so once is enough.
    var version: String? {
        guard let cli = taskEntries.first.map({ Int(byte($0 + 3)) }) else { return nil }
        // 6.70 says "MDOS v6.70", the others "Version 7.46"
        let markers = ["ersion ", "DOS v"].map { Array($0.utf8) }
        for node in localPages(of: cli).prefix(8) {
            guard let node else { continue }
            let bytes = (0..<MDOS.pageSize).map { byte(node.page * MDOS.pageSize + $0) }
            for i in 0..<(bytes.count - 12) {
                guard let marker = markers.first(where: { bytes[i] == $0[0] && bytes[i..<(i + $0.count)].elementsEqual($0) }) else { continue }
                let digits = bytes[(i + marker.count)..<(i + marker.count + 4)]
                let version = String(decoding: digits, as: UTF8.self)
                if version.range(of: "^[0-9]\\.[0-9][0-9]$", options: .regularExpression) != nil { return version }
            }
        }
        return nil
    }
}


// MARK: - System calls

/// A call to one of MDOS's libraries: `XOP @library,0` with the opcode in R0, or for I/O the address of a PAB.
struct MDOSCall: Equatable {
    /// An I/O call's parameters, in the caller's memory
    struct PAB: Equatable {
        var address: UInt16
        var flags: UInt8
        var error: UInt8
        var record: UInt16
        var recordLength: UInt16
        var characterCount: UInt16
        var name: String

        init(address: UInt16, read: (UInt16) -> UInt8) {
            func word(_ offset: UInt16) -> UInt16 { UInt16(read(address &+ offset)) << 8 | UInt16(read(address &+ offset &+ 1)) }
            self.address = address
            flags = read(address &+ 1)
            error = read(address &+ 2)
            record = word(6)
            recordLength = word(8)
            characterCount = word(12)
            name = String(decoding: (0..<UInt16(read(address &+ 15))).map { read(address &+ 16 &+ $0) }
                .map { (0x20..<0x7f).contains($0) ? $0 : UInt8(ascii: ".") }, as: UTF8.self)
        }

        var mode: String { ["Update", "Output", "Input", "Append"][Int(flags >> 1) & 3] }
        var isInternal: Bool { (flags & 0x08) != 0 }
        /// As a TI PAB's. GenREF has it the other way around, but MDOS's code and the CLI don't.
        var isFixed: Bool { (flags & 0x10) == 0 }
        var isRelative: Bool { (flags & 0x01) != 0 }
    }

    var library: UInt8
    var opcode: UInt8
    /// R0-R7 at the call
    var registers: [UInt16]
    var pab: PAB?
    /// The start of the text a Write TTY shows
    var text: String?

    static let ioLibrary: UInt8 = 8
    static let writeTTY = 0x0627

    /// What a breakpoint's address is
    var code: Int { Int(library) << 8 | Int(opcode) }

    init(library: UInt8, registers: [UInt16], read: (UInt16) -> UInt8) {
        self.library = library
        self.registers = registers
        if (library == Self.ioLibrary) {
            opcode = read(registers[0])
            pab = PAB(address: registers[0], read: read)
        } else {
            opcode = UInt8(truncatingIfNeeded: registers[0])
        }
        if (code == Self.writeTTY) {
            let count = registers[2] == 0 ? 40 : min(registers[2], 40)
            var bytes: [UInt8] = []
            for i in 0..<count {
                let byte = read(registers[1] &+ i)
                if (byte == 0 && registers[2] == 0) { break }
                bytes.append((0x20..<0x7f).contains(byte) ? byte : UInt8(ascii: "."))
            }
            text = String(decoding: bytes, as: UTF8.self)
        }
    }

    static let libraryNames: [Int: String] = [5: "Keyboard", 6: "Video", 7: "Memory", 8: "I/O", 9: "Utility", 10: "Math", 11: "Debugger",
                                              12: "TIPI", 13: "ANSI driver", 14: "Windows driver", 15: "User"]

    // In opcode order, from GenREF
    private static let opcodeNames: [Int: [String]] = [
        6: ["Set mode", "Get mode", "Set cursor", "Get cursor", "Set display page", "Get display page", "Scroll window up", "Scroll window down",
            "Scroll window left", "Scroll window right", "Screen color", "Get character color", "Border color", "Set palette", "Set pixel", "Get pixel",
            "Draw line", "Color search", "Block move", "Block copy", "Logical block move", "Logical block copy", "Block scroll up", "Block scroll down",
            "Block scroll left", "Block scroll right", "Define sprites", "Delete sprites", "Locate sprites", "Sprite motion", "Sprite color",
            "Sprite pattern", "Sprite magnify", "Sprite position", "Sprite coincidence", "Sprite patterns", "Character patterns", "Set text window",
            "Get text window", "Write TTY", "Restore patterns", "Set text color", "Write string", "Print screen", "HCHAR with color",
            "VCHAR with color", "HCHAR", "VCHAR", "Set mouse", "Get mouse", "Get mouse motion", "Make sound", "Sound status",
            "Write VDP register", "Read VDP register", "Get tables", "Get palette"],
        7: ["Available memory", "Get pages", "Release pages", "Map page", "Get page list", "Declare shared", "Release shared", "Use shared", "Size of shared",
            "Free task", "Get page (system)", "Free page (system)", "Free node (system)", "Link node (system)", "Get page list (system)"],
        8: ["Open", "Close", "Read", "Write", "Restore", "Load", "Save", "Delete", "Delete record", "Status", "Block read", "Block write", "Protect",
            "Rename", "Format"],
        9: ["Check time", "Get time", "Set time", "Check date", "Get date", "Set date", "Julian date", "Day of week", "Parse filename", "Load task", "Fork"],
        10: ["Compare", "Subtract", "Add", "Multiply", "Divide", "Power", "EXP", "LOG", "SQR", "COS", "SIN", "TAN", "ATN", "INT", "Float to integer",
             "Integer to float", "String to integer", "String to float", "Float to string"],
        12: ["Reset", "Get CRU address", "Open", "Receive", "Send", "Close", "Receive string", "Send up arrow", "Send down arrow", "Send left arrow",
             "Send right arrow", "Send page up", "Send page down", "Bind", "Unbind", "Accept", "Mouse", "Send string", "Send string (extended)",
             "UDP open", "UDP close", "UDP write", "UDP read", "TLS open", "TLS close", "TLS write", "TLS read", "Log"],
    ]

    static func opcodeName(library: Int, opcode: Int) -> String {
        if (library == 0) { return "End task" }
        if (library == 5) { return "Scan, mode \(opcode)" }
        return opcodeNames[library].flatMap { $0.indices.contains(opcode) ? $0[opcode] : nil } ?? "opcode >\(UInt8(truncatingIfNeeded: opcode).hex())"
    }

    static func name(code: Int) -> String {
        let library = code >> 8
        if (library == 0) { return "End task" }
        return (libraryNames[library] ?? "Library \(library)") + ": " + opcodeName(library: library, opcode: code & 0xff)
    }

    var name: String { Self.name(code: code) }

    var arguments: String {
        if let text { return "\"\(text)\"" }
        if let pab {
            switch opcode {
            case 0: return "\(pab.name)  \(pab.mode.lowercased()) \(pab.isInternal ? "internal" : "display") "
                + "\(pab.isFixed ? "fixed" : "variable") \(pab.recordLength)"
            // The count is of sectors: 0 is the file's ID
            case 10, 11: return "\(pab.name)  from sector \(pab.record)  sectors \(pab.characterCount)"
            case 2, 3: return "\(pab.name)  record \(pab.record)" + (opcode == 2 ? "" : "  count \(pab.characterCount)")
            default: return pab.name
            }
        }
        // How many of R1 up mean something; most take a few
        let count = library == 0 || library == 5 ? 0 : code == 0x0700 ? 0 : library == 7 ? 3 : library == 6 ? 7 : 3
        return (1...7).prefix(count).map { "R\($0) >\(registers[$0].hex())" }.joined(separator: "  ")
    }

    private static let memoryErrors = ["", "Not enough free pages", "Can't remap page 0", "No page at that address", "Area too small", "Type already defined",
                                       "Type not defined", "Can't mix shared and private", "Out of table space"]

    static func ioErrorName(_ error: UInt8) -> String {
        switch error & 0xe0 {
        case 0x00: return "OK"
        case 0x20: return "Write protected"
        case 0x40: return "Bad attributes"
        case 0x60: return "Bad opcode"
        case 0x80: return "Out of space"
        case 0xa0: return "End of file"
        case 0xc0: return "Media error"
        default: return "File error"
        }
    }

    /// What came back, from the caller's registers and memory after the return
    func result(registers: [UInt16], read: (UInt16) -> UInt8) -> (text: String, isError: Bool) {
        if let pab {
            let after = PAB(address: pab.address, read: read)
            let isError = after.error & 0xe0 != 0
            // A block read or write returns how many sectors it didn't do
            let count = opcode == 2 && !isError ? ", \(after.characterCount) bytes"
                : (opcode == 10 || opcode == 11) && after.characterCount != 0 ? ", \(after.characterCount) sectors not done" : ""
            return (Self.ioErrorName(after.error) + count, isError)
        }
        switch library {
        case 7:
            let error = Int(registers[0])
            guard error == 0 else { return (Self.memoryErrors.indices.contains(error) ? Self.memoryErrors[error] : "Error >\(registers[0].hex())", true) }
            return ("OK  R1 >\(registers[1].hex())  R2 >\(registers[2].hex())", false)
        case 6 where text != nil:
            return ("", false)
        default:
            return ("R0 >\(registers[0].hex())  R1 >\(registers[1].hex())", false)
        }
    }
}

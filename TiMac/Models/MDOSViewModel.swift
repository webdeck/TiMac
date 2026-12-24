//
//  MDOSViewModel.swift
//  TiMac
//
//  The MDOS Explorer's state: the Geneve's operating system, read from physical memory by `MDOSReader`, and the
//  system calls `MDOSLog` has. See docs/mdos-explorer.md.
//

import Foundation


enum MDOSTab: String, CaseIterable, Identifiable {
    case tasks = "Tasks"
    case memory = "Memory"
    case calls = "Calls"
    case files = "Files"

    var id: String { rawValue }
}


/// The selected task's registers, strings and pages
struct MDOSTaskDetail: Equatable {
    var task: MDOSReader.Task
    /// Nil: in memory the task doesn't have now
    var registers: [UInt16?]
    var environment: MDOSReader.Environment
}


/// A physical page as the Memory tab shows it
struct MDOSPage: Equatable, Identifiable {
    enum Kind: String, CaseIterable {
        case freeFast = "Free, fast"
        case freeSlow = "Free, slow"
        case task = "Task"
        case shared = "Shared"
        case system = "MDOS"
        case ramDisk = "RAM disk"
        case spooler = "Spooler"
        case other = "In no list"
        case none = "No memory"
    }

    var id: Int
    var kind: Kind
    var text: String
}


@MainActor
@Observable
final class MDOSViewModel: RefreshableViewModel {
    @ObservationIgnored private let cpu = TMS9900CPU.shared

    enum Status: Equatable {
        case noGeneve, notRunning, running
    }

    var selectedTab: MDOSTab = .tasks {
        didSet { refresh() }
    }

    private(set) var isRunning = false
    private(set) var status = Status.noGeneve
    private(set) var version = ""
    /// Paused at the entry of a system call
    private(set) var isAtCall = false
    /// "Memory: Get pages from CLI >0A10", at a call
    private(set) var callText = ""

    // Tasks
    private(set) var tasks: [MDOSReader.Task] = []
    var selectedTask: Int? {
        didSet { if (selectedTask != oldValue) { refresh() } }
    }
    private(set) var detail: MDOSTaskDetail?

    // Memory
    private(set) var pages: [MDOSPage] = []
    private(set) var pageCounts = ""
    var selectedPage = 0

    // Calls
    private(set) var isRecording = false
    private(set) var entries: [MDOSLog.Entry] = []
    private(set) var logTotal = 0
    var hideKeyboard = true
    /// A task's page and a library; nil is all
    var taskFilter: Int?
    var libraryFilter: UInt8?
    @ObservationIgnored private var logVersion = -1
    @ObservationIgnored private var nextLogUpdate = Date.distantPast

    /// While recording, only the newest: the table takes too long to show thousands of changing rows.
    var shownEntries: [MDOSLog.Entry] {
        let entries = filteredEntries
        return isRecording ? Array(entries.suffix(500)) : entries
    }

    private var filteredEntries: [MDOSLog.Entry] {
        guard taskFilter != nil || libraryFilter != nil else { return entries }
        return entries.filter { (taskFilter ?? $0.task) == $0.task && (libraryFilter ?? $0.call.library) == $0.call.library }
    }

    // Files
    private(set) var openFiles: [MDOSLog.OpenFile] = []
    private(set) var drives: [MDOSReader.Drive] = []
    private(set) var hardDisks: [MDOSReader.HardDisk] = []
    private(set) var floppies: [MDOSReader.Floppy] = []
    private(set) var ramDisk: MDOSReader.RAMDisk?
    private(set) var spoolers: [MDOSReader.Spooler] = []

    @ObservationIgnored private var nextVersionCheck = Date.distantPast

    func pause() {
        cpu.pause()
        update(\.isRunning, to: false)
    }

    func resume() {
        cpu.resume()
        update(\.isRunning, to: true)
    }

    func step() {
        cpu.stepMDOSCall()
        update(\.isRunning, to: cpu.isRunning)
    }

    func stepOver() {
        cpu.stepOverMDOSCall()
        update(\.isRunning, to: cpu.isRunning)
    }

    func startRecording() {
        MDOSLog.shared.start(hideKeyboard: hideKeyboard)
        refresh()
    }

    func stopRecording() {
        MDOSLog.shared.stop()
        refresh()
    }

    func clearLog() {
        MDOSLog.shared.clear()
        refresh()
    }

    /// Stops at every call with this code, or at all of a library's.
    func addCallBreakpoint(_ address: UInt32, through end: UInt32? = nil) {
        AppModel.shared.breakpointsViewModel.breakpoints.append(Breakpoint(kind: .mdosCall, address: address, endAddress: end))
    }

    func addTaskBreakpoint(_ page: Int) {
        AppModel.shared.breakpointsViewModel.breakpoints.append(Breakpoint(kind: .mdosTaskSwitch, address: UInt32(page)))
    }


    // MARK: Refresh

    func refresh() {
        let isRunning = cpu.isRunning
        let tab = selectedTab
        cpu.lock.withLock {
            guard let board = cpu.memory.geneve else {
                show(.noGeneve)
                return
            }
            guard let reader = cpu.mdosReader else {
                show(.notRunning)
                return
            }
            show(.running)
            if (version.isEmpty && Date() >= nextVersionCheck) {
                nextVersionCheck = Date().addingTimeInterval(1)
                update(\.version, to: reader.version ?? "")
            }
            let isAtCall = !isRunning && cpu.isAtMDOSCall
            update(\.isAtCall, to: isAtCall)
            if (isAtCall) {
                let (call, _, taskName, pc) = cpu.mdosCallAtEntry
                update(\.callText, to: "\(call.name) from \(taskName) >\(pc.hex())  \(call.arguments)")
            } else {
                update(\.callText, to: "")
            }
            update(\.tasks, to: reader.tasks)
            switch tab {
            case .tasks: refreshDetail(reader)
            case .memory: refreshPages(reader, board)
            case .calls: break
            case .files:
                update(\.drives, to: reader.drives)
                update(\.hardDisks, to: reader.hardDisks)
                update(\.floppies, to: reader.floppies)
                update(\.ramDisk, to: reader.ramDisk)
                update(\.spoolers, to: reader.spoolers)
            }
        }
        update(\.isRunning, to: isRunning)
        update(\.openFiles, to: MDOSLog.shared.openFiles)
        update(\.isRecording, to: MDOSLog.shared.isRecording)
        if (isRecording) { update(\.hideKeyboard, to: !MDOSLog.shared.recordsKeyboard) }
        // Twice a second while recording: each change of the table's rows costs tens of milliseconds
        if (tab == .calls && MDOSLog.shared.version != logVersion && (!isRecording || Date() >= nextLogUpdate)) {
            nextLogUpdate = Date().addingTimeInterval(0.5)
            logVersion = MDOSLog.shared.version
            let (entries, total) = MDOSLog.shared.snapshot()
            update(\.entries, to: entries)
            update(\.logTotal, to: total)
        }
    }

    private func show(_ status: Status) {
        update(\.status, to: status)
        guard status != .running else { return }
        update(\.version, to: "")
        update(\.isAtCall, to: false)
        update(\.callText, to: "")
        update(\.tasks, to: [])
        update(\.detail, to: nil)
        update(\.pages, to: [])
        update(\.pageCounts, to: "")
        update(\.drives, to: [])
        update(\.hardDisks, to: [])
        update(\.floppies, to: [])
        update(\.ramDisk, to: nil)
        update(\.spoolers, to: [])
    }

    /// The selected task's, or the current one's when it's gone. Under the CPU's lock.
    private func refreshDetail(_ reader: MDOSReader) {
        guard var task = tasks.first(where: { $0.page == selectedTask }) ?? tasks.first(where: \.isCurrent) ?? tasks.first else {
            update(\.detail, to: nil)
            return
        }
        var registers: [UInt16?]
        if (task.isCurrent) {
            // What its header page has is from the last time it was swapped out
            task.wp = cpu.wp
            task.pc = cpu.pc
            task.st = cpu.st.getRawBits()
            registers = (0..<16).map { cpu.memory.readWord(task.wp &+ UInt16($0 * 2), ignoreSideEffects: true) }
        } else {
            registers = (0..<16).map { reader.registerOffset(task, $0).map(reader.word) }
        }
        update(\.detail, to: MDOSTaskDetail(task: task, registers: registers, environment: reader.environment(of: task.page)))
    }

    private func refreshPages(_ reader: MDOSReader, _ board: GeneveBoard) {
        let names = Dictionary(tasks.map { ($0.page, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        update(\.pages, to: reader.owners.enumerated().map { page, owner in
            switch owner {
            case .freeFast: return MDOSPage(id: page, kind: .freeFast, text: "Free, fast (no wait states)")
            case .freeSlow: return MDOSPage(id: page, kind: .freeSlow, text: "Free, slow (one wait state)")
            case .task(let task, let local):
                return MDOSPage(id: page, kind: .task, text: "Task \(names[task] ?? "") (>\(UInt8(task).hex())), "
                                + (local == 0 ? "header page" : "local page >\(UInt8(truncatingIfNeeded: local).hex())"))
            case .shared(let type, let users):
                return MDOSPage(id: page, kind: .shared, text: "Shared, type >\(type.hex()), \(users) task\(users == 1 ? "" : "s")")
            case .system(let name): return MDOSPage(id: page, kind: .system, text: name)
            case .ramDisk: return MDOSPage(id: page, kind: .ramDisk, text: "RAM disk")
            case .spooler: return MDOSPage(id: page, kind: .spooler, text: "Print spooler")
            case .reserved:
                return board.isMemory(page) ? MDOSPage(id: page, kind: .other, text: page >= 0xf0 ? "Boot ROM" : "In none of MDOS's lists")
                    : MDOSPage(id: page, kind: .none, text: "No memory")
            }
        })
        let counts = reader.pageCounts
        update(\.pageCounts, to: "\(counts.free) of \(counts.total) pages free (\(counts.free * 8)K), \(counts.fastFree) of them fast")
    }


    // MARK: Edits, only while paused

    private func edit(_ change: (MDOSReader, GeneveBoard) -> Void) {
        cpu.lock.withLock {
            guard !cpu.isRunning, let board = cpu.memory.geneve else { return }
            change(MDOSReader { board.physicalByte($0) }, board)
        }
        refresh()
    }

    private func setWord(_ board: GeneveBoard, _ offset: Int, _ value: UInt16) {
        board.setPhysicalByte(offset, UInt8(value >> 8))
        board.setPhysicalByte(offset + 1, UInt8(value & 0xff))
    }

    func setState(_ value: UInt8) {
        guard let task = detail?.task else { return }
        edit { $1.setPhysicalByte(task.page * MDOS.pageSize + MDOS.state, value) }
    }

    /// 0 would be 256 turns to MDOS, which counts down before it tests.
    func setSlices(_ value: UInt8) {
        guard let task = detail?.task, value != 0 else { return refresh() }
        edit { reader, board in
            if let offset = reader.slicesOffset(of: task.page) { board.setPhysicalByte(offset, value) }
        }
    }

    func setWP(_ value: UInt16) {
        guard let task = detail?.task else { return }
        if (task.isCurrent) {
            _ = cpu.setWPifPaused(value)
            refresh()
        } else {
            edit { setWord($1, task.page * MDOS.pageSize + MDOS.wp, value & 0xfffe) }
        }
    }

    func setPC(_ value: UInt16) {
        guard let task = detail?.task else { return }
        if (task.isCurrent) {
            _ = cpu.setPCifPaused(value)
            refresh()
        } else {
            edit { setWord($1, task.page * MDOS.pageSize + MDOS.pc, value & 0xfffe) }
        }
    }

    func setST(_ value: UInt16) {
        guard let task = detail?.task else { return }
        if (task.isCurrent) {
            _ = cpu.setSTifPaused(value)
            refresh()
        } else {
            edit { setWord($1, task.page * MDOS.pageSize + MDOS.st, value) }
        }
    }

    func setRegister(_ register: Int, _ value: UInt16) {
        guard let task = detail?.task else { return }
        edit { reader, board in
            if (task.isCurrent) {
                let address = cpu.wp &+ UInt16(register * 2)
                cpu.memory.editCPUByte(address, UInt8(value >> 8))
                cpu.memory.editCPUByte(address &+ 1, UInt8(value & 0xff))
            } else if let offset = reader.registerOffset(task, register) {
                setWord(board, offset, value)
            }
        }
    }

    /// MDOS allocated nodes for the length it has, so a shorter text is filled with spaces and a longer one cut.
    func setString(_ string: MDOSReader.NodeString, _ text: String) {
        let bytes = Array(text.unicodeScalars.map { (0x20..<0x7f).contains($0.value) ? UInt8($0.value) : 0x20 })
        edit { _, board in
            for (i, offset) in string.offsets.enumerated() {
                board.setPhysicalByte(offset, i < bytes.count ? bytes[i] : 0x20)
            }
        }
    }
}

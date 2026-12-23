//
//  PFM512.swift
//  TiMac
//
//  The Programmable Flash Memory that replaces the Geneve's boot EPROM: a 512K Atmel AT29C040 or AT29C040A.
//  See docs/geneve.md.
//
//  Ported from MAME machine/at29x.cpp (BSD-3-Clause, Michael Zapf).
//

import Foundation


final class PFM512 {
    static let size = 512 * 1024

    /// The two chips differ in what they program at once and in their ID.
    enum Chip {
        case at29c040, at29c040a
        fileprivate var sectorSize: Int { self == .at29c040 ? 512 : 256 }
        fileprivate var deviceID: UInt8 { self == .at29c040 ? 0x5b : 0xa4 }
    }
    private(set) var chip = Chip.at29c040

    private let flash = fixedStorage(UInt8(0xff), count: PFM512.size)
    private var isProtected = true
    private var isLowerBlockLocked = false
    private var isUpperBlockLocked = false
    private static let bootBlockSize = 16 * 1024

    private enum Command { case none, first, second }
    /// `unlocked` waits for a sector's first byte, `loading` for its next one
    private enum Programming { case idle, unlocked, loading, burning }
    private var command = Command.none
    private var programming = Programming.idle
    private var isLongCommand = false
    private var isLockingBlock = false
    private var isShowingID = false
    private var isProtecting = false
    private var isUnprotecting = false
    private var toggleBit = false
    private var buffer = [UInt8](repeating: 0xff, count: 512)
    private var lastOffset = 0
    private var timer: EmulatedTimer!

    /// The file it was loaded from, without its extension
    private var fileName: String?
    private var saveScheduled = false

    init(scheduler: EmulatedScheduler) {
        timer = scheduler.makeTimer { [unowned self] in self.timerFired() }
    }

    deinit {
        flash.deallocate()
    }

    /// Power-up. A sector being programmed is lost, as in MAME.
    func reset() {
        command = .none
        isLongCommand = false
        isLockingBlock = false
        isShowingID = false
        cancelProgramming()
    }

    private func cancelProgramming() {
        programming = .idle
        isProtecting = false
        isUnprotecting = false
        timer.reset()
    }


    // MARK: Bus

    func peek(_ offset: Int) -> UInt8 { flash[offset & (Self.size - 1)] }

    func read(_ offset: Int) -> UInt8 {
        let offset = offset & (Self.size - 1)
        command = .none
        isLongCommand = false
        if (programming == .unlocked) { cancelProgramming() }
        if (isShowingID) {
            switch offset % chip.sectorSize {
            case 0: return 0x1f     // Atmel
            case 1: return chip.deviceID
            default:
                if (offset == 0x00002) { return isLowerBlockLocked ? 0xff : 0xfe }
                if (offset == 0x7fff2) { return isUpperBlockLocked ? 0xff : 0xfe }
                return 0
            }
        }
        guard programming != .idle else { return flash[offset] }
        if (programming == .loading) { burn() }
        // Polling while it programs: one bit toggles, and the last byte's lowest bit reads inverted
        toggleBit.toggle()
        let inverted = offset == lastOffset ? ~buffer[offset % chip.sectorSize] & 0x01 : 0
        return (toggleBit ? 0x00 : 0x02) | inverted
    }

    func write(_ offset: Int, _ value: UInt8) {
        let offset = offset & (Self.size - 1)
        if (isLockingBlock) {
            isLockingBlock = false
            if (offset == 0 && value == 0x00) {
                isLowerBlockLocked = true
                modified()
                return
            }
            if (offset == Self.size - 1 && value == 0xff) {
                isUpperBlockLocked = true
                modified()
                return
            }
        }
        switch (command, offset & 0x7fff, value) {
        case (.none, 0x5555, 0xaa):
            command = .first
            return
        case (.first, 0x2aaa, 0x55):
            command = .second
            return
        case (.second, 0x5555, _):
            command = .none
            cancelProgramming()
            perform(value)
            return
        default:
            command = .none
            isLongCommand = false
        }
        if (programming == .loading && offset / chip.sectorSize != lastOffset / chip.sectorSize) { cancelProgramming() }
        if (programming == .unlocked || (programming == .idle && !isProtected)) {
            if ((offset < Self.bootBlockSize && isLowerBlockLocked) || (offset >= Self.size - Self.bootBlockSize && isUpperBlockLocked)) {
                cancelProgramming()
            } else {
                buffer = [UInt8](repeating: 0xff, count: chip.sectorSize)
                programming = .loading
            }
        }
        if (programming == .loading) {
            buffer[offset % chip.sectorSize] = value
            lastOffset = offset
            timer.adjust(.usec(150))
        }
    }

    /// The byte after AA to >5555 and 55 to >2AAA. A long command has those twice, with 80 between.
    private func perform(_ value: UInt8) {
        switch value {
        case 0x10 where isLongCommand && !isLowerBlockLocked && !isUpperBlockLocked:
            flash.update(repeating: 0xff)
            modified()
        case 0x20 where isLongCommand:
            programming = .unlocked
            isUnprotecting = true
        case 0x40 where isLongCommand: isLockingBlock = true
        case 0x90: isShowingID = true
        case 0xa0:
            programming = .unlocked
            isProtecting = true
        case 0xf0: isShowingID = false
        default: break
        }
        isLongCommand = value == 0x80
    }

    private func burn() {
        programming = .burning
        timer.adjust(.msec(7))      // MAME takes 70% of the data sheet's 10 ms maximum
    }

    private func timerFired() {
        switch programming {
        case .loading: burn()
        case .burning:
            let start = lastOffset / chip.sectorSize * chip.sectorSize
            for (index, byte) in buffer.prefix(chip.sectorSize).enumerated() { flash[start + index] = byte }
            if (isProtecting) { isProtected = true }
            if (isUnprotecting) { isProtected = false }
            cancelProgramming()
            modified()
        case .idle, .unlocked: cancelProgramming()
        }
    }

    /// The debugger's edit
    func poke(_ offset: Int, _ value: UInt8) {
        flash[offset & (Self.size - 1)] = value
        modified()
    }


    // MARK: File

    /// MAME's layout: a version byte (0), the protection flags, then the flash.
    private func fileURL(_ name: String) -> URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent("Geneve", isDirectory: true).appendingPathComponent(name + ".nvram")
    }

    /// Fits `chip` with what its file holds; a GenMod has its own. A new one gets the boot EPROM's 16K in every page of bank 0, so the
    /// Geneve starts and MDOS can program it.
    func load(_ chip: Chip, isGenMod: Bool, bootROM: Data?) {
        saveNow()
        let name = (isGenMod ? "genmod-" : "") + (chip == .at29c040 ? "pfm512" : "pfm512a")
        guard name != fileName else { return }
        fileName = name
        self.chip = chip
        reset()
        isLowerBlockLocked = false
        isUpperBlockLocked = false
        isProtected = true
        if let url = fileURL(name), let data = try? Data(contentsOf: url), data.count == Self.size + 2 {
            isProtected = (data[1] & 0x01) != 0
            isUpperBlockLocked = (data[1] & 0x02) != 0
            isLowerBlockLocked = (data[1] & 0x04) != 0
            _ = data.dropFirst(2).copyBytes(to: flash)
        } else {
            flash.update(repeating: 0xff)
            guard let bootROM = bootROM, bootROM.count == Self.bootBlockSize else { return }
            for start in stride(from: 0, to: 0x20000, by: Self.bootBlockSize) {
                _ = bootROM.copyBytes(to: UnsafeMutableBufferPointer(rebasing: flash[start..<(start + Self.bootBlockSize)]))
            }
        }
    }

    /// Called with the CPU lock held: saves within 5 s.
    private func modified() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.saveNow() }
    }

    /// Writes the file now (quit, changing the boot ROM or the console, the timer).
    func saveNow() {
        let saved: (name: String, data: Data)? = TMS9900CPU.shared.synchronized {
            guard saveScheduled, let name = fileName else { return nil }
            saveScheduled = false
            let flags = (isProtected ? 0x01 : 0) | (isUpperBlockLocked ? 0x02 : 0) | (isLowerBlockLocked ? 0x04 : 0)
            return (name, Data([0, UInt8(flags)]) + Data(buffer: flash))
        }
        guard let saved = saved, let url = fileURL(saved.name) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try saved.data.write(to: url, options: .atomic)
        } catch {
            print("PFM512: couldn't save \(url.path): \(error)")
        }
    }

    /// Erases the file, so the next `load` finds a new chip. The CPU must be resetting.
    func erase() {
        saveScheduled = false
        if let url = fileName.flatMap(fileURL) { try? FileManager.default.removeItem(at: url) }
        fileName = nil
    }
}

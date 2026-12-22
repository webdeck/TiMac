//
//  FloppyDrive.swift
//  TiMac
//
//  A floppy disk drive: the spinning medium, the head stepper, index pulses, and flux reading and
//  writing. Ported from MAME's devices/imagedev/floppy.cpp (BSD-3-Clause, Nathan Woods,
//  Olivier Galibert, Miodrag Milanovic); soft-sectored drives only, without sounds.
//

import Foundation


/// The drive mechanisms the HFDC supports (MAME's hfdc_floppies).
enum FloppyDriveType: String, CaseIterable {
    case drive525DD = "525dd"     // 40 tracks
    case drive525QD = "525qd"     // 80 tracks
    case drive35DD = "35dd"       // 80 tracks
    case drive35HD = "35hd"       // 80 tracks, 1.44 MiB

    var tracks: Int {
        return (self == .drive525DD) ? 42 : 84
    }

    var formFactor: UInt32 {
        switch (self) {
        case .drive525DD, .drive525QD: return FloppyImage.ff525
        case .drive35DD, .drive35HD: return FloppyImage.ff35
        }
    }

    var variants: [UInt32] {
        switch (self) {
        case .drive525DD: return [FloppyImage.sssd, FloppyImage.ssdd, FloppyImage.dsdd]
        case .drive525QD: return [FloppyImage.sssd, FloppyImage.ssdd, FloppyImage.ssqd, FloppyImage.dssd, FloppyImage.dsdd, FloppyImage.dsqd]
        case .drive35DD: return [FloppyImage.sssd, FloppyImage.ssdd, FloppyImage.dsdd]
        case .drive35HD: return [FloppyImage.sssd, FloppyImage.ssdd, FloppyImage.dsdd, FloppyImage.dshd]
        }
    }

    var displayName: String {
        switch (self) {
        case .drive525DD: return "5.25\" DD, 40 tracks"
        case .drive525QD: return "5.25\" QD, 80 tracks"
        case .drive35DD: return "3.5\" DD, 80 tracks"
        case .drive35HD: return "3.5\" HD, 80 tracks"
        }
    }
}


final class FloppyDrive {
    private struct WriteSpan {
        var start: Int
        var end: Int
        var fluxChangePositions: [Int]
    }

    private let scheduler: EmulatedScheduler
    private(set) var driveType: FloppyDriveType
    private(set) var tracks: Int
    private let sides = 2
    private let rpm: Double = 300

    private(set) var image: FloppyImage? = nil
    private(set) var inputFormat: FloppyImageFormat? = nil
    private(set) var outputFormat: FloppyImageFormat? = nil
    private(set) var isImageDirty = false
    var isReadOnly = false
    /// Writing a whole track, as formatting does, fails as on a write-protected disk (a folder's)
    var refusesFormat = false
    var isMotorOn: Bool { return mon == 0 }

    /// Called with the drive and the new index line state
    var indexPulseCallback: ((FloppyDrive, Int) -> Void)? = nil
    /// Called when the motor stops with a dirty image (MAME's commit_image)
    var commitCallback: ((FloppyDrive) -> Void)? = nil

    private var indexTimer: EmulatedTimer! = nil

    private var dir = 0
    private var stp = 1
    private var mon = 1
    private var ss = 0
    /// The selected side (head), for the Disk Explorer
    var side: Int { return ss }
    private var idx = 0
    private var wpt = 0
    private var ready = true
    private var readyCounter = 0
    private var dskchg = 0
    private(set) var cyl = 0

    private let revTime: EmuTime
    private let angularSpeed: Double      // positions per nanosecond
    private var revolutionStartTime: EmuTime = .never
    private var revolutionCount: UInt32 = 0

    private var cacheStartTime: EmuTime = 0
    private var cacheEndTime: EmuTime = 0
    private var cacheWeakStart: EmuTime = 0
    private var cacheIndex = 0
    private var cacheEntry: UInt32 = 0
    private var cacheWeak = false
    private let amplifierFreakoutTime: EmuTime = .usec(16)

    init(scheduler: EmulatedScheduler, driveType: FloppyDriveType) {
        self.scheduler = scheduler
        self.driveType = driveType
        tracks = driveType.tracks
        revTime = .seconds(60 / rpm)
        angularSpeed = rpm / 60.0 * 2e8 / 1e9
        indexTimer = scheduler.makeTimer { [unowned self] in self.indexResync() }

        // device_start
        idx = 0
        mon = 1
        cyl = 0
        ss = 0
        stp = 1
        wpt = 0
        dskchg = 0
        ready = true
        readyCounter = 0
        reset()
    }

    /// Changes the mechanism (the HFDC's drives follow the inserted image). Only done without a disk.
    func setDriveType(_ newType: FloppyDriveType) {
        driveType = newType
        tracks = newType.tracks
        if (cyl >= tracks) {
            cyl = tracks - 1
        }
        cacheClear()
    }

    /// device_reset
    func reset() {
        revolutionStartTime = .never
        revolutionCount = 0
        mon = 1
        setReady(true)
        cacheClear()
    }

    var exists: Bool { return image != nil }


    // MARK: Image loading

    /// Loads an image file's bytes for a drive of the given type (the first half of MAME's
    /// call_load), without touching any drive, so it can run off the CPU thread.
    static func loadImage(_ io: ImageBytes, format: FloppyImageFormat, driveType: FloppyDriveType) -> FloppyImage? {
        let image = FloppyImage(tracks: driveType.tracks, heads: 2, formFactor: driveType.formFactor)
        guard format.load(io, formFactor: driveType.formFactor, variants: driveType.variants, image: image) else {
            return nil
        }
        return image
    }

    /// Puts a loaded image into the drive (the rest of MAME's call_load).
    func insert(_ newImage: FloppyImage, format: FloppyImageFormat, readOnly: Bool) {
        image = newImage
        inputFormat = format
        isReadOnly = readOnly
        outputFormat = readOnly ? nil : format
        isImageDirty = false
        initFloppyLoad(writeSupported: outputFormat != nil)
    }

    private func initFloppyLoad(writeSupported: Bool) {
        cacheClear()
        revolutionStartTime = (mon != 0) ? .never : scheduler.now
        revolutionCount = 0
        indexResync()
        wpt = (isReadOnly || !writeSupported) ? 1 : 0
        if (mon == 0) {
            readyCounter = 2
        }
    }

    /// Removes the disk (MAME's call_unload). The caller saves a dirty image first.
    func unload() {
        cacheClear()
        dskchg = 0
        image = nil
        inputFormat = nil
        outputFormat = nil
        isImageDirty = false
        wpt = 0
        setReady(true)
    }

    /// Takes the image out of its dirty state, for saving (MAME's commit_image).
    func takeImageForCommit() -> FloppyImage? {
        isImageDirty = false
        guard let image = image, let format = outputFormat, format.supportsSave else {
            return nil
        }
        return FloppyImage(snapshotOf: image)
    }


    // MARK: Lines

    func wptR() -> Bool {
        return wpt != 0
    }

    /// Motor on, active low
    func monW(_ state: Int) {
        if (mon == state) {
            return
        }
        mon = state

        if (mon == 0 && image != nil) {
            // off -> on
            revolutionStartTime = scheduler.now
            cacheClear()
            readyCounter = 2
            indexResync()
        } else {
            // on -> off
            if (isImageDirty) {
                commitCallback?(self)
            }
            cacheClear()
            revolutionStartTime = .never
            indexTimer.adjust(0)
            setReady(true)
        }
    }

    func timeNextIndex() -> EmuTime {
        if (revolutionStartTime.isNever) {
            return .never
        }
        return revolutionStartTime + revTime
    }

    /// Index pulses at rpm/60 Hz, and stay high for ~2 ms at 300 rpm
    private func indexResync() {
        if (revolutionStartTime.isNever) {
            if (idx != 0) {
                idx = 0
                indexPulseCallback?(self, idx)
            }
            return
        }

        var delta = scheduler.now - revolutionStartTime
        while (delta >= revTime) {
            delta -= revTime
            revolutionStartTime += revTime
            revolutionCount &+= 1
        }
        let position = Int(delta * angularSpeed + 0.5)

        // Soft-sectored: the only index hole is at position 0
        let lastIndex = 0
        let newIdx = (position - lastIndex < 2_000_000) ? 1 : 0

        if (newIdx != 0) {
            let indexUp = lastIndex + 2_000_000
            let indexUpTime = Double(indexUp) / angularSpeed
            indexTimer.adjust(indexUpTime - delta)
        } else {
            indexTimer.adjust(revTime - delta)
        }

        if (newIdx != idx) {
            idx = newIdx
            if (idx != 0 && ready) {
                readyCounter -= 1
                if (readyCounter == 0) {
                    // Drive spun up
                    setReady(false)
                }
            }
            indexPulseCallback?(self, idx)
        }
    }

    func readyR() -> Bool {
        return ready
    }

    private func setReady(_ state: Bool) {
        ready = state
    }

    func trk00R() -> Bool {
        return cyl != 0
    }

    func idxR() -> Int {
        return idx
    }

    func dirW(_ state: Int) {
        dir = state
    }

    func ssW(_ state: Int) {
        if (sides > 1) {
            ss = state
        }
    }

    func stpW(_ state: Int) {
        if (stp != state) {
            cacheClear()
            stp = state
            if (stp == 0) {
                if (dir != 0) {
                    if (cyl > 0) {
                        cyl -= 1
                    }
                } else {
                    if (cyl < tracks - 1) {
                        cyl += 1
                    }
                }
                // Update disk detection if applicable
                if (exists && dskchg == 0) {
                    dskchg = 1
                }
            }
        }
    }


    // MARK: Flux

    private static func hash32(_ value: UInt32) -> UInt32 {
        var a = value
        a = (a &+ 0x7ed55d16) &+ (a << 12)
        a = (a ^ 0xc761c23c) ^ (a >> 19)
        a = (a &+ 0x165667b1) &+ (a << 5)
        a = (a &+ 0xd3a2646c) ^ (a << 9)
        a = (a &+ 0xfd7046c5) &+ (a << 3)
        a = (a ^ 0xb55a4f09) ^ (a >> 16)
        return a
    }

    private func findPosition(_ base: inout EmuTime, _ when: EmuTime) -> Int {
        base = revolutionStartTime
        var delta = when - base

        while (delta >= revTime) {
            delta -= revTime
            base += revTime
        }
        while (delta < 0) {
            delta += revTime
            base -= revTime
        }

        var res = Int(delta * angularSpeed + 0.5)
        if (res >= 200_000_000) {
            // Due to rounding errors 'res' sometimes overflows 2E+8
            res -= 200_000_000
            base += revTime
        }
        return res
    }

    @inline(__always)
    private func positionToTime(_ base: EmuTime, _ position: Int) -> EmuTime {
        return base + Double(position) / angularSpeed
    }

    private func cacheFillIndex(_ buf: [UInt32], _ index: inout Int, _ base: inout EmuTime) {
        let cells = buf.count
        cacheIndex = index
        cacheStartTime = positionToTime(base, Int(buf[index] & FloppyImage.timeMask))
        cacheEntry = buf[cacheIndex]

        index += 1
        if (index >= cells) {
            index = 0
            base += revTime
        }
        cacheEndTime = positionToTime(base, Int(buf[index] & FloppyImage.timeMask))
    }

    private func cacheClear() {
        cacheStartTime = 0
        cacheEndTime = 0
        cacheWeakStart = 0
        cacheIndex = 0
        cacheEntry = 0
        cacheWeak = false
    }

    private func cacheFill(_ when: EmuTime) {
        guard let image = image else {
            return
        }
        let buf = image.track(cyl, ss).cells
        let cells = buf.count
        if (cells <= 1) {
            cacheStartTime = 0
            cacheEndTime = .never
            cacheIndex = 0
            cacheEntry = (cells == 1) ? buf[0] : FloppyImage.mgN
            cacheWeaknessSetup()
            return
        }

        var base: EmuTime = 0
        let position = UInt32(findPosition(&base, when))

        // upper_bound: the first entry whose position is greater
        var low = 0
        var high = cells
        while (low < high) {
            let mid = (low + high) / 2
            if (position < (buf[mid] & FloppyImage.timeMask)) {
                high = mid
            } else {
                low = mid + 1
            }
        }

        var index: Int
        if (low == 0) {
            base -= revTime
            index = cells - 1
        } else {
            index = low - 1
        }

        while (true) {
            cacheFillIndex(buf, &index, &base)
            if (cacheEndTime > when) {
                cacheWeaknessSetup()
                break
            }
        }
    }

    private func cacheWeaknessSetup() {
        let type = cacheEntry & FloppyImage.mgMask
        if (type == FloppyImage.mgN || type == FloppyImage.mgD) {
            cacheWeak = true
            cacheWeakStart = cacheStartTime
            return
        }

        cacheWeak = cacheEndTime.isNever || (cacheEndTime - cacheStartTime >= amplifierFreakoutTime)
        if (!cacheWeak) {
            cacheWeakStart = .never
            return
        }
        cacheWeakStart = cacheStartTime + .usec(16)
    }

    /// The time of the next flux transition after `fromWhen`, or never.
    func getNextTransition(_ fromWhen: EmuTime) -> EmuTime {
        if (image == nil || mon != 0) {
            return .never
        }

        if (fromWhen < cacheStartTime || cacheStartTime == 0 || (!cacheEndTime.isNever && fromWhen >= cacheEndTime)) {
            cacheFill(fromWhen)
        }

        if (!cacheWeak) {
            return cacheEndTime
        }

        // Put a flux transition in the middle of a 4us interval with a 50% probability
        var intervalIndex: Int = (fromWhen < cacheWeakStart) ? 0 : Int((fromWhen - cacheWeakStart) / 4000)
        var weakTime = cacheWeakStart + Double(intervalIndex * 2 + 1) * 2000
        while (true) {
            if (weakTime >= cacheEndTime) {
                return cacheEndTime
            }
            if (weakTime > fromWhen) {
                let test = Self.hash32(Self.hash32(Self.hash32(Self.hash32(revolutionCount) ^ 0x4242) &+ UInt32(truncatingIfNeeded: cacheIndex)) &+ UInt32(truncatingIfNeeded: intervalIndex))
                if ((test & 1) != 0) {
                    return weakTime
                }
            }
            weakTime += 4000
            intervalIndex += 1
        }
    }

    private func writingDisabled() -> Bool {
        return wpt != 0
    }

    func writeFlux(start: EmuTime, end: EmuTime, transitions: ArraySlice<EmuTime>) {
        guard let image = image, mon == 0 else {
            return
        }
        if (writingDisabled()) {
            return
        }

        isImageDirty = true
        cacheClear()

        var base: EmuTime = 0
        var span = WriteSpan(start: findPosition(&base, start), end: findPosition(&base, end), fluxChangePositions: [])
        for transition in transitions {
            span.fluxChangePositions.append(findPosition(&base, transition))
        }
        var wspans = [span]

        wspanSplitOnWrap(&wspans)

        let track = image.track(cyl, ss)
        if (track.cells.isEmpty) {
            track.cells.append(FloppyImage.mgN)
            track.cells.append(FloppyImage.mgE | 199_999_999)
        }

        wspanRemoveDamaged(&wspans, track.cells)
        wspanWrite(wspans, &track.cells)

        cacheClear()
    }

    private func wspanSplitOnWrap(_ wspans: inout [WriteSpan]) {
        let ne = wspans.count
        for i in 0..<ne where wspans[i].end < wspans[i].start {
            var we = WriteSpan(start: 0, end: wspans[i].end, fluxChangePositions: [])
            wspans[i].end = 200_000_000
            let start = wspans[i].start
            var splitIndex = 0
            while (splitIndex != wspans[i].fluxChangePositions.count) {
                if (wspans[i].fluxChangePositions[splitIndex] < start) {
                    break
                }
                splitIndex += 1
            }
            if (splitIndex == 0) {
                swap(&wspans[i].fluxChangePositions, &we.fluxChangePositions)
            } else {
                we.fluxChangePositions = Array(wspans[i].fluxChangePositions[splitIndex...])
                wspans[i].fluxChangePositions.removeSubrange(splitIndex...)
            }
            wspans.append(we)
        }
    }

    private func wspanRemoveDamaged(_ wspans: inout [WriteSpan], _ track: [UInt32]) {
        for pos in 0..<track.count where (track[pos] & FloppyImage.mgMask) == FloppyImage.mgD && pos + 1 < track.count {
            let start = Int(track[pos] & FloppyImage.timeMask)
            let end = Int(track[pos + 1] & FloppyImage.timeMask)
            var ne = wspans.count
            var i = 0
            while (i < ne) {
                // D range outside of span range
                if (wspans[i].start > end || wspans[i].end <= start) {
                    i += 1
                    continue
                }

                // D range covers span range
                if (wspans[i].start >= start && wspans[i].end - 1 <= end) {
                    wspans.remove(at: i)
                    ne -= 1
                    continue
                }

                // D range covers the start of the span range
                if (wspans[i].start >= start && wspans[i].end - 1 > end) {
                    wspans[i].start = end + 1
                    while let first = wspans[i].fluxChangePositions.first, first <= end {
                        wspans[i].fluxChangePositions.removeFirst()
                    }
                    i += 1
                    continue
                }

                // D range covers the end of the span range
                if (wspans[i].start < start && wspans[i].end - 1 <= end) {
                    wspans[i].end = start
                    while let last = wspans[i].fluxChangePositions.last, last >= start {
                        wspans[i].fluxChangePositions.removeLast()
                    }
                    i += 1
                    continue
                }

                // D range is inside the span range, need to split
                var split = WriteSpan(start: end + 1, end: wspans[i].end, fluxChangePositions: wspans[i].fluxChangePositions)
                wspans[i].end = start
                while let last = wspans[i].fluxChangePositions.last, last >= start {
                    wspans[i].fluxChangePositions.removeLast()
                }
                while let first = split.fluxChangePositions.first, first <= end {
                    split.fluxChangePositions.removeFirst()
                }
                wspans.append(split)
                i += 1
            }
        }
    }

    private func wspanWrite(_ wspans: [WriteSpan], _ track: inout [UInt32]) {
        for ws in wspans {
            var si = 0
            while (si != track.count) {
                if (Int(track[si] & FloppyImage.timeMask) >= ws.start) {
                    break
                }
                si += 1
            }
            var ei = si
            while (ei != track.count) {
                if (Int(track[ei] & FloppyImage.timeMask) >= ws.end) {
                    break
                }
                ei += 1
            }

            // Reduce neutral zone at the start, if there's one
            if (si != track.count && (track[si] & FloppyImage.mgMask) == FloppyImage.mgE) {
                // Neutral zone is over the whole range, split it and adapt si/ei
                if (si == ei) {
                    track.insert(FloppyImage.mgE | UInt32(ws.start - 1), at: si)
                    track.insert((track[si - 1] & FloppyImage.mgMask) | UInt32(ws.end), at: si + 1)
                    si += 1
                    ei = si
                } else {
                    // Reduce the zone size
                    track[si] = FloppyImage.mgE | UInt32(ws.start - 1)
                    si += 1
                }
            }

            // Check for a neutral zone at the end and reduce it if needed
            if (ei != track.count && (track[ei] & FloppyImage.mgMask) == FloppyImage.mgE) {
                track[ei - 1] = FloppyImage.mgN | UInt32(ws.end)
                ei -= 1
            }

            // Clear the covered zone and insert the flux changes
            let flux = ws.fluxChangePositions.map { FloppyImage.mgF | UInt32($0) }
            track.replaceSubrange(si..<max(si, ei), with: flux)
        }
    }

    /// A track of the image was rewritten outside the controller (the Disk Explorer).
    func trackEdited() {
        isImageDirty = true
        cacheClear()
    }

    func setWriteSplice(_ when: EmuTime) {
        if let image = image, mon == 0 {
            isImageDirty = true
            var base: EmuTime = 0
            let splicePos = findPosition(&base, when)
            image.track(cyl, ss).writeSplice = UInt32(splicePos)
        }
    }

    var variant: UInt32 {
        return image?.variant ?? 0
    }
}


// MARK: - Saved state

extension FloppyDrive {
    struct SavedState: Codable {
        fileprivate var dir: Int
        fileprivate var stp: Int
        fileprivate var mon: Int
        fileprivate var ss: Int
        fileprivate var idx: Int
        fileprivate var wpt: Int
        fileprivate var ready: Bool
        fileprivate var readyCounter: Int
        fileprivate var dskchg: Int
        fileprivate var cyl: Int
        fileprivate var revolutionStartTime: EmuTime
        fileprivate var revolutionCount: UInt32
        fileprivate var indexTimer: EmulatedTimerState
    }

    var savedState: SavedState {
        SavedState(
                   dir: dir,
                   stp: stp,
                   mon: mon,
                   ss: ss,
                   idx: idx,
                   wpt: wpt,
                   ready: ready,
                   readyCounter: readyCounter,
                   dskchg: dskchg,
                   cyl: cyl,
                   revolutionStartTime: revolutionStartTime,
                   revolutionCount: revolutionCount,
                   indexTimer: indexTimer.savedState)
    }

    /// The mechanism, after the image was inserted again.
    func restore(_ state: SavedState) {
        dir = state.dir
        stp = state.stp
        mon = state.mon
        ss = state.ss
        idx = state.idx
        wpt = state.wpt
        ready = state.ready
        readyCounter = state.readyCounter
        dskchg = state.dskchg
        cyl = state.cyl
        revolutionStartTime = state.revolutionStartTime
        revolutionCount = state.revolutionCount
        indexTimer.restore(state.indexTimer)
        if (cyl >= tracks) {
            cyl = tracks - 1
        }
        cacheClear()
    }
}

//
//  CDImage.swift
//  TiMac
//
//  A CD for the SCSI CD-ROM (`SCSIDevices.swift`): an .iso (one data track of 2048-byte sectors) or
//  a .cue sheet with its .bin files. Sectors are numbered from 0 at 00:02:00, as SCSI does.
//

import Foundation

enum CDImageError: LocalizedError, Equatable {
    case empty
    case syntax(line: Int, String)
    case missingFile(String)
    case noTracks

    var errorDescription: String? {
        switch self {
        case .empty: return "The image is smaller than one 2048-byte sector."
        case .syntax(let line, let why): return "Line \(line) of the CUE sheet: \(why)."
        case .missingFile(let name): return "The CUE sheet's file \"\(name)\" couldn't be read. It has to be in the CUE sheet's folder."
        case .noTracks: return "The CUE sheet has no tracks."
        }
    }
}

final class CDImage {
    static let framesPerSecond = 75
    static let audioFrameBytes = 2352
    static let dataBytes = 2048
    /// A CUE sheet is a few KB of text at most
    private static let maxCueBytes = 1 << 20

    struct Track: Equatable {
        var number: Int
        var isAudio: Bool
        /// INDEX 01
        var start: Int
    }

    /// Consecutive sectors held in a file
    private struct Extent {
        var start: Int
        var count: Int
        var file: Int
        var offset: Int
        var sectorBytes: Int
        /// Where the 2048 data bytes are in a sector
        var dataOffset: Int
        var isAudio: Bool
    }

    private(set) var tracks: [Track] = []
    /// The lead-out: how many sectors the disc has
    private(set) var sectorCount = 0
    private var extents: [Extent] = []
    private var files: [Data] = []

    var hasAudio: Bool { tracks.contains { $0.isAudio } }

    /// `.mappedIfSafe` maps only files on fixed local volumes, so the audio callback can read them
    /// and ejecting a volume can't crash the app.
    static func open(url: URL) throws -> CDImage {
        if url.pathExtension.lowercased() == "cue" {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let text = try handle.read(upToCount: maxCueBytes) ?? Data()
            let folder = url.deletingLastPathComponent()
            return try CDImage(cue: String(decoding: text, as: UTF8.self)) { name in
                try? Data(contentsOf: folder.appendingPathComponent(name), options: .mappedIfSafe)
            }
        }
        return try CDImage(iso: Data(contentsOf: url, options: .mappedIfSafe))
    }

    init(iso: Data) throws {
        sectorCount = iso.count / Self.dataBytes
        guard sectorCount > 0 else { throw CDImageError.empty }
        files = [iso]
        tracks = [Track(number: 1, isAudio: false, start: 0)]
        extents = [Extent(start: 0, count: sectorCount, file: 0, offset: 0, sectorBytes: Self.dataBytes, dataOffset: 0, isAudio: false)]
    }

    init(cue: String, load: (String) -> Data?) throws {
        struct Entry {
            var line: Int
            var number: Int
            var isAudio: Bool
            var sectorBytes: Int
            var dataOffset: Int
            var file: Int
            var pregap = 0
            var postgap = 0
            var index0: Int?
            var index1: Int?
        }
        var entries: [Entry] = []
        for (i, rawLine) in cue.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = i + 1
            func fail(_ why: String) -> CDImageError { .syntax(line: line, why) }
            func frames(_ text: String?) throws -> Int {
                let parts = (text ?? "").split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
                guard parts.count == 3, let m = parts[0], let s = parts[1], let f = parts[2],
                      (0...99).contains(m), (0..<60).contains(s), (0..<Self.framesPerSecond).contains(f) else { throw fail("a time must be MM:SS:FF") }
                return (m * 60 + s) * Self.framesPerSecond + f
            }
            let words = Self.words(String(rawLine).trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}").union(.whitespaces)))
            guard let command = words.first?.uppercased() else { continue }
            switch command {
            case "FILE":
                guard words.count >= 3 else { throw fail("FILE needs a name and a type") }
                guard words[2].uppercased() == "BINARY" else { throw fail("only BINARY files are supported, not \(words[2])") }
                // Sheets often hold the path the disc was read to; only the CUE's own folder is used
                let name = words[1].split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
                guard !name.isEmpty, name != ".", name != ".." else { throw fail("the file has no name") }
                guard let data = load(name) else { throw CDImageError.missingFile(name) }
                files.append(data)
            case "TRACK":
                guard !files.isEmpty else { throw fail("TRACK comes before FILE") }
                guard words.count >= 3, let number = Int(words[1]), (1...99).contains(number) else { throw fail("a track number must be 1 to 99") }
                if let last = entries.last, number != last.number + 1 { throw fail("track \(number) follows track \(last.number)") }
                let format: (audio: Bool, bytes: Int, offset: Int)
                switch words[2].uppercased() {
                case "AUDIO": format = (true, 2352, 0)
                case "MODE1/2048": format = (false, 2048, 0)
                case "MODE1/2352": format = (false, 2352, 16)
                case "MODE2/2352": format = (false, 2352, 24)
                default: throw fail("track type \(words[2]) isn't supported")
                }
                entries.append(Entry(line: line, number: number, isAudio: format.audio, sectorBytes: format.bytes,
                                     dataOffset: format.offset, file: files.count - 1))
            case "INDEX":
                guard !entries.isEmpty, words.count >= 3, let index = Int(words[1]) else { throw fail("INDEX needs a track, a number and a time") }
                let time = try frames(words[2])
                if index == 0 { entries[entries.count - 1].index0 = time }
                if index == 1 { entries[entries.count - 1].index1 = time }
            case "PREGAP", "POSTGAP":
                guard !entries.isEmpty else { throw fail("\(command) needs a track") }
                let time = try frames(words.count > 1 ? words[1] : nil)
                if command == "PREGAP" { entries[entries.count - 1].pregap = time } else { entries[entries.count - 1].postgap = time }
            default:
                continue    // REM, TITLE, PERFORMER, FLAGS, ISRC, CATALOG, CDTEXTFILE
            }
        }
        guard !entries.isEmpty else { throw CDImageError.noTracks }

        var lba = 0
        // Where the last track started: its first index, in sectors of its file, and in bytes
        var fileFrame = 0, fileOffset = 0
        for (i, entry) in entries.enumerated() {
            guard let index1 = entry.index1 else { throw CDImageError.syntax(line: entry.line, "track \(entry.number) has no INDEX 01") }
            let first = entry.index0 ?? index1
            let startsFile = i == 0 || entries[i - 1].file != entry.file
            if startsFile {
                // Anything before the file's first index is the track's too
                fileFrame = 0
                fileOffset = 0
            } else {
                fileOffset += (first - fileFrame) * entries[i - 1].sectorBytes
                fileFrame = first
            }
            guard first <= index1 else { throw CDImageError.syntax(line: entry.line, "INDEX 00 comes after INDEX 01") }
            let end: Int
            if i + 1 < entries.count, entries[i + 1].file == entry.file {
                let next = entries[i + 1]
                end = next.index0 ?? next.index1 ?? index1
            } else {
                end = fileFrame + max(0, files[entry.file].count - fileOffset) / entry.sectorBytes
            }
            let count = end - fileFrame
            guard index1 < end, fileOffset + count * entry.sectorBytes <= files[entry.file].count else {
                throw CDImageError.syntax(line: entry.line, "track \(entry.number) isn't inside its file")
            }
            lba += entry.pregap
            extents.append(Extent(start: lba, count: count, file: entry.file, offset: fileOffset, sectorBytes: entry.sectorBytes,
                                  dataOffset: entry.dataOffset, isAudio: entry.isAudio))
            tracks.append(Track(number: entry.number, isAudio: entry.isAudio, start: lba + index1 - fileFrame))
            lba += count + entry.postgap
        }
        sectorCount = lba
    }

    /// The words of a line, a quoted name being one
    private static func words(_ line: String) -> [String] {
        var words: [String] = [], word = "", quoted = false, started = false
        for c in line {
            if c == "\"" {
                quoted.toggle()
                started = true
            } else if c.isWhitespace && !quoted {
                if started { words.append(word) }
                word = ""
                started = false
            } else {
                word.append(c)
                started = true
            }
        }
        if started { words.append(word) }
        return words
    }

    private func extent(_ lba: Int) -> Extent? {
        extents.first { lba >= $0.start && lba < $0.start + $0.count }
    }

    /// The track a sector is in (its pregap counts as the track before, as in MAME)
    func track(at lba: Int) -> Track { tracks.last { $0.start <= lba } ?? tracks[0] }

    /// The end of a track: the next one's start, or the lead-out
    func end(of track: Track) -> Int { tracks.first { $0.start > track.start }?.start ?? sectorCount }

    /// The 2048 data bytes of a sector; nil in an audio track, a gap or past the end
    func readData(_ lba: Int) -> [UInt8]? {
        guard let e = extent(lba), !e.isAudio else { return nil }
        let data = files[e.file]
        let start = data.startIndex + e.offset + (lba - e.start) * e.sectorBytes + e.dataOffset
        return [UInt8](data[start..<start + Self.dataBytes])
    }

    /// Adds nothing outside an audio track: gaps are silent.
    func readAudio(_ lba: Int, into samples: inout [Int16]) {
        guard let e = extent(lba), e.isAudio else {
            for i in samples.indices { samples[i] = 0 }
            return
        }
        let start = e.offset + (lba - e.start) * e.sectorBytes
        files[e.file].withUnsafeBytes { bytes in
            for i in 0..<min(samples.count, Self.audioFrameBytes / 2) {
                samples[i] = Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: start + i * 2, as: Int16.self))
            }
        }
    }
}

//
//  FloppyCompatibility.swift
//  TiMac
//
//  Whether a floppy can be read by the selected disk controller. The TI Disk Controller's FD1771
//  records FM (single density) only, and its DSR steps across 40 tracks. The CorComp cards'
//  WD2793/WD1773 and the Myarc Disk Controller's WD1770/WD1772 read FM and MFM on 40 or 80
//  tracks, but not high density. Disks they can't read
//  load, but the TI can't read them.
//

import Foundation


enum FloppyCompatibility {

    /// What the card reads
    static func limits(card: String, singleDensityOnly: Bool, maxTracks: Int) -> String {
        return "The \(card) reads \(singleDensityOnly ? "single" : "single- and double")-density disks of up to \(maxTracks) tracks."
    }

    /// Why the card can't read this disk ("double density (MFM)", "80 tracks"…); empty when it
    /// can. With singleDensityOnly false, high density is a problem but double isn't. Call under the CPU lock
    /// for an inserted image.
    static func problems(_ image: FloppyImage, driveType: FloppyDriveType, singleDensityOnly: Bool, maxTracks: Int) -> [String] {
        var problems: [String] = []
        let geometry = image.getActualGeometry()
        // The recording, from the first formatted track: whichever cell size finds the most IDs
        // with good CRCs (MFM data read as FM can show a few stray marks)
        var recording: (isMFM: Bool, cellSize: Int)? = nil
        search: for cylinder in 0..<min(geometry.tracks, 3) {
            for head in 0..<geometry.heads {
                var best = 0
                for cellSize in [4000, 2000, 1000] {
                    let cells = FloppyFormatHelpers.generateBitstreamFromTrack(track: cylinder, head: head, cellSize: cellSize, image: image)
                    let good = FloppyTrackDecoder.decode(cells, isMFM: cellSize != 4000, cellSize: cellSize).fields.filter { $0.idCRCOK }.count
                    if (good > best) {
                        best = good
                        recording = (cellSize != 4000, cellSize)
                    }
                }
                if (best > 0) {
                    break search
                }
            }
        }
        if let recording = recording, recording.isMFM, (singleDensityOnly || recording.cellSize == 1000) {
            problems.append(recording.cellSize == 1000 ? "high-density (MFM)" : "double-density (MFM)")
        } else if (recording == nil && driveType == .drive35HD) {
            problems.append("high-density")
        }
        // 80-track drives reach a few more, so no disk is too long for them
        if (maxTracks < 80 && geometry.tracks > maxTracks) {
            problems.append("\(geometry.tracks) tracks")
        }
        return problems
    }

    /// The problems as a short list ("double-density (MFM), 80 tracks")
    static func describe(_ problems: [String]) -> String {
        return problems.joined(separator: ", ")
    }

    /// The problems as a sentence: "It's a double-density (MFM) disk with 80 tracks."
    static func sentence(_ problems: [String]) -> String {
        let density = problems.first { !$0.hasSuffix("tracks") }
        let tracks = problems.first { $0.hasSuffix("tracks") }
        return "It's a " + (density.map { "\($0) disk" } ?? "disk") + (tracks.map { " with \($0)" } ?? "") + "."
    }
}

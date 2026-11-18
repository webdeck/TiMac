//
//  DiskImageFormats.swift
//  TI994A
//
//  The floppy image formats the HFDC accepts (MAME's myarc_hfdc_device::floppy_formats, with HFE
//  as the MFM container), and the choice of drive for an image.
//

import Foundation


enum DiskImageFormats {
    static let sectorDump = TI99SectorDumpFormat()
    static let trackDump = TI99TrackDumpFormat()
    static let hfe = HFEFormat()

    static let floppyFormats: [FloppyImageFormat] = [hfe, sectorDump, trackDump]

    static let floppyExtensions = ["dsk", "tdf", "dtk", "hfe"]
    static let hardDiskExtensions = ["chd"]

    static func extensionMatches(_ format: FloppyImageFormat, _ fileExtension: String) -> Bool {
        let ext = fileExtension.lowercased()
        switch (format.name) {
        case "ti99": return ext == "dsk"
        case "tdf": return ext == "dsk" || ext == "dtk" || ext == "tdf"
        case "hfe": return ext == "hfe"
        default: return false
        }
    }

    /// The best format for an image, as the drive's identify does.
    static func identify(_ io: ImageBytes, fileExtension: String) -> FloppyImageFormat? {
        var best = 0
        var bestFormat: FloppyImageFormat? = nil
        for format in floppyFormats {
            var score = format.identify(io, formFactor: FloppyImage.ff525, variants: [])
            if (score != 0 && extensionMatches(format, fileExtension)) {
                score |= FloppyIdentify.ext
            }
            if (score > best) {
                best = score
                bestFormat = format
            }
        }
        return bestFormat
    }

    /// The drive mechanism an image needs: 80-track images get an 80-track drive, high density
    /// images a 3.5" HD drive, and everything else MAME's default 5.25" 40-track drive.
    static func driveType(for io: ImageBytes, format: FloppyImageFormat) -> FloppyDriveType {
        var tracks = 40
        var highDensity = false

        if let format = format as? TI99FloppyFormat {
            let (cellSize, sectorCount, heads, logTracks) = format.determineSizes(io)
            var fileSize = io.length
            if (((fileSize - 768) % (256 * 360)) == 0) {
                fileSize -= 768
            }
            let trackSize = format.getTrackSize(sectorCount)
            var sides = max(heads, format.minHeads())
            if (sides == 1 && fileSize > trackSize * 40) {
                sides = 2
            }
            let imageTracks = (trackSize > 0) ? fileSize / (trackSize * sides) : 40
            tracks = max(imageTracks, logTracks)
            highDensity = (cellSize == 1000 || sectorCount >= 30)
        } else if (format is HFEFormat), let header = HFEFormat.readHeader(io) {
            tracks = header.cylinders
            highDensity = header.bitRate >= 400
        }

        if (highDensity) {
            return .drive35HD
        }
        return (tracks > 44) ? .drive525QD : .drive525DD
    }

    /// Blank V9T9 images for New Floppy Image…: name, size, and whether the drive is 80-track.
    struct BlankFloppy: Hashable, Identifiable {
        let name: String
        let bytes: Int
        var id: String { return name }
    }

    static let blankFloppies: [BlankFloppy] = [
        BlankFloppy(name: "SSSD, 90 KB (40 tracks, 9 sectors, one side)", bytes: 92160),
        BlankFloppy(name: "DSSD, 180 KB (40 tracks, 9 sectors)", bytes: 184320),
        BlankFloppy(name: "DSDD, 360 KB (40 tracks, 18 sectors)", bytes: 368640),
        BlankFloppy(name: "DSDD80, 720 KB (80 tracks, 18 sectors)", bytes: 737280),
        BlankFloppy(name: "DSHD, 1.44 MB (80 tracks, 36 sectors)", bytes: 1474560),
    ]
}

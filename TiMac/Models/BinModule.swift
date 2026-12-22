//
//  BinModule.swift
//  TiMac
//
//  Reads raw .bin cartridge images. They have no layout, so the file name (as on the FinalGROM 99:
//  a last letter G is GROM, C ROM, D the second ROM bank) and the TI header choose the board.
//

import CryptoKit
import Foundation


enum BinError: LocalizedError {
    case noHeader(String)
    case missingFile(String, needs: String)
    case tooLarge(String, Int)

    var errorDescription: String? {
        switch self {
        case .noHeader(let name):
            return "\(name) has no TI-99/4A cartridge header."
        case .missingFile(let name, let needs):
            return "\(name) has no TI-99/4A cartridge header. It may be part of a set that needs \(needs), which wasn't found beside it."
        case .tooLarge(let name, let maxSize):
            return "\(name) is larger than \(maxSize / 1024) KB, the most a .bin opened directly can use. "
                + "If it's a cartridge image, the FinalGROM 99 may be able to run it."
        }
    }

    /// Whether the image can be inserted without a header
    var canInsertAnyway: Bool {
        if case .tooLarge = self { return false }
        return true
    }
}


enum BinModule {
    private static let maxGROMSize = 5 * Module.bankSize    // GROMs 3-7 at >6000->FFFF
    private static let maxROMSize = 0x2000000               // 4096 banks, all the write address can select
    private static let maxRAMImageSize = 0x100000           // The FinalGROM 99's SRAM

    static func isBin(_ url: URL) -> Bool {
        return url.pathExtension.lowercased() == "bin"
    }

    /// Whether other files beside this one may belong to the same cartridge
    static func mayHaveOtherFiles(_ url: URL) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent.uppercased()
        return stem.count > 1 && "CDG".contains(stem.last!)
    }

    /// Reads the image and the rest of its C, D and G set. Without `requiresHeader`, any binary loads.
    static func load(url: URL, requiresHeader: Bool) throws -> Module {
        let name = url.lastPathComponent
        let stem = url.deletingPathExtension().lastPathComponent
        let files = try cartridgeFiles(url)

        var sockets: [RPKCatalog.Socket] = []
        func read(_ file: URL, socket: String, maxSize: Int) throws -> Data {
            // The size first: any .bin can be handed to the app, however large
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= maxSize else {
                throw BinError.tooLarge(file.lastPathComponent, maxSize)
            }
            let data = try Data(contentsOf: file)
            sockets.append(RPKCatalog.Socket(id: socket, file: file.lastPathComponent, size: data.count, headers: []))
            return data
        }

        let grom = try files.grom.map { try read($0, socket: "grom_socket", maxSize: maxGROMSize) }
        var rom = try files.rom.map { try read($0, socket: "rom_socket", maxSize: maxROMSize) }
        if let rom2 = files.rom2, let first = rom {
            let padding = Data(count: max(0, Module.bankSize - first.count))
            rom = first + padding + (try read(rom2, socket: "rom2_socket", maxSize: Module.bankSize))
        }

        let gromHeader = grom.flatMap { data in
            stride(from: 0, to: data.count, by: Module.bankSize).first { RPKCatalog.Header(image: data, at: $0) != nil }
        }
        let banks = ((rom?.count ?? 0) + Module.bankSize - 1) / Module.bankSize
        let isFirstHeader = hasHeader(rom, bank: 0)
        let isLastHeader = banks > 1 && hasHeader(rom, bank: banks - 1)
        if (requiresHeader && gromHeader == nil && !isFirstHeader && !isLastHeader) {
            guard mayHaveOtherFiles(url), stem.uppercased().last != "G" else {
                throw BinError.noHeader(name)
            }
            // A D bank alone needs its C file first; a C without a header is a GROM cartridge's ROM
            let missing = (stem.uppercased().last == "D" && files.rom2 == nil) ? "C" : "G"
            let letter = stem.last!.isUppercase ? missing : missing.lowercased()
            throw BinError.missingFile(name, needs: "\(stem.dropLast())\(letter).\(url.pathExtension)")
        }

        // Only a ROM alone in its file can have its banks in reverse
        let isInverted = grom == nil && files.rom2 == nil && isLastHeader
            && (!isFirstHeader || ["-9", "_9", "-3", "_3"].contains { stem.hasSuffix($0) })

        // The FinalGROM 99's RAM and GRAM modes, from the header's reserved byte
        var mode: UInt8 = 0
        if let grom = grom, let header = gromHeader {
            mode = grom[header + 3]
        } else if let rom = rom, isFirstHeader, !isInverted {
            mode = rom[3]
        }
        let hasRAM = mode == UInt8(ascii: "R") || mode == UInt8(ascii: "X")
        let hasGRAM = grom != nil && (mode == UInt8(ascii: "G") || mode == UInt8(ascii: "X"))

        let module: Module
        let pcbType: String
        var ram: [RPKCatalog.RAM] = []
        if (hasRAM || hasGRAM) {
            guard (rom?.count ?? 0) <= maxRAMImageSize else {
                throw BinError.tooLarge(files.rom?.lastPathComponent ?? name, maxRAMImageSize)
            }
            // Named by the image's contents: a rebuilt image must not get the old one's RAM, which starts as part of it
            let hash = SHA256.hash(data: (grom ?? Data()) + (rom ?? Data())).prefix(8).map { String(format: "%02x", $0) }.joined()
            let saveFile = "ram-\(hash).bin"
            let paddedROM = RPKModule.padToPowerOfTwoBanks(rom ?? Data(), minimumSize: Module.bankSize)
            let board = BinRAMBoard(rom: paddedROM, gram: hasGRAM ? grom : nil, hasRAM: hasRAM,
                                    saveURL: RPKModule.nvramURL(module: stem, file: saveFile))
            // The board has the GRAM, so the module gets no GROM image, only the name found in it
            let displayName = hasGRAM ? Module(baseFilename: stem, sourceURL: url, gromImage: grom, romImage: rom).displayName : nil
            module = Module(baseFilename: stem, sourceURL: url, gromImage: hasGRAM ? nil : grom, romImage: nil,
                            board: board, displayName: displayName)
            pcbType = "finalgrom-ram"
            if (hasRAM) {
                ram.append(RPKCatalog.RAM(id: "ram", length: "\(paddedROM.count / 2)", persistentFile: saveFile))
            }
            if (hasGRAM) {
                ram.append(RPKCatalog.RAM(id: "gram", length: "\(maxGROMSize)", persistentFile: saveFile))
            }
        } else {
            let image = rom.map { isInverted ? $0 : RPKModule.padToPowerOfTwoBanks($0, minimumSize: Module.bankSize) }
            module = Module(baseFilename: stem, sourceURL: url, gromImage: grom, romImage: image, invertedRomBanks: isInverted)
            pcbType = isInverted ? "paged379i" : banks <= 1 ? "standard" : "paged378"
        }
        module.catalog = RPKCatalog(name: nil, year: nil, distributor: nil, pcbType: pcbType, sockets: sockets,
                                    ram: ram, programs: [], files: [])
        return module
    }

    private static func hasHeader(_ rom: Data?, bank: Int) -> Bool {
        let start = bank * Module.bankSize
        guard let rom = rom, start < rom.count else {
            return false
        }
        // The bank alone, as its header's addresses are from >6000
        return RPKCatalog.Header(image: Data(rom[start..<min(rom.count, start + Module.bankSize)]), at: 0) != nil
    }

    /// The cartridge's files, from the one opened: those beside it whose names differ only in the last letter.
    /// Only the opened file is found if the sandbox doesn't allow its folder.
    private static func cartridgeFiles(_ url: URL) throws -> (grom: URL?, rom: URL?, rom2: URL?) {
        guard mayHaveOtherFiles(url) else {
            return (nil, url, nil)
        }
        let stem = url.deletingPathExtension().lastPathComponent.uppercased()
        let role = stem.last!
        let folder = url.deletingLastPathComponent()
        var files: [Character: URL] = [:]
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() {
            let other = folder.appendingPathComponent(name)
            let otherStem = other.deletingPathExtension().lastPathComponent.uppercased()
            if isBin(other), otherStem.dropLast() == stem.dropLast(), let letter = otherStem.last {
                files[letter] = other
            }
        }
        files[role] = url

        // A D file that isn't a second bank is a ROM whose name happens to end in D
        if (role == "D") {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            if (files["C"] == nil || size > Module.bankSize) {
                return (nil, url, nil)
            }
        }
        // As on the FinalGROM 99, the second bank needs a first
        return (files["G"], files["C"], files["C"] == nil ? nil : files["D"])
    }
}

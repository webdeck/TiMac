//
//  RPKCatalog.swift
//  TiMac
//
//  Describes a MAME .rpk cartridge for Quick Look and the Open Cartridge panel: its board type, the
//  files in its sockets and the programs named in each GROM and ROM header. Reads layout.xml the way
//  RPKModule does, but only to describe it. Compiled into both the app and TIFilePreview.
//

import Foundation


struct RPKCatalog {
    struct Socket {
        let id: String
        let file: String
        let size: Int?              // nil if the file is missing from the archive
        let headers: [String]       // One line per header found ("GROM 3: ...")
    }

    struct RAM {
        let id: String
        let length: String
        let persistentFile: String?
    }

    let name: String?               // meta-inf.xml: <name>, <year>, <dist>
    let year: String?
    let distributor: String?
    let pcbType: String
    let sockets: [Socket]
    let ram: [RAM]
    let programs: [String]          // Every program name, in header order
    let files: [(name: String, size: Int)]

    // MAME's PCB types (ti99 gromport cartridges.cpp), plus the FinalGROM 99
    private static let boardDescriptions: [String:String] = [
        "standard": "Standard (8K ROM, no banking)",
        "paged": "Paged (2 × 8K ROM banks, Extended BASIC style)",
        "paged378": "Paged 378 (up to 512K ROM, banked by write address)",
        "paged377": "Paged 377 (up to 2 MB ROM, banked by write address)",
        "paged379i": "Paged 379i (up to 128K ROM, inverted banks)",
        "gromemu": "GROM emulation (GROMs to >FFFF, ROM paged like 378)",
        "paged12k": "Paged 12K (4K fixed + 2 × 4K banks)",
        "minimem": "Mini Memory (4K ROM, 4K battery-backed RAM)",
        "super": "SuperSpace (RAM banks switched by CRU)",
        "mbx": "MBX (ROM with 1K RAM)",
        "paged7": "Paged 7 (TI-Calc style, banks at >7000)",
        "pagedcru": "Paged CRU (banks switched by CRU)",
        "finalgrom99": "FinalGROM 99 (images loaded from a folder)",
        "finalgrom-ram": "ROM with the FinalGROM 99's cartridge RAM or GRAM (.bin)",
        "ubergrom": "UberGROM (GROM simulator: 120K flash, 15K GRAM, EEPROM config)",
        "gigacart-rom": "Gigacart (8K banks by write address and data, up to 8 GB)",
        "gigacart-grom": "Gigacart with GROMs (8K banks by write address and data)",
        "gigacart-cpld": "Gigacart CPLD (8K banks by write address and data, boot GROM in the last 256 bytes)",
    ]

    private static let bankSize = 0x2000
    static let moduleBase = 0x6000

    static func boardDescription(_ type: String) -> String {
        return boardDescriptions[type] ?? "\(type) (unknown to this app)"
    }

    static func read(url: URL) throws -> RPKCatalog {
        let archive = try ZipArchive(data: Data(contentsOf: url))
        guard let layoutEntry = archive.entry(named: "layout.xml") else {
            throw RPKCatalogError.missingLayout
        }
        let layout = try XMLDocument(data: try archive.contents(of: layoutEntry))

        var romFiles: [String:String] = [:]
        var ram: [String:RAM] = [:]
        for node in try layout.nodes(forXPath: "/romset/resources/*") {
            guard let element = node as? XMLElement, let id = element.attribute(forName: "id")?.stringValue else {
                continue
            }
            if (element.name == "rom"), let file = element.attribute(forName: "file")?.stringValue {
                romFiles[id] = file
            } else if (element.name == "ram") {
                let persistent = (element.attribute(forName: "type")?.stringValue == "persistent")
                ram[id] = RAM(id: id, length: element.attribute(forName: "length")?.stringValue ?? "?",
                              persistentFile: persistent ? element.attribute(forName: "file")?.stringValue : nil)
            }
        }

        guard let pcb = try layout.nodes(forXPath: "/romset/configuration/pcb").first as? XMLElement else {
            throw RPKCatalogError.invalidLayout("no <pcb> element")
        }
        let pcbType = pcb.attribute(forName: "type")?.stringValue?.lowercased() ?? "standard"

        var sockets: [Socket] = []
        var usedRAM: [RAM] = []
        var programs: [String] = []
        for element in pcb.elements(forName: "socket") {
            guard let id = element.attribute(forName: "id")?.stringValue,
                  let uses = element.attribute(forName: "uses")?.stringValue else {
                continue
            }
            if let resource = ram[uses] {
                usedRAM.append(resource)
                continue
            }
            let file = romFiles[uses] ?? uses
            guard let entry = archive.entry(named: file), let data = try? archive.contents(of: entry) else {
                sockets.append(Socket(id: id, file: file, size: nil, headers: []))
                continue
            }
            var headers: [String] = []
            if ((id == "grom_socket" || id == "flash_socket") && pcbType == "ubergrom") {
                // The GROM space base 0 sees at power-up, from the EEPROM's block mapping; the other
                // flash pages hold data (such as a file system) that only looks like a header
                let eeprom = pcb.elements(forName: "socket")
                    .first { $0.attribute(forName: "id")?.stringValue == "eeprom_socket" }
                    .flatMap { $0.attribute(forName: "uses")?.stringValue }
                    .flatMap { archive.entry(named: romFiles[$0] ?? $0) }
                    .flatMap { try? archive.contents(of: $0) }
                let (space, pages) = Self.uberGROMSpace(flash: data, eeprom: eeprom)
                for (block, page) in pages.enumerated() {
                    if let page = page, let header = Header(image: space, at: block * bankSize) {
                        headers.append("GROM \(block + 3) (flash page \(page)): \(header.summary)")
                        programs += header.programs
                    }
                }
            } else if (id == "grom_socket" && pcbType != "finalgrom99") {
                // GROMs 3-7 (or more on gromemu), each with its own header
                for bank in 0..<((data.count + bankSize - 1) / bankSize) {
                    if let header = Header(image: data, at: bank * bankSize) {
                        headers.append("GROM \(bank + 3): \(header.summary)")
                        programs += header.programs
                    }
                }
            } else if (id == "rom_socket" || id == "rom2_socket") && pcbType != "finalgrom99" {
                // Inverted boards start in the last bank
                let lastBank = max(0, (data.count - 1) / bankSize)
                let banks = (pcbType == "paged379i" || pcbType.hasPrefix("gigacart")) ? [lastBank, 0] : [0, lastBank]
                if (pcbType == "gigacart-cpld"), (data.count >= 256),
                   let header = Header(image: data.subdata(in: (data.count - 256)..<data.count), at: 0, base: 0x8000) {
                    // The CPLD shows the image's last 256 bytes as GROM 4
                    headers.append("Boot GROM: \(header.summary)")
                    programs += header.programs
                }
                for bank in banks {
                    let bankData = data.subdata(in: (bank * bankSize)..<min(data.count, (bank + 1) * bankSize))
                    if let header = Header(image: bankData, at: 0) {
                        headers.append("ROM bank \(bank): \(header.summary)")
                        programs += header.programs
                        break
                    }
                }
            }
            sockets.append(Socket(id: id, file: file, size: data.count, headers: headers))
        }

        // Optional metadata some RPK tools add
        var meta: [String:String] = [:]
        if let entry = archive.entry(named: "meta-inf.xml"), let data = try? archive.contents(of: entry),
           let document = try? XMLDocument(data: data) {
            for key in ["name", "year", "dist"] {
                if let value = (try? document.nodes(forXPath: "/meta-inf/\(key)"))?.first?.stringValue?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                    meta[key] = value
                }
            }
        }

        return RPKCatalog(name: meta["name"], year: meta["year"], distributor: meta["dist"], pcbType: pcbType, sockets: sockets, ram: usedRAM, programs: programs,
                          files: archive.entries.map { ($0.name, $0.uncompressedSize) })
    }

    /// The metadata name, else the header program names (the FinalGROM's own sockets have none).
    func title(fileName: String) -> String {
        if let name = name {
            return name
        }
        let names = programs.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return names.isEmpty ? (fileName as NSString).deletingPathExtension : names.joined(separator: " / ")
    }

    /// The description as monospaced text.
    func listing(fileName: String) -> String {
        var lines: [String] = []
        lines.append("File:     \(fileName)")
        if let year = year {
            lines.append("Year:     \(year)")
        }
        if let distributor = distributor {
            lines.append("By:       \(distributor)")
        }
        lines.append("Board:    \(Self.boardDescription(pcbType)) [\(pcbType)]")
        lines.append("")
        lines.append("Sockets:")
        for socket in sockets {
            let size = socket.size.map { Self.sizeText($0) } ?? "MISSING"
            lines.append("  \(socket.id.padding(toLength: 12, withPad: " ", startingAt: 0)) \(socket.file) (\(size))")
            for header in socket.headers {
                lines.append("      \(header)")
            }
        }
        for resource in ram {
            let persistence = resource.persistentFile.map { "battery-backed, saved as \($0)" } ?? "volatile"
            lines.append("  RAM \(resource.id): \(resource.length) bytes, \(persistence)")
        }
        lines.append("")
        lines.append("Archive:")
        for file in files {
            lines.append("  \(file.name.padding(toLength: 28, withPad: " ", startingAt: 0)) \(Self.sizeText(file.size))")
        }
        return lines.joined(separator: "\n")
    }

    /// An UberGROM's GROM space >6000->FFFF on base 0 (>FF where no flash page is mapped), and the
    /// flash page in each of its five 8K blocks. Follows `UberGROMBoard`'s decode: block n's config
    /// byte is EEPROM[n + 2], valid when EEPROM[n + 10] is its complement; type 1 (high nibble) is flash.
    static func uberGROMSpace(flash: Data, eeprom: Data?) -> (space: Data, pages: [Int?]) {
        var config = Array([UInt8](eeprom ?? Data()).prefix(32)) + [UInt8](repeating: 0xff, count: 32)
        if ((eeprom ?? Data()).allSatisfy { $0 == 0xff }) {
            // The firmware's defaults for a blank EEPROM: >6000 is flash page 1, >8000 is page 2
            config[5] = 0x11; config[0x0d] = ~0x11
            config[6] = 0x12; config[0x0e] = ~0x12
        }
        var space = Data(repeating: 0xff, count: 5 * bankSize)
        var pages: [Int?] = Array(repeating: nil, count: 5)
        for block in 0..<5 {
            let value = config[block + 5]
            let page = Int(value & 0x0f)
            guard (config[block + 13] == ~value), (value >> 4 == 1), (page < 15), (page * bankSize < flash.count) else {
                continue
            }
            let bytes = flash.subdata(in: (page * bankSize)..<min(flash.count, (page + 1) * bankSize))
            space.replaceSubrange((block * bankSize)..<(block * bankSize + bytes.count), with: bytes)
            pages[block] = page
        }
        return (space, pages)
    }

    /// A FinalGROM 99 `.bin` image's description, or nil when it isn't one. The name's last
    /// character says what it is, as on the card: G is GROMs from >6000 (a header in any 8K bank),
    /// C ROM followed by an 8K D bank, anything else ROM (header at >6000 of the first bank, or the
    /// last). A C, D or G file is shown with the rest of its set, which the card loads together:
    /// every file's role and the headers in all of them (TIFilePreview.entitlements lets the
    /// extension read the files beside the one previewed).
    static func finalGROMListing(url: URL) -> String? {
        let stem = (url.lastPathComponent as NSString).deletingPathExtension
        let prefix = stem.dropLast().uppercased()
        guard let role = stem.uppercased().last else {
            return nil
        }
        // The set's files, found by name with case ignored (FAT names on the card are upper case)
        var files: [Character: URL] = [role: url]
        if ("CDG".contains(role)) {
            let folder = url.deletingLastPathComponent()
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
                let other = (name as NSString).deletingPathExtension.uppercased()
                if ((name as NSString).pathExtension.uppercased() == "BIN"), (other.count == stem.count),
                   (other.dropLast() == prefix), let otherRole = other.last, "CDG".contains(otherRole) {
                    files[otherRole] = folder.appendingPathComponent(name)
                }
            }
        }

        func gromHeaders(_ data: Data) -> [String] {
            (0..<min((data.count + bankSize - 1) / bankSize, 8)).compactMap { bank in
                Header(image: data, at: bank * bankSize).map { "GROM \(bank + 3): \($0.summary)" }
            }
        }
        func romHeader(_ data: Data) -> String? {
            let banks = (data.count + bankSize - 1) / bankSize
            for bank in Set([0, banks - 1]).sorted() {
                // Only the bank's bytes: a Gigacart video can be gigabytes
                let bankData = data.subdata(in: (bank * bankSize)..<min(data.count, (bank + 1) * bankSize))
                if let header = Header(image: bankData, at: 0) {
                    return "ROM bank \(bank): \(header.summary)"
                }
            }
            return nil
        }

        var listed: [String] = []
        var headers: [String] = []
        var romHasHeader = false
        for fileRole in (files.count > 1 ? Array("CDG") : [role]) {
            guard let fileURL = files[fileRole], let data = try? Data(contentsOf: fileURL, options: .alwaysMapped) else {
                continue
            }
            let name = fileURL.lastPathComponent
            let kind: String
            if (fileRole == "G") {
                kind = "GROM, \((data.count + bankSize - 1) / bankSize) × 8K from >6000"
                headers += gromHeaders(data).map { "\(name) \($0)" }
            } else if (fileRole == "D" && data.count == bankSize) {
                kind = "second ROM bank, after the C file"
            } else {
                kind = "ROM, \((data.count + bankSize - 1) / bankSize) × 8K at >6000"
                if let header = romHeader(data) {
                    headers.append("\(name) \(header)")
                    romHasHeader = true
                }
            }
            listed.append("  \(name.padding(toLength: 16, withPad: " ", startingAt: 0)) \(sizeText(data.count).padding(toLength: 7, withPad: " ", startingAt: 0)) \(kind)")
        }
        // What the set still needs: D follows a C; a C without a header is the ROM of a GROM cartridge
        let needed = prefix.isEmpty ? "" : String(stem.dropLast())
        if (files["D"] != nil && files["C"] == nil) {
            listed.append("  \(needed)C.\(url.pathExtension) missing: the first ROM bank")
        }
        if (files["C"] != nil && !romHasHeader && files["G"] == nil) {
            listed.append("  \(needed)G.\(url.pathExtension) missing: the GROMs, which have the header")
        }
        guard (!headers.isEmpty || "CD".contains(role)) else {
            return nil
        }
        var lines = ["File:     \(url.lastPathComponent)", "", files.count > 1 || listed.count > 1 ? "Files loaded together:" : "Image:"]
        lines += listed
        if (!headers.isEmpty) {
            lines += ["", "Headers:"] + headers.map { "  " + $0 }
        }
        return lines.joined(separator: "\n")
    }

    /// A GRAM Kracker file (MAME's 80K gkracker nvram: GRAM 0–7, then RAM banks 1 and 2 at >6000):
    /// each 8K part's header, or nil when the file isn't that size.
    static func gramKrackerListing(data: Data, fileName: String) -> String? {
        guard data.count == 0x14000 else {
            return nil
        }
        func describe(_ part: Data, base: Int) -> String {
            if let header = Header(image: part, at: 0, base: base) {
                return header.summary
            }
            if let first = part.first, part.allSatisfy({ $0 == first }) {
                return String(format: "empty (all >%02X)", first)
            }
            return "no header"
        }
        var lines = ["File:     \(fileName)", "", "GRAM Kracker GRAM and RAM (80K):"]
        for bank in 0..<8 {
            let start = bank * bankSize
            let label = (bank < 3 ? "GRAM \(bank) (console GROM \(bank))" : "GRAM \(bank) (cartridge GROM \(bank))")
            lines.append("  \(label.padding(toLength: 30, withPad: " ", startingAt: 0)) >\(String(format: "%04X", start)): "
                         + describe(data.subdata(in: start..<(start + bankSize)), base: start))
        }
        for bank in 0..<2 {
            let start = 0x10000 + bank * bankSize
            lines.append("  \("RAM bank \(bank + 1) at >6000".padding(toLength: 30, withPad: " ", startingAt: 0)) >6000: "
                         + describe(data.subdata(in: start..<(start + bankSize)), base: moduleBase))
        }
        return lines.joined(separator: "\n")
    }

    private static func sizeText(_ size: Int) -> String {
        return (size >= 1024 && size % 1024 == 0) ? "\(size / 1024)K" : "\(size) bytes"
    }

    /// A standard cartridge header (>AA at >6000): the program, power-up, DSR and subprogram lists.
    struct Header {
        let programs: [String]
        let summary: String

        /// `base` is the address `image`'s first byte appears at (GROM 4 is at >8000, for example).
        init?(image: Data, at offset: Int, base: Int = RPKCatalog.moduleBase) {
            let bytes = [UInt8](image)
            guard (offset + 12 <= bytes.count), (bytes[offset] == 0xaa) else {
                return nil
            }
            func word(_ index: Int) -> Int {
                return (Int(bytes[index]) << 8) | Int(bytes[index + 1])
            }
            // The name of `length` bytes at `start`, control bytes shown as ".", or nil when more than
            // `allowed` of its bytes (rounded down) aren't printable
            func name(at start: Int, length: Int, allowed: Double) -> String? {
                guard (start + length <= bytes.count) else {
                    return nil
                }
                let nameBytes = bytes[start..<(start + length)]
                let isPrintable: (UInt8) -> Bool = { $0 >= 0x20 && $0 < 0x7f }
                guard (Double(nameBytes.filter { !isPrintable($0) }.count) <= (Double(length) * allowed).rounded(.down)) else {
                    return nil
                }
                return String(nameBytes.map { isPrintable($0) ? Character(UnicodeScalar($0)) : "." })
                    .trimmingCharacters(in: .whitespaces)
            }
            // Each entry: next pointer, start address, name length, name. Extended BASIC's subprogram
            // slot points to its own CALL table instead: next pointer, name length, name, address.
            // An entry neither layout reads as a name is skipped, and a second in a row ends the list (a
            // pointer into data); Statistics starts its list with one. Some carts put a control byte in
            // a name, so the standard layout allows a few; XB's allows none.
            func list(_ pointer: Int) -> [(name: String, address: Int)] {
                var result: [(String, Int)] = []
                var next = pointer
                var unreadable = 0
                while (next != 0), (result.count < 64) {
                    let entry = next - base
                    guard (entry >= 0), (entry + 5 <= bytes.count) else {
                        break
                    }
                    let standardLength = Int(bytes[entry + 4])
                    let tableLength = Int(bytes[entry + 2])
                    if let standard = name(at: entry + 5, length: standardLength, allowed: 0) {
                        result.append((standard, word(entry + 2)))
                    } else if (tableLength > 0), (entry + 5 + tableLength <= bytes.count),
                              let table = name(at: entry + 3, length: tableLength, allowed: 0) {
                        result.append((table, word(entry + 3 + tableLength)))
                    } else if let standard = name(at: entry + 5, length: standardLength, allowed: 0.49) {
                        result.append((standard, word(entry + 2)))
                    } else if (unreadable == 0) {
                        unreadable = 1
                        next = word(entry)
                        continue
                    } else {
                        break
                    }
                    unreadable = 0
                    next = word(entry)
                }
                return result
            }

            let programList = list(word(offset + 6))
            programs = programList.map { $0.name }.filter { !$0.isEmpty }
            var parts: [String] = []
            parts.append(programList.isEmpty ? "no programs"
                         : programList.map { "\"\($0.name)\" at >\(String(format: "%04X", $0.address))" }.joined(separator: ", "))
            if (word(offset + 4) != 0) {
                parts.append("power-up routine")
            }
            let dsrs = list(word(offset + 8))
            if (!dsrs.isEmpty) {
                parts.append("DSRs " + dsrs.map { $0.name }.joined(separator: ", "))
            }
            let subprograms = list(word(offset + 10))
            if (!subprograms.isEmpty) {
                parts.append("subprograms " + subprograms.map { $0.name }.joined(separator: ", "))
            }
            summary = parts.joined(separator: "; ")
        }
    }
}


enum RPKCatalogError: LocalizedError {
    case missingLayout
    case invalidLayout(String)

    var errorDescription: String? {
        switch self {
        case .missingLayout:
            return "The file has no layout.xml, so it isn't an RPK cartridge."
        case .invalidLayout(let detail):
            return "The cartridge's layout.xml is invalid: \(detail)."
        }
    }
}

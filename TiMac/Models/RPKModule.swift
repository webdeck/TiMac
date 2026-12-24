//
//  RPKModule.swift
//  TiMac
//
//  Loads MAME/MESS .rpk cartridge files: a ZIP holding layout.xml and the ROM images it names.
//  PCB types and their banking follow MAME's ti99 gromport cartridges.cpp (Michael Zapf).
//

import Foundation


enum RPKError: LocalizedError {
    case missingLayout
    case invalidLayout(String)
    case missingFile(String)
    case unsupportedPCB(String)
    case unsupportedRAM(String)
    case imageTooLarge(String, Int)

    var errorDescription: String? {
        switch self {
        case .missingLayout:
            return "The file has no layout.xml, so it isn't an RPK cartridge."
        case .invalidLayout(let detail):
            return "The cartridge's layout.xml is invalid: \(detail)."
        case .missingFile(let name):
            return "The cartridge is missing \(name)."
        case .unsupportedPCB(let type):
            return "Cartridge boards of type \"\(type)\" aren't supported."
        case .unsupportedRAM(let type):
            return "Cartridge boards of type \"\(type)\" can't have RAM."
        case .imageTooLarge(let socket, let maxSize):
            return "The \(socket) image is larger than this board's \(maxSize / 1024) KB limit."
        }
    }
}


enum RPKModule {
    private enum Kind {
        // ROM paged by the address written in >6000->7FFF, handled by Module itself
        case addressPaged(invertedBanks: Bool)
        // Boards with their own decode, in CartridgeBoards.swift
        case paged12k, minimem, superSpace, mbx, paged7, pagedCRU
        // Banks from the write address and data (MAME PR 16092); bootGROM: the CPLD's GROM at >8000
        case gigacart(bootGROM: Bool, gromSocket: Bool)
        // The FinalGROM 99: its sockets hold the TI-side programs, and the images come from a folder
        case finalGROM99
        // Tursi's UberGROM: GROM-only, flash and EEPROM saved to NVRAM
        case uberGROM
    }

    private struct PCB {
        let kind: Kind
        let maxRomSize: Int
        var hasRAM = false
    }

    // Keyed by the layout.xml <pcb type="...">. Sizes follow MAME's bank size x maximum bank count.
    private static let pcbs: [String:PCB] = [
        "standard":  PCB(kind: .addressPaged(invertedBanks: false), maxRomSize: 0x2000),     // No banking
        "paged":     PCB(kind: .addressPaged(invertedBanks: false), maxRomSize: 0x4000),     // >6000 = bank 0, >6002 = bank 1
        "paged378":  PCB(kind: .addressPaged(invertedBanks: false), maxRomSize: 0x80000),    // >6000 + 2n selects bank n
        "paged377":  PCB(kind: .addressPaged(invertedBanks: false), maxRomSize: 0x200000),
        "paged379i": PCB(kind: .addressPaged(invertedBanks: true), maxRomSize: 0x20000),     // Inverted: >6000 selects the last bank
        "gromemu":   PCB(kind: .addressPaged(invertedBanks: false), maxRomSize: 0x2000000),  // GROM >6000->FFFF, ROM paged like 378
        "paged12k":  PCB(kind: .paged12k, maxRomSize: 0x4000),
        "minimem":   PCB(kind: .minimem, maxRomSize: 0x2000, hasRAM: true),
        "super":     PCB(kind: .superSpace, maxRomSize: 0x2000, hasRAM: true),
        "mbx":       PCB(kind: .mbx, maxRomSize: 0x4000, hasRAM: true),
        "paged7":    PCB(kind: .paged7, maxRomSize: 0x4000),
        "pagedcru":  PCB(kind: .pagedCRU, maxRomSize: 0x10000),
        "finalgrom99": PCB(kind: .finalGROM99, maxRomSize: 0x2000),  // Not a MAME type
        "ubergrom":  PCB(kind: .uberGROM, maxRomSize: 0),                // Not a MAME type
        // Not yet MAME types (PR 16092); the ROM's limit comes from bank_data_bits
        "gigacart-rom":  PCB(kind: .gigacart(bootGROM: false, gromSocket: false), maxRomSize: 0),
        "gigacart-grom": PCB(kind: .gigacart(bootGROM: false, gromSocket: true), maxRomSize: 0),
        "gigacart-cpld": PCB(kind: .gigacart(bootGROM: true, gromSocket: false), maxRomSize: 0),
    ]

    private static let maxGromSize = 5 * Module.bankSize   // GROMs 3-7 at >6000->FFFF
    private static let maxEntrySize = 0x2000000            // Largest image any supported board can use

    private struct RAMResource {
        let length: Int
        let persistentFile: String?
    }

    static func load(url: URL) throws -> Module {
        let archive = try ZipArchive(data: Data(contentsOf: url))
        let baseFilename = url.deletingPathExtension().lastPathComponent

        guard let layoutEntry = archive.entry(named: "layout.xml") else {
            throw RPKError.missingLayout
        }
        let layout: XMLDocument
        do {
            layout = try XMLDocument(data: try archive.contents(of: layoutEntry))
        } catch let error as ZipArchiveError {
            throw error
        } catch {
            throw RPKError.invalidLayout(error.localizedDescription)
        }

        // Resources: <rom id="..." file="..."/> and <ram id="..." length="..." type="persistent" file="..."/>
        var romFiles: [String:String] = [:]
        var ramResources: [String:RAMResource] = [:]
        for node in try layout.nodes(forXPath: "/romset/resources/*") {
            guard let element = node as? XMLElement,
                  let id = element.attribute(forName: "id")?.stringValue else {
                continue
            }
            if (element.name == "rom") {
                guard let file = element.attribute(forName: "file")?.stringValue else {
                    throw RPKError.invalidLayout("ROM resource \"\(id)\" has no file")
                }
                romFiles[id] = file
            } else if (element.name == "ram") {
                ramResources[id] = try parseRAMResource(element, id: id)
            }
        }

        guard let pcbElement = try layout.nodes(forXPath: "/romset/configuration/pcb").first as? XMLElement else {
            throw RPKError.invalidLayout("no <pcb> element")
        }
        let pcbType = pcbElement.attribute(forName: "type")?.stringValue?.lowercased() ?? "standard"
        guard var pcb = pcbs[pcbType] else {
            throw RPKError.unsupportedPCB(pcbType)
        }
        var gigacart: (dataBits: Int, initialBank: Int)? = nil
        if case .gigacart = pcb.kind {
            let config = try parseGigacart(pcbElement)
            gigacart = config
            pcb = PCB(kind: pcb.kind, maxRomSize: GigacartBoard.bankCount(dataBits: config.dataBits) * Module.bankSize)
        }

        // Sockets: <socket id="grom_socket|rom_socket|rom2_socket|ram_socket" uses="resource id"/>
        var images: [String:Data] = [:]
        var socketFiles: [String:String] = [:]
        var ram: CartridgeRAM? = nil
        for socket in pcbElement.elements(forName: "socket") {
            guard var socketId = socket.attribute(forName: "id")?.stringValue,
                  let uses = socket.attribute(forName: "uses")?.stringValue else {
                throw RPKError.invalidLayout("<socket> needs id and uses attributes")
            }
            // The UberGROM build of js99er calls the flash's socket flash_socket
            if case .uberGROM = pcb.kind, (socketId == "flash_socket") {
                socketId = "grom_socket"
            }
            if let resource = ramResources[uses] {
                guard (pcb.hasRAM) else {
                    throw RPKError.unsupportedRAM(pcbType)
                }
                ram = CartridgeRAM(length: resource.length,
                                   saveURL: resource.persistentFile.flatMap { nvramURL(module: baseFilename, file: $0) })
                continue
            }
            guard let file = romFiles[uses] else {
                throw RPKError.invalidLayout("socket \"\(socketId)\" uses unknown resource \"\(uses)\"")
            }
            guard let entry = archive.entry(named: file) else {
                throw RPKError.missingFile(file)
            }
            let maxSize = max(maxEntrySize, pcb.maxRomSize)
            guard (entry.uncompressedSize <= maxSize) else {
                throw RPKError.imageTooLarge(socketId, maxSize)
            }
            images[socketId] = try archive.contents(of: entry)
            socketFiles[socketId] = file
        }

        if case .finalGROM99 = pcb.kind {
            guard let menu = images["rom_socket"], let wrapper = images["grom_socket"],
                  let help = images["help_socket"] else {
                throw RPKError.invalidLayout("a finalgrom99 board needs rom_socket, grom_socket and help_socket")
            }
            let board = FinalGROM99Board(menuProgram: menu, gromWrapper: wrapper, helpViewer: help,
                                         folderURL: SettingsModel.getFinalGROM99FolderURL())
            return Module(baseFilename: baseFilename, sourceURL: url, gromImage: nil, romImage: nil,
                          board: board, displayName: "FinalGROM 99")
        }

        if case .uberGROM = pcb.kind {
            guard let flash = images["grom_socket"], let flashFile = socketFiles["grom_socket"] else {
                throw RPKError.invalidLayout("an ubergrom board needs a grom_socket or flash_socket (the flash image)")
            }
            guard (Set(images.keys).isSubset(of: ["grom_socket", "eeprom_socket", "rom_socket"])), (ram == nil) else {
                throw RPKError.invalidLayout("an ubergrom board takes only grom_socket (or flash_socket), eeprom_socket and rom_socket")
            }
            let maxRomSize = UberGROMBoard.maxRomBanks * Module.bankSize
            if let rom = images["rom_socket"], (rom.count > maxRomSize) {
                throw RPKError.imageTooLarge("rom_socket", maxRomSize)
            }
            guard (flash.count <= UberGROMBoard.flashSize) else {
                throw RPKError.imageTooLarge("grom_socket", UberGROMBoard.flashSize)
            }
            let eeprom = images["eeprom_socket"]
            guard ((eeprom?.count ?? 0) <= UberGROMBoard.eepromSize) else {
                throw RPKError.imageTooLarge("eeprom_socket", UberGROMBoard.eepromSize)
            }
            let board = UberGROMBoard(flash: flash, eeprom: eeprom,
                                      rom: images["rom_socket"].map { padToPowerOfTwoBanks($0, minimumSize: Module.bankSize) },
                                      flashURL: nvramURL(module: baseFilename, file: flashFile),
                                      eepromURL: nvramURL(module: baseFilename, file: socketFiles["eeprom_socket"] ?? "eeprom.bin"))
            return Module(baseFilename: baseFilename, sourceURL: url, gromImage: nil, romImage: nil, board: board)
        }

        let gromImage = images["grom_socket"]
        if let grom = gromImage, (grom.count > maxGromSize) {
            throw RPKError.imageTooLarge("GROM", maxGromSize)
        }

        var romImage = images["rom_socket"]
        if let rom2 = images["rom2_socket"] {
            // As in MAME, a second ROM goes at 2000: each ROM is cut or padded to 8K
            var combined = Data(count: 2 * Module.bankSize)
            combined.replaceSubrange(0..<min(romImage?.count ?? 0, Module.bankSize),
                                     with: (romImage ?? Data()).prefix(Module.bankSize))
            combined.replaceSubrange(Module.bankSize..<(Module.bankSize + min(rom2.count, Module.bankSize)),
                                     with: rom2.prefix(Module.bankSize))
            romImage = combined
        }
        if let rom = romImage {
            if (pcbType == "standard") {
                // A standard board decodes only 8K
                romImage = rom.prefix(Module.bankSize)
            } else if (rom.count > pcb.maxRomSize) {
                throw RPKError.imageTooLarge("ROM", pcb.maxRomSize)
            } else {
                romImage = padToPowerOfTwoBanks(rom, minimumSize: (pcbType == "paged12k") ? 0x4000 : Module.bankSize)
            }
        }

        if (gromImage == nil && romImage == nil && ram == nil) {
            throw RPKError.invalidLayout("no GROM, ROM or RAM")
        }

        let board: CartridgeBoard?
        var invertedBanks = false
        switch pcb.kind {
        case .addressPaged(let inverted):
            board = nil
            invertedBanks = inverted
        case .paged12k:
            board = Paged12kBoard(rom: romImage)
        case .minimem:
            board = MiniMemoryBoard(rom: romImage, ram: ram)
        case .superSpace:
            board = SuperSpaceBoard(ram: ram)
        case .mbx:
            board = MBXBoard(rom: romImage, ram: ram)
        case .paged7:
            board = Paged7Board(rom: romImage)
        case .pagedCRU:
            board = PagedCRUBoard(rom: romImage)
        case .gigacart(let bootGROM, let gromSocket):
            guard let config = gigacart, romImage != nil else {
                throw RPKError.invalidLayout("a \(pcbType) board needs a rom_socket")
            }
            if (gromSocket != (gromImage != nil)) {
                throw RPKError.invalidLayout(gromSocket ? "a gigacart-grom board needs a grom_socket"
                                                        : "a \(pcbType) board has no GROM socket")
            }
            if (ram != nil || images["rom2_socket"] != nil) {
                throw RPKError.invalidLayout("a Gigacart has no RAM or second ROM")
            }
            board = GigacartBoard(rom: romImage, dataBits: config.dataBits, initialBank: config.initialBank,
                                  hasBootGROM: bootGROM)
        case .finalGROM99, .uberGROM:
            board = nil  // Returned above
        }

        return Module(baseFilename: baseFilename,
                      sourceURL: url,
                      gromImage: gromImage,
                      romImage: romImage,
                      invertedRomBanks: invertedBanks,
                      board: board)
    }

    /// The Gigacart's <pcb> attributes, as MAME PR 16092 reads them: bank_data_bits (1-8, required)
    /// and initial_bank ("first", "last" or a decimal bank; "first" by default).
    private static func parseGigacart(_ pcb: XMLElement) throws -> (dataBits: Int, initialBank: Int) {
        guard let bitsText = pcb.attribute(forName: "bank_data_bits")?.stringValue,
              bitsText.count == 1, let bits = Int(bitsText), (1...8).contains(bits) else {
            throw RPKError.invalidLayout("a Gigacart needs bank_data_bits from 1 through 8")
        }
        let count = GigacartBoard.bankCount(dataBits: bits)
        let initialText = pcb.attribute(forName: "initial_bank")?.stringValue ?? "first"
        let initial: Int
        switch initialText {
        case "first":
            initial = 0
        case "last":
            initial = count - 1
        default:
            guard !initialText.isEmpty, initialText.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let bank = Int(initialText), (bank < count) else {
                throw RPKError.invalidLayout("a Gigacart's initial_bank must be first, last or a bank below \(count)")
            }
            initial = bank
        }
        return (bits, initial)
    }

    /// MAME's RAM length is decimal with an optional k or m suffix; it's capped at 32K.
    private static func parseRAMResource(_ element: XMLElement, id: String) throws -> RAMResource {
        guard var text = element.attribute(forName: "length")?.stringValue?.trimmingCharacters(in: .whitespaces).lowercased(),
              !text.isEmpty else {
            throw RPKError.invalidLayout("RAM resource \"\(id)\" has no length")
        }
        var multiplier = 1
        if (text.hasSuffix("k")) {
            multiplier = 1024
            text.removeLast()
        } else if (text.hasSuffix("m")) {
            multiplier = 1024 * 1024
            text.removeLast()
        }
        guard let value = Int(text), (value > 0) else {
            throw RPKError.invalidLayout("RAM resource \"\(id)\" has an invalid length")
        }
        let length = min(value * multiplier, CartridgeRAM.maxSize)

        var persistentFile: String? = nil
        if (element.attribute(forName: "type")?.stringValue == "persistent") {
            guard let file = element.attribute(forName: "file")?.stringValue else {
                throw RPKError.invalidLayout("persistent RAM resource \"\(id)\" has no file")
            }
            persistentFile = file
        }
        return RAMResource(length: length, persistentFile: persistentFile)
    }

    /// Battery-backed RAM lives in Application Support/NVRAM/<rpk name>/<file>, like MAME's nvram/<system>/.
    /// Names from the file are reduced to their last path component so they can't escape that folder.
    static func nvramURL(module: String, file: String) -> URL? {
        let moduleName = (module as NSString).lastPathComponent
        let fileName = (file as NSString).lastPathComponent
        guard !moduleName.isEmpty, !fileName.isEmpty, (fileName != ".."), (moduleName != ".."),
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return support.appendingPathComponent("NVRAM", isDirectory: true)
            .appendingPathComponent(moduleName, isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }

    /// MAME rounds ROM up to a power of two (starting at 8K) and masks the bank number,
    /// so writes past the last bank wrap around the same way.
    static func padToPowerOfTwoBanks(_ rom: Data, minimumSize: Int) -> Data {
        var size = minimumSize
        while (size < rom.count) {
            size <<= 1
        }
        var padded = Data(rom)
        padded.append(Data(count: size - rom.count))
        return padded
    }
}

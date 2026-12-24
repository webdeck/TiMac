//
//  ObjectLoader.swift
//  TiMac
//
//  Reads Editor/Assembler option 3 object files and option 5 program files, and works out the
//  memory they load, as the Editor/Assembler's own loader does (manual chapter 19): modules from
//  >A000, then in low memory, REFs filled in along their chains, and the REF/DEF table and
//  free-memory pointers in low memory. ObjectFileModel puts the result in the machine. Nothing
//  here touches the emulator, so tools/object-loader-check tests it alone. See docs/object-files.md.
//

import Foundation


struct ObjectLoaderError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}


enum ObjectLoader {

    /// A file as read: option 3 object code, or one file of an option 5 program
    enum Contents {
        case object(TIObjectFile)
        case image([UInt8])
    }

    struct File {
        let name: String
        let contents: Contents
    }

    /// The Editor/Assembler's utilities, which programs REF: the three blocks its GROM copies to
    /// >2000, >2022 and >3F38 (the last is the REF/DEF table)
    struct Utilities {
        let memory: [Int: UInt8]

        /// The blocks, each a length, a destination and the bytes, in the cartridge's GROM
        static let gromAddress = 0x7000
        private static let blocks = [(length: 0x0008, address: 0x2000), (length: 0x0654, address: 0x2022), (length: 0x00c8, address: 0x3f38)]
        static let gromLength = blocks.reduce(0) { $0 + 4 + $1.length }

        /// From `gromLength` bytes of GROM at `gromAddress`; nil if another cartridge is inserted
        init?(grom: [UInt8]) {
            var memory: [Int: UInt8] = [:]
            var offset = 0
            for block in Self.blocks {
                guard grom.count >= offset + 4 + block.length, TIFileDecoder.u16(grom, offset) == block.length,
                      TIFileDecoder.u16(grom, offset + 2) == block.address else {
                    return nil
                }
                offset += 4
                for i in 0..<block.length {
                    memory[block.address + i] = grom[offset + i]
                }
                offset += block.length
            }
            self.init(memory: memory)
        }

        /// From low memory (>2000->3FFF), where the Editor/Assembler left them
        init?(ram: [UInt8]) {
            guard ram.count == 0x2000 else { return nil }
            var memory: [Int: UInt8] = [:]
            for block in Self.blocks {
                for address in block.address..<(block.address + block.length) {
                    memory[address] = ram[address - 0x2000]
                }
            }
            // The pointers as they are before anything is loaded
            memory[ObjectLoader.entryPointer] = 0
            memory[ObjectLoader.entryPointer + 1] = 0
            self.init(memory: memory)
        }

        private init?(memory: [Int: UInt8]) {
            self.memory = memory
            guard memory[0x2000] == 0xa5, memory[0x2001] == 0x5a, symbols["UTLTAB"] == ObjectLoader.entryPointer else {
                return nil
            }
        }

        /// The REF/DEF table's names and addresses
        var symbols: [String: Int] {
            var result: [String: Int] = [:]
            for entry in stride(from: ObjectLoader.tableStart, to: 0x4000, by: 8) {
                let bytes = (0..<8).map { memory[entry + $0] ?? 0 }
                let name = String(decoding: bytes[0..<6], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                result[name] = TIFileDecoder.u16(bytes, 6)
            }
            return result
        }
    }

    struct Module: Equatable {
        let file: String
        let name: String
        let address: Int
        let length: Int
    }

    struct Symbol: Equatable {
        let name: String
        let address: Int
    }

    /// What to put in memory
    struct Program {
        var memory: [Int: UInt8] = [:]
        var modules: [Module] = []
        var symbols: [Symbol] = []
        /// The utilities and ports it REFs
        var externals: [Symbol] = []
        /// Where it says to start, if it does
        var entry: Int? = nil

        fileprivate mutating func setWord(_ address: Int, _ word: Int) {
            memory[address & 0xffff] = UInt8((word >> 8) & 0xff)
            memory[(address + 1) & 0xffff] = UInt8(word & 0xff)
        }
    }

    /// UTLTAB: the entry address, then the first and last free addresses in high and low memory
    fileprivate static let entryPointer = 0x2022
    fileprivate static let tableStart = 0x3f38
    private static let highMemory = 0xa000...0xffd7
    private static let lowMemoryStart = 0x2676

    /// The symbols that are only addresses, for programs loaded without the utilities
    static let equates: [String: Int] = [
        "PAD": 0x8300, "GPLWS": 0x83e0, "SOUND": 0x8400, "VDPRD": 0x8800, "VDPSTA": 0x8802, "VDPWD": 0x8c00,
        "VDPWA": 0x8c02, "SPCHRD": 0x9000, "SPCHWT": 0x9400, "GRMRD": 0x9800, "GRMRA": 0x9802, "GRMWD": 0x9c00,
        "GRMWA": 0x9c02, "SCAN": 0x000e]
    private static let utilityNames: Set<String> = ["UTLTAB", "XMLLNK", "KSCAN", "VSBW", "VMBW", "VSBR", "VMBR", "VWTR",
                                                    "DSRLNK", "LOADER", "GPLLNK"]

    /// Whether a program may load here: the memory expansion and the scratchpad
    static func isLoadable(_ address: Int) -> Bool {
        return (0x2000..<0x4000) ~= address || (0x8300..<0x8400) ~= address || (0xa000...0xffff) ~= address
    }

    // MARK: Reading files

    /// A file from a disk's catalog; nil if it's neither kind
    static func read(_ file: TIDiskFile, data: [UInt8]) -> Contents? {
        guard file.fdr.count == 256 else { return nil }
        let flags = file.fdr[0x0c]
        if ((flags & 0x01) != 0) {
            let image = TIFileDecoder.programImage(file, data: data)
            return isMemoryImage(image) ? .image(image) : nil
        }
        // DIS/FIX 80
        guard (flags & 0x82) == 0, file.fdr[0x11] == 80 else { return nil }
        return TIObjectDecoder.decode(TIFileDecoder.records(file, data: data))?.object.map(Contents.object)
    }

    /// The disk file in a TIFILES file
    private static func tiFile(_ bytes: [UInt8]) -> (TIDiskFile, data: [UInt8])? {
        guard let file = TIFilesImage.parse(bytes).image else { return nil }
        var fdr = [UInt8](repeating: 0, count: 256)
        fdr[0x0c] = file.flags
        fdr[0x0d] = file.recordsPerSector
        fdr[0x10] = file.eofOffset
        fdr[0x11] = file.recordLength
        fdr[0x12] = file.level3.0
        fdr[0x13] = file.level3.1
        return (TIDiskFile(name: "", sectors: file.sectors + 1, type: "", isProtected: false, fdr: fdr), file.data)
    }

    /// The records of a TIFILES file, a line feed after each; nil if it isn't one, or is a program
    static func lines(ofTIFILES bytes: [UInt8]) -> [UInt8]? {
        guard let (file, data) = tiFile(bytes), file.fdr[0x0c] & 0x01 == 0 else { return nil }
        return TIFileDecoder.records(file, data: data).flatMap { $0 + [10] }
    }

    /// A Mac file: TIFILES, or the bytes alone (80-byte records, lines of text, or a memory image);
    /// nil if it's neither kind
    static func read(_ bytes: [UInt8]) -> Contents? {
        if let (file, data) = tiFile(bytes) {
            return read(file, data: data)
        }
        if (isMemoryImage(bytes)) {
            return .image(bytes)
        }
        guard TIObjectDecoder.kind(Array(bytes.prefix(80))) != nil else { return nil }
        let records: [[UInt8]]
        if (bytes[0] == 0x30 && bytes.prefix(82).contains(where: { $0 == 0x0a || $0 == 0x0d })) {
            records = bytes.split(whereSeparator: { $0 == 0x0a || $0 == 0x0d }).map(Array.init)
        } else {
            records = stride(from: 0, to: bytes.count, by: 80).map { Array(bytes[$0..<min($0 + 80, bytes.count)]) }
        }
        guard let object = TIObjectDecoder.decode(records)?.object else { return nil }
        // Any file can start with >01, so a compressed one must make sense throughout
        return (bytes[0] == 0x01 && object.problem != nil) ? nil : .object(object)
    }

    private static func isMemoryImage(_ image: [UInt8]) -> Bool {
        return TIFileDecoder.memoryImageHeader(image) != nil && TIFileDecoder.basicHeader(image) == nil
    }

    // MARK: Loading

    /// Files picked together as one program. `sibling` finds the rest of an option 5 program
    /// beside them by name.
    static func load(_ files: [File], utilities: Utilities?, sibling: (String) -> [UInt8]?) throws -> Program {
        var objects: [(name: String, object: TIObjectFile)] = []
        var images: [(name: String, image: [UInt8])] = []
        for file in files {
            switch file.contents {
            case .object(let object): objects.append((file.name, object))
            case .image(let image): images.append((file.name, image))
            }
        }
        guard objects.isEmpty || images.isEmpty else {
            throw ObjectLoaderError("Option 3 object files and option 5 program files can't be loaded together.")
        }
        return images.isEmpty ? try link(objects, utilities: utilities)
                              : try chain(images, utilities: utilities, sibling: sibling)
    }

    /// Option 3: gives each module an address, fills in its REFs, and lists its DEFs
    static func link(_ files: [(name: String, object: TIObjectFile)], utilities: Utilities?) throws -> Program {
        var program = Program(memory: utilities?.memory ?? [:])
        var known = utilities?.symbols ?? [:]
        var high = highMemory.lowerBound, low = lowMemoryStart
        var bases: [[Int]] = []

        for (name, object) in files {
            if let problem = object.problem {
                throw ObjectLoaderError("\(name): \(problem).")
            }
            var fileBases: [Int] = []
            for module in object.modules {
                let size = (module.length + 1) & ~1
                let base: Int
                if (high + module.length <= highMemory.upperBound + 1) {
                    base = high
                    high += size
                } else if (low + module.length <= tableStart) {
                    base = low
                    low += size
                } else {
                    throw ObjectLoaderError(String(format: "%@ needs >%04X bytes, more than is free.", name, module.length))
                }
                fileBases.append(base)
                program.modules.append(Module(file: name, name: module.name, address: base, length: module.length))
            }
            bases.append(fileBases)
        }

        func resolve(_ value: TIObjectFile.Value, _ file: Int) -> Int {
            return (value.value + (value.module.map { bases[file][$0] } ?? 0)) & 0xffff
        }

        var loaded = Set<Int>()
        for (index, file) in files.enumerated() {
            for word in file.object.words {
                let address = resolve(word.at, index)
                // An odd address loads the word there, as MOV does
                guard isLoadable(address & 0xfffe) else {
                    throw ObjectLoaderError(String(format: "%@ loads at >%04X, which isn't in the memory expansion.", file.name, address))
                }
                program.setWord(address & 0xfffe, resolve(word.word, index))
                loaded.insert(address & 0xfffe)
            }
            for symbol in file.object.definitions {
                guard known[symbol.name] == nil else {
                    throw ObjectLoaderError("\(file.name) defines \(symbol.name), which is already defined.")
                }
                let address = resolve(symbol.address, index)
                known[symbol.name] = address
                program.symbols.append(Symbol(name: symbol.name, address: address))
            }
            if let entry = file.object.entry, program.entry == nil {
                program.entry = resolve(entry, index)
            }
        }

        for (index, file) in files.enumerated() {
            for reference in file.object.references {
                // Absolute 0: never used
                guard reference.address.module != nil || reference.address.value != 0 else { continue }
                guard let target = known[reference.name] ?? equates[reference.name] else {
                    throw ObjectLoaderError(utilities == nil && utilityNames.contains(reference.name)
                        ? "\(file.name) uses \(reference.name), one of the Editor/Assembler's utilities. Insert the Editor/Assembler cartridge first."
                        : "\(file.name) uses \(reference.name), which no file here defines.")
                }
                let external = Symbol(name: reference.name, address: target)
                if (!program.symbols.contains(external) && !program.externals.contains(external)) {
                    program.externals.append(external)
                }
                var at = resolve(reference.address, index)
                var seen = Set<Int>()
                repeat {
                    guard loaded.contains(at), seen.insert(at).inserted, let hi = program.memory[at], let lo = program.memory[at + 1] else {
                        throw ObjectLoaderError(String(format: "%@: the uses of %@ are damaged at >%04X.", file.name, reference.name, at))
                    }
                    program.setWord(at, target)
                    at = (Int(hi) << 8) | Int(lo)
                } while (at != 0)
            }
        }

        // The REF/DEF table and pointers, so the Editor/Assembler and CALL LINK find the program
        if (utilities != nil) {
            let table = tableStart - 8 * program.symbols.count
            guard table >= low else {
                throw ObjectLoaderError("There are too many DEFs for the memory left.")
            }
            for (index, symbol) in program.symbols.enumerated() {
                let entry = tableStart - 8 * (index + 1)
                for (i, byte) in symbol.name.padding(toLength: 6, withPad: " ", startingAt: 0).utf8.prefix(6).enumerated() {
                    program.memory[entry + i] = byte
                }
                program.setWord(entry + 6, symbol.address)
            }
            for (i, value) in [program.entry ?? 0, high, highMemory.upperBound, low, table].enumerated() {
                program.setWord(entryPointer + 2 * i, value)
            }
        }
        return program
    }

    /// Option 5: the files of one program, from its first, each at the address in its header.
    /// The first file's address is the entry.
    static func chain(_ files: [(name: String, image: [UInt8])], utilities: Utilities?, sibling: (String) -> [UInt8]?) throws -> Program {
        let picked = Dictionary(files.map { ($0.name, $0.image) }, uniquingKeysWith: { first, _ in first })
        func find(_ name: String) -> [UInt8]? { picked[name] ?? sibling(name) }

        // Back to the first file, when a later one was picked
        guard var first = files.first else { throw ObjectLoaderError("There is nothing to load.") }
        var steps = 0
        while let name = TIFileDecoder.chainName(first.name, step: -1), let image = find(name), steps < 32,
              TIFileDecoder.memoryImageHeader(image)?.more == true, TIFileDecoder.basicHeader(image) == nil {
            first = (name, image)
            steps += 1
        }
        let (images, problem) = TIFileDecoder.memoryImages(first.name, first.image, next: find)
        if let problem = problem {
            throw ObjectLoaderError("The program that starts with \(first.name) is incomplete: \(problem).")
        }
        if let other = files.first(where: { file in !images.contains { $0.name == file.name } }) {
            throw ObjectLoaderError("\(other.name) isn't part of the program that starts with \(first.name).")
        }

        var program = Program(memory: utilities?.memory ?? [:], entry: images[0].header.load)
        for image in images {
            let bytes = image.bytes
            for (i, byte) in bytes.enumerated() {
                let address = image.header.load + i
                guard isLoadable(address) else {
                    // Padding past the program, when the length counts the header
                    if (i >= image.header.length - 6) {
                        break
                    }
                    throw ObjectLoaderError(String(format: "%@ loads at >%04X, which isn't in the memory expansion.", image.name, address & 0xffff))
                }
                program.memory[address] = byte
            }
            program.modules.append(Module(file: image.name, name: "", address: image.header.load, length: bytes.count))
        }
        return program
    }

    /// The Mac file name of a program's file named `name`, given the picked file's: `GAME1.tfi`
    /// is GAME1, and its GAME2 is `GAME2.tfi`
    static func siblingFileName(_ name: String, of fileName: String) -> String {
        let suffix = (fileName as NSString).pathExtension
        return suffix.isEmpty ? name : "\(name).\(suffix)"
    }
}

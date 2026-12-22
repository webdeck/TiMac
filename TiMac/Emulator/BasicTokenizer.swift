//
//  BasicTokenizer.swift
//  TiMac
//
//  Turns BASIC source text into the program TI BASIC and Extended BASIC load, for the .bas, .xb
//  and .b99 files of a folder disk: the reverse of TIFileDecoder.detokenize, with its tables.
//

import Foundation


enum BasicTokenizer {

    struct SourceError: Error {
        let message: String
    }

    struct Line: Equatable {
        let number: Int
        /// Without the closing >00
        let tokens: [UInt8]
    }

    /// The largest program saved as a PROGRAM file, which has to fit in VDP RAM to load (with the
    /// default CALL FILES(3)). Longer ones use Extended BASIC's INT/VAR 254 format.
    static let largestImage = 46 * 256

    private static let wordTokens = Dictionary(uniqueKeysWithValues: TIFileDecoder.keywords.map { ($1, $0) })
    private static let symbolTokens = Dictionary(uniqueKeysWithValues: TIFileDecoder.symbols.map { ($1.utf8.first!, $0) })

    private enum Token {
        static let separator: UInt8 = 0x82, tailRemark: UInt8 = 0x83
        static let go: UInt8 = 0x85, data: UInt8 = 0x93, rem: UInt8 = 0x9a, call: UInt8 = 0x9d, sub: UInt8 = 0xa1, image: UInt8 = 0xa3
        static let to: UInt8 = 0xb1, comma: UInt8 = 0xb3
        static let quoted: UInt8 = 0xc7, unquoted: UInt8 = 0xc8, lineNumber: UInt8 = 0xc9
    }

    /// Words a line number follows: GOTO, GOSUB, RETURN, BREAK, UNBREAK, RESTORE, ERROR, RUN,
    /// THEN, ELSE, USING
    private static let takesLineNumber: Set<UInt8> = [0x86, 0x87, 0x88, 0x8e, 0x8f, 0x94, 0xa5, 0xa9, 0xb0, 0x81, 0xed]
    /// Those that take a list of them: GOTO, GOSUB, BREAK, UNBREAK
    private static let takesLineList: Set<UInt8> = [0x86, 0x87, 0x8e, 0x8f]


    // MARK: Source to lines

    /// The program's lines, by number. A repeated number replaces the earlier line, as typing it does.
    /// `source` is the text's lines, a byte per character.
    static func parse(_ source: [[UInt8]]) throws -> [Line] {
        var lines: [Int: Line] = [:]
        for (index, bytes) in source.enumerated() {
            var i = skipSpaces(bytes, 0)
            if (i == bytes.count) {
                continue
            }
            let digits = bytes[i...].prefix(while: isDigit)
            i += digits.count
            guard let number = Int(String(decoding: digits, as: UTF8.self)), (0...32767).contains(number) else {
                throw SourceError(message: "text line \(index + 1) has no line number up to 32767")
            }
            let tokens: [UInt8]
            do {
                tokens = try tokenize(Array(bytes[skipSpaces(bytes, i)...]))
            } catch let error as SourceError {
                throw SourceError(message: "line \(number) \(error.message)")
            }
            // The length byte counts the closing >00
            guard tokens.count <= 254 else {
                throw SourceError(message: "line \(number) is too long")
            }
            lines[number] = Line(number: number, tokens: tokens)
        }
        guard !lines.isEmpty else {
            throw SourceError(message: "it has no program lines")
        }
        return lines.values.sorted { $0.number < $1.number }
    }

    private static func isDigit(_ c: UInt8) -> Bool { return c >= 0x30 && c <= 0x39 }
    private static func isNameStart(_ c: UInt8) -> Bool {
        // The TI's letters include @ [ \ ] _
        return (c >= 0x40 && c <= 0x5d) || c == 0x5f || (c >= 0x61 && c <= 0x7a)
    }
    private static func upper(_ c: UInt8) -> UInt8 { return (c >= 0x61 && c <= 0x7a) ? c - 0x20 : c }

    private static func skipSpaces(_ text: [UInt8], _ start: Int) -> Int {
        var i = start
        while (i < text.count && (text[i] == 0x20 || text[i] == 0x09)) {
            i += 1
        }
        return i
    }

    private static func trimmed(_ text: ArraySlice<UInt8>) -> [UInt8] {
        var result = Array(text)
        while (result.last == 0x20 || result.last == 0x09) {
            result.removeLast()
        }
        return result
    }

    /// One line's statements, without its number.
    private static func tokenize(_ text: [UInt8]) throws -> [UInt8] {
        var out: [UInt8] = []
        var i = 0
        /// The word whose line numbers may follow, and the last token
        var lineNumberWord: UInt8? = nil
        var previous: UInt8 = 0

        func string(_ kind: UInt8, _ bytes: [UInt8]) throws {
            guard bytes.count <= 255 else {
                throw SourceError(message: "has a string that's too long")
            }
            out += [kind, UInt8(bytes.count)] + bytes
        }
        /// A quoted string from its opening quote; two quotes inside it are one
        func quotedString() throws {
            var bytes: [UInt8] = []
            i += 1
            while (true) {
                guard i < text.count else {
                    throw SourceError(message: "has a string without a closing quote")
                }
                if (text[i] == 0x22) {
                    guard i + 1 < text.count, text[i + 1] == 0x22 else { break }
                    i += 1
                }
                bytes.append(text[i])
                i += 1
            }
            i += 1
            try string(Token.quoted, bytes)
        }

        while (true) {
            i = skipSpaces(text, i)
            guard i < text.count else { break }
            let c = text[i]
            if (c == 0x22) {
                try quotedString()
                (previous, lineNumberWord) = (Token.quoted, nil)
            } else if (isDigit(c) || c == 0x2e) {
                let digits = Array(text[i...].prefix(while: isDigit))
                if (lineNumberWord != nil && !digits.isEmpty) {
                    guard let number = Int(String(decoding: digits, as: UTF8.self)), (1...32767).contains(number) else {
                        throw SourceError(message: "refers to a line number that's out of range")
                    }
                    out += [Token.lineNumber, UInt8(number >> 8), UInt8(number & 0xff)]
                    i += digits.count
                    previous = Token.lineNumber
                    continue
                }
                let start = i
                while (i < text.count && (isDigit(text[i]) || text[i] == 0x2e)) {
                    i += 1
                }
                // An exponent, but not the E of ELSE
                if (i < text.count && upper(text[i]) == 0x45) {
                    var j = i + 1
                    if (j < text.count && (text[j] == 0x2b || text[j] == 0x2d)) {
                        j += 1
                    }
                    if (j < text.count && isDigit(text[j])) {
                        i = j
                        while (i < text.count && isDigit(text[i])) {
                            i += 1
                        }
                    }
                }
                try string(Token.unquoted, text[start..<i].map(upper))
                previous = Token.unquoted
            } else if (isNameStart(c)) {
                let start = i
                while (i < text.count && (isNameStart(text[i]) || isDigit(text[i]))) {
                    i += 1
                }
                if (i < text.count && text[i] == 0x24) {
                    i += 1
                }
                let word = text[start..<i].map(upper)
                if (previous == Token.call || previous == Token.sub) {
                    // A subprogram's name, even one spelled like a keyword
                    try string(Token.unquoted, word)
                    previous = Token.unquoted
                    continue
                }
                guard let token = wordTokens[String(decoding: word, as: UTF8.self)] else {
                    out += word
                    (previous, lineNumberWord) = (0, nil)
                    continue
                }
                out.append(token)
                switch (token) {
                case Token.rem:
                    out += trimmed(text[i...])
                    return out
                case Token.data:
                    try dataItems()
                case Token.image:
                    i = skipSpaces(text, i)
                    if (i < text.count && text[i] == 0x22) {
                        try quotedString()
                    } else {
                        try string(Token.unquoted, trimmed(text[i...]))
                        i = text.count
                    }
                default:
                    break
                }
                if (previous == Token.go && (token == Token.to || token == Token.sub)) {
                    // GO TO and GO SUB
                    (previous, lineNumberWord) = (0, 0x86)
                } else {
                    (previous, lineNumberWord) = (token, takesLineNumber.contains(token) ? token : nil)
                }
            } else if (c == 0x21) {
                out += [Token.tailRemark] + trimmed(text[(i + 1)...])
                return out
            } else if (c == 0x3a && i + 1 < text.count && text[i + 1] == 0x3a) {
                // One token even between PRINT items, as Extended BASIC stores it (": :" is two)
                out.append(Token.separator)
                i += 2
                (previous, lineNumberWord) = (0, nil)
            } else if let token = symbolTokens[c] {
                out.append(token)
                i += 1
                previous = token
                if !(token == Token.comma && lineNumberWord.map(takesLineList.contains) == true) {
                    lineNumberWord = nil
                }
            } else {
                throw SourceError(message: "has a character BASIC doesn't use outside strings (\(c >= 0x20 && c < 0x7f ? String(UnicodeScalar(c)) : String(format: ">%02X", c)))")
            }
        }
        return out

        /// DATA's items: quoted strings, or text up to the next comma
        func dataItems() throws {
            while (true) {
                i = skipSpaces(text, i)
                guard i < text.count else { return }
                if (text[i] == 0x2c) {
                    out.append(Token.comma)
                    i += 1
                } else if (text[i] == 0x22) {
                    try quotedString()
                } else {
                    let end = text[i...].firstIndex(of: 0x2c) ?? text.count
                    try string(Token.unquoted, trimmed(text[i..<end]))
                    i = end
                }
            }
        }
    }


    // MARK: Lines to a file

    /// The program as a file: a PROGRAM image, or Extended BASIC's long format when it's too big.
    static func file(_ lines: [Line]) throws -> TIFilesImage {
        let size = lines.reduce(0) { $0 + 4 + $1.tokens.count + 2 }
        let isLong = size + 8 > largestImage
        // The last byte the program uses: the top of VDP RAM below the disk buffers, or of the 32K
        let top = isLong ? 0xffe7 : 0x37d7
        guard size <= 0xffe7 - 0xa040 else {
            throw SourceError(message: "it's too big for Extended BASIC's memory (\(size) bytes)")
        }
        let start = top - size + 1
        let tableEnd = start + lines.count * 4 - 1
        // The line table runs from the highest line number down, and the lines the same way
        var table: [UInt8] = []
        var body: [UInt8] = []
        for line in lines.reversed() {
            let address = tableEnd + 1 + body.count + 1
            table += word(line.number) + word(address)
            body += [UInt8(line.tokens.count + 1)] + line.tokens + [0]
        }
        let memory = table + body
        if (!isLong) {
            let image = word(tableEnd ^ start) + word(tableEnd) + word(start) + word(top) + memory
            let sectors = (image.count + 255) / 256
            return TIFilesImage(name: nil, flags: 0x01, recordsPerSector: 0, sectors: sectors, eofOffset: UInt8(image.count % 256),
                                recordLength: 0, level3: (0, 0), data: padded(image, sectors))
        }
        var records = [[0xab, 0xcd] + word(start) + word(tableEnd) + word(tableEnd ^ start) + word(top)]
        for offset in stride(from: 0, to: memory.count, by: 254) {
            records.append(Array(memory[offset..<min(memory.count, offset + 254)]))
        }
        let data = records.flatMap { padded([UInt8($0.count)] + $0 + [0xff], 1) }
        return TIFilesImage(name: nil, flags: 0x82, recordsPerSector: 1, sectors: records.count, eofOffset: UInt8(records.last!.count + 1),
                            recordLength: 254, level3: (UInt8(records.count & 0xff), UInt8(records.count >> 8)), data: data)
    }

    private static func word(_ value: Int) -> [UInt8] { return [UInt8(value >> 8), UInt8(value & 0xff)] }

    private static func padded(_ bytes: [UInt8], _ sectors: Int) -> [UInt8] {
        return bytes + [UInt8](repeating: 0, count: sectors * 256 - bytes.count)
    }


    // MARK: A file to source

    /// The source text of a saved program, one ASCII line each; nil when it isn't an unprotected BASIC
    /// program or its listing wouldn't turn back into the same program (control characters in
    /// strings, for example).
    static func source(_ file: TIFilesImage) -> [String]? {
        guard let lines = programLines(file), !lines.isEmpty else {
            return nil
        }
        let text = lines.map { "\($0.number) " + TIFileDecoder.detokenize($0.tokens).0 }
        func comparable(_ lines: [Line]) -> [Line] {
            // Spaces ending a remark aren't listed
            return lines.map { Line(number: $0.number, tokens: trimmed($0.tokens[...])) }
        }
        guard let again = try? parse(text.map { Array($0.utf8) }), comparable(again) == comparable(lines) else {
            return nil
        }
        return text
    }

    private static func programLines(_ file: TIFilesImage) -> [Line]? {
        func u16(_ bytes: [UInt8], _ i: Int) -> Int { return Int(bytes[i]) << 8 | Int(bytes[i + 1]) }
        var memory: [UInt8] = []
        let start: Int, end: Int
        if (file.flags & 0x83 == 0x01) {
            let used = file.data.count - (file.eofOffset == 0 ? 0 : 256 - Int(file.eofOffset))
            guard used >= 8 else { return nil }
            end = u16(file.data, 2)
            start = u16(file.data, 4)
            guard u16(file.data, 0) == end ^ start else { return nil }
            memory = Array(file.data[8..<used])
        } else if (file.flags & 0x83 == 0x82 && file.recordLength == 254 && file.sectors >= 2) {
            guard file.data[0] == 10, u16(file.data, 1) == 0xabcd else { return nil }
            let a = u16(file.data, 3), b = u16(file.data, 5)
            guard u16(file.data, 7) == a ^ b else { return nil }
            (start, end) = (min(a, b), max(a, b))
            for sector in 1..<file.sectors {
                let base = sector * 256
                guard file.data[base] <= 254 else { return nil }
                memory += file.data[(base + 1)..<(base + 1 + Int(file.data[base]))]
            }
        } else {
            return nil
        }
        guard end > start, (end - start + 1) % 4 == 0, end - start < memory.count else { return nil }
        var lines: [Line] = []
        for entry in stride(from: 0, to: end - start + 1, by: 4) {
            let offset = u16(memory, entry + 2) - start
            guard offset >= 1, offset < memory.count else { return nil }
            let length = Int(memory[offset - 1])
            guard length >= 1, offset + length <= memory.count, memory[offset + length - 1] == 0 else { return nil }
            lines.append(Line(number: u16(memory, entry), tokens: Array(memory[offset..<(offset + length - 1)])))
        }
        return lines.sorted { $0.number < $1.number }
    }
}

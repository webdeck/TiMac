//
//  main.swift
//  A standalone check of PCodeDisassembler and PSystemVolume. Run tools/pcode-check/run.sh.
//  Every p-code procedure must decode exactly to its end, with no unused opcodes.
//

import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failures += 1; print("FAILED: \(what)") }
}
func text(_ bytes: [UInt8], at address: Int = 0x1000) -> String {
    let line = PCodeDisassembler.line(at: address) { $0 - address < bytes.count ? bytes[$0 - address] : 0xff }
    check(line.bytes.count == bytes.count, "\(bytes) is \(line.bytes.count) bytes")
    return line.text
}
check(text([0x00]) == "SLDC0", "SLDC0")
check(text([0x1f]) == "SLDC31", "SLDC31")
check(text([0x20]) == "SLDL1", "SLDL1")
check(text([0x3f]) == "SLDO16", "SLDO16")
check(text([0x77, 0x05]) == "SCXG8   5", "SCXG8")
check(text([0x81, 0xfe, 0xff]) == "LDCI    -2", "LDCI is low byte first")
check(text([0x87, 0x7f]) == "LDL     127", "B, one byte")
check(text([0x87, 0x81, 0x02]) == "LDL     258", "B, two bytes, high first")
check(text([0x8a, 0xfe]) == "UJP     >1000", "a jump to itself")
check(text([0x8b, 0x00, 0x01]) == "JPL     >1103", "JPL")
check(text([0xd4, 0x80]) == "FJP     >0F82", "FJP back")
check(text([0xb9, 1, 2, 0x83, 0x04]) == "EQBYT   1,2,772", "EQBYT")
check(text([0xf4]) == "STRL", "the last name")
check(text([0xf5]) == "DATA >F5", "unused")
check(PSystemVolume.date(0xa875) == "7-May-84", "date")
check(PSystemVolume.text([UInt8](repeating: 0, count: 1024) + [0x10, 34, 0x41, 0x0d, 0x42, 0, 0]) == ["  A", "B"], "text")

/// Decodes a segment's p-code procedures. Returns how many there were.
func decode(_ segment: PCodeSegment, _ what: String, read: (Int) -> UInt8) -> Int {
    var count = 0
    for procedure in segment.procedures where !procedure.isNative {
        count += 1
        var address = procedure.start
        var last: UInt8 = 0
        while (address < procedure.end) {
            // Padding to a word boundary
            if last == PCodeDisassembler.rpu, address == procedure.end - 1 { address += 1; break }
            let line = PCodeDisassembler.line(at: address, read: read)
            last = line.bytes[0]
            // Each GROM holds 6K of its 8K, so code crosses the gap with a jump
            if line.bytes[0] == 0x8b, what.hasPrefix("GROM"), let target = Int(line.text.suffix(4), radix: 16), target > address + 0x7f0 {
                address = target
                continue
            }
            // XDISK.CODE fills an unreached stretch with >FB
            check(!line.text.hasPrefix("DATA") || line.bytes[0] == 0xfb, "\(what) procedure \(procedure.number): \(line.text) at \(String(address, radix: 16))")
            address += line.bytes.count
            if line.bytes[0] == PCodeDisassembler.native { address = procedure.end }
        }
        check(address == procedure.end, "\(what) procedure \(procedure.number) ends at \(address), not \(procedure.end)")
        check(procedure.exitIC >= procedure.start && procedure.exitIC < procedure.end, "\(what) procedure \(procedure.number) exit \(procedure.exitIC)")
    }
    return count
}

for path in CommandLine.arguments.dropFirst() {
    let data = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: path)))
    let name = (path as NSString).lastPathComponent
    if path.hasSuffix(".bin") {
        var segments = 0, procedures = 0
        for at in stride(from: 0, to: data.count - 24, by: 2) where data[at + 12] == 0 && data[at + 13] == 1 && data[(at + 4)..<(at + 12)].allSatisfy({ $0 >= 0x20 && $0 < 0x60 }) {
            guard let segment = PCodeSegment(size: data.count - at, read: { data[at + $0] }) else { continue }
            segments += 1
            procedures += decode(segment, "GROM \(segment.name)") { data[at + $0] }
            // Looking back from every address must find this segment, not chance bytes in between
            for procedure in segment.procedures {
                for address in (at + procedure.start)..<(at + procedure.end) where address & 0x1fff < 0x1800 {
                    let found = PCodeSegment.containing(address) { data[$0] }
                    check(found?.base == at && found?.procedure.number == procedure.number,
                          "GROM \(String(address, radix: 16)) is in \(segment.name) \(procedure.number), not \(found?.segment.name.debugDescription ?? "none") \(found?.procedure.number ?? 0)")
                }
            }
        }
        check(segments > 0, "\(name) has no segments")
        print("\(name): \(segments) segments, \(procedures) p-code procedures")
        continue
    }
    guard let disk = TISectorDump.load(floppyFile: data, fileExtension: (path as NSString).pathExtension),
          let catalog = TIDiskCatalog.read(disk), catalog.isPSystem else {
        check(false, "\(name) isn't a p-System volume")
        continue
    }
    print(catalog.listing())
    for file in catalog.root.files {
        let bytes = file.dataSectors.flatMap { disk.readSector($0)! }
        guard file.pSystem!.kind == 2 else { continue }
        let listing = PSystemVolume.code(bytes) ?? []
        check(!listing.isEmpty, "\(name) \(file.name) has no listing")
        var procedures = 0, segments = 0
        for i in 0..<16 {
            let start = (Int(bytes[i * 4]) << 8 | Int(bytes[i * 4 + 1])) * 512, size = (Int(bytes[i * 4 + 2]) << 8 | Int(bytes[i * 4 + 3])) * 2
            guard size > 0, start + size <= bytes.count, let segment = PCodeSegment(size: size, read: { bytes[start + $0] }) else { continue }
            segments += 1
            procedures += decode(segment, "\(file.name) \(segment.name)") { start + $0 < bytes.count ? bytes[start + $0] : 0 }
        }
        print("  \(file.name): \(segments) segments, \(procedures) p-code procedures"
              + (segments == 0 ? "; its listing: \(listing.prefix(6))" : ""))
    }
}
print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)

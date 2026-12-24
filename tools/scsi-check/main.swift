import Foundation
final class RAMImage: ATAImage {
    var d: [UInt8]; init(_ n: Int) { d = .init(repeating: 0, count: n*512) }
    var sectorCount: Int { d.count/512 }; var cylinders: Int {1}; var heads: Int {1}; var sectorsPerTrack: Int {1}
    var isWritable = true
    func read(_ l: Int) -> [UInt8]? { l >= 0 && l < sectorCount ? Array(d[l*512..<l*512+512]) : nil }
    func write(_ l: Int, _ b: [UInt8]) -> Bool { d.replaceSubrange(l*512..<l*512+512, with: b); return true }
    func close() {}
}
func check(_ c: Bool, _ m: String, line: Int = #line) { if !c { print("FAIL line \(line): \(m)"); exit(1) } }
let c = NCR5380(); let img = RAMImage(100)
c.devices[2] = SCSIDisk(id: 2, url: URL(fileURLWithPath: "/x"), image: img)

// The driver's own steps (MDOS SCSILL/SCSIDRCT/SCSIDMA2)
func select(_ id: Int) -> Bool {
    c.write(0, 0x80); c.write(2, 0); c.write(2, 1)
    check(c.read(1) & 0x40 != 0 && c.read(1) & 0x20 == 0, "arbitration")
    check(c.read(0) == 0x80, "ID on the bus")
    c.write(1, 4); c.write(3, 0); c.write(0, 0x80 | 1 << UInt8(id)); c.write(1, 0x0d); c.write(2, 0); c.write(1, 5)
    let ok = c.read(4) & 0x40 != 0
    c.write(1, 0); return ok
}
func pioOut(_ b: [UInt8], _ phase: UInt8) {
    c.write(3, phase); c.write(1, 1)
    for x in b { check(c.read(4) & 0x20 != 0, "REQ"); check(c.read(5) & 8 != 0, "phase"); c.write(0, x); c.write(1, 0x11); check(c.read(4) & 0x20 == 0, "REQ off"); c.write(1, 1) }
    c.write(1, 0)
}
func pioIn(_ n: Int, _ phase: UInt8) -> [UInt8] {
    c.write(3, phase)
    return (0..<n).map { _ in check(c.read(4) & 0x20 != 0 && c.read(5) & 8 != 0, "REQ/phase"); let v = c.read(0); c.write(1, 0x10); check(c.read(4) & 0x20 == 0, "REQ off"); c.write(1, 0); return v }
}
func finish() -> UInt8 { check(c.read(4) & 0x1c == 0x0c, "status phase"); let s = pioIn(1, 3)[0]; check(pioIn(1, 7)[0] == 0, "message"); check(c.read(4) & 0x40 == 0, "bus free"); return s }
enum Mode: CaseIterable { case pio, dma, block }
func dataOut(_ b: [UInt8], _ m: Mode) {
    if m == .pio { return pioOut(b, 0) }
    c.write(3, 0); c.write(1, 1); c.write(2, m == .block ? 0x82 : 2); c.write(5, 0)
    for (i, x) in b.enumerated() { check(c.drq, "DRQ \(i)"); c.dmaWrite(x, eop: m == .block && i == b.count-1) }
    if m == .block { check(c.read(5) & 0x80 != 0, "end of DMA") }
    check(c.irq, "mismatch IRQ"); c.write(2, 0); _ = c.read(7); check(!c.irq && !c.drq, "lines clear"); c.write(1, 0)
}
func dataIn(_ n: Int, _ m: Mode) -> [UInt8] {
    if m == .pio { return pioIn(n, 1) }
    c.write(3, 1); c.write(2, m == .block ? 0x82 : 2); c.write(7, 0)
    let r = (0..<n).map { i -> UInt8 in check(c.drq, "DRQ \(i)"); return c.dmaRead(eop: m == .block && i == n-1) }
    check(!c.drq, "no DRQ after the last byte")
    if m == .block { check(c.read(5) & 0x80 != 0, "end of DMA") }
    c.write(2, 0); _ = c.read(7); check(!c.irq, "irq clear"); return r
}
c.write(1, 0x80); check(c.irq, "reset IRQ"); c.write(1, 0); _ = c.read(7); check(!c.irq, "cleared")
check(!select(3), "nobody at 3"); check(c.read(4) & 0x40 == 0, "free")
for (k, m) in Mode.allCases.enumerated() {
    let b = (0..<1536).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ k) }
    check(select(2), "select"); pioOut([0x0a, 0, 0, 5, 3, 0], 2); dataOut(b, m); check(finish() == 0, "write status")
    check(Array(img.d[5*512..<8*512]) == b, "written \(m)")
    check(select(2), "select"); pioOut([0x28, 0, 0, 0, 0, 5, 0, 0, 3, 0], 2); check(dataIn(1536, m) == b, "read \(m)"); check(finish() == 0, "read status")
}
// Errors and sense
check(select(2), "s"); pioOut([0x08, 0, 0, 99, 2, 0], 2); check(finish() == 2, "past the end")
check(select(2), "s"); pioOut([3, 0, 0, 0, 18, 0], 2); let sn = pioIn(18, 1); check(sn[2] == 5 && sn[12] == 0x21, "sense"); check(finish() == 0, "")
img.isWritable = false
check(select(2), "s"); pioOut([0x0a, 0, 0, 0, 1, 0], 2); check(finish() == 2, "write protect")
check(select(2), "s"); pioOut([0x25, 0,0,0,0,0,0,0,0,0], 2); check(pioIn(8, 1) == [0,0,0,99,0,0,2,0], "capacity"); check(finish() == 0, "")
check(select(2), "s"); pioOut([0x12, 0x20, 0, 0, 36, 0], 2); check(pioIn(36, 1)[0] == 0x7f, "LUN 1"); check(finish() == 0, "")
// State round trip mid-transfer
check(select(2), "s"); pioOut([0x08, 0, 0, 5, 1, 0], 2); let half = pioIn(100, 1)
let j = try! JSONEncoder().encode(c.state); c.reset(); c.restore(try! JSONDecoder().decode(NCR5380.State.self, from: j))
check(half + pioIn(412, 1) == Array(img.d[5*512..<6*512]), "restored transfer"); check(finish() == 0, "")

// CD
func cueError(_ s: String, _ f: [String: Data] = ["a.bin": Data(count: 2352*300)]) -> Bool { do { _ = try CDImage(cue: s) { f[$0] }; return false } catch { return true } }
var bin = Data()
for i in 0..<100 { var s = Data(count: 2352); s[16] = UInt8(i); s[2063] = 0xee; bin.append(s) }
for i in 0..<200 { bin.append(Data((0..<588).flatMap { _ in [UInt8(i), 0x01, UInt8(i), 0x02] })) }
let cue = "REM x\r\nFILE \"C:\\rips\\a b.bin\" BINARY\r\n  TRACK 01 MODE1/2352\r\n    INDEX 01 00:00:00\r\n  TRACK 02 AUDIO\r\n    INDEX 00 00:01:25\r\n    INDEX 01 00:01:50\r\n  TRACK 03 AUDIO\r\n    PREGAP 00:02:00\r\n    INDEX 01 00:02:50\r\n"
let cd = try! CDImage(cue: cue) { $0 == "a b.bin" ? bin : nil }
check(cd.tracks.map(\.start) == [0, 125, 350] && cd.sectorCount == 450, "tracks \(cd.tracks) \(cd.sectorCount)")
let d9 = cd.readData(9)!; check(d9[0] == 9 && d9[2047] == 0xee && d9.count == 2048, "data"); check(cd.readData(130) == nil, "audio is not data")
var fr = [Int16](repeating: 0, count: 1176); cd.readAudio(125, into: &fr); check(fr[0] == 0x0119 && fr[1175] == 0x0219, "audio \(fr[0])")
cd.readAudio(250, into: &fr); check(fr[0] == 0, "gap"); cd.readAudio(350, into: &fr); check(fr[0] == 0x0164, "track 3 \(fr[0])")
let H = "FILE \"a.bin\" BINARY\n"
check(!cueError(H + "TRACK 01 AUDIO\nINDEX 01 00:00:00"), "good")
for bad in ["", "TRACK 01 AUDIO", H, H + "TRACK 01 AUDIO", H + "TRACK 00 AUDIO\nINDEX 01 00:00:00", H + "TRACK 01 CDG\nINDEX 01 00:00:00",
            H + "TRACK 01 AUDIO\nINDEX 01 00:00:75", H + "TRACK 01 AUDIO\nINDEX 01 -1:00:00", H + "TRACK 01 AUDIO\nINDEX 01 09:00:00",
            H + "TRACK 01 AUDIO\nINDEX 01 00:01:00\nTRACK 02 AUDIO\nINDEX 01 00:00:10", H + "TRACK 01 AUDIO\nINDEX 01 00:00:00\nTRACK 03 AUDIO\nINDEX 01 00:01:00",
            H + "TRACK 01 AUDIO\nINDEX 00 00:01:00\nINDEX 01 00:00:00", "FILE \"b.bin\" BINARY\nTRACK 01 AUDIO\nINDEX 01 00:00:00",
            "FILE \"..\" BINARY\nTRACK 01 AUDIO\nINDEX 01 00:00:00", "FILE \"a.wav\" WAVE", H + "INDEX 01 00:00:00", H + "TRACK 01 AUDIO\nINDEX 01 00:00:00\nTRACK 02 AUDIO\nINDEX 01 99:59:74"] {
    check(cueError(bad), "accepted: \(bad)")
}
let rom = SCSICDROM(id: 3, url: URL(fileURLWithPath: "/y"), image: cd); c.devices[3] = rom
func cmd(_ cdb: [UInt8], _ n: Int = 0) -> ([UInt8], UInt8) { check(select(3), "cd select"); pioOut(cdb, 2); let d = n > 0 ? pioIn(n, 1) : []; return (d, finish()) }
let toc = cmd([0x43,0,0,0,0,0,0,0,100,0], 36).0; check(toc[0...3] == [0,34,1,3] && toc[34] == 1 && toc[35] == 0xc2, "TOC \(toc)")
check(cmd([0x28,0,0,0,0,9,0,0,1,0], 2048).0[0] == 9, "read"); check(cmd([0x28,0,0,0,0,200,0,0,1,0]).1 == 2, "read audio refused")
check(cmd([0x48,0,0,0,1,1,0,1,1,0]).1 == 2, "data track doesn't play")
check(cmd([0x48,0,0,0,2,1,0,3,1,0]).1 == 0 && rom.audio.state == .playing && rom.audio.end == 450, "play")
var out = [Int16](repeating: 5, count: 1176); rom.mixAudio(into: &out, count: 588, outputRate: 44100, gain: 1); check(out[0] == 0x011e && out[1] == 0x021e && out[1175] == 0x021e && rom.audio.lba == 126, "mix")
check(cmd([0x4b,0,0,0,0,0,0,0,0,0]).1 == 0 && rom.audio.state == .paused, "pause"); check(cmd([0x42,2,0x40,1,0,0,0,0,16,0], 16).0[1] == 0x12, "sub-channel")
_ = cmd([0x4b,0,0,0,0,0,0,0,1,0]); check(rom.audio.state == .playing, "resume")
for _ in 0..<400 { rom.mixAudio(into: &out, count: 588, outputRate: 44100, gain: 1) }; check(rom.audio.state == .completed, "completed")
check(cmd([0x42,2,0,0,0,0,0,0,4,0], 4).0[1] == 0x13, "completed status")
// 512-byte blocks by MODE SELECT
check(select(3), "s"); pioOut([0x15,0,0,0,12,0], 2); pioOut([0,0,0,8,0,0,0,0,0,0,2,0], 0); check(finish() == 0, "mode select")
let tail = cmd([0x28,0,0,0,0,39,0,0,1,0], 512).0; check(tail[511] == 0xee, "512-byte block")
print("ok")

// Run by run.sh, with a temporary folder to work in.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if (!ok) { failures += 1; print("FAILED (line \(line)): \(what)") }
}

struct Sectors: TISectorReader {
    var list: [[UInt8]]
    var sectorCount: Int { list.count }
    func readSector(_ n: Int) -> [UInt8]? { list.indices.contains(n) ? list[n] : nil }
}
typealias F = CF7VolumeFormat
let blank = [UInt8](repeating: 0, count: 256)

// Layout
check(F.cardSector(volume: 1, sector: 0) == 0 && F.cardSector(volume: 3, sector: 5) == 3205, "card sectors")
check(F.volumeCount(cardSectors: 4 * 1600 + 1599) == 4, "a partial volume doesn't count")
var card = [UInt8](repeating: 0xe5, count: 512)
let pattern = (0..<256).map { UInt8($0) }
F.pack(pattern, into: &card)
check(card[0] == 0 && card[2] == 1 && card[510] == 255 && card[1] == 0xe5 && card[511] == 0xe5, "pack keeps the odd bytes")
check(F.unpack(card) == pattern, "unpack")

// An empty volume, as CALL FORMAT writes it
let vib = F.emptyVIB(name: "VOL3")
check(Array(vib[0..<20]) == Array("VOL3      ".utf8) + [0x06, 0x40, 0x20, 0x44, 0x53, 0x4b, 0x20, 0x28, 1, 1], "VIB")
check(vib[0x38] == 3 && vib[0x39] == 0 && vib[0xff] == 0, "bitmap")
check(F.mounts(vib: vib) == [1, 2, 3], "default mounts")
var mounted = vib
mounted.replaceSubrange(F.mountRange, with: [0xaa, 3, 0, 1, 0x01, 0x2c, 0, 3])
check(F.mounts(vib: mounted) == [1, 300, 3], "mounts")

// A 360-sector floppy with a file, loaded into volumes 1 and 2
var floppyVIB = blank
floppyVIB.replaceSubrange(0..<20, with: Array("SMALL     ".utf8) + [0x01, 0x68, 9, 0x44, 0x53, 0x4b, 0x20, 40, 1, 1])
floppyVIB[0x38] = 0x07
for i in (0x38 + 45)..<256 { floppyVIB[i] = 0xff }
var small = Sectors(list: [floppyVIB] + Array(repeating: blank, count: 359))
small.list[359] = pattern
let one = F.volume(from: small, number: 1, oldVIB: mounted), two = F.volume(from: small, number: 2, oldVIB: mounted)
check(one.sectors?.count == 1600 && one.sectors?[359] == pattern && one.sectors?[1599] == blank, "sectors")
check(one.sectors.map { F.mounts(vib: $0[0]) } == [1, 300, 3], "volume 1 keeps its mounts")
check(two.sectors.map { Array($0[0][F.mountRange]) } == [UInt8](repeating: 0, count: 8), "volume 2 has none")
if let v = one.sectors?[0] {
    check(v[10] == 6 && v[11] == 0x40 && v[0x38] == 7 && v[0x38 + 45] == 0 && v[0x38 + 199] == 0, "grown bitmap")
}
var big = small
big.list[0][10] = 0x0b; big.list[0][11] = 0x40
check(F.volume(from: big, number: 1, oldVIB: nil).sectors == nil, "2880 sectors don't fit")
var directories = small
directories.list[0].replaceSubrange(0x14..<0x20, with: Array("DIR1      ".utf8) + [0, 40])
check(F.volume(from: directories, number: 1, oldVIB: nil).sectors == nil, "subdirectories are refused")
check(F.volume(from: Sectors(list: [blank]), number: 1, oldVIB: nil).sectors == nil, "no directory")

// A card file: volume 1 blank, volume 2 the floppy, room for half a third
var file = Data()
func append(_ sector: [UInt8]) { var c = [UInt8](repeating: 0, count: 512); F.pack(sector, into: &c); file.append(contentsOf: c) }
append(mounted)
for _ in 1..<1600 { append(blank) }
two.sectors?.forEach(append)
file.append(Data(count: 800 * 512))
let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("test.cf7")
try file.write(to: url)
let read = TIDiskCatalog.readCF7(url: url)
check(read?.count == 2 && read?.volumes.map(\.number) == [1, 2], "catalogs")
check(read?.volumes.first?.catalog.root.subdirectories.isEmpty == true, "the mounts aren't taken for a directory")

print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)

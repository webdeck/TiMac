// Checks SetupSummary (Manage Favorites and Quick Look) with sample settings
func show(_ t: String, _ c: String, _ s: [String: Any], _ m: [String: String] = [:], cart: String? = nil) -> [String: String] {
    let r = SetupSummary.rows(consoleModel: c, vdpType: "pico9918Pro", cartridge: cart, settings: s, media: m)
    print("==", t); r.forEach { print("  \($0.title): \($0.value)") }
    return Dictionary(uniqueKeysWithValues: r.map { ($0.title, $0.value) })
}
var r = show("4A", "ti99_4a", ["DiskController": "hfdc", "SAMSEnabled": true, "SAMSSize": 4, "TIPIEnabled": true, "TIPIBuiltIn": false, "IDEEnabled": true, "CF7Adapter": "nanopeb", "FORTiEnabled": true, "PGRAMSize": 192, "RS232Card1Enabled": true, "RS232Card2Enabled": true], ["HFDCFloppyBookmark1": "/a/x.dsk", "HFDCHardDiskBookmark1": "/a/h.chd", "IDEBookmark1": "/a/i.img", "CassetteBookmark1": "/a/t.wav", "SCSIBookmark0": "/a/s.img"], cart: "PARSEC")
precondition(r["VDP"] == "PICO9918 PRO" && r["TIPI"] == "Network, CRU >1000" && r["Cards"] == "IDE, FORTi, nanoPEB, PGRAM+, two RS232/PIO" && r["WDS1"] == "h.chd" && r["IDE master"] == "i.img" && r["SCSI 0"] == nil && r["CS1"] == "t.wav")
r = show("old state", "ti99_4a", [:], ["HFDCFloppyBookmark1": "/a/x.dsk"]); precondition(r["Memory"] == "32K" && r["DSK1"] == "x.dsk")
r = show("drives of cards that are off", "ti99_4a", ["DiskController": "none"], ["HFDCFloppyBookmark1": "/a/x.dsk", "IDEBookmark1": "/a/i.img", "CF7Bookmark": "/a/c.img"])
precondition(r["DSK1"] == nil && r["IDE master"] == nil && r["CF"] == nil && r["Cards"] == nil)
print("all ok")

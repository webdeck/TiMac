// Checks SetupSummary (Manage Favorites and Quick Look) with sample settings
func show(_ t: String, _ c: String, _ s: [String: Any], _ m: [String: String] = [:], vdp: String = "pico9918Pro", cart: String? = nil) -> [String: String] {
    let r = SetupSummary.rows(consoleModel: c, vdpType: vdp, cartridge: cart, settings: s, media: m)
    print("==", t); r.forEach { print("  \($0.title): \($0.value)") }
    return Dictionary(uniqueKeysWithValues: r.map { ($0.title, $0.value) })
}
var r = show("your GenMod", "genmod", ["GeneveBootROM": "PFM 512", "TIPIEnabled": true, "TIPICRUAddress": 6144, "DiskController": "none", "Memory32kEnabled": true, "SAMSEnabled": true, "PCodeCardEnabled": true, "IDEEnabled": false], ["HFDCFloppyBookmark1": "/a/x.dsk", "IDEBookmark1": "/a/i.img", "CassetteBookmark1": "/a/t.wav"], vdp: "v9938", cart: "PARSEC")
precondition(r["Console"] == "Geneve 9640 GenMod" && r["Boot ROM"] == "PFM 512" && r["VDP"] == "V9938" && r["TIPI"] == "Built in, CRU >1800" && r["Cartridge"] == nil && r["DSK1"] == nil && r["IDE master"] == nil && r["Cards"] == nil && r["CS1"] == nil)
r = show("4A", "ti99_4a", ["DiskController": "hfdc", "SAMSEnabled": true, "SAMSSize": 4, "TIPIEnabled": true, "TIPIBuiltIn": false, "IDEEnabled": true, "CF7Adapter": "nanopeb", "FORTiEnabled": true, "PGRAMSize": 192, "RS232Card1Enabled": true, "RS232Card2Enabled": true], ["HFDCFloppyBookmark1": "/a/x.dsk", "HFDCHardDiskBookmark1": "/a/h.chd", "IDEBookmark1": "/a/i.img", "CassetteBookmark1": "/a/t.wav", "SCSIBookmark0": "/a/s.img"], cart: "PARSEC")
precondition(r["VDP"] == "PICO9918 PRO" && r["TIPI"] == "Network, CRU >1000" && r["Cards"] == "IDE, FORTi, nanoPEB, PGRAM+, two RS232/PIO" && r["WDS1"] == "h.chd" && r["IDE master"] == "i.img" && r["SCSI 0"] == nil && r["CS1"] == "t.wav" && r["Boot ROM"] == nil)
r = show("GenMod, no boot ROM saved", "genmod", [:]); precondition(r["Boot ROM"] == "1.00")
r = show("old state", "ti99_4a", [:], ["HFDCFloppyBookmark1": "/a/x.dsk"]); precondition(r["Memory"] == "32K" && r["DSK1"] == "x.dsk")
print("all ok")

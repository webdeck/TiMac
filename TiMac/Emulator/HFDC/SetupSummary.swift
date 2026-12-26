//
//  SetupSummary.swift
//  TiMac
//
//  What a saved state or a favorite sets up, as titles and values: for Quick Look (TIFilePreview,
//  which can't use the emulator's types) and the Favorites window.
//

import Foundation

enum SetupSummary {
    private static let consoleTitles = ["ti99_4a": "TI-99/4A", "ti99_4qi": "TI-99/4QI", "ti99_4": "TI-99/4"]
    private static let vdpTitles = ["builtIn": "Built-in TMS9918A", "tms9918": "TMS9918", "tms9918a": "TMS9918A",
                                    "f18a": "F18A", "pico9918": "PICO9918", "pico9918Pro": "PICO9918 PRO"]
    private static let controllerTitles = ["none": "None", "tiFDC": "TI Disk Controller", "corcomp": "CorComp Disk Controller", "corcompRevA": "CorComp Disk Controller Rev A", "myarcDDCC": "Myarc Disk Controller", "bwg": "BwG Disk Controller", "hfdc": "Myarc HFDC"]
    /// The app's media bookmark keys (EmulatorStateModel.mediaKeys), as the drives they fill
    private static let mediaNames: [(key: String, name: String)] = (1...4).map { ("HFDCFloppyBookmark\($0)", "DSK\($0)") }
        + (1...3).map { ("HFDCHardDiskBookmark\($0)", "WDS\($0)") }
        + (1...2).map { ("CassetteBookmark\($0)", "CS\($0)") }
        + [("CF7Bookmark", "CF")]
        + [("IDEBookmark1", "IDE master"), ("IDEBookmark2", "IDE slave")]
        + (0...6).map { ("SCSIBookmark\($0)", "SCSI \($0)") }

    private static let cardNames: [(key: String, name: String)] = [
        ("IDEEnabled", "IDE"), ("SCSIEnabled", "SCSI"), ("HorizonEnabled", "Horizon RAMdisk"),
        ("PCodeCardEnabled", "P-Code"), ("HSGPLEnabled", "HSGPL"), ("ThermalPrinterEnabled", "Thermal Printer"),
        ("SIDMaster99Enabled", "SID Master 99"), ("FORTiEnabled", "FORTi"),
        ("Grommy2Enabled", "Grommy2"), ("GRAMKrackerEnabled", "GRAM Kracker")]
    private static let adapterTitles = ["cf7": "CF7+", "nanopeb": "nanoPEB"]

    /// `media` is each bookmark key's file path.
    static func rows(consoleModel: String, vdpType: String, cartridge: String?, settings: [String: Any],
                     media: [String: String]) -> [(title: String, value: String)] {
        var rows: [(String, String)] = []
        let isOn = { (key: String) in settings[key] as? Bool ?? false }
        let mediaName = { (key: String) in media[key].map { ($0 as NSString).lastPathComponent } }
        // States saved before the name was added have only the cartridge's file
        let builtIn = isOn("LoadedModuleIsBundledFinalGROM99") ? "FinalGROM 99" : nil
        if let cartridge = cartridge ?? builtIn ?? mediaName("loadedModuleBookmark") {
            rows.append(("Cartridge", cartridge))
        }
        rows.append(("Console", consoleTitles[consoleModel] ?? consoleModel))
        rows.append(("VDP", vdpTitles[vdpType] ?? vdpType))
        var memory: [String] = []
        if (settings["Memory32kEnabled"] as? Bool ?? true) {
            memory.append("32K")
        }
        if (isOn("SAMSEnabled")) {
            memory.append("SuperAMS \(settings["SAMSSize"] as? Int ?? 1) MB")
        }
        for (key, name) in [("MyarcMemSize", "Myarc"), ("CorCompMemSize", "CorComp")] {
            if let size = settings[key] as? Int, size > 0 {
                memory.append("\(name) \(size)K")
            }
        }
        rows.append(("Memory", memory.isEmpty ? "Console only" : memory.joined(separator: ", ")))
        let controller = settings["DiskController"] as? String
        if let controller {
            rows.append(("Disk controller", controllerTitles[controller] ?? controller))
        }
        if (isOn("TIPIEnabled")) {
            let cru = settings["TIPICRUAddress"] as? Int ?? 0
            rows.append(("TIPI", ((settings["TIPIBuiltIn"] as? Bool ?? true) ? "Built in" : "Network")
                         + String(format: ", CRU >%04X", cru == 0 ? 0x1000 : cru)))
        }
        let adapter = settings["CF7Adapter"] as? String ?? ""
        var cards = cardNames.filter { isOn($0.key) }.map(\.name)
        if (!adapter.isEmpty) {
            cards.append(adapterTitles[adapter] ?? adapter)
        }
        if let size = settings["PGRAMSize"] as? Int, size > 0 {
            cards.append(size > 72 ? "PGRAM+" : "PGRAM")
        }
        let serialCards = [isOn("RS232Card1Enabled"), isOn("RS232Card2Enabled")].filter { $0 }.count
        if (serialCards > 0) {
            cards.append(serialCards == 2 ? "two RS232/PIO" : "RS232/PIO")
        }
        if (!cards.isEmpty) {
            rows.append(("Cards", cards.joined(separator: ", ")))
        }
        for (key, name) in mediaNames {
            // What's in the drives of a card that's off is saved too, but the TI can't see it
            let isUsed = key.hasPrefix("HFDCFloppy") ? controller != "none"
                : key.hasPrefix("HFDCHard") ? controller == nil || controller == "hfdc"
                : key.hasPrefix("IDE") ? isOn("IDEEnabled")
                : key.hasPrefix("SCSI") ? isOn("SCSIEnabled")
                : key.hasPrefix("CF7") ? !adapter.isEmpty : true
            if isUsed, let file = mediaName(key) {
                rows.append((name, file))
            }
        }
        return rows
    }
}

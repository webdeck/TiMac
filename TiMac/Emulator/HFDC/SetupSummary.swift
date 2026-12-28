//
//  SetupSummary.swift
//  TiMac
//
//  What a saved state or a favorite sets up, as titles and values: for Quick Look (TIFilePreview,
//  which can't use the emulator's types) and the Favorites window.
//

import Foundation

enum SetupSummary {
    private static let consoleTitles = ["ti99_4a": "TI-99/4A", "ti99_4qi": "TI-99/4QI", "ti99_4ev": "TI-99/4A with EVPC", "ti99_4p": "SGCPU (TI-99/4P)", "ti99_4": "TI-99/4", "ti99_8": "TI-99/8",
                                        "geneve": "Geneve 9640", "genmod": "Geneve 9640 GenMod"]
    /// The memory of the consoles that don't use the memory settings
    private static let ownMemory = ["ti99_4p": "1 MB", "ti99_8": "64K", "geneve": "512K", "genmod": "512K, MEMEX 2 MB"]
    private static let vdpTitles = ["builtIn": "Built-in TMS9918A", "tms9918": "TMS9918", "tms9918a": "TMS9918A",
                                    "f18a": "F18A", "pico9918": "PICO9918", "pico9918Pro": "PICO9918 PRO", "v9938": "V9938"]
    private static let controllerTitles = ["none": "None", "tiFDC": "TI Disk Controller", "corcomp": "CorComp Disk Controller", "corcompRevA": "CorComp Disk Controller Rev A", "myarcDDCC": "Myarc Disk Controller", "bwg": "BwG Disk Controller", "hfdc": "Myarc HFDC", "hx5102": "HX5102 Hexbus Drive"]
    /// The app's media bookmark keys (EmulatorStateModel.mediaKeys), as the drives they fill
    private static let mediaNames: [(key: String, name: String)] = (1...4).map { ("HFDCFloppyBookmark\($0)", "DSK\($0)") }
        + (1...3).map { ("HFDCHardDiskBookmark\($0)", "WDS\($0)") }
        + (1...2).map { ("CassetteBookmark\($0)", "CS\($0)") }
        + [("CF7Bookmark", "CF")]
        + [("IDEBookmark1", "IDE master"), ("IDEBookmark2", "IDE slave")]
        + (0...6).map { ("SCSIBookmark\($0)", "SCSI \($0)") }

    private static let cardNames: [(key: String, name: String, isTIOnly: Bool)] = [
        ("IDEEnabled", "IDE", false), ("SCSIEnabled", "SCSI", false), ("HorizonEnabled", "Horizon RAMdisk", false),
        ("PCodeCardEnabled", "P-Code", true), ("HSGPLEnabled", "HSGPL", true), ("ThermalPrinterEnabled", "Thermal Printer", true),
        ("SIDMaster99Enabled", "SID Master 99", false), ("FORTiEnabled", "FORTi", false),
        ("Grommy2Enabled", "Grommy2", true), ("GRAMKrackerEnabled", "GRAM Kracker", true)]
    private static let adapterTitles = ["cf7": "CF7+", "nanopeb": "nanoPEB"]

    /// `media` is each bookmark key's file path.
    static func rows(consoleModel: String, vdpType: String, cartridge: String?, settings: [String: Any],
                     media: [String: String]) -> [(title: String, value: String)] {
        var rows: [(String, String)] = []
        let isOn = { (key: String) in settings[key] as? Bool ?? false }
        let isGeneve = consoleModel == "geneve" || consoleModel == "genmod"
        let mediaName = { (key: String) in media[key].map { ($0 as NSString).lastPathComponent } }
        // States saved before the name was added have only the cartridge's file
        let builtIn = isOn("LoadedModuleIsBundledFinalGROM99") ? "FinalGROM 99" : nil
        if !isGeneve, let cartridge = cartridge ?? builtIn ?? mediaName("loadedModuleBookmark") {
            rows.append(("Cartridge", cartridge))
        }
        rows.append(("Console", consoleTitles[consoleModel] ?? consoleModel))
        if (isGeneve) {
            // As GeneveBoard.BootROM.saved: the GenMod has no 0.98
            let version = settings["GeneveBootROM"] as? String ?? "0.98"
            rows.append(("Boot ROM", consoleModel == "genmod" && version == "0.98" ? "1.00" : version))
        }
        rows.append(("VDP", vdpTitles[vdpType] ?? vdpType))
        if let memory = ownMemory[consoleModel] {
            rows.append(("Memory", memory))
        } else {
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
            if (isOn("FoundationMemEnabled")) {
                memory.append("Foundation 128K")
            }
            rows.append(("Memory", memory.isEmpty ? "Console only" : memory.joined(separator: ", ")))
        }
        let controller = settings["DiskController"] as? String
        if let controller {
            rows.append(("Disk controller", controllerTitles[controller] ?? controller))
        }
        if (isOn("TIPIEnabled")) {
            let cru = settings["TIPICRUAddress"] as? Int ?? 0
            rows.append(("TIPI", ((settings["TIPIBuiltIn"] as? Bool ?? true) ? "Built in" : "Network")
                         + String(format: ", CRU >%04X", cru == 0 ? 0x1000 : cru)))
        }
        let adapter = isGeneve ? "" : settings["CF7Adapter"] as? String ?? ""
        var cards = cardNames.filter { isOn($0.key) && !(isGeneve && $0.isTIOnly) }.map(\.name)
        if (!adapter.isEmpty) {
            cards.append(adapterTitles[adapter] ?? adapter)
        }
        if let size = settings["PGRAMSize"] as? Int, size > 0, !isGeneve {
            cards.append(size > 72 ? "PGRAM+" : "PGRAM")
        }
        let serialCards = [isOn("RS232Card1Enabled"), isOn("RS232Card2Enabled")].filter { $0 }.count
        if (serialCards > 0) {
            cards.append((serialCards == 2 ? "two " : "") + (["corcomp": "CorComp ", "myarc": "Myarc "][settings["RS232CardType"] as? String ?? ""] ?? "") + "RS232/PIO")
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
                : key.hasPrefix("CF7") ? !adapter.isEmpty : !isGeneve
            if isUsed, let file = mediaName(key) {
                rows.append((name, file))
            }
        }
        return rows
    }
}

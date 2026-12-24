//
//  SetupSummary.swift
//  TiMac
//
//  What a saved state or a favorite sets up, as titles and values: for Quick Look (TIFilePreview,
//  which can't use the emulator's types) and the Favorites window.
//

import Foundation

enum SetupSummary {
    private static let consoleTitles = ["ti99_4a": "TI-99/4A", "ti99_4qi": "TI-99/4QI", "ti99_4ev": "TI-99/4A with EVPC", "ti99_4p": "SGCPU (TI-99/4P)", "ti99_4": "TI-99/4", "ti99_8": "TI-99/8"]
    private static let vdpTitles = ["builtIn": "Built-in TMS9918A", "tms9918": "TMS9918", "tms9918a": "TMS9918A",
                                    "f18a": "F18A", "pico9918": "PICO9918", "pico9918Pro": "PICO9918 PRO"]
    private static let controllerTitles = ["none": "None", "tiFDC": "TI Disk Controller", "corcomp": "CorComp Disk Controller", "corcompRevA": "CorComp Disk Controller Rev A", "myarcDDCC": "Myarc Disk Controller", "bwg": "BwG Disk Controller", "hfdc": "Myarc HFDC", "hx5102": "HX5102 Hexbus Drive"]
    /// The app's media bookmark keys (EmulatorStateModel.mediaKeys), as the drives they fill
    private static let mediaNames: [(key: String, name: String)] = (1...4).map { ("HFDCFloppyBookmark\($0)", "DSK\($0)") }
        + (1...3).map { ("HFDCHardDiskBookmark\($0)", "WDS\($0)") }
        + (1...2).map { ("CassetteBookmark\($0)", "CS\($0)") }
        + [("CF7Bookmark", "CF")]
        + [("IDEBookmark1", "IDE master"), ("IDEBookmark2", "IDE slave")]
        + (0...6).map { ("SCSIBookmark\($0)", "SCSI \($0)") }
        + (2...4).map { ("MultiCartridgeBookmark\($0)", "Cartridge slot \($0)") }

    /// `media` is each bookmark key's file path.
    static func rows(consoleModel: String, vdpType: String, cartridge: String?, settings: [String: Any],
                     media: [String: String]) -> [(title: String, value: String)] {
        var rows: [(String, String)] = []
        let mediaName = { (key: String) in media[key].map { ($0 as NSString).lastPathComponent } }
        // States saved before the name was added have only the cartridge's file
        let builtIn = (settings["LoadedModuleIsBundledFinalGROM99"] as? Bool ?? false) ? "FinalGROM 99" : nil
        if let cartridge = cartridge ?? builtIn ?? mediaName("loadedModuleBookmark") {
            rows.append(("Cartridge", cartridge))
        }
        rows.append(("Console", consoleTitles[consoleModel] ?? consoleModel))
        rows.append(("VDP", vdpTitles[vdpType] ?? vdpType))
        var memory: [String] = []
        if (settings["Memory32kEnabled"] as? Bool ?? true) {
            memory.append("32K")
        }
        if (settings["SAMSEnabled"] as? Bool ?? false) {
            memory.append("SuperAMS \(settings["SAMSSize"] as? Int ?? 1) MB")
        }
        rows.append(("Memory", memory.isEmpty ? "Console only" : memory.joined(separator: ", ")))
        if let controller = settings["DiskController"] as? String {
            rows.append(("Disk controller", controllerTitles[controller] ?? controller))
        }
        if (settings["TIPIEnabled"] as? Bool ?? false) {
            rows.append(("TIPI", (settings["TIPIBuiltIn"] as? Bool ?? false) ? "Built in" : "Network"))
        }
        for (key, name) in mediaNames {
            if let file = mediaName(key) {
                rows.append((name, file))
            }
        }
        return rows
    }
}

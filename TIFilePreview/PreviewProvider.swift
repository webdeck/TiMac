//
//  PreviewProvider.swift
//  TIFilePreview
//
//  Quick Look previews of TI-99 disk images: a catalog of the files on a floppy (V9T9, PC99,
//  HFE) or an HFDC hard disk (uncompressed CHD). Also describes .rpk cartridges (RPKCatalog,
//  shared with the app's Open Cartridge panel), saved states (.tistate: the screen and setup),
//  FinalGROM 99 .bin images (their GROM and ROM headers), TIFILES files (.tfi: decoded contents)
//  and GRAM Kracker files (.nvram: each GRAM and RAM bank's header).
//

import Cocoa
import Quartz
import UniformTypeIdentifiers

class PreviewProvider: QLPreviewProvider, QLPreviewingController {

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let html: String
        switch url.pathExtension.lowercased() {
        case "rpk":     html = Self.cartridgeHTML(url: url)
        case "tistate": html = Self.stateHTML(url: url)
        case "tfi", "tifiles": html = Self.tifilesHTML(url: url)
        case "nvram":
            // only an 80K GRAM Kracker file; another nvram gets Quick Look's usual preview
            guard let data = try? Data(contentsOf: url),
                  let listing = RPKCatalog.gramKrackerListing(data: data, fileName: url.lastPathComponent) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            html = Self.page(title: url.lastPathComponent, body: Self.escape(listing))
        case "bin":
            // .bin is any binary: decline what isn't a TI image, so Quick Look shows its usual preview
            guard let listing = RPKCatalog.finalGROMListing(url: url) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            html = Self.page(title: url.lastPathComponent, body: Self.escape(listing))
        default:        html = Self.catalogHTML(url: url)
        }
        // A saved state's screen is shown at twice its size (up to 280 × 240, pico9918-core's with the border)
        let size = (url.pathExtension.lowercased() == "tistate") ? CGSize(width: 600, height: 820) : CGSize(width: 640, height: 560)
        return QLPreviewReply(dataOfContentType: .html, contentSize: size) { reply in
            reply.stringEncoding = .utf8
            reply.title = url.lastPathComponent
            return Data(html.utf8)
        }
    }

    static func catalogHTML(url: URL) -> String {
        let body: String
        // An IDE or SCSI card drive: a 512-byte-sector CHD or a raw .hda, one catalog per partition
        let ext = url.pathExtension.lowercased()
        if (ext == "chd" || ext == "hda"), let volumes = TIDiskCatalog.readIDE(url: url) {
            body = volumes.map { volume in
                let heading = volume.partition == 0 ? "" : "Partition \(volume.partition)\n\n"
                return escape(heading + (volume.catalog?.listing() ?? "No TI-99 file system found."))
            }.joined(separator: "\n\n")
        } else if ext == "cf7", let card = TIDiskCatalog.readCF7(url: url) {
            // The formatted volumes, up to readCF7's limit
            body = escape("\(card.count) volumes\n\n") + card.volumes.map { volume in
                escape("Volume \(volume.number)\n\n" + volume.catalog.listing())
            }.joined(separator: "\n\n")
        } else if let catalog = TIDiskCatalog.read(url: url) {
            body = escape(catalog.listing())
        } else {
            body = "No TI-99 file system found in \(escape(url.lastPathComponent))."
        }
        return page(title: url.lastPathComponent, body: body)
    }

    static func cartridgeHTML(url: URL) -> String {
        let catalog: RPKCatalog
        do {
            catalog = try RPKCatalog.read(url: url)
        } catch {
            return page(title: url.lastPathComponent,
                        body: escape("Not a readable RPK cartridge: \(error.localizedDescription)"))
        }

        return page(title: catalog.title(fileName: url.lastPathComponent),
                    body: escape(catalog.listing(fileName: url.lastPathComponent)))
    }

    // MARK: TIFILES

    /// The most lines shown, so a big file's dump stays quick
    private static let maxLines = 4000

    /// A TIFILES file: its header, then its contents as the Disk Explorer decodes them.
    static func tifilesHTML(url: URL) -> String {
        let parsed = TIFilesImage.parse([UInt8]((try? Data(contentsOf: url)) ?? Data()))
        guard let image = parsed.image else {
            return page(title: url.lastPathComponent, body: escape(parsed.problem ?? "Not a TIFILES file."))
        }
        let name = image.name ?? TIFilesImage.nameFromFileName(url.lastPathComponent)
        let fdr = TIDiskWriter.baseFDR(image, name: name)
        let file = TIDiskFile(name: name, sectors: image.sectors + 1, type: TIDiskCatalog.fileType(fdr),
                              isProtected: (fdr[0x0c] & 0x08) != 0, fdr: fdr, dataSectors: Array(0..<image.sectors))
        let contents = TIFileDecoder.decode(file, data: image.data)

        var lines = ["Name:     \(name)", "Type:     \(file.type)\(file.isProtected ? ", protected" : "")",
                     "Sectors:  \(image.sectors)", "", contents.description, ""]
        lines += contents.lines.prefix(maxLines)
        if (contents.lines.count > maxLines) {
            lines.append("… \(contents.lines.count - maxLines) more lines")
        }
        let picture = contents.image.map { "<img src=\"data:image/gif;base64,\(Data($0).base64EncodedString())\">" } ?? ""
        return page(title: url.lastPathComponent, body: escape(lines.joined(separator: "\n")), picture: picture)
    }

    // MARK: Saved states

    private static let consoleTitles = ["ti99_4a": "TI-99/4A", "ti99_4qi": "TI-99/4QI", "ti99_4": "TI-99/4"]
    private static let vdpTitles = ["builtIn": "Built-in TMS9918A", "tms9918": "TMS9918", "tms9918a": "TMS9918A",
                                    "f18a": "F18A", "pico9918": "PICO9918", "pico9918Pro": "PICO9918 PRO"]
    private static let controllerTitles = ["none": "None", "tiFDC": "TI Disk Controller", "corcomp": "CorComp Disk Controller", "corcompRevA": "CorComp Disk Controller Rev A", "myarcDDCC": "Myarc Disk Controller", "hfdc": "Myarc HFDC"]
    /// The app's media bookmark keys (EmulatorStateModel.mediaKeys), as the drives they fill
    private static let mediaNames: [(key: String, name: String)] = (1...4).map { ("HFDCFloppyBookmark\($0)", "DSK\($0)") }
        + (1...3).map { ("HFDCHardDiskBookmark\($0)", "WDS\($0)") }
        + (1...2).map { ("CassetteBookmark\($0)", "CS\($0)") }
        + [("CF7Bookmark", "CF")]

    /// A saved state's screen (saved since the screen was added to the file) and setup. Reads the
    /// property list's keys itself: the app's EmulatorSnapshot needs the whole emulator.
    static func stateHTML(url: URL) -> String {
        guard let data = try? Data(contentsOf: url),
              let state = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              state["version"] is Int else {
            return page(title: url.lastPathComponent, body: escape("Not a readable TiMac saved state."))
        }
        let settings = (state["settings"] as? Data).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        } ?? [:]

        var picture = ""
        if let png = state["screen"] as? Data, let image = NSBitmapImageRep(data: png) {
            picture = "<img src=\"data:image/png;base64,\(png.base64EncodedString())\" width=\"\(image.pixelsWide * 2)\" height=\"\(image.pixelsHigh * 2)\">"
        }

        var rows: [(String, String)] = []
        let media = state["media"] as? [String: Any] ?? [:]
        func mediaName(_ key: String) -> String? {
            ((media[key] as? [String: Any])?["path"] as? String).map { ($0 as NSString).lastPathComponent }
        }
        // States saved before the name was added have only the cartridge's file
        let builtIn = (settings["LoadedModuleIsBundledFinalGROM99"] as? Bool ?? false) ? "FinalGROM 99" : nil
        if let cartridge = state["cartridge"] as? String ?? builtIn ?? mediaName("loadedModuleBookmark") {
            rows.append(("Cartridge", cartridge))
        }
        let console = state["consoleModel"] as? String ?? ""
        rows.append(("Console", consoleTitles[console] ?? console))
        let vdp = state["vdpType"] as? String ?? ""
        rows.append(("VDP", vdpTitles[vdp] ?? vdp))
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
        if let cpu = state["cpu"] as? [String: Any], let pc = cpu["pc"] as? Int, let wp = cpu["wp"] as? Int, let st = cpu["st"] as? Int {
            rows.append(("CPU", String(format: "PC >%04X  WP >%04X  ST >%04X", pc, wp, st)))
        }
        if let saved = state["saved"] as? Date {
            let version = (state["appVersion"] as? String).map { " by TiMac \($0)" } ?? ""
            rows.append(("Saved", saved.formatted(date: .abbreviated, time: .shortened) + version))
        }

        let width = rows.map { $0.0.count }.max() ?? 0
        let listing = rows.map { $0.0.padding(toLength: width, withPad: " ", startingAt: 0) + "  " + $0.1 }.joined(separator: "\n")
        return page(title: url.lastPathComponent, body: escape(listing), picture: picture)
    }

    private static func page(title: String, body: String, picture: String = "") -> String {
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>
        body { background: #1d2a6b; color: #e6f0ff; margin: 0; padding: 18px; }
        h1 { font: 600 15px -apple-system, sans-serif; color: #9fd3ff; margin: 0 0 12px 0; }
        pre { font: 13px Menlo, monospace; line-height: 1.35; margin: 0; white-space: pre-wrap; }
        img { display: block; image-rendering: pixelated; margin: 0 0 14px 0; }
        </style></head><body><h1>\(escape(title))</h1>\(picture)<pre>\(body)</pre></body></html>
        """
    }

    private static func escape(_ text: String) -> String {
        return text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

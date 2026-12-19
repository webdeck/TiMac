//
//  MCPThermalTool.swift
//  TiMac
//
//  The MCP server's `thermal` tool: the Thermal Printer sidecar, its paper and its jobs.
//

import AppKit

extension MCPTools {
    static func thermalStateText() -> String {
        let printer = MemoryBus.shared.thermalPrinter
        guard ThermalPrinter.hasROM else { return "\(BIOSStore.ROMSet.thermal.zipName) is not in the ROMs folder" }
        var lines = ["Thermal Printer at >1800: " + (printer.isEnabled ? "attached" : "not attached"),
                     "Output: \(ThermalPrinterOutput.saved.summary)",
                     "Paper: \(ThermalPaper.shared.status)"]
        if (printer.isEnabled) {
            lines.append(TMS9900CPU.shared.synchronized {
                "Latches: U5 >\(printer.u5.hex()) U4 >\(printer.u4.hex()) U7 >\(printer.u7.hex()) U6 >\(printer.u6.hex()); "
                    + "heat \(printer.isHeating ? "on" : "off"), feed \(printer.isFeedPressed ? "pressed" : "up"), "
                    + "paper row \(printer.paperRow) (stepper \(printer.stepPosition))"
            })
        }
        return lines.joined(separator: "\n")
    }

    static let thermal = MCPTools(
        name: "thermal",
        description: """
            The TI Thermal Printer sidecar at CRU >1800 (device TP). action state (default): attached, where jobs go, the \
            job so far, latches, heat and paper position. set: attached (resets the console without asking), printer (a \
            Mac printer name; "" for PDFs), pdf_folder (absolute or in the automation folder), idle_seconds (a job ends \
            after this long with no printing). feed (seconds, default 1): holds the paper-feed button. print: ends the job \
            now. discard. pages (pdf = a path): the current job's pages, else the last job's, at true size on Letter.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "set", "feed", "print", "discard", "pages"]],
                "attached": ["type": "boolean"],
                "printer": ["type": "string"], "pdf_folder": ["type": "string"], "idle_seconds": ["type": "number"],
                "seconds": ["type": "number"],
                "pdf": ["type": "string"],
            ],
        ],
        run: { arguments, reply in
            switch arguments["action"] as? String ?? "state" {
            case "state":
                reply(text(thermalStateText()), false)
            case "set":
                var output = ThermalPrinterOutput.saved
                if let name = arguments["printer"] as? String {
                    guard name.isEmpty || NSPrinter(name: name) != nil else {
                        reply(text("There's no printer named \(name)."), true)
                        return
                    }
                    output.printerName = name.isEmpty ? nil : name
                }
                if let url = serialURL(arguments["pdf_folder"]) {
                    guard let bookmark = SerialConnections.bookmark(url) else {
                        reply(text("Can't use \(url.path): the sandbox has no access; open it first with open -a TiMac <folder>"), true)
                        return
                    }
                    output.pdfFolderBookmark = bookmark
                    output.pdfFolderPath = url.path
                }
                if let seconds = (arguments["idle_seconds"] as? Double) ?? (arguments["idle_seconds"] as? Int).map(Double.init) {
                    output.idleSeconds = max(1, seconds)
                }
                if (output != ThermalPrinterOutput.saved) { ThermalPrinterOutput.saved = output }
                if let attached = arguments["attached"] as? Bool, attached != SettingsModel.getThermalPrinterEnabled() {
                    guard !attached || ThermalPrinter.hasROM else {
                        reply(text("\(BIOSStore.ROMSet.thermal.zipName) isn't in the ROMs folder"), true)
                        return
                    }
                    if attached, let conflict = SettingsModel.cruConflict(thermalPrinter: true) {
                        reply(text(conflict), true)
                        return
                    }
                    SettingsModel.setThermalPrinterEnabled(attached)
                }
                reply(text(thermalStateText()), false)
            case "feed":
                let printer = MemoryBus.shared.thermalPrinter
                guard printer.isEnabled else {
                    reply(text("The Thermal Printer isn't attached"), true)
                    return
                }
                let seconds = (arguments["seconds"] as? Double) ?? (arguments["seconds"] as? Int).map(Double.init) ?? 1
                printer.feedRequested = true
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, seconds)) {
                    printer.feedRequested = false
                    reply(text("Fed for \(seconds) s; paper row \(printer.paperRow)"), false)
                }
            case "print":
                reply(text(ThermalPaper.shared.printNow().map { "Printed: " + $0 } ?? "Nothing to print"), false)
            case "discard":
                ThermalPaper.shared.discard()
                reply(text("Job discarded"), false)
            case "pages":
                let pages = ThermalPaper.shared.pagesForExport()
                var message = "\(pages.count) page\(pages.count == 1 ? "" : "s")"
                if let url = serialURL(arguments["pdf"]) {
                    message += PrinterEndpoint.writePDF(pages, to: url) ? "; saved \(url.path)" : "; can't write \(url.path)"
                }
                reply(text(message), false)
            default:
                reply(text("action must be state, set, feed, print, discard or pages"), true)
            }
        })
}

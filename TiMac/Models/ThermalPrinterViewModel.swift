//
//  ThermalPrinterViewModel.swift
//  TiMac
//
//  The Thermal Printer window: the paper as it prints, the feed button, and where jobs go.
//

import AppKit

@MainActor
@Observable
final class ThermalPrinterViewModel: RefreshableViewModel {
    private(set) var isFitted = false
    private(set) var status = ""
    private(set) var strip: CGImage? = nil
    private(set) var isJob = false
    private(set) var generation = -1
    private(set) var message: String? = nil
    private(set) var output = ThermalPrinterOutput.saved
    /// Screen pixels per printed point
    var zoom = 2.0

    init() {
        refresh()
    }

    func refresh() {
        update(\.isFitted, to: MemoryBus.shared.thermalPrinter.isEnabled)
        update(\.status, to: ThermalPaper.shared.status)
        // MCP can change it too
        update(\.output, to: ThermalPrinterOutput.saved)
        if let snap = ThermalPaper.shared.snapshot(ifNewerThan: generation) {
            strip = snap.image
            isJob = snap.isJob
            generation = snap.generation
        }
    }

    var printerNames: [String] { NSPrinter.printerNames }

    /// The window's button and the End key hold the printer's paper-feed button.
    func setFeedPressed(_ pressed: Bool) {
        MemoryBus.shared.thermalPrinter.pressFeed(pressed)
    }

    func printNow() {
        message = ThermalPaper.shared.printNow().map { "Printed: " + $0 } ?? "Nothing to print"
        refresh()
    }

    func discard() {
        ThermalPaper.shared.discard()
        message = "Job discarded"
        refresh()
    }

    func setPrinterName(_ name: String?) {
        change { $0.printerName = name }
    }

    func setIdleSeconds(_ seconds: Double) {
        change { $0.idleSeconds = max(1, seconds) }
    }

    func choosePDFFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        guard let url = Automation.run(panel).first else { return }
        change {
            $0.pdfFolderBookmark = SerialConnections.bookmark(url)
            $0.pdfFolderPath = url.path
        }
    }

    /// Edits the saved settings, not this window's copy: MCP may have changed them since, and a
    /// control setting its own value back must not undo that.
    private func change(_ edit: (inout ThermalPrinterOutput) -> Void) {
        var saved = ThermalPrinterOutput.saved
        edit(&saved)
        if (saved != ThermalPrinterOutput.saved) { ThermalPrinterOutput.saved = saved }
        output = saved
    }
}

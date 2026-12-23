//
//  BreakpointsViewModel.swift
//  TiMac
//

import AppKit
import UniformTypeIdentifiers


@MainActor
@Observable
final class BreakpointsViewModel: RefreshableViewModel {
    var breakpoints: [Breakpoint] {
        didSet { push() }
    }
    var checks: Set<BreakpointCheck> {
        didSet { push() }
    }
    private(set) var hitCounts: [BreakpointTarget: Int] = [:]
    private(set) var lastHit: BreakpointHit?

    init() {
        let model = Breakpoints.shared
        breakpoints = TMS9900CPU.shared.synchronized { model.breakpoints }
        checks = TMS9900CPU.shared.synchronized { model.checks }
    }

    func refresh() {
        let (counts, hit) = TMS9900CPU.shared.synchronized {
            (Breakpoints.shared.hitCounts, Breakpoints.shared.lastHit)
        }
        update(\.hitCounts, to: counts)
        update(\.lastHit, to: hit)
    }

    func hits(_ target: BreakpointTarget) -> Int {
        return hitCounts[target] ?? 0
    }

    func add() {
        // A new one starts at the stopped PC, the likeliest address wanted,
        // and off so it can't trip before it is fully defined
        let (pc, bank) = TMS9900CPU.shared.synchronized {
            (TMS9900CPU.shared.instrPC, Breakpoints.bank(at: TMS9900CPU.shared.instrPC))
        }
        breakpoints.append(Breakpoint(kind: .pc, address: UInt32(pc), bank: bank, isEnabled: false))
    }

    func remove(_ ids: Set<UUID>) {
        breakpoints.removeAll { ids.contains($0.id) }
    }

    // MARK: Export and import

    /// Saves the breakpoints and checks as the same JSON as the saved setting.
    func export() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "Export Breakpoints"
        panel.prompt = "Export"
        panel.nameFieldStringValue = "Breakpoints.json"
        panel.allowedContentTypes = [.json]
        guard let url = Automation.run(panel).first else {
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(settings).write(to: url)
        } catch {
            Self.showError("Unable to export \(url.lastPathComponent)", error.localizedDescription)
        }
    }

    /// Replaces the breakpoints and checks with an exported file's, after asking if any are set.
    /// Returns true if it replaced them.
    func importFile() -> Bool {
        guard !NSApp.isShowingModal else { return false }
        let panel = NSOpenPanel()
        panel.title = "Import Breakpoints"
        panel.prompt = "Import"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard let url = Automation.run(panel).first else {
            return false
        }
        let imported: BreakpointSettings
        do {
            imported = try JSONDecoder().decode(BreakpointSettings.self, from: Data(contentsOf: url))
        } catch {
            Self.showError("Unable to import \(url.lastPathComponent)", error.localizedDescription)
            return false
        }
        if (!breakpoints.isEmpty || !checks.isEmpty) && !Self.confirmReplace() {
            return false
        }
        breakpoints = imported.breakpoints
        checks = Set(imported.checks)
        return true
    }

    var settings: BreakpointSettings {
        return BreakpointSettings(breakpoints: breakpoints, checks: checks.sorted { $0.rawValue < $1.rawValue })
    }

    private static func confirmReplace() -> Bool {
        guard !Automation.isEnabled else { return true }  // automation launch: no confirmation
        let alert = NSAlert()
        alert.messageText = "Replace the current breakpoints?"
        alert.informativeText = "The imported breakpoints and \"Break on\" checks replace the ones set now."
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func showError(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        Automation.show(alert)
    }

    private func push() {
        let breakpoints = breakpoints
        let checks = checks
        TMS9900CPU.shared.synchronized {
            Breakpoints.shared.set(breakpoints: breakpoints, checks: checks)
        }
        SettingsModel.setBreakpoints(settings)
    }
}

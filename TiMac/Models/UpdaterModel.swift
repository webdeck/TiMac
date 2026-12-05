//
//  UpdaterModel.swift
//  TiMac
//
//  Check for Updates, through Sparkle 2 (see docs/updates.md). The feed and key are in Info.plist.
//

import SwiftUI
import Sparkle


final class UpdaterModel: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = UpdaterModel()

    // Automated runs (MCP server, Automation menu) never check by themselves, so no dialog blocks them
    private static let isAutomated = MCPServer.isEnabled || Automation.isEnabled

    private var controller: SPUStandardUpdaterController!
    private var isStarted = false
    private var observation: NSKeyValueObservation?

    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var lastCheckDate: Date?
    @Published var includeBetas = UserDefaults.standard.bool(forKey: "UpdateIncludeBetas") {
        didSet { UserDefaults.standard.set(includeBetas, forKey: "UpdateIncludeBetas") }
    }

    var updater: SPUUpdater { controller.updater }

    var checksOnLaunch: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { objectWillChange.send(); updater.automaticallyChecksForUpdates = newValue }
    }

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        observation = updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.canCheckForUpdates = !self.isStarted || updater.canCheckForUpdates  // not started yet: the first check starts it
            }
        }
        lastCheckDate = updater.lastUpdateCheckDate
        if !Self.isAutomated { start() }
    }

    private func start() {
        guard !isStarted else { return }
        isStarted = true
        controller.startUpdater()
    }

    func checkForUpdates() {
        start()
        controller.checkForUpdates(nil)
    }

    // MARK: SPUUpdaterDelegate

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        includeBetas ? ["beta"] : []
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        DispatchQueue.main.async { self.lastCheckDate = updater.lastUpdateCheckDate }
    }
}


// TiMac > Check for Updates…, disabled while a check runs
struct CheckForUpdatesButton: View {
    @ObservedObject private var updater = UpdaterModel.shared

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}

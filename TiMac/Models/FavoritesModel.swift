//
//  FavoritesModel.swift
//  TiMac
//
//  The Favorites menu and its window: setups (every setting, and the cartridge, disks and tapes
//  inserted) to switch to, each also a .tifavorite file. See docs/favorites.md.
//

import AppKit
import UniformTypeIdentifiers

/// A setup, as a favorites list entry and a .tifavorite file (a binary property list). Quick Look
/// reads its keys as a saved state's, so they have the same names.
struct Favorite: Codable, Identifiable {
    static let currentVersion = 1
    static let fileExtension = "tifavorite"

    var version = Self.currentVersion
    var id = UUID()
    var name: String
    var setup: EmulatorSetup

    private struct Version: Decodable { var version: Int }

    static func read(_ data: Data) throws -> Favorite {
        let version = try PropertyListDecoder().decode(Version.self, from: data).version
        guard version <= currentVersion else {
            throw StateError("It was saved by a newer version of TiMac.")
        }
        return try PropertyListDecoder().decode(Favorite.self, from: data)
    }

    static func encoded(_ value: some Encodable) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(value)
    }

    @MainActor var summary: [(title: String, value: String)] {
        SetupSummary.rows(consoleModel: setup.consoleModel, vdpType: setup.vdpType, cartridge: setup.cartridge,
                          settings: (try? setup.readSettings()) ?? [:], media: setup.media.mapValues(\.path))
    }
}


@MainActor
@Observable
final class FavoritesModel {
    static let shared = FavoritesModel()
    static let fileType = UTType(exportedAs: "com.webdeck.timac.favorite", conformingTo: .data)

    private(set) var favorites: [Favorite] = []
    /// The one switched to or added last, which the Favorites menu offers to update
    private(set) var currentID: UUID?

    var current: Favorite? { favorites.first { $0.id == currentID } }

    @ObservationIgnored private let listURL = URL.applicationSupportDirectory.appendingPathComponent("Favorites.plist")

    private init() {
        guard let data = try? Data(contentsOf: listURL) else { return }
        do {
            favorites = try PropertyListDecoder().decode([Favorite].self, from: data)
        } catch {
            // Kept, as the next change writes a new list
            let copy = listURL.deletingLastPathComponent().appendingPathComponent("Favorites unreadable \(Int(Date().timeIntervalSince1970)).plist")
            try? FileManager.default.copyItem(at: listURL, to: copy)
            print("FavoritesModel: Unable to read \(listURL.path) (copied to \(copy.lastPathComponent)): \(error)")
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: listURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Favorite.encoded(favorites).write(to: listURL, options: .atomic)
        } catch {
            Self.showError("Unable to save the favorites", error.localizedDescription)
        }
    }

    // MARK: The list

    /// Adds the current setup.
    @discardableResult
    func add(name: String) throws -> Favorite {
        let favorite = Favorite(name: uniqueName(name), setup: try EmulatorStateModel.shared.currentSetup())
        favorites.append(favorite)
        currentID = favorite.id
        save()
        return favorite
    }

    /// Replaces a favorite's setup with the current one.
    func update(_ id: UUID) throws {
        guard let index = favorites.firstIndex(where: { $0.id == id }) else { return }
        favorites[index].setup = try EmulatorStateModel.shared.currentSetup()
        currentID = id
        save()
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = favorites.firstIndex(where: { $0.id == id }), favorites[index].name != name else { return }
        favorites[index].name = uniqueName(name, except: id)
        save()
    }

    @discardableResult
    func duplicate(_ id: UUID) -> Favorite? {
        guard let index = favorites.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = favorites[index]
        copy.id = UUID()
        copy.name = uniqueName(copy.name)
        favorites.insert(copy, at: index + 1)
        save()
        return copy
    }

    func remove(_ id: UUID) {
        favorites.removeAll { $0.id == id }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        let moved = source.map { favorites[$0] }
        let target = destination - source.count(in: 0..<destination)
        for index in source.reversed() { favorites.remove(at: index) }
        favorites.insert(contentsOf: moved, at: target)
        save()
    }

    /// `name`, or `name 2`, `name 3`… when another favorite has it
    private func uniqueName(_ name: String, except id: UUID? = nil) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = Set(favorites.filter { $0.id != id }.map(\.name))
        guard taken.contains(name) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) }!
    }

    // MARK: Switching

    /// Sets the machine up as the favorite says and starts it from reset, once the CPU has stopped:
    /// settings are applied on the main thread, which a reset while running wouldn't do.
    /// `completion` gets what couldn't be set up.
    func apply(_ favorite: Favorite, completion: @escaping @MainActor ([String]) -> Void) throws {
        let settings = try favorite.setup.readSettings()
        TMS9900CPU.shared.pause()
        applyWhenStopped(favorite, settings, completion)
    }

    private func applyWhenStopped(_ favorite: Favorite, _ settings: [String: Any], _ completion: @escaping @MainActor ([String]) -> Void) {
        guard !TMS9900CPU.shared.isRunning else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { [self] in applyWhenStopped(favorite, settings, completion) }
            return
        }
        let warnings = EmulatorStateModel.shared.applySetup(favorite.setup, settings: settings, isExact: false)
        // Again, with the cartridge and disks in
        TMS9900CPU.shared.resetSystem()
        TMS9900CPU.shared.resume()
        KeyboardMatrix.shared.releaseAllKeys()
        AppModel.shared.refreshAllModels(force: true)
        currentID = favorites.contains { $0.id == favorite.id } ? favorite.id : nil
        Automation.report("Switched to \(favorite.name)")
        completion(warnings)
    }

    /// The menu and window's Switch: asks first, and shows errors and warnings.
    func switchTo(_ favorite: Favorite) {
        guard SettingsModel.confirmResettingChange("Switch to “\(favorite.name)”?") else { return }
        applyShowingErrors(favorite)
    }

    private func applyShowingErrors(_ favorite: Favorite) {
        do {
            try apply(favorite) { warnings in
                if (!warnings.isEmpty) {
                    Self.showError("“\(favorite.name)” was set up, with changes", warnings.joined(separator: "\n"))
                }
            }
        } catch {
            Self.showError("Unable to switch to “\(favorite.name)”", error.localizedDescription)
        }
    }

    // MARK: Commands that ask

    func addWithPrompt() {
        guard !NSApp.isShowingModal,
              let name = Self.askName("Add the current setup to Favorites", "Every setting, and the cartridge, disks and tapes inserted, are kept under this name.",
                                      EmulatorStateModel.cartridgeTitle() ?? Console.current.title, button: "Add") else { return }
        do { try add(name: name) } catch { Self.showError("Unable to add the favorite", error.localizedDescription) }
    }

    func renameWithPrompt(_ favorite: Favorite) {
        guard !NSApp.isShowingModal, let name = Self.askName("Rename “\(favorite.name)”", "", favorite.name, button: "Rename") else { return }
        rename(favorite.id, to: name)
    }

    func updateWithPrompt(_ favorite: Favorite) {
        guard Self.confirm("Replace “\(favorite.name)” with the current setup?", "Its settings, cartridge, disks and tapes become the ones in use now.", button: "Update") else { return }
        do { try update(favorite.id) } catch { Self.showError("Unable to update the favorite", error.localizedDescription) }
    }

    func removeWithPrompt(_ favorite: Favorite) {
        guard Self.confirm("Remove “\(favorite.name)” from Favorites?", "This can’t be undone. Its cartridge, disk and tape files aren’t deleted.", button: "Remove") else { return }
        remove(favorite.id)
    }

    private static func askName(_ message: String, _ detail: String, _ name: String, button: String) -> String? {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        let field = NSTextField(string: name)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func confirm(_ message: String, _ detail: String, button: String) -> Bool {
        guard !Automation.isEnabled else { return true }  // automation launch: no confirmation
        guard !NSApp.isShowingModal else { return false }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: button)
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

    // MARK: Files

    static func isFavoriteFile(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == Favorite.fileExtension
    }

    func export(_ favorite: Favorite, to url: URL) throws {
        try Favorite.encoded(favorite).write(to: url, options: .atomic)
    }

    func exportWithPanel(_ favorite: Favorite) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "Export Favorite"
        panel.prompt = "Export"
        panel.nameFieldStringValue = favorite.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + ".\(Favorite.fileExtension)"
        panel.allowedContentTypes = [Self.fileType]
        guard let url = Automation.run(panel).first else { return }
        do {
            try export(favorite, to: url)
        } catch {
            Self.showError("Unable to export “\(favorite.name)”", error.localizedDescription)
        }
    }

    func importWithPanel() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Favorites"
        panel.prompt = "Import"
        panel.allowedContentTypes = [Self.fileType]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        for url in Automation.run(panel) {
            do {
                try importFile(url)
            } catch {
                Self.showError("Unable to import \(url.lastPathComponent)", error.localizedDescription)
            }
        }
    }

    /// Adds the favorite in a file to the end of the list.
    @discardableResult
    func importFile(_ url: URL) throws -> Favorite {
        var favorite = try Self.read(url)
        favorite.id = UUID()
        favorite.name = uniqueName(favorite.name)
        favorites.append(favorite)
        save()
        return favorite
    }

    /// The favorite in a file, named as the file is (it may have been renamed in Finder)
    static func read(_ url: URL) throws -> Favorite {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if (accessing) { url.stopAccessingSecurityScopedResource() } }
        var favorite = try Favorite.read(Data(contentsOf: url))
        _ = try favorite.setup.readSettings()
        favorite.name = url.deletingPathExtension().lastPathComponent
        return favorite
    }

    /// A .tifavorite opened from Finder, which starts TiMac if needed: asks, as its settings may be someone else's.
    func openURL(_ url: URL) {
        NSApp.performWhenNoModal { [self] in
            do {
                let favorite = try Self.read(url)
                if (!Automation.isEnabled) {
                    let alert = NSAlert()
                    alert.messageText = "Switch to the setup in \(url.lastPathComponent)?"
                    alert.informativeText = "It replaces your settings and the cartridge, disks and tapes inserted, and resets the console. To keep your setup, add it to Favorites first.\n\n"
                        + favorite.summary.map { "\($0.title): \($0.value)" }.joined(separator: "\n")
                    alert.addButton(withTitle: "Switch")
                    alert.addButton(withTitle: "Cancel")
                    alert.addButton(withTitle: "Add to Favorites")
                    switch alert.runModal() {
                    case .alertFirstButtonReturn: break
                    case .alertThirdButtonReturn:
                        try importFile(url)
                        return
                    default: return
                    }
                }
                applyShowingErrors(favorite)
            } catch {
                Self.showError("Unable to open \(url.lastPathComponent)", error.localizedDescription)
            }
        }
    }
}

//
//  DiskCatalogPanelPreview.swift
//  TiMac
//
//  The catalog pane of the disk choosers and the cartridge chooser: an open panel accessory, shown
//  by default, listing the files on the selected image or describing the selected cartridge. The sandbox only lets the app read a file before it is chosen
//  when it already has access, so the pane can ask for read access to the whole folder once.
//

import AppKit


/// Folders the user allowed the choosers to preview, or a .bin cartridge's set to be read from, remembered with read-only bookmarks.
@MainActor
enum DiskPreviewFolders {
    private static let bookmarksKey = "DiskPreviewFolderBookmarks"
    private static var accessedURLs: [URL] = []
    private static var isResolved = false

    /// Starts access to the remembered folders (once per session).
    static func startAccessing() {
        guard !isResolved else {
            return
        }
        isResolved = true
        var fresh: [Data] = []
        for bookmark in UserDefaults.standard.array(forKey: bookmarksKey) as? [Data] ?? [] {
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                                     relativeTo: nil, bookmarkDataIsStale: &isStale) else {
                continue
            }
            if (url.startAccessingSecurityScopedResource()) {
                accessedURLs.append(url)
            }
            if (isStale), let renewed = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                                               includingResourceValuesForKeys: nil, relativeTo: nil) {
                fresh.append(renewed)
            } else {
                fresh.append(bookmark)
            }
        }
        UserDefaults.standard.set(fresh, forKey: bookmarksKey)
        // The library too: a .bin inserted from it may have others beside it
        var isStale = false
        if let bookmark = UserDefaults.standard.data(forKey: LibraryModel.folderBookmarkKey),
           let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale),
           url.startAccessingSecurityScopedResource() {
            accessedURLs.append(url)
        }
    }

    /// Asks for read access to a folder; true when it was granted.
    static func requestAccess(to folder: URL, title: String = "Allow Previews",
                              message: String = "Allow TiMac to read the disk images and cartridges in this folder to preview them.") -> Bool {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.prompt = "Allow"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        guard (panel.runModal() == .OK), let url = panel.url else {
            return false
        }
        guard let bookmark = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                                   includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return false
        }
        if (url.startAccessingSecurityScopedResource()) {
            accessedURLs.append(url)
        }
        var bookmarks = UserDefaults.standard.array(forKey: bookmarksKey) as? [Data] ?? []
        bookmarks.append(bookmark)
        UserDefaults.standard.set(bookmarks, forKey: bookmarksKey)
        return true
    }
}


@MainActor
final class DiskCatalogPanelPreview: NSObject, NSOpenSavePanelDelegate {
    let view: NSView
    private let scrollView: NSScrollView
    private let textView: NSTextView
    private let allowButton: NSButton
    private weak var panel: NSOpenPanel?
    private var deniedFolder: URL?
    private var generation = 0
    private let placeholder: String
    private let describe: @Sendable (URL) -> String

    /// The default describes disk images; `describe` runs off the main thread.
    init(placeholder: String = "Select a disk image to see its catalog.",
         describe: @escaping @Sendable (URL) -> String = { url in
             TIDiskCatalog.read(url: url)?.listing() ?? "No TI-99 file system found in \(url.lastPathComponent)."
         }) {
        self.placeholder = placeholder
        self.describe = describe
        // Short, so the panel's file list keeps most of the height
        view = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: Self.height))

        scrollView = NSScrollView(frame: Self.scrollFrame(width: 560, height: Self.height, showingButton: false))
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        textView = NSTextView(frame: scrollView.contentView.bounds)
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.autoresizingMask = [.width]
        scrollView.documentView = textView
        view.addSubview(scrollView)

        allowButton = NSButton(title: "Allow Previews in This Folder…", target: nil, action: nil)
        allowButton.frame = NSRect(x: 12, y: 6, width: 260, height: 28)
        allowButton.isHidden = true
        view.addSubview(allowButton)

        super.init()
        allowButton.target = self
        allowButton.action = #selector(allowFolder(_:))
        DiskPreviewFolders.startAccessing()
        show(placeholder)
    }

    /// Adds the pane to a panel, disclosed.
    func attach(to panel: NSOpenPanel) {
        self.panel = panel
        panel.accessoryView = view
        panel.isAccessoryViewDisclosed = true
        panel.delegate = self
    }

    private func show(_ text: String, deniedFolder: URL? = nil) {
        textView.string = text
        self.deniedFolder = deniedFolder
        allowButton.isHidden = (deniedFolder == nil)
        // The list uses the button's row when there's no button
        scrollView.frame = Self.scrollFrame(width: view.bounds.width, height: view.bounds.height,
                                             showingButton: deniedFolder != nil)
    }

    private static let height: CGFloat = 130

    private static func scrollFrame(width: CGFloat, height: CGFloat, showingButton: Bool) -> NSRect {
        let bottom: CGFloat = showingButton ? 40 : 6
        return NSRect(x: 12, y: bottom, width: width - 24, height: height - bottom - 6)
    }

    @objc private func allowFolder(_ sender: Any?) {
        guard let folder = deniedFolder else {
            return
        }
        if (DiskPreviewFolders.requestAccess(to: folder)) {
            update(url: panel?.url)
        }
    }

    nonisolated func panelSelectionDidChange(_ sender: Any?) {
        MainActor.assumeIsolated {
            guard let panel = sender as? NSOpenPanel else {
                return
            }
            update(url: panel.url)
        }
    }

    private func update(url: URL?) {
        generation += 1
        let current = generation
        guard let url = url, !url.hasDirectoryPath else {
            show(placeholder)
            return
        }

        // Reading and decoding (HFE in particular) can take a moment, so do it off the main thread
        show("Reading \(url.lastPathComponent)…")
        let describe = self.describe
        DispatchQueue.global(qos: .userInitiated).async {
            let readable = FileManager.default.isReadableFile(atPath: url.path)
            let listing = readable ? describe(url) : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard current == self.generation else {
                        return
                    }
                    if let listing = listing {
                        self.show(listing)
                    } else {
                        let folder = url.deletingLastPathComponent()
                        self.show("The app can't read files in \"\(folder.lastPathComponent)\" until you allow it.\nAllow it once and every file in that folder shows its preview here.",
                                  deniedFolder: folder)
                    }
                }
            }
        }
    }
}

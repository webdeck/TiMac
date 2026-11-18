//
//  DiskCatalogPanelPreview.swift
//  TI994A
//
//  The catalog pane of the disk choosers: an open panel accessory, shown by default, listing the
//  files on the selected image. The sandbox only lets the app read a file before it is chosen
//  when it already has access, so the pane can ask for read access to the whole folder once.
//

import AppKit


/// Folders the user allowed the disk choosers to preview, remembered with read-only bookmarks.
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
    }

    /// Asks for read access to a folder; true when it was granted.
    static func requestAccess(to folder: URL) -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Allow Disk Previews"
        panel.message = "Allow TI-99/4A to read the disk images in this folder to show their catalogs."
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
    private let textView: NSTextView
    private let allowButton: NSButton
    private weak var panel: NSOpenPanel?
    private var deniedFolder: URL?
    private var generation = 0

    override init() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 270))

        let scrollView = NSScrollView(frame: NSRect(x: 12, y: 40, width: 536, height: 222))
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
        show("Select a disk image to see its catalog.")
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
            show("Select a disk image to see its catalog.")
            return
        }

        // Reading and decoding (HFE in particular) can take a moment, so do it off the main thread
        show("Reading \(url.lastPathComponent)…")
        DispatchQueue.global(qos: .userInitiated).async {
            let readable = FileManager.default.isReadableFile(atPath: url.path)
            let listing = readable ? (TIDiskCatalog.read(url: url)?.listing() ?? "No TI-99 file system found in \(url.lastPathComponent).") : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard current == self.generation else {
                        return
                    }
                    if let listing = listing {
                        self.show(listing)
                    } else {
                        let folder = url.deletingLastPathComponent()
                        self.show("The app can't read disks in \"\(folder.lastPathComponent)\" until you allow it.\nAllow it once and every disk in that folder shows its catalog here.",
                                  deniedFolder: folder)
                    }
                }
            }
        }
    }
}

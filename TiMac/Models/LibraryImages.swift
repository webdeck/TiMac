//
//  LibraryImages.swift
//  TiMac
//
//  The library items' pictures: box art, labels, screenshots. See docs/library.md.
//

import AppKit
import UniformTypeIdentifiers

extension LibraryModel {
    func url(_ image: LibraryImage) -> URL? { folder?.appendingPathComponent(image.path) }

    nonisolated static func isImage(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }

    /// Copies pictures to an item. The kind is guessed from the name when it isn't given.
    func addImages(_ urls: [URL], to item: LibraryItem, kind: LibraryImage.Kind? = nil) throws {
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if (accessing) { url.stopAccessingSecurityScopedResource() } }
            guard Self.isImage(url), NSImage(contentsOf: url) != nil else { throw LibraryError("\(url.lastPathComponent) isn’t a picture TiMac can read.") }
            try addImage(try Data(contentsOf: url), name: url.lastPathComponent, to: item, kind: kind ?? LibraryRules.imageKind(fileName: url.lastPathComponent))
        }
    }

    private func addImage(_ data: Data, name: String, to item: LibraryItem, kind: LibraryImage.Kind) throws {
        guard let folder, let index else { throw LibraryError("No library folder is chosen.") }
        let destination = folder.appendingPathComponent("images/\(item.id)", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let url = Self.freeURL(name, in: destination)
        try data.write(to: url, options: .atomic)
        try index.save(LibraryImage(item: item.id, file: url.lastPathComponent, kind: kind))
        reload()
        readManuals()
    }

    func chooseImages(for item: LibraryItem) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Add Pictures"
        panel.prompt = "Add"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        do { try addImages(Automation.run(panel), to: item) } catch { Self.showError("Unable to add the pictures", error.localizedDescription) }
    }

    func pasteImage(to item: LibraryItem) {
        do {
            let pasteboard = NSPasteboard.general
            let files = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).filter(Self.isImage)
            if (!files.isEmpty) {
                try addImages(files, to: item)
            } else if let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try addImage(png, name: "Pasted.png", to: item, kind: .other)
            } else {
                throw LibraryError("There is no picture on the clipboard.")
            }
        } catch {
            Self.showError("Unable to paste", error.localizedDescription)
        }
    }

    func move(_ image: LibraryImage, by offset: Int) {
        guard var list = images[image.item], let from = list.firstIndex(where: { $0.id == image.id }), list.indices.contains(from + offset) else { return }
        list.insert(list.remove(at: from), at: from + offset)
        change { index in
            for (position, var image) in list.enumerated() {
                image.position = position
                try index.save(image)
            }
        }
    }

    /// Moves the picture's file to the Trash.
    func remove(_ image: LibraryImage) {
        do {
            if let url = url(image), FileManager.default.fileExists(atPath: url.path) { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            change { try $0.remove(image) }
        } catch {
            Self.showError("Unable to remove the picture", error.localizedDescription)
        }
    }

    /// An item's pictures go when it does: its number may be another item's later
    func trashImages(of item: Int64) {
        guard let url = folder?.appendingPathComponent("images/\(item)"), FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    // MARK: Attach Screenshot to Library Item

    func attachScreenshot() {
        do {
            _ = try attachScreenshotToRunningItem()
        } catch {
            Self.showError("Unable to attach the screenshot", error.localizedDescription)
        }
    }

    /// The screen, as Save Screenshot… has it, to the item opened from the library
    func attachScreenshotToRunningItem() throws -> String {
        openIfNeeded()
        guard let item = runningItem else { throw LibraryError("Nothing opened from the library is running.") }
        guard let png = ScreenCapture.png() else { throw LibraryError("There is no picture yet.") }
        try addImage(png, name: ScreenCapture.fileName("png"), to: item, kind: .screenshot)
        report("Screenshot attached to “\(item.title)”")
        return "Attached to \(item.id) \(item.title)"
    }
}

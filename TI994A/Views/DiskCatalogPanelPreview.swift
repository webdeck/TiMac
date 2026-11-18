//
//  DiskCatalogPanelPreview.swift
//  TI994A
//
//  The catalog pane of the disk choosers: an open panel accessory, shown by default, listing the
//  files on the selected image.
//

import AppKit
import Quartz


@MainActor
final class DiskCatalogPanelPreview: NSObject, NSOpenSavePanelDelegate {
    private let textView: NSTextView
    private let scrollView: NSScrollView
    private let quickLookView: QLPreviewView?
    let view: NSView
    private var generation = 0

    override init() {
        let size = NSSize(width: 560, height: 240)
        view = NSView(frame: NSRect(origin: .zero, size: size))

        scrollView = NSScrollView(frame: view.bounds.insetBy(dx: 12, dy: 8))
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

        // The sandbox may not let the app read a file before it is chosen; Quick Look (with the
        // app's TIDiskPreview extension) draws the catalog then
        quickLookView = QLPreviewView(frame: view.bounds.insetBy(dx: 12, dy: 8), style: .compact)
        if let quickLookView = quickLookView {
            quickLookView.autoresizingMask = [.width, .height]
            quickLookView.isHidden = true
            view.addSubview(quickLookView)
        }
        super.init()
        show("Select a disk image to see its catalog.")
    }

    /// Adds the pane to a panel, disclosed.
    func attach(to panel: NSOpenPanel) {
        panel.accessoryView = view
        panel.isAccessoryViewDisclosed = true
        panel.delegate = self
    }

    private func show(_ text: String) {
        quickLookView?.isHidden = true
        quickLookView?.previewItem = nil
        scrollView.isHidden = false
        textView.string = text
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
                    } else if let quickLookView = self.quickLookView {
                        self.scrollView.isHidden = true
                        quickLookView.isHidden = false
                        quickLookView.previewItem = url as NSURL
                    } else {
                        self.show("The catalog appears once the disk is chosen.")
                    }
                }
            }
        }
    }
}

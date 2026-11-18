//
//  PreviewProvider.swift
//  TIDiskPreview
//
//  Quick Look previews of TI-99 disk images: a catalog of the files on a floppy (V9T9, PC99,
//  HFE) or an HFDC hard disk (uncompressed CHD). Also describes .rpk cartridges (RPKCatalog,
//  shared with the app's Open Cartridge panel).
//

import Cocoa
import Quartz
import UniformTypeIdentifiers

class PreviewProvider: QLPreviewProvider, QLPreviewingController {

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let html = (url.pathExtension.lowercased() == "rpk") ? Self.cartridgeHTML(url: url) : Self.catalogHTML(url: url)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 640, height: 560)) { reply in
            reply.stringEncoding = .utf8
            reply.title = url.lastPathComponent
            return Data(html.utf8)
        }
    }

    static func catalogHTML(url: URL) -> String {
        let body: String
        if let catalog = TIDiskCatalog.read(url: url) {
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

    private static func page(title: String, body: String) -> String {
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>
        body { background: #1d2a6b; color: #e6f0ff; margin: 0; padding: 18px; }
        h1 { font: 600 15px -apple-system, sans-serif; color: #9fd3ff; margin: 0 0 12px 0; }
        pre { font: 13px Menlo, monospace; line-height: 1.35; margin: 0; white-space: pre-wrap; }
        </style></head><body><h1>\(escape(title))</h1><pre>\(body)</pre></body></html>
        """
    }

    private static func escape(_ text: String) -> String {
        return text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

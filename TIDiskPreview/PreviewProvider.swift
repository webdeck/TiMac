//
//  PreviewProvider.swift
//  TIDiskPreview
//
//  Quick Look previews of TI-99 disk images: a catalog of the files on a floppy (V9T9, PC99,
//  HFE) or an HFDC hard disk (uncompressed CHD).
//

import Cocoa
import Quartz
import UniformTypeIdentifiers

class PreviewProvider: QLPreviewProvider, QLPreviewingController {

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let html = Self.catalogHTML(url: url)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 640, height: 560)) { reply in
            reply.stringEncoding = .utf8
            reply.title = url.lastPathComponent
            return Data(html.utf8)
        }
    }

    static func catalogHTML(url: URL) -> String {
        let body: String
        if let catalog = readCatalog(url: url) {
            body = escape(catalog.listing())
        } else {
            body = "No TI-99 file system found in \(escape(url.lastPathComponent))."
        }
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>
        body { background: #1d2a6b; color: #e6f0ff; margin: 0; padding: 18px; }
        h1 { font: 600 15px -apple-system, sans-serif; color: #9fd3ff; margin: 0 0 12px 0; }
        pre { font: 13px Menlo, monospace; line-height: 1.35; margin: 0; }
        </style></head><body><h1>\(escape(url.lastPathComponent))</h1><pre>\(body)</pre></body></html>
        """
    }

    static func readCatalog(url: URL) -> TIDiskCatalog? {
        if (url.pathExtension.lowercased() == "chd") {
            guard let chd = try? CHDFile(url: url, writable: false), let geometry = try? chd.readGeometry() else {
                return nil
            }
            return TIDiskCatalog.read(TICHDSectors(chd: chd, geometry: geometry))
        }
        guard let data = try? Data(contentsOf: url),
              let dump = TISectorDump.load(floppyFile: [UInt8](data), fileExtension: url.pathExtension) else {
            return nil
        }
        return TIDiskCatalog.read(dump)
    }

    private static func escape(_ text: String) -> String {
        return text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

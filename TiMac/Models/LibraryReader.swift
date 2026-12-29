//
//  LibraryReader.swift
//  TiMac
//
//  Reads manuals' text into the library's index, so that a search finds what is inside them: the text a
//  PDF holds, or recognized from the picture of a page without any. Emulator-free: tools/library-read.sh
//  runs it without the app. See docs/library.md.
//

import AppKit
import PDFKit
import Vision

final class LibraryReader {
    struct Progress {
        var item = ""
        var page = 0
        var pageCount = 0
        /// Manuals (or pictures) still to read, this one included
        var remaining = 0
    }

    private let folder: URL
    private let index: LibraryIndex
    private let progress: (Progress) -> Void
    private let isCancelled: () -> Bool
    private(set) var pagesRead = 0
    private(set) var pagesRecognized = 0

    /// The reader has its own connection to the index, as it runs beside the window.
    init(folder: URL, progress: @escaping (Progress) -> Void = { _ in }, isCancelled: @escaping () -> Bool = { false }) throws {
        self.folder = folder
        index = try LibraryIndex(folder: folder)
        self.progress = progress
        self.isCancelled = isCancelled
    }

    /// Reads every picture and manual not read yet, a page at a time. Stopped, it goes on from the same page the next time.
    func read() throws {
        try readImages()
        while let next = try index.nextUnread() {
            guard !isCancelled() else { return }
            let url = folder.appendingPathComponent(next.path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                try index.setMissing(next.id, path: next.path)
                continue
            }
            let isRead = try autoreleasepool {
                url.pathExtension.lowercased() == "pdf" ? try readPDF(url, next) : try readDocument(url, next)
            }
            // A page may have been left for the next time
            if (isCancelled()) { return }
            try index.finishText(of: next.id, isRead ? .read : .failed)
            try readImages()
        }
    }

    /// Before the manuals, as each takes a moment and a manual may take minutes
    private func readImages() throws {
        while !isCancelled(), let next = try index.nextUnreadImage() {
            progress(Progress(item: next.image.file, page: 1, pageCount: 1, remaining: next.remaining))
            let text = autoreleasepool { Self.recognize(folder.appendingPathComponent(next.image.path)) }
            try index.saveText(text, of: next.image)
        }
    }

    /// The words in a picture, then what Vision sees in it, such as "spacecraft, sky". Empty for one it can't read
    private static func recognize(_ url: URL) -> String {
        let words = textRequest(), subjects = VNClassifyImageRequest()
        guard (try? VNImageRequestHandler(url: url).perform([words, subjects])) != nil else { return "" }
        let names = (subjects.results ?? []).filter { $0.hasMinimumRecall(0.01, forPrecision: 0.9) }.map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        return [text(words), names.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func textRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        return request
    }

    private static func text(_ request: VNRecognizeTextRequest) -> String {
        (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private func readDocument(_ url: URL, _ next: (id: Int64, path: String, remaining: Int)) throws -> Bool {
        progress(Progress(item: url.lastPathComponent, page: 1, pageCount: 1, remaining: next.remaining))
        var text: String?
        switch url.pathExtension.lowercased() {
        // As plain text: an HTML page could load pictures from the web
        case "txt", "md", "a99", "html":
            text = (try? Data(contentsOf: url)).map { String(data: $0, encoding: .utf8) ?? String(decoding: $0, as: Unicode.ASCII.self) }
        case "xlsx": break
        default: text = try? NSAttributedString(url: url, options: [:], documentAttributes: nil).string
        }
        guard let text else { return false }
        try index.saveText(text, page: 0, of: next.id)
        pagesRead += 1
        return true
    }

    private func readPDF(_ url: URL, _ next: (id: Int64, path: String, remaining: Int)) throws -> Bool {
        guard let document = PDFDocument(url: url), !document.isLocked else { return false }
        let done = try index.pagesRead(of: next.id)
        for number in 0..<document.pageCount where !done.contains(number) {
            if (isCancelled()) { return true }
            progress(Progress(item: url.lastPathComponent, page: number + 1, pageCount: document.pageCount, remaining: next.remaining))
            try autoreleasepool {
                guard let page = document.page(at: number) else { return }
                var text = page.string ?? ""
                if (text.unicodeScalars.count(where: CharacterSet.alphanumerics.contains) < 8) {
                    text = Self.recognize(page)
                    pagesRecognized += 1
                }
                try index.saveText(text, page: number, of: next.id)
                pagesRead += 1
            }
        }
        return document.pageCount > 0
    }

    /// The text in a page's picture
    // shortcut: English only, add languages here if manuals in others don't turn up in searches
    private static func recognize(_ page: PDFPage) -> String {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return "" }
        // 200 dots per inch reads typewritten pages; the limit keeps a poster from taking gigabytes
        let scale = min(200 / 72, 3000 / max(bounds.width, bounds.height))
        let isTurned = page.rotation % 180 != 0
        let width = Int((isTurned ? bounds.height : bounds.width) * scale), height = Int((isTurned ? bounds.width : bounds.height) * scale)
        guard width > 2, height > 2,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return "" }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        guard let image = context.makeImage() else { return "" }
        let request = textRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return "" }
        return text(request)
    }
}

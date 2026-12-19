//
//  SerialPrinter.swift
//  TiMac
//
//  An Epson FX-80 on an RS232/PIO port. A job ends after some seconds without data (or Print in
//  the Serial Explorer); its pages go to a Mac printer without a dialog, or to a PDF in a folder.
//

import AppKit

final class PrinterEndpoint: SerialEndpoint {
    let printerName: String?
    let pdfFolder: URL?
    let idleSeconds: Double
    private let printer = EpsonFX80()
    private let ioQueue = DispatchQueue(label: "TiMac.serial.printer")
    private var idleTimer: DispatchSourceTimer?
    private var bytesInJob = 0
    private(set) var jobsPrinted = 0
    private var lastResult = "idle"

    init(printerName: String?, pdfFolder: URL?, idleSeconds: Double) throws {
        if let printerName {
            guard NSPrinter(name: printerName) != nil else {
                throw SerialConnectionError.message("There's no printer named \(printerName).")
            }
        } else if (pdfFolder == nil) {
            throw SerialConnectionError.message("Choose a printer or a folder for PDFs.")
        }
        self.printerName = printerName
        self.pdfFolder = pdfFolder
        self.idleSeconds = max(1, idleSeconds)
    }

    func open(port: SerialPort) throws {}

    func write(_ data: Data) {
        ioQueue.async { [self] in
            for byte in data { printer.feed(byte) }
            bytesInJob += data.count
            idleTimer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: ioQueue)
            timer.schedule(deadline: .now() + idleSeconds)
            timer.setEventHandler { [weak self] in self?.finishJob() }
            timer.resume()
            idleTimer = timer
        }
    }

    /// The pages so far, for the preview.
    var pages: [CGImage] { ioQueue.sync { printer.pages } }

    /// Ends the job now (the explorer's Print button). Returns where it went, or nil if empty.
    @discardableResult
    func printNow() -> String? {
        ioQueue.sync { finishJob() }
    }

    /// Throws the job away.
    func discard() {
        ioQueue.sync {
            idleTimer?.cancel()
            idleTimer = nil
            _ = printer.endJob()
            bytesInJob = 0
            lastResult = "discarded"
        }
    }

    /// On `ioQueue`.
    @discardableResult
    private func finishJob() -> String? {
        idleTimer?.cancel()
        idleTimer = nil
        guard printer.hasContent else { return nil }
        let pages = printer.endJob()
        bytesInJob = 0
        jobsPrinted += 1
        let result = Self.deliver(pages, printerName: printerName, pdfFolder: pdfFolder)
        lastResult = result
        return result
    }

    func close() {
        ioQueue.sync { _ = finishJob() }
    }

    var status: String {
        ioQueue.sync {
            (bytesInJob > 0 ? "printing (\(bytesInJob) bytes)" : "ready") + "; \(jobsPrinted) jobs; last: \(lastResult)"
        }
    }

    // MARK: Output

    /// Sends a finished job's pages to the printer (no dialog) or a new PDF in the folder; returns
    /// where they went. Also the Thermal Printer's.
    static func deliver(_ pages: [CGImage], printerName: String?, pdfFolder: URL?) -> String {
        if let printerName {
            DispatchQueue.main.async { print(pages, on: printerName) }
            return "\(pages.count) page\(pages.count == 1 ? "" : "s") to \(printerName)"
        }
        guard let pdfFolder else { return "nowhere to print" }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        var url = pdfFolder.appendingPathComponent("TiMac Print \(formatter.string(from: Date())).pdf")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = pdfFolder.appendingPathComponent("TiMac Print \(formatter.string(from: Date())) \(n).pdf")
            n += 1
        }
        return writePDF(pages, to: url) ? url.path : "can't write \(url.lastPathComponent)"
    }

    /// US Letter in points
    static let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
    /// Where pages are drawn: ½ in clear at the top and bottom, which most printers can't reach
    static let printableRect = pageRect.insetBy(dx: 0, dy: 36)

    /// `image` scaled to fit `printableRect` (in `bounds`), keeping its shape, centered
    static func fitted(_ image: CGImage, in bounds: CGRect) -> CGRect {
        let area = printableRect.offsetBy(dx: bounds.minX, dy: bounds.minY)
        let scale = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }

    static func writePDF(_ pages: [CGImage], to url: URL) -> Bool {
        var box = pageRect
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return false }
        for page in pages {
            context.beginPDFPage(nil)
            context.interpolationQuality = .none
            context.draw(page, in: fitted(page, in: pageRect))
            context.endPDFPage()
        }
        context.closePDF()
        return true
    }

    /// Prints on the named printer with no panels. Main thread.
    private static func print(_ pages: [CGImage], on printerName: String) {
        guard let printer = NSPrinter(name: printerName) else { return }
        let info = NSPrintInfo()
        info.printer = printer
        info.paperSize = pageRect.size
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let view = PrinterPagesView(pages: pages, pageSize: pageRect.size)
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.jobTitle = "TiMac"
        operation.run()
    }
}

/// The pages stacked top to bottom, one per printed page.
private final class PrinterPagesView: NSView {
    let pages: [CGImage]
    let pageSize: CGSize

    init(pages: [CGImage], pageSize: CGSize) {
        self.pages = pages
        self.pageSize = pageSize
        super.init(frame: CGRect(x: 0, y: 0, width: pageSize.width, height: pageSize.height * CGFloat(max(pages.count, 1))))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: pages.count)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(page - 1) * pageSize.height, width: pageSize.width, height: pageSize.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.interpolationQuality = .none
        for (i, page) in pages.enumerated() {
            let rect = CGRect(x: 0, y: CGFloat(i) * pageSize.height, width: pageSize.width, height: pageSize.height)
            guard rect.intersects(dirtyRect) else { continue }
            // Flipped view: draw the image upright
            context.saveGState()
            context.translateBy(x: 0, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(page, in: PrinterEndpoint.fitted(page, in: CGRect(origin: .zero, size: rect.size)))
            context.restoreGState()
        }
    }
}

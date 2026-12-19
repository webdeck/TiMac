//
//  ThermalPaper.swift
//  TiMac
//
//  The Thermal Printer's paper roll: the CPU thread burns dots and moves the paper; a job ends
//  after some seconds without either (or Print in the Thermal Printer window), and its strip goes
//  to a Mac printer without a dialog, or to a PDF, at true size on Letter pages.
//

import AppKit

/// Where finished jobs go, as saved.
struct ThermalPrinterOutput: Codable, Equatable {
    var printerName: String? = nil
    var pdfFolderBookmark: Data? = nil
    var pdfFolderPath: String? = nil
    var idleSeconds: Double = 5

    private static let key = "ThermalPrinterOutput"

    static var saved: ThermalPrinterOutput {
        get {
            UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? ThermalPrinterOutput()
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key)
            ThermalPaper.shared.outputChanged()
        }
    }

    var summary: String {
        let target = printerName ?? pdfFolderPath.map { "PDF to " + URL(fileURLWithPath: $0).lastPathComponent } ?? "nowhere (choose a printer or a folder)"
        return target + String(format: ", job ends after %.0f s idle", idleSeconds)
    }
}

final class ThermalPaper {
    static let shared = ThermalPaper()

    /// MAME's paper: 242 pixels at 120 dpi across, 72 rows per inch
    static let width = ThermalPrinter.paperWidth
    static let horizontalDPI = 120.0
    static let verticalDPI = 72.0
    /// 10 in of paper per page, between the margins
    static let rowsPerPage = Int(PrinterEndpoint.printableRect.height)

    private let lock = NSLock()
    /// Burnt dots of the current job, by row: four 64-bit words per row
    private var rows: [Int: [UInt64]] = [:]
    private var headRow = 0
    private var jobStartRow: Int?
    private var lastActivity: UInt64 = 0
    /// Bumped on every change, for the window's refresh
    private(set) var generation = 0
    private var lastJobImage: CGImage?
    private(set) var jobsPrinted = 0
    private var lastResult = "idle"

    private let queue = DispatchQueue(label: "TiMac.thermal.paper")
    private var idleTimer: DispatchSourceTimer?
    private var output = ThermalPrinterOutput.saved
    private var pdfFolder: URL?

    private init() {
        resolveFolder()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler { [weak self] in self?.checkIdle() }
        timer.resume()
        idleTimer = timer
    }

    // MARK: From the CPU thread

    /// Burns dots at pixel columns `xs` on `row`.
    func burn(_ xs: [Int], row: Int) {
        lock.withLock {
            startJobIfNeeded()
            var words = rows[row] ?? [0, 0, 0, 0]
            for x in xs where x >= 0 && x < Self.width {
                words[x >> 6] |= UInt64(1) << UInt64(x & 63)
            }
            rows[row] = words
            touch()
        }
    }

    /// The paper moved: the head is over `row`.
    func moved(to row: Int) {
        lock.withLock {
            guard row != headRow else { return }
            startJobIfNeeded()
            headRow = row
            touch()
        }
    }

    /// The feed button: a job in progress stays open while it's held.
    func activity() {
        lock.withLock { if (jobStartRow != nil) { touch() } }
    }

    private func startJobIfNeeded() {
        if (jobStartRow == nil) { jobStartRow = headRow }
    }

    private func touch() {
        lastActivity = DispatchTime.now().uptimeNanoseconds
        generation &+= 1
    }

    // MARK: Jobs

    private func checkIdle() {
        let due = lock.withLock {
            jobStartRow != nil && DispatchTime.now().uptimeNanoseconds - lastActivity > UInt64(output.idleSeconds * 1e9)
        }
        if (due) { finishJob() }
    }

    /// Ends the job now (the window's Print). Returns where it went, or nil if nothing was burnt.
    @discardableResult
    func printNow() -> String? {
        queue.sync { finishJob() }
    }

    /// Throws the job away.
    func discard() {
        lock.withLock {
            rows = [:]
            jobStartRow = nil
            lastResult = "discarded"
            generation &+= 1
        }
    }

    /// On `queue`. A job with no dots (paper feed only) isn't printed.
    @discardableResult
    private func finishJob() -> String? {
        let strip: CGImage? = lock.withLock {
            defer {
                rows = [:]
                jobStartRow = nil
                generation &+= 1
            }
            guard !rows.isEmpty else { return nil }
            return image(from: rows.keys.min()!, to: rows.keys.max()!)
        }
        guard let strip else { return nil }
        let pages = Self.pages(of: strip)
        let result = PrinterEndpoint.deliver(pages, printerName: output.printerName, pdfFolder: pdfFolder)
        lock.withLock {
            lastJobImage = strip
            jobsPrinted += 1
            lastResult = result
            generation &+= 1
        }
        return result
    }

    var status: String {
        lock.withLock {
            (jobStartRow != nil ? "printing (\(rows.count) rows)" : "ready") + "; \(jobsPrinted) jobs; last: \(lastResult)"
        }
    }

    var isPrinting: Bool { lock.withLock { jobStartRow != nil } }

    func outputChanged() {
        queue.async { [self] in
            output = ThermalPrinterOutput.saved
            resolveFolder()
        }
    }

    private func resolveFolder() {
        pdfFolder = output.printerName == nil ? (try? SerialConnections.resolve(output.pdfFolderBookmark, output.pdfFolderPath)) ?? nil : nil
    }

    /// Whether finished jobs have somewhere to go.
    var hasDestination: Bool { queue.sync { output.printerName != nil || pdfFolder != nil } }

    // MARK: Images

    /// The paper for the window: the job so far down to the head, else the last job; nil when
    /// nothing changed since `generation`.
    func snapshot(ifNewerThan seen: Int) -> (image: CGImage?, isJob: Bool, generation: Int)? {
        lock.withLock {
            guard generation != seen else { return nil }
            if let start = jobStartRow {
                let first = min(start, rows.keys.min() ?? start)
                let last = max(headRow, rows.keys.max() ?? headRow)
                return (image(from: first, to: last), true, generation)
            }
            return (lastJobImage, false, generation)
        }
    }

    /// The job's pages, for MCP: the current job, else the last one.
    func pagesForExport() -> [CGImage] {
        let strip: CGImage? = lock.withLock {
            if let first = rows.keys.min(), let last = rows.keys.max() { return image(from: first, to: last) }
            return lastJobImage
        }
        return strip.map(Self.pages) ?? []
    }

    /// Rows `first...last` as black dots on white. Under `lock`.
    private func image(from first: Int, to last: Int) -> CGImage? {
        let height = last - first + 1, width = Self.width
        guard height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0xff, count: width * height)
        for (row, words) in rows where row >= first && row <= last {
            let base = (row - first) * width
            for x in 0..<width where words[x >> 6] & (UInt64(1) << UInt64(x & 63)) != 0 {
                pixels[base + x] = 0
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Letter pages' printable area (`PrinterEndpoint.printableRect`) at 144 dpi, with the strip at true size, centered across, 10 in of it per page.
    static func pages(of strip: CGImage) -> [CGImage] {
        let dpi = 144.0
        let area = PrinterEndpoint.printableRect
        let pageWidth = Int(area.width / 72 * dpi), pageHeight = Int(area.height / 72 * dpi)
        let stripWidth = Double(strip.width) / horizontalDPI * dpi
        let rowHeight = dpi / verticalDPI
        var pages: [CGImage] = []
        var top = 0
        while top < strip.height {
            let count = min(rowsPerPage, strip.height - top)
            guard let piece = strip.cropping(to: CGRect(x: 0, y: top, width: strip.width, height: count)),
                  let context = CGContext(data: nil, width: pageWidth, height: pageHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { break }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight))
            context.interpolationQuality = .none
            let height = Double(count) * rowHeight
            context.draw(piece, in: CGRect(x: (Double(pageWidth) - stripWidth) / 2, y: Double(pageHeight) - height,
                                           width: stripWidth, height: height))
            if let page = context.makeImage() { pages.append(page) }
            top += count
        }
        return pages
    }
}

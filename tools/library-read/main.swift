//  Reads the library's manuals into its index without the app. See docs/library.md.

import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let limit = CommandLine.arguments.count > 2 ? Double(CommandLine.arguments[2])! * 60 : .infinity
let start = Date()
var item = ""
signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)
var isStopped = false
let sources = [SIGINT, SIGTERM].map { number in
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { isStopped = true }
    source.resume()
    return source
}
// Below the emulator, so that it keeps its timing
DispatchQueue.global(qos: .utility).async {
    do {
        var reader: LibraryReader!
        reader = try LibraryReader(folder: folder, progress: { progress in
            guard progress.item != item else { return }
            item = progress.item
            print("\(Int(Date().timeIntervalSince(start))) s: \(reader.pagesRead) pages, \(reader.pagesRecognized) recognized, \(progress.remaining) manuals left: \(item) (\(progress.pageCount) pages)")
        }, isCancelled: { isStopped || Date().timeIntervalSince(start) > limit })
        try reader.read()
        print("\(Int(Date().timeIntervalSince(start))) s: \(reader.pagesRead) pages, \(reader.pagesRecognized) recognized. Stopped or done")
        exit(0)
    } catch {
        print("Unable to read the manuals: \(error.localizedDescription)")
        exit(1)
    }
}
dispatchMain()

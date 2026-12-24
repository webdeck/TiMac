// What HX5102.swift needs of the app, beside tms9995-check's stubs.
import Foundation

struct DriveActivity { enum Kind { case seek, read, write } }

final class MyarcHFDC {
    let scheduler = EmulatedScheduler()
    private(set) lazy var floppies = (0..<4).map { _ in FloppyDrive(scheduler: scheduler, driveType: .drive525DD) }
    func noteFloppyActivity(_ index: Int, kind: DriveActivity.Kind, id: (cylinder: Int, head: Int, sector: Int)?) {}
}

final class BIOSStore {
    enum ROM { case hx5102ROM1, hx5102ROM2 }
    static let shared = BIOSStore()
    func data(_ rom: ROM) -> Data? {
        guard CommandLine.arguments.count > 1 else { return nil }
        let name = rom == .hx5102ROM1 ? "hx5102_rom1.u25" : "hx5102_rom2.u29"
        return FileManager.default.contents(atPath: CommandLine.arguments[1] + "/" + name)
    }
}

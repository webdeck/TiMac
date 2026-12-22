//
//  ConsoleModel.swift
//  TiMac
//
//  The console emulated: TI-99/4A, TI-99/4QI or TI-99/4. Differences follow MAME ti99_4x.cpp.
//

import Foundation


/// The consoles Settings offers.
///
/// - TI-99/4A: `ti99_4a.zip`.
/// - TI-99/4QI: the 4A's CPU ROM and GROMs 1-2 with its own GROM 0 (`ti99_4qi.zip`), which
///   drops the search for ROM-only cartridges. CRU accesses don't reach the cartridge slot.
/// - TI-99/4: its own ROM and GROMs (`ti99_4.zip`), a TMS9918 (no bitmap mode), and the 40-key
///   keyboard: columns 0-4, no Alpha Lock, joysticks on columns 5 and 6.
enum ConsoleModel: String, CaseIterable, Identifiable {
    case ti99_4a
    case ti99_4qi
    case ti99_4

    var id: String { rawValue }

    /// GROM 0's table of VDP registers 0-7 the console's boot GPL writes (00 20 F0 0E F9 86 F8 F7),
    /// with the bits the TMS9918A ignores set in R2, R4, R5 and R6.
    var bootVDPRegisterTable: ClosedRange<UInt16> {
        switch self {
        case .ti99_4a:  return 0x0451...0x0458
        case .ti99_4qi: return 0x042a...0x0431
        case .ti99_4:   return 0x0403...0x040a
        }
    }

    var title: String {
        switch self {
        case .ti99_4a:  return "TI-99/4A"
        case .ti99_4qi: return "TI-99/4QI"
        case .ti99_4:   return "TI-99/4"
        }
    }

    static let defaultsKey = "ConsoleModel"
    static let defaultModel = ConsoleModel.ti99_4a

    /// The model chosen in Settings, whether or not its ROMs are available.
    static var saved: ConsoleModel {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(ConsoleModel.init(rawValue:)) ?? defaultModel
    }

    /// The ROM sets the model needs.
    var romSets: [BIOSStore.ROMSet] {
        switch self {
        case .ti99_4a:  return [.console]
        case .ti99_4qi: return [.console, .console4QI]
        case .ti99_4:   return [.console4]
        }
    }

    /// Every ROM set it needs was found in the BIOS folder.
    var isAvailable: Bool {
        romSets.allSatisfy { BIOSStore.shared.isAvailable($0) }
    }

    /// The zips that are missing, for Settings.
    var missingZipNames: [String] {
        romSets.filter { !BIOSStore.shared.isAvailable($0) }.map(\.zipName)
    }

    /// The console ROM's even (high) and odd (low) byte files.
    var consoleROMs: (high: BIOSStore.ROM, low: BIOSStore.ROM) {
        switch self {
        case .ti99_4a, .ti99_4qi: return (.consoleHigh, .consoleLow)
        case .ti99_4:             return (.console4High, .console4Low)
        }
    }

    /// GROMs 0-2.
    var groms: [BIOSStore.ROM] {
        switch self {
        case .ti99_4a:  return [.grom0, .grom1, .grom2]
        case .ti99_4qi: return [.grom0QI, .grom1, .grom2]
        case .ti99_4:   return [.grom0_4, .grom1_4, .grom2_4]
        }
    }

    /// The only VDP the console can have, or nil when Settings' choice applies.
    var requiredVDP: VDPType? {
        self == .ti99_4 ? .tms9918 : nil
    }

    /// The 4QI doesn't pass CRU accesses to the cartridge slot (MAME `cruread`/`cruwrite`).
    var routesCRUToCartridge: Bool {
        self != .ti99_4qi
    }

    /// The TI-99/4's 40-key keyboard, scanned without Alpha Lock, with joysticks on columns 5-6.
    var hasFortyKeyKeyboard: Bool {
        self == .ti99_4
    }
}


/// The console being emulated. It's changed only by `select(_:)` inside a system reset, and by
/// `MemoryBus.loadBIOS()` (also followed by a reset).
enum Console {
    /// Read without a lock on the CPU thread (9901, CRU) and the main thread (key maps).
    private(set) static var current: ConsoleModel = effectiveSaved

    /// The saved model when its ROMs are in the BIOS folder, else the TI-99/4A.
    static var effectiveSaved: ConsoleModel {
        let saved = ConsoleModel.saved
        return saved.isAvailable ? saved : .ti99_4a
    }

    /// The VDP fitted to `model`: the one it requires, else Settings' choice.
    static func vdpType(for model: ConsoleModel) -> VDPType {
        model.requiredVDP ?? VDPType.saved
    }

    /// Fits `model`'s ROMs and VDP. Call it as a `resetSystem` preparation, so the console
    /// starts from power-on.
    static func select(_ model: ConsoleModel) {
        current = model
        MemoryBus.shared.mainMemory.loadConsoleROM()
        MemoryBus.shared.gromMemory.loadConsoleGROMs()
        selectVDP()
        DispatchQueue.main.async {
            KeyboardMatrix.shared.releaseAllKeys()
            ObjectFileModel.shared.consoleROMChanged()
        }
    }

    /// Sets the model without loading its ROMs, for `MemoryBus.loadBIOS()`, which loads them.
    static func setCurrent(_ model: ConsoleModel) {
        current = model
        selectVDP()
    }

    private static func selectVDP() {
        let vdp = vdpType(for: current)
        if (VDP.currentType != vdp) {
            VDP.select(vdp)
        }
    }
}

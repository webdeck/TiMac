//
//  ConsoleModel.swift
//  TiMac
//
//  The console emulated: TI-99/4A, TI-99/4QI, TI-99/4 or Geneve 9640, stock or with the GenMod. The TIs' differences follow MAME ti99_4x.cpp.
//

import Foundation


/// The consoles Settings offers.
///
/// - TI-99/4A: `ti99_4a.zip`.
/// - TI-99/4QI: the 4A's CPU ROM and GROMs 1-2 with its own GROM 0 (`ti99_4qi.zip`), which
///   drops the search for ROM-only cartridges. CRU accesses don't reach the cartridge slot.
/// - TI-99/4A with EVPC: a 4A whose VDP and sound chip moved to SNUG's EVPC (`EVPCCard`, a V9938), with a
///   GROM 1 patched for it (`ti99_4ev.zip`) and the card's DSR (`ti99_evpc.zip`).
/// - TI-99/4P (SGCPU): SNUG's 4A console on a card in the box (`SGCPUBoard`, `ti99_4p.zip`), with the EVPC. It has no
///   cartridge port and no GROMs; the HSGPL is always fitted and supplies them.
/// - TI-99/4: its own ROM and GROMs (`ti99_4.zip`), a TMS9918 (no bitmap mode), and the 40-key
///   keyboard: columns 0-4, no Alpha Lock, joysticks on columns 5 and 6.
/// - Geneve 9640: another computer, on a card in the Peripheral Expansion Box (`GeneveBoard`), with
///   its boot ROM in `geneve.zip`, a TMS9995 and a V9938. It has no cartridge port or console GROMs.
/// - Geneve 9640 GenMod: that card modified to reach a MEMEX card's 2 MB, with boot ROMs of its own (`genmod.zip`).
enum ConsoleModel: String, CaseIterable, Identifiable {
    case ti99_4a
    case ti99_4qi
    case ti99_4ev
    case ti99_4p
    case ti99_4
    case geneve
    case genmod

    /// Either Geneve
    var isGeneve: Bool { self == .geneve || self == .genmod }

    /// The EVPC card is part of the console
    var hasEVPC: Bool { self == .ti99_4ev || isSGCPU }

    var isSGCPU: Bool { self == .ti99_4p }

    /// Why a cartridge can't be inserted, or nil
    var noCartridgeMessage: String? {
        isGeneve ? Self.notOnGeneveMessage : isSGCPU ? "The SGCPU (TI-99/4P) has no cartridge port. Choose another TI-99 in Settings > Emulator first." : nil
    }

    /// Why a cartridge, E/A program or saved state is refused on a Geneve
    static let notOnGeneveMessage = "The Geneve 9640 is running. Choose a TI-99 in Settings > Emulator first."

    var id: String { rawValue }

    /// GROM 0's table of VDP registers 0-7 the console's boot GPL writes (00 20 F0 0E F9 86 F8 F7),
    /// with the bits the TMS9918A ignores set in R2, R4, R5 and R6.
    var bootVDPRegisterTable: ClosedRange<UInt16> {
        switch self {
        case .ti99_4a, .ti99_4ev, .ti99_4p, .geneve, .genmod: return 0x0451...0x0458  // unused on the Geneve
        case .ti99_4qi: return 0x042a...0x0431
        case .ti99_4:   return 0x0403...0x040a
        }
    }

    var title: String {
        switch self {
        case .ti99_4a:  return "TI-99/4A"
        case .ti99_4qi: return "TI-99/4QI"
        case .ti99_4ev: return "TI-99/4A with EVPC"
        case .ti99_4p:  return "SGCPU (TI-99/4P)"
        case .ti99_4:   return "TI-99/4"
        case .geneve:   return "Geneve 9640"
        case .genmod:   return "Geneve 9640 GenMod"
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
        case .ti99_4ev: return [.console, .console4EV, .evpc]
        case .ti99_4p:  return [.console, .console4EV, .evpc, .console4P]
        case .ti99_4:   return [.console4]
        case .geneve:   return [.geneve]
        case .genmod:   return [.genmod]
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

    /// The console ROM's even (high) and odd (low) byte files. The Geneve has none; the 4A's stay loaded, unseen.
    var consoleROMs: (high: BIOSStore.ROM, low: BIOSStore.ROM) {
        switch self {
        case .ti99_4a, .ti99_4qi, .ti99_4ev, .geneve, .genmod: return (.consoleHigh, .consoleLow)
        case .ti99_4:             return (.console4High, .console4Low)
        case .ti99_4p:            return (.console4PHigh, .console4PLow)
        }
    }

    /// Where the ROM at >0000 starts in those files
    var consoleROMOffset: Int { isSGCPU ? 0x2000 : 0 }

    /// GROMs 0-2. The SGCPU has none; these go into its HSGPL (`HSGPLCard.installConsoleGROMs`), and the windows show them.
    var groms: [BIOSStore.ROM] {
        switch self {
        case .ti99_4a, .geneve, .genmod: return [.grom0, .grom1, .grom2]
        case .ti99_4qi: return [.grom0QI, .grom1, .grom2]
        case .ti99_4ev, .ti99_4p: return [.grom0, .grom1EV, .grom2]
        case .ti99_4:   return [.grom0_4, .grom1_4, .grom2_4]
        }
    }

    /// The only VDP the console can have, or nil when Settings' choice applies.
    var requiredVDP: VDPType? {
        switch self {
        case .ti99_4a, .ti99_4qi: return nil
        case .ti99_4: return .tms9918
        case .ti99_4ev, .ti99_4p, .geneve, .genmod: return .v9938
        }
    }

    /// The 4QI doesn't pass CRU accesses to the cartridge slot (MAME `cruread`/`cruwrite`).
    var routesCRUToCartridge: Bool {
        self != .ti99_4qi && !isGeneve && !isSGCPU
    }

    /// The TI-99/4's 40-key keyboard, scanned without Alpha Lock, with joysticks on columns 5-6.
    var hasFortyKeyKeyboard: Bool {
        self == .ti99_4
    }

    var keyboard: KeyboardKind {
        switch self {
        case .ti99_4a, .ti99_4qi, .ti99_4ev, .ti99_4p: return .ti99_4a
        case .ti99_4: return .ti99_4
        case .geneve, .genmod: return .geneve
        }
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
        selectBoard()
        MemoryBus.shared.mainMemory.loadConsoleROM()
        MemoryBus.shared.gromMemory.loadConsoleGROMs()
        selectVDP()
        DispatchQueue.main.async {
            KeyboardMatrix.shared.releaseAllKeys()
            JoystickPortDevice.plugIn()     // a Geneve takes no MBX
            ObjectFileModel.shared.romsChanged()
        }
    }

    /// Sets the model without loading its ROMs, for `MemoryBus.loadBIOS()`, which loads them.
    static func setCurrent(_ model: ConsoleModel) {
        current = model
        selectBoard()
        selectVDP()
    }

    /// The Geneve's board and CPU, or the TI's
    static func selectBoard() {
        let bus = MemoryBus.shared
        let wasGeneve = bus.geneve != nil, wasSGCPU = bus.sgcpu.isEnabled
        if (current.isGeneve) {
            let board = bus.geneve ?? GeneveBoard(memoryBus: bus)
            board.applySettings()
            bus.geneve = board
        } else {
            bus.geneve?.pfm.saveNow()
            bus.geneve = nil
        }
        TMS9900CPU.shared.tms9995 = bus.geneve?.chip
        TMS9900Disassembler.hasTMS9995 = current.isGeneve
        if (wasGeneve != current.isGeneve) {
            UndoLog.shared.set(isOn: false)
            bus.refitDiskController()
            bus.fitMemoryCards()    // some fit only a TI
        } else if (bus.evpc.isEnabled != current.hasEVPC || wasSGCPU != current.isSGCPU) {
            bus.fitMemoryCards()
        }
        if (wasSGCPU != current.isSGCPU) { SettingsModel.applyConsoleAddOns() }
    }

    private static func selectVDP() {
        let vdp = vdpType(for: current)
        if (VDP.currentType != vdp) {
            VDP.select(vdp)
        }
    }
}

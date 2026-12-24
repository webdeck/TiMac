//
//  MultiCartridge.swift
//  TiMac
//
//  The multi-cartridge expander: up to four cartridges in the cartridge port, selected by the GROM base
//  (address lines A8-A13) of each GROM access, or by a switch. Behaves as MAME bus/ti99/gromport/multiconn.cpp
//  (LGPL-2.1+, Michael Zapf). Slot 1 is the cartridge port's own cartridge. See docs/cartridges.md.
//

import Foundation

/// Which cartridge the console sees. `MemoryBus` asks at each GROM access; everything here is
/// under the CPU lock.
final class MultiCartridge {
    static let shared = MultiCartridge()

    static let slotCount = 4
    static let enabledKey = "MultiCartridgeEnabled"
    /// The switch: 0 is Auto, else the slot, from 1
    static let switchKey = "MultiCartridgeSwitch"
    /// Slots 2 to 4; slot 1's is the cartridge port's
    static func bookmarkKey(_ slot: Int) -> String { "MultiCartridgeBookmark\(slot)" }

    private(set) var isEnabled = UserDefaults.standard.bool(forKey: MultiCartridge.enabledKey)
    private(set) var switchPosition = UserDefaults.standard.integer(forKey: MultiCartridge.switchKey)
    /// From 0. Without the expander only the first is connected.
    var modules = [Module?](repeating: nil, count: MultiCartridge.slotCount)
    /// From 0; past the last one there's nothing
    var active = 0

    var activeModule: Module? { modules.indices.contains(active) ? modules[active] : nil }
    /// Slots follow the program's GROM accesses
    var isAutomatic: Bool { isEnabled && switchPosition == 0 }

    /// The settings as stored. The caller then calls `MemoryBus.resetExpander()`.
    func reloadSettings() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        switchPosition = min(max(UserDefaults.standard.integer(forKey: Self.switchKey), 0), Self.slotCount)
    }

    /// The slot after a reset, or for a new position of the switch
    var startSlot: Int { isEnabled ? max(switchPosition - 1, 0) : 0 }

    /// `>9800` + 4 x the slot, and the same of the other GROM ports
    static func slot(_ address: UInt16) -> Int { Int((address >> 2) & 0xff) }

    var statusText: String {
        guard isEnabled else { return "Off" }
        let slots = modules.enumerated().map { "Slot \($0 + 1): \($1?.displayName ?? "empty")" + ($0 == active ? "  (selected)" : "") }
        return (["On, switch at \(switchPosition == 0 ? "Auto" : "slot \(switchPosition)")"] + slots
                + (active >= Self.slotCount ? ["No slot selected (GROM base \(active))"] : [])).joined(separator: "\n")
    }
}

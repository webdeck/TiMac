//
//  FORTi.swift
//  TiMac
//
//  The FORTi sound card: four TMS9919 sound chips on the PEB, write-only, decoded at >8400->87FF
//  with A15 low. Address bits >0002, >0004, >0008 and >0010 select chips 1-4, in any combination
//  (>8406 writes chips 1 and 2). Chips 1 and 3 play on the left, 2 and 4 on the right. The
//  console's own chip decodes the whole range, so it hears every FORTi write too.
//  Behavior from MAME bus/ti99/peb/forti.cpp (Michael Zapf, LGPL-2.1+); the chips are
//  TMS9919Sound's generators 1-4, on its timeline.
//

import Foundation

final class FORTi {
    static let shared = FORTi()
    static let enabledKey = "FORTiEnabled"

    /// Read on the CPU thread without a lock: a stale value only misses or plays one more write.
    private(set) var isEnabled = false

    private init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        TMS9919Sound.shared.setFORTiActive(isEnabled)
    }

    func reloadSettings() {
        setEnabled(UserDefaults.standard.bool(forKey: Self.enabledKey))
    }

    /// Fits or removes the card; its chips start from reset either way.
    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        TMS9919Sound.shared.setFORTiActive(enabled)
    }

    /// The chips a write to `address` selects, as TMS9919Sound chip bits (bit n = chip n); 0 if none
    static func chips(for address: UInt16) -> UInt8 {
        (address & 0xfc01) == 0x8400 ? UInt8(address & 0x001e) : 0
    }

    /// "1", "1+3", "1+2+3+4"
    static func chipNames(_ chips: UInt8) -> String {
        (1...4).filter { chips & (1 << $0) != 0 }.map(String.init).joined(separator: "+")
    }

    /// A CPU byte write to >8400->87FF, after the console chip has taken it
    func write(_ address: UInt16, _ byte: UInt8, pc: UInt16?) {
        let chips = Self.chips(for: address)
        guard chips != 0 else { return }
        let (register, value) = TMS9919Sound.shared.writeByte(byte, chips: chips)
        // shortcut: breakpoints and the log see the lowest selected chip's decode; chips written
        // in parallel with different latches would differ, which players don't do
        if Breakpoints.shared.isArmed {
            Breakpoints.shared.fortiRegisterWrite(register, value)
        }
        if SoundLog.shared.isRecording {
            SoundLog.shared.record(pc: pc, byte: byte, register: register, value: value, chip: .forti, fortiChips: chips)
        }
    }

    /// nil while the card is out
    var savedState: [TMS9919Sound.SavedState]? {
        isEnabled ? TMS9919Sound.shared.fortiSavedState : nil
    }

    func restore(_ states: [TMS9919Sound.SavedState]) {
        guard isEnabled else { return }
        TMS9919Sound.shared.restoreFORTi(states)
    }
}

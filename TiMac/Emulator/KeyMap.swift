//
//  KeyMap.swift
//  TiMac
//
//  Which TI key each Mac key presses (Settings > Keyboard)
//

import CoreGraphics

/// A Mac key and the modifiers held with it
struct MacKey: Hashable {
    static let shift = 0x100, control = 0x200, option = 0x400
    static let modifiers: [(key: CGKeyCode, bit: Int)] = [(.kVK_Shift, shift), (.kVK_Control, control), (.kVK_Option, option)]

    /// The key code, plus the modifiers' bits
    let rawValue: Int

    init(rawValue: Int) { self.rawValue = rawValue }
    init(_ code: CGKeyCode, _ modifiers: Int = 0) { rawValue = Int(code) | modifiers }

    var code: CGKeyCode { CGKeyCode(rawValue & 0xff) }
    var modifierBits: Int { rawValue & ~0xff }
    var isValid: Bool { (0..<0x800).contains(rawValue) && (rawValue & 0xff <= 0x7f) }
}

/// A TI key, alone or with one of the TI's modifiers (KSCAN uses only one: CTRL, else FCTN, else SHIFT)
struct TIKey: Hashable {
    enum Layer: Int, CaseIterable {
        case alone, shift, fctn, ctrl

        var title: String { ["Alone", "SHIFT", "FCTN", "CTRL"][rawValue] }
    }

    /// The Thermal Printer's paper-feed button, which isn't a key of the TI
    static let paperFeed = TIKey(rawValue: 0x400)

    /// layer << 8 | row << 4 | column
    let rawValue: Int

    init(rawValue: Int) { self.rawValue = rawValue }
    init(_ row: Int, _ col: Int, _ layer: Layer = .alone) { rawValue = layer.rawValue << 8 | row << 4 | col }

    var layer: Layer { Layer(rawValue: rawValue >> 8) ?? .alone }
    var cell: KeyboardMatrixLocation { KeyboardMatrixLocation(row: rawValue >> 4 & 0xf, col: rawValue & 0xf) }

    static func modifierCell(_ layer: Layer, fortyKey: Bool) -> KeyboardMatrixLocation? {
        switch layer {
        case .alone: return nil
        case .shift: return KeyboardMatrixLocation(row: fortyKey ? 4 : 5, col: 0)
        case .fctn:  return KeyboardMatrixLocation(row: 4, col: 0)
        case .ctrl:  return KeyboardMatrixLocation(row: 6, col: 0)
        }
    }

    /// The matrix cells to press, the modifier first
    func cells(fortyKey: Bool) -> [KeyboardMatrixLocation] {
        guard self != Self.paperFeed else { return [] }
        return [Self.modifierCell(layer, fortyKey: fortyKey), cell].compactMap { $0 }
    }
}

/// Each Mac key's TI key, for the TI-99/4A's keyboard or the TI-99/4's 40 keys
struct KeyMap: Equatable {
    static let keysPerTIKey = 2

    var keys: [MacKey: TIKey]

    /// From the built-in tables. The TI-99/4's shifted ones leave out SHIFT, which the Mac's Shift holds.
    init(plain: [CGKeyCode: [KeyboardMatrixLocation]], shifted: [CGKeyCode: [KeyboardMatrixLocation]], fortyKey: Bool) {
        keys = [.init(.kVK_End): .paperFeed]
        func tiKey(_ cells: [KeyboardMatrixLocation], _ single: TIKey.Layer) -> TIKey? {
            guard let cell = cells.last, cell.col < 6 else { return nil }    // Alpha Lock follows Caps Lock
            let layer = cells.count == 1 ? single : TIKey.Layer.allCases.first { TIKey.modifierCell($0, fortyKey: fortyKey) == cells[0] }
            return layer.map { TIKey(cell.row, cell.col, $0) }
        }
        for (code, cells) in plain { keys[MacKey(code)] = tiKey(cells, .alone) }
        for (code, cells) in shifted { keys[MacKey(code, MacKey.shift)] = tiKey(cells, fortyKey ? .shift : .alone) }
    }

    /// A saved map; nil if it isn't one
    init?(saved: Any?, fortyKey: Bool) {
        guard let saved = saved as? [String: Int] else { return nil }
        let valid = Set(TIKeyboardLayout(fortyKey: fortyKey).allKeys + [.paperFeed])
        keys = [:]
        for (name, value) in saved {
            guard let mac = Int(name).map(MacKey.init(rawValue:)), mac.isValid, valid.contains(TIKey(rawValue: value)) else { return nil }
            keys[mac] = TIKey(rawValue: value)
        }
    }

    var saved: [String: Int] {
        Dictionary(uniqueKeysWithValues: keys.map { (String($0.key.rawValue), $0.value.rawValue) })
    }

    func macKeys(for key: TIKey) -> [MacKey] {
        keys.filter { $0.value == key }.map(\.key).sorted { $0.rawValue < $1.rawValue }
    }

    /// The TI key for a Mac key with these modifiers held, and the entry it came from. A modifier
    /// that isn't part of the entry stays a key of its own: ⌥2 is FCTN and 2, so FCTN-2.
    func lookup(_ code: CGKeyCode, modifiers: Int) -> (mac: MacKey, ti: TIKey)? {
        let isModifier = MacKey.modifiers.contains { $0.key == code }
        for bits in isModifier ? [0] : [modifiers, modifiers & MacKey.shift, 0] {
            let mac = MacKey(code, bits)
            if let ti = keys[mac] { return (mac, ti) }
        }
        return nil
    }
}

/// Where a TI keyboard's keys are, and what each types
struct TIKeyboardLayout {
    struct Key {
        let label: String
        let cell: KeyboardMatrixLocation
        var width = 1.0                 // in key widths
        var legends: [TIKey.Layer: String] = [:]

        /// A modifier key has no other outputs, and the ALPHA LOCK only follows Caps Lock
        var isModifier: Bool { ["SHIFT", "FCTN", "CTRL"].contains(label) }
        var isAlphaLock: Bool { cell.col == 8 }

        func tiKey(_ layer: TIKey.Layer) -> TIKey { TIKey(cell.row, cell.col, isModifier ? .alone : layer) }
    }

    let fortyKey: Bool
    let rows: [[Key]]
    var layers: [TIKey.Layer] { fortyKey ? [.alone, .shift] : TIKey.Layer.allCases }

    var allKeys: [TIKey] {
        rows.joined().filter { !$0.isAlphaLock }.flatMap { key in key.isModifier ? [key.tiKey(.alone)] : layers.map(key.tiKey) }
    }

    /// The key's name for messages, with what it types: "FCTN-9 (BACK)"
    func name(_ tiKey: TIKey) -> String {
        guard tiKey != .paperFeed else { return "Paper Feed" }
        guard let key = rows.joined().first(where: { $0.cell == tiKey.cell }) else { return "?" }
        guard tiKey.layer != .alone else { return key.label }
        return "\(tiKey.layer.title)-\(key.label)" + (key.legends[tiKey.layer].map { " (\($0))" } ?? "")
    }

    init(fortyKey: Bool) {
        self.fortyKey = fortyKey
        rows = fortyKey ? Self.rows994 : Self.rows994A
    }

    private static func key(_ label: String, _ row: Int, _ col: Int, shift: String? = nil, fctn: String? = nil, width: Double = 1) -> Key {
        var legends: [TIKey.Layer: String] = [:]
        legends[.shift] = shift
        legends[.fctn] = fctn
        return Key(label: label, cell: KeyboardMatrixLocation(row: row, col: col), width: width, legends: legends)
    }

    // Legends from the consoles' KSCAN tables (4A GROM >1700, 99/4 GROM >17A6)
    private static let rows994A: [[Key]] = [
        [key("1", 4, 5, shift: "!", fctn: "DEL"), key("2", 4, 1, shift: "@", fctn: "INS"), key("3", 4, 2, shift: "#", fctn: "ERASE"),
         key("4", 4, 3, shift: "$", fctn: "CLEAR"), key("5", 4, 4, shift: "%", fctn: "BEGIN"), key("6", 3, 4, shift: "^", fctn: "PROC'D"),
         key("7", 3, 3, shift: "&", fctn: "AID"), key("8", 3, 2, shift: "*", fctn: "REDO"), key("9", 3, 1, shift: "(", fctn: "BACK"),
         key("0", 3, 5, shift: ")"), key("=", 0, 0, shift: "+", fctn: "QUIT")],
        [key("Q", 6, 5), key("W", 6, 1, fctn: "~"), key("E", 6, 2, fctn: "↑"), key("R", 6, 3, fctn: "["), key("T", 6, 4, fctn: "]"),
         key("Y", 2, 4), key("U", 2, 3, fctn: "_"), key("I", 2, 2, fctn: "?"), key("O", 2, 1, fctn: "'"), key("P", 2, 5, fctn: "\""),
         key("/", 0, 5, shift: "-")],
        [key("A", 5, 5, fctn: "|"), key("S", 5, 1, fctn: "←"), key("D", 5, 2, fctn: "→"), key("F", 5, 3, fctn: "{"), key("G", 5, 4, fctn: "}"),
         key("H", 1, 4), key("J", 1, 3), key("K", 1, 2), key("L", 1, 1), key(";", 1, 5, shift: ":"), key("ENTER", 2, 0)],
        [key("SHIFT", 5, 0), key("Z", 7, 5, fctn: "\\"), key("X", 7, 1, fctn: "↓"), key("C", 7, 2, fctn: "`"), key("V", 7, 3), key("B", 7, 4),
         key("N", 0, 4), key("M", 0, 3), key(",", 0, 2, shift: "<"), key(".", 0, 1, shift: ">"),
         key("SHIFT", 5, 0)],
        [key("ALPHA LOCK", 4, 8, width: 1.4), key("CTRL", 6, 0, width: 1.4), key("SPACE", 1, 0, width: 5), key("FCTN", 4, 0, width: 1.4)],
    ]

    private static let rows994: [[Key]] = [
        [key("1", 7, 0, shift: "!"), key("2", 7, 1, shift: "@"), key("3", 7, 2, shift: "#"), key("4", 7, 3, shift: "$"), key("5", 7, 4, shift: "%"),
         key("6", 3, 4, shift: "'"), key("7", 3, 3, shift: "&"), key("8", 3, 2, shift: "*"), key("9", 3, 1, shift: "("), key("0", 3, 0, shift: ")")],
        [key("Q", 6, 0, shift: "QUIT"), key("W", 6, 1, shift: "BEGIN"), key("E", 6, 2, shift: "↑"), key("R", 6, 3, shift: "REDO"), key("T", 6, 4, shift: "ERASE"),
         key("Y", 2, 4, shift: ">"), key("U", 2, 3, shift: "_"), key("I", 2, 2, shift: "-"), key("O", 2, 1, shift: "+"), key("P", 2, 0, shift: "\"")],
        [key("A", 5, 1, shift: "AID"), key("S", 5, 2, shift: "←"), key("D", 5, 3, shift: "→"), key("F", 5, 4, shift: "DEL"), key("G", 1, 4, shift: "INS"),
         key("H", 1, 3, shift: "<"), key("J", 1, 2, shift: "^"), key("K", 1, 1, shift: "/"), key("L", 1, 0, shift: "="), key("ENTER", 0, 0)],
        [key("SHIFT", 4, 0), key("Z", 4, 1, shift: "BACK"), key("X", 4, 2, shift: "↓"), key("C", 4, 3, shift: "CLEAR"), key("V", 4, 4, shift: "PROC'D"),
         key("B", 0, 4, shift: "?"), key("N", 0, 3, shift: ":"), key("M", 0, 2, shift: ";"), key(".", 0, 1, shift: ","), key("SPACE", 5, 0)],
    ]
}

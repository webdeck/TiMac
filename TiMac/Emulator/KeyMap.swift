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

/// The keyboards with a key map of their own. The raw value indexes the saved maps.
enum KeyboardKind: Int, CaseIterable {
    case ti99_4a, ti99_4, geneve, ti99_8

    var title: String { ["TI-99/4A", "TI-99/4", "Geneve", "TI-99/8"][rawValue] }
}


/// A key of the emulated keyboard. On the Geneve it's the key's number in `GeneveKeyboard`, always alone; on the
/// TI, a matrix cell, alone or with one of the TI's modifiers (KSCAN uses only one: CTRL, else FCTN, else SHIFT)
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

    static func modifierCell(_ layer: Layer, _ keyboard: KeyboardKind) -> KeyboardMatrixLocation? {
        if (keyboard == .ti99_8) { return layer == .alone ? nil : KeyboardMatrixLocation(row: layer == .shift ? 1 : layer == .ctrl ? 2 : 3, col: 0) }
        switch layer {
        case .alone: return nil
        case .shift: return KeyboardMatrixLocation(row: keyboard == .ti99_4 ? 4 : 5, col: 0)
        case .fctn:  return KeyboardMatrixLocation(row: 4, col: 0)
        case .ctrl:  return KeyboardMatrixLocation(row: 6, col: 0)
        }
    }

    /// The matrix cells to press, the modifier first
    func cells(_ keyboard: KeyboardKind) -> [KeyboardMatrixLocation] {
        guard self != Self.paperFeed else { return [] }
        return [Self.modifierCell(layer, keyboard), cell].compactMap { $0 }
    }
}

/// Each Mac key's key on one of the emulated keyboards
struct KeyMap: Equatable {
    static let keysPerTIKey = 2

    var keys: [MacKey: TIKey]

    /// From the built-in tables. The TI-99/4's shifted ones leave out SHIFT, which the Mac's Shift holds.
    init(plain: [CGKeyCode: [KeyboardMatrixLocation]], shifted: [CGKeyCode: [KeyboardMatrixLocation]], _ keyboard: KeyboardKind) {
        keys = keyboard == .geneve ? [:] : [.init(.kVK_End): .paperFeed]
        func tiKey(_ cells: [KeyboardMatrixLocation], _ single: TIKey.Layer) -> TIKey? {
            // Alpha Lock follows Caps Lock
            guard let cell = cells.last, keyboard == .geneve || (keyboard == .ti99_8 ? cell != KeyboardMatrixLocation(row: 4, col: 0) : cell.col < 6) else { return nil }
            let layer = cells.count == 1 ? single : TIKey.Layer.allCases.first { TIKey.modifierCell($0, keyboard) == cells[0] }
            return layer.map { TIKey(cell.row, cell.col, $0) }
        }
        for (code, cells) in plain { keys[MacKey(code)] = tiKey(cells, .alone) }
        for (code, cells) in shifted { keys[MacKey(code, MacKey.shift)] = tiKey(cells, keyboard == .ti99_4 ? .shift : .alone) }
    }

    /// A saved map; nil if it isn't one
    init?(saved: Any?, _ keyboard: KeyboardKind) {
        guard let saved = saved as? [String: Int] else { return nil }
        let valid = Set(TIKeyboardLayout(keyboard).allKeys + (keyboard == .geneve ? [] : [.paperFeed]))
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

        /// A modifier key has no other outputs, and the ALPHA LOCK (the Geneve's Caps Lock) only follows Caps Lock
        var isModifier: Bool { ["SHIFT", "FCTN", "CTRL"].contains(label) }
        var isAlphaLock: Bool { ["ALPHA LOCK", "Caps Lock"].contains(label) }
        /// A gap in the picture
        var isGap: Bool { label.isEmpty }

        func tiKey(_ layer: TIKey.Layer) -> TIKey { TIKey(cell.row, cell.col, isModifier ? .alone : layer) }
    }

    let keyboard: KeyboardKind
    let rows: [[Key]]
    /// The Geneve's Shift, Ctrl and Alt are keys like the others, and its software makes what they mean
    var layers: [TIKey.Layer] {
        switch keyboard {
        case .ti99_4a, .ti99_8: return TIKey.Layer.allCases
        case .ti99_4: return [.alone, .shift]
        case .geneve: return [.alone]
        }
    }

    var allKeys: [TIKey] {
        rows.joined().filter { !$0.isAlphaLock && !$0.isGap }.flatMap { key in key.isModifier ? [key.tiKey(.alone)] : layers.map(key.tiKey) }
    }

    /// The key's name for messages, with what it types: "FCTN-9 (BACK)"
    func name(_ tiKey: TIKey) -> String {
        guard tiKey != .paperFeed else { return "Paper Feed" }
        guard let key = rows.joined().first(where: { $0.cell == tiKey.cell }) else { return "?" }
        guard tiKey.layer != .alone else { return key.label }
        return "\(tiKey.layer.title)-\(key.label)" + (key.legends[tiKey.layer].map { " (\($0))" } ?? "")
    }

    init(_ keyboard: KeyboardKind) {
        self.keyboard = keyboard
        rows = [Self.rows994A, Self.rows994, Self.rowsGeneve, Self.rows998][keyboard.rawValue]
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

    /// FCTN gives what it does on the TI-99/4A, but for the characters with keys of their own
    private static let rows998: [[Key]] = [
        [key("1", 4, 1, shift: "!", fctn: "DEL"), key("2", 4, 2, shift: "@", fctn: "INS"), key("3", 4, 3, shift: "#", fctn: "ERASE"),
         key("4", 4, 4, shift: "$", fctn: "CLEAR"), key("5", 4, 5, shift: "%", fctn: "BEGIN"), key("6", 4, 6, shift: "^", fctn: "PROC'D"),
         key("7", 4, 7, shift: "&", fctn: "AID"), key("8", 4, 8, shift: "*", fctn: "REDO"), key("9", 4, 9, shift: "(", fctn: "BACK"),
         key("0", 4, 10, shift: ")"), key("-", 4, 12, shift: "_"), key("=", 4, 11, shift: "+", fctn: "QUIT"), key("\\", 4, 13, shift: "|"),
         key("`", 3, 13, shift: "~")],
        [key("CTRL", 2, 0, width: 1.4), key("Q", 3, 1), key("W", 3, 2), key("E", 3, 3, fctn: "↑"), key("R", 3, 4), key("T", 3, 5), key("Y", 3, 6),
         key("U", 3, 7), key("I", 3, 8), key("O", 3, 9), key("P", 3, 10), key("[", 3, 11, shift: "{"), key("]", 3, 12, shift: "}")],
        [key("ALPHA LOCK", 4, 0, width: 1.7), key("A", 2, 1), key("S", 2, 2, fctn: "←"), key("D", 2, 3, fctn: "→"), key("F", 2, 4), key("G", 2, 5),
         key("H", 2, 6), key("J", 2, 7), key("K", 2, 8), key("L", 2, 9), key(";", 2, 10, shift: ":"), key("'", 2, 11, shift: "\""),
         key("ENTER", 2, 12, width: 1.4)],
        [key("SHIFT", 1, 0, width: 2), key("Z", 1, 1), key("X", 1, 2, fctn: "↓"), key("C", 1, 3), key("V", 1, 4), key("B", 1, 5), key("N", 1, 6),
         key("M", 1, 7), key(",", 1, 8, shift: "<"), key(".", 1, 9, shift: ">"), key("/", 1, 10, shift: "?"), key("SHIFT", 1, 11, width: 2)],
        [key("FCTN", 3, 0, width: 1.4), key("SPACE", 1, 12, width: 7)],
    ]

    // The 101-key XT keyboard, by its keys' numbers in GeneveKeyboard
    private static let rowsGeneve: [[Key]] = {
        func key(_ label: String, _ number: Int, _ width: Double = 1) -> Key { Self.key(label, number >> 4, number & 0xf, width: width) }
        func keys(_ first: Int, _ labels: String...) -> [Key] { labels.enumerated().map { key($1, first + $0) } }
        func gap(_ width: Double) -> Key { key("", 0, width) }
        return [
            [key("Esc", 0x01), gap(1)] + keys(0x3b, "F1", "F2", "F3", "F4") + [gap(0.5)] + keys(0x3f, "F5", "F6", "F7", "F8") + [gap(0.5)]
                + keys(0x43, "F9", "F10") + keys(0x57, "F11", "F12"),
            [key("` ~", 0x29)] + keys(0x02, "1 !", "2 @", "3 #", "4 $", "5 %", "6 ^", "7 &", "8 *", "9 (", "0 )", "- _", "= +") + [key("Backspace", 0x0e, 2)],
            [key("Tab", 0x0f, 1.5)] + keys(0x10, "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[ {", "] }") + [key("\\ |", 0x2b, 1.5)],
            [key("Caps Lock", 0x3a, 1.75)] + keys(0x1e, "A", "S", "D", "F", "G", "H", "J", "K", "L", "; :", "' \"") + [key("Enter", 0x1c, 2.25)],
            [key("Shift", 0x2a, 1.25), key("\\ |", 0x56)] + keys(0x2c, "Z", "X", "C", "V", "B", "N", "M", ", <", ". >", "/ ?") + [key("Right Shift", 0x36, 2.75)],
            [key("Ctrl", 0x1d, 1.5), gap(1), key("Alt", 0x38, 1.5), key("Space", 0x39, 7), key("Right Alt", 0x62, 1.5), gap(1), key("Right Ctrl", 0x61, 1.5)],
            [key("PrtSc", 0x6e), key("ScrLk", 0x46), key("Pause", 0x6f), gap(1), key("NumLk", 0x45), key("KP /", 0x63), key("KP *", 0x37), key("KP -", 0x4a)],
            [key("Ins", 0x6c), key("Home", 0x64), key("PgUp", 0x66), gap(1), key("KP 7", 0x47), key("KP 8", 0x48), key("KP 9", 0x49), key("KP +", 0x4e)],
            [key("Del", 0x6d), key("End", 0x69), key("PgDn", 0x6b), gap(1), key("KP 4", 0x4b), key("KP 5", 0x4c), key("KP 6", 0x4d)],
            [gap(1), key("↑", 0x65), gap(1), gap(1), key("KP 1", 0x4f), key("KP 2", 0x50), key("KP 3", 0x51), key("KP Enter", 0x60)],
            [key("←", 0x67), key("↓", 0x6a), key("→", 0x68), gap(1), key("KP 0", 0x52, 2), key("KP .", 0x53)],
        ]
    }()
}

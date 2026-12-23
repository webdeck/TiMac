//
//  KeyboardSettingsView.swift
//  TiMac
//

import SwiftUI

/// ALPHA LOCK's relation to Caps Lock, and the Mac keys that press each key of the selected console's keyboard
struct KeyboardSettingsView: View {
    @AppStorage(ConsoleModel.defaultsKey) private var consoleModel = ConsoleModel.defaultModel
    @AppStorage(KeyboardMatrix.alphaLockOppositeKey) private var alphaLockOpposite = false
    @State private var maps = KeyboardKind.allCases.map { KeyboardMatrix.shared.macKeyMap($0) }
    @State private var selectedLayer = TIKey.Layer.alone
    @State private var editing: String?     // the picture's key with the popover open
    @State private var message: String?

    private static let rowOffsets = [0.0, 0.5, 0.75, 0.25, 1.25]   // in key widths
    private static let paperFeedID = "paperFeed"

    private var keyboard: KeyboardKind { (consoleModel.isAvailable ? consoleModel : .ti99_4a).keyboard }
    private var isGeneve: Bool { keyboard == .geneve }
    private var layout: TIKeyboardLayout { TIKeyboardLayout(keyboard) }
    private var map: KeyMap { maps[keyboard.rawValue] }
    /// The Geneve's keyboard is wider and has more rows
    private var keySize: CGSize { isGeneve ? CGSize(width: 44, height: 36) : KeyCap.size }
    private var layer: TIKey.Layer { layout.layers.contains(selectedLayer) ? selectedLayer : .alone }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(isGeneve ? "Geneve Caps Lock:" : "ALPHA LOCK:", selection: $alphaLockOpposite) {
                Text("Same as Caps Lock").tag(false)
                Text("Opposite of Caps Lock").tag(true)
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            .fixedSize()
            .disabled(keyboard == .ti99_4)
            .help(keyboard == .ti99_4 ? "The TI-99/4 has no ALPHA LOCK" : isGeneve ? "Opposite: the Geneve's Caps Lock is on while the Mac's is off" : "Opposite: ALPHA LOCK is down while Caps Lock is off")
            .onChange(of: alphaLockOpposite) {
                KeyboardMatrix.shared.setCapsLock(NSEvent.modifierFlags.contains(.capsLock))
            }

            Divider()
                .padding(.vertical, 2)

            Text("\(keyboard.title) Keyboard").bold()
            if layout.layers.count > 1 {
                Picker("Show:", selection: Binding(get: { layer }, set: { selectedLayer = $0 })) {
                    ForEach(layout.layers, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(layout.rows.indices, id: \.self) { row in
                    HStack(spacing: 4) {
                        ForEach(layout.rows[row].indices, id: \.self) { column in
                            keyView(layout.rows[row][column], id: "\(row).\(column)")
                        }
                    }
                    .padding(.leading, isGeneve ? 0 : Self.rowOffsets[row] * (KeyCap.size.width + 4))
                }
            }

            if !isGeneve {
                HStack {
                    Text("Thermal Printer:")
                    Button("Paper Feed: " + (map.macKeys(for: .paperFeed).map { KeyRecorder.name($0.rawValue) }.joined(separator: ", ").nonEmpty ?? "None")) {
                        toggle(Self.paperFeedID)
                    }
                    .popover(isPresented: isEditing(Self.paperFeedID), arrowEdge: .bottom) { popover(.paperFeed) }
                }
                .padding(.top, 4)
            }

            // Always there, so nothing moves when it's filled in
            Text(message ?? " ")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(message == nil)

            Text(isGeneve ? "Click a key to choose the Mac keys that press it, with or without Shift, Control and Option. Pasting always uses the original keys."
                 : "Click a TI key to choose the Mac keys that press it, with or without Shift, Control and Option. Gray combinations work by themselves: the Mac keys for the TI's modifier and key, together. Pasting always uses the original keys.")
                .foregroundColor(.gray)
                .fixedSize(horizontal: false, vertical: true)

            Button("Restore Defaults") {
                setMap(KeyboardMatrix.defaultKeyMap(keyboard))
                message = nil
            }
            .disabled(map == KeyboardMatrix.defaultKeyMap(keyboard))
        }
        .onChange(of: consoleModel) {
            editing = nil
            message = nil
        }
        .onChange(of: editing) { KeyRecorder.shared.stop() }
        .onDisappear {
            KeyRecorder.shared.stop()
            message = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            KeyRecorder.shared.stop()
        }
    }

    // MARK: - The picture

    @ViewBuilder private func keyView(_ key: TIKeyboardLayout.Key, id: String) -> some View {
        let tiKey = key.tiKey(layer)
        // The TI's modifiers and ALPHA LOCK are the same in every layer
        let isShifted = (layer != .alone) && !key.isModifier && !key.isAlphaLock
        let legend = isShifted ? key.legends[layer] : key.label
        let assigned = key.isAlphaLock ? [] : map.macKeys(for: tiKey)
        let automatic = isShifted ? automaticKeys(tiKey) : []
        let shown = key.isAlphaLock ? (alphaLockOpposite ? "not ⇪" : "⇪") : (assigned.isEmpty ? automatic : assigned.map { KeyCap.shortName($0) }).joined(separator: " ")
        let name = key.isAlphaLock ? key.label : layout.name(tiKey)
        let width = keySize.width * key.width + 4 * (key.width - 1)
        if key.isGap {
            Color.clear.frame(width: width, height: keySize.height)
        } else {
            Button { toggle(id) } label: {
                KeyCap(shifted: isGeneve ? nil : isShifted ? key.label : " ", legend: legend ?? " ", assigned: shown,
                       isAssigned: !assigned.isEmpty || key.isAlphaLock, isEditing: editing == id,
                       width: width, height: keySize.height)
            }
            .buttonStyle(.plain)
            .disabled(key.isAlphaLock)
            .accessibilityLabel("\(name): \(key.isAlphaLock ? "follows Caps Lock" : (assigned.map { KeyRecorder.name($0.rawValue) } + automatic).joined(separator: ", ").nonEmpty ?? "None")")
            .popover(isPresented: isEditing(id), arrowEdge: .bottom) { popover(tiKey) }
        }
    }

    private func popover(_ tiKey: TIKey) -> some View {
        let assigned = map.macKeys(for: tiKey)
        let automatic = automaticKeys(tiKey)
        return VStack(alignment: .leading, spacing: 6) {
            Text(layout.name(tiKey)).bold()
            ForEach(0..<KeyMap.keysPerTIKey, id: \.self) { index in
                let mac = index < assigned.count ? assigned[index] : nil
                KeyRecorderRow(id: "tiKey\(index)", label: "\(layout.name(tiKey)) key \(index + 1)", code: mac?.rawValue ?? KeyboardMatrix.noKey,
                               allowsCombinations: true) {
                    assign(MacKey(rawValue: $0), to: tiKey, replacing: mac)
                } onClear: {
                    mac.map { clear($0, from: tiKey) }
                }
            }
            if !automatic.isEmpty {
                Text("Also: " + automatic.joined(separator: ", "))
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private func toggle(_ id: String) { editing = (editing == id) ? nil : id }

    private func isEditing(_ id: String) -> Binding<Bool> {
        Binding(get: { editing == id }, set: { if !$0 && (editing == id) { editing = nil } })
    }

    // MARK: - The map

    private func setMap(_ map: KeyMap) {
        KeyboardMatrix.shared.setMacKeyMap(map, keyboard)
        maps[keyboard.rawValue] = map
    }

    /// What works without an entry: the Mac keys for the TI's modifier, with those for the key alone
    private func automaticKeys(_ tiKey: TIKey) -> [String] {
        guard tiKey != .paperFeed, let cell = TIKey.modifierCell(tiKey.layer, keyboard) else { return [] }
        return map.macKeys(for: TIKey(cell.row, cell.col)).flatMap { modifier in
            map.macKeys(for: TIKey(tiKey.cell.row, tiKey.cell.col)).compactMap { key -> String? in
                guard let bit = MacKey.modifiers.first(where: { $0.key == modifier.code })?.bit else {
                    return "\(KeyCap.shortName(modifier))+\(KeyCap.shortName(key))"
                }
                guard key.modifierBits == 0, map.keys[MacKey(key.code, bit)] == nil else { return nil }
                return KeyCap.shortName(MacKey(key.code, bit))
            }
        }
    }

    /// What a Mac key does now, by its own entry or as a modifier and a key
    private func currentKey(_ mac: MacKey) -> TIKey? {
        if let key = map.keys[mac] { return key }
        guard let modifier = MacKey.modifiers.first(where: { $0.bit == mac.modifierBits }), let held = map.keys[MacKey(modifier.key)],
              let key = map.keys[MacKey(mac.code)], key.layer == .alone, key != .paperFeed else { return nil }
        return layout.layers.first { TIKey.modifierCell($0, keyboard) == held.cell }.map { TIKey(key.cell.row, key.cell.col, $0) }
    }

    private func assign(_ mac: MacKey, to tiKey: TIKey, replacing old: MacKey?) {
        let previous = currentKey(mac)
        guard map.keys[mac] != tiKey else { return }
        var new = map
        old.map { new.keys[$0] = nil }
        new.keys[mac] = tiKey
        setMap(new)
        guard let previous, previous != tiKey else {
            message = nil
            return
        }
        tell("\(KeyRecorder.name(mac.rawValue)) moved from \(layout.name(previous)) to \(layout.name(tiKey))." + withoutKeys(previous))
    }

    private func clear(_ mac: MacKey, from tiKey: TIKey) {
        var new = map
        new.keys[mac] = nil
        setMap(new)
        let note = withoutKeys(tiKey)
        if note.isEmpty { message = nil } else { tell(String(note.dropFirst())) }
    }

    private func withoutKeys(_ tiKey: TIKey) -> String {
        map.macKeys(for: tiKey).isEmpty && automaticKeys(tiKey).isEmpty ? " \(layout.name(tiKey)) has no Mac key now." : ""
    }

    private func tell(_ text: String) {
        message = text
        AccessibilityNotification.Announcement(text).post()
    }
}

/// A key in the Keyboard and Joysticks tabs' pictures: its legend, over the Mac keys (or the action) it's set to
struct KeyCap: View {
    static let size = CGSize(width: 58, height: 52)

    var shifted: String?    // a small line above the legend
    let legend: String
    let assigned: String
    let isAssigned: Bool
    let isEditing: Bool
    var width = size.width
    var height = size.height

    var body: some View {
        VStack(spacing: 1) {
            if let shifted {
                Text(shifted)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            Text(legend)
                .fontWeight(.medium)
            Text(assigned.isEmpty ? "–" : assigned)
                .font(.system(size: 11))
                .foregroundStyle(isAssigned ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 3)
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isEditing ? Color.accentColor : Color.secondary.opacity(0.5)))
        .contentShape(Rectangle())
    }

    /// Symbols for the keys whose names don't fit the picture
    static func shortName(_ mac: MacKey) -> String {
        let symbols: [CGKeyCode: String] = [.kVK_Return: "↩", .kVK_Tab: "⇥", .kVK_Escape: "⎋", .kVK_Delete: "⌫", .kVK_ForwardDelete: "⌦", .kVK_Home: "↖",
                                            .kVK_End: "↘", .kVK_PageUp: "⇞", .kVK_PageDown: "⇟", .kVK_ANSI_KeypadEnter: "⌤", .kVK_ANSI_KeypadClear: "⌧"]
        return symbols[mac.code].map { KeyRecorder.modifierSymbols(mac.rawValue) + $0 }
            ?? KeyRecorder.name(mac.rawValue).replacingOccurrences(of: "Keypad ", with: "KP")
    }
}

/// A key recorder with a button that clears it, in a key's popover
struct KeyRecorderRow: View {
    let id: String
    let label: String
    let code: Int
    var allowsCombinations = false
    let onRecord: (Int) -> Void
    let onClear: () -> Void

    var body: some View {
        HStack {
            KeyRecorderButton(id: id, label: label, code: code, allowsCombinations: allowsCombinations, onRecord: onRecord)
            Button(action: onClear) {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.borderless)
            .disabled(code == KeyboardMatrix.noKey)
            .accessibilityLabel("Clear \(label)")
        }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

//
//  BreakpointsView.swift
//  TiMac
//

import SwiftUI


/// A table row, with keys that sort.
private struct BreakpointRow: Identifiable {
    let breakpoint: Breakpoint
    let hits: Int
    /// The address's label, or empty
    let labelKey: String

    var id: UUID { breakpoint.id }
    var enabledKey: Int { breakpoint.isEnabled ? 1 : 0 }
    var kindKey: String { breakpoint.kind.label }
    var address: UInt32 { breakpoint.address }
    var bankKey: Int { breakpoint.bank ?? -1 }
    var endKey: Int { breakpoint.endAddress.map { Int($0) } ?? -1 }
    var valueKey: Int { breakpoint.value.map { Int($0) } ?? -1 }
    var maskKey: Int { breakpoint.mask.map { Int($0) } ?? -1 }
}


/// A right-aligned prompt for an empty field ("Any" and "All" italic, in the body font). A
/// `TextField` prompt ignores the field's text alignment, so it's an overlay, hidden while editing.
private struct EmptyPrompt: ViewModifier {
    let text: String
    let isEmpty: Bool
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .overlay(alignment: .trailing) {
                if (isEmpty && !isFocused) {
                    Text(text)
                        .font(.body)
                        .italic(text != "–")
                        .foregroundStyle(Color(nsColor: .placeholderTextColor))
                        .padding(.trailing, 4)
                        .allowsHitTesting(false)
                }
            }
    }
}


struct BreakpointsView: View {
    @Bindable private var model = AppModel.shared.breakpointsViewModel
    private let objectFiles = ObjectFileModel.shared
    @State private var selection = Set<UUID>()
    @State private var sortOrder: [KeyPathComparator<BreakpointRow>] = []

    private var rows: [BreakpointRow] {
        _ = objectFiles.symbols   // show new labels at once
        let rows = model.breakpoints.map { bp in
            BreakpointRow(breakpoint: bp, hits: model.hits(.breakpoint(bp.id)),
                          labelKey: bp.kind.location(bp.address, bank: bp.bank) ?? "")
        }
        return sortOrder.isEmpty ? rows : rows.sorted(using: sortOrder)
    }

    private var hitTarget: BreakpointTarget? { model.lastHit?.target }

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.breakpoints, window.windowNumber)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                table

                HStack {
                    // A fixed label frame: the bezel sizes to the glyph, and "minus" is shorter than "plus"
                    Button {
                        model.add()
                    } label: {
                        Label("Add", systemImage: "plus").frame(width: 14, height: 14)
                    }
                    Button {
                        model.remove(selection)
                        selection = []
                    } label: {
                        Label("Remove", systemImage: "minus").frame(width: 14, height: 14)
                    }
                    .disabled(selection.isEmpty)

                    Spacer()

                    Button("Import…") {
                        if model.importFile() {
                            selection = []
                        }
                    }
                    .labelStyle(.titleOnly)
                    Button("Export…") {
                        model.export()
                    }
                    .labelStyle(.titleOnly)
                }
                .labelStyle(.iconOnly)

                if let hit = model.lastHit {
                    Label(hit.description, systemImage: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }

                Text("Break on").bold()
                checksList
            }
            .padding()
        }
        .onChange(of: model.lastHit) { oldHit, newHit in
            if case .breakpoint(let id) = newHit?.target {
                selection = [id]
            } else if case .breakpoint(let id) = oldHit?.target, selection == [id] {
                // Resumed: drop the selection the hit made
                selection = []
            }
        }
    }

    private var table: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("On", value: \.enabledKey) { row in
                HStack(spacing: 2) {
                    Image(systemName: "arrowtriangle.right.fill")
                        .foregroundStyle(.red)
                        .opacity(hitTarget == .breakpoint(row.id) ? 1 : 0)
                    Toggle("", isOn: binding(row.id).isEnabled)
                        .labelsHidden()
                }
            }
            .width(44)
            .alignment(.center)

            TableColumn("Type", value: \.kindKey) { row in
                if (Automation.isEnabled) {
                    // A button that steps to the next type: a background click can't open the pop-up
                    let kind = binding(row.id).kind
                    Button(kind.wrappedValue.label) {
                        let kinds = BreakpointKind.allCases
                        kind.wrappedValue = kinds[(kinds.firstIndex(of: kind.wrappedValue)! + 1) % kinds.count]
                    }
                } else {
                    Picker("", selection: binding(row.id).kind) {
                        ForEach(BreakpointKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .labelsHidden()
                }
            }
            .width(min: 150, ideal: 170)

            TableColumn("Address", value: \.address) { row in
                if (row.breakpoint.kind == .basicVariable) {
                    // The variable or element: X, A$, A (any element), B(1,2)
                    TextField("", text: Binding(get: { binding(row.id).wrappedValue.variable ?? "" },
                                                set: { binding(row.id).wrappedValue.variable = $0.uppercased() }))
                        .modifier(EmptyPrompt(text: "Variable", isEmpty: (row.breakpoint.variable ?? "").isEmpty))
                } else if (row.breakpoint.kind == .basicLine) {
                    // A line number, decimal
                    TextField("", value: binding(row.id).address, format: .number)
                        .modifier(HexTextFieldSizeModifier(numCharacters: max(3, String(row.breakpoint.address).count)))
                } else if (row.breakpoint.kind.hasAddress) {
                    if (row.breakpoint.kind.isRegisterNumber) {
                        // A register number, decimal as in the hit text ("#7")
                        HStack(spacing: 2) {
                            Text("#")
                            // At least 2 wide so a one-digit register is easy to click
                            TextField("", value: binding(row.id).address, format: .number)
                                .modifier(HexTextFieldSizeModifier(numCharacters: max(2, String(row.breakpoint.address).count)))
                        }
                    } else {
                        HStack(spacing: 2) {
                            Text(">")
                            if (row.breakpoint.kind.isVRAM) {
                                // Five digits, for a V9938's 192K
                                CommitTextField(text: String(format: "%05X", row.breakpoint.address)) { text in
                                    if let address = UInt32(text.trimmingCharacters(in: .whitespaces).trimmingPrefix(">"), radix: 16) {
                                        binding(row.id).wrappedValue.address = address
                                    }
                                }
                                .modifier(HexTextFieldSizeModifier(numCharacters: 5))
                            } else {
                                HexField(value: Binding(get: { UInt16(truncatingIfNeeded: row.breakpoint.address) },
                                                        set: { binding(row.id).wrappedValue.address = UInt32($0) }), isEditable: true)
                            }
                        }
                    }
                }
            }
            .width(80)
            .alignment(.trailing)

            TableColumn("Label", value: \.labelKey) { row in
                if (row.breakpoint.kind.hasLabel) {
                    // Typing a label sets the address, and the bank if it's in one; an unknown one changes nothing
                    CommitTextField(text: row.labelKey) { text in
                        if let label = row.breakpoint.kind.address(of: text, bank: row.breakpoint.bank) {
                            binding(row.id).wrappedValue.address = UInt32(label.address)
                            if let bank = label.bank {
                                binding(row.id).wrappedValue.bank = bank
                            }
                        }
                    }
                    .help("A label of the program loaded with Load E/A Program…, or of a listing from Load Symbols…, such as LOOP or LOOP+4. One in a single cartridge ROM bank sets Bank too.")
                }
            }
            .width(min: 90, ideal: 110)

            TableColumn("End", value: \.endKey) { row in
                if (row.breakpoint.kind.hasRange) {
                    optionalHex(binding(row.id).endAddress, "–", digits: row.breakpoint.kind.isVRAM ? 5 : 4,
                                decimal: row.breakpoint.kind.isRegisterNumber)
                }
            }
            .width(70)
            .alignment(.trailing)

            TableColumn("Value", value: \.valueKey) { row in
                if (row.breakpoint.kind == .basicVariable) {
                    BasicConditionButton(breakpoint: binding(row.id))
                } else if (row.breakpoint.kind.hasValue) {
                    optionalHex(binding(row.id).value, "Any", digits: valueDigits(row.breakpoint))
                }
            }
            .width(70)
            .alignment(.trailing)

            TableColumn("Mask", value: \.maskKey) { row in
                if (row.breakpoint.kind.hasValue) {
                    optionalHex(binding(row.id).mask, "All", digits: valueDigits(row.breakpoint))
                        .disabled(row.breakpoint.value == nil)
                }
            }
            .width(70)
            .alignment(.trailing)

            TableColumn("Bank", value: \.bankKey) { row in
                if (row.breakpoint.kind == .pcodePC) {
                    Picker("", selection: binding(row.id).bank) {
                        Text("Any").tag(Int?.none)
                        ForEach(PCodeLocation.Memory.allCases, id: \.self) { memory in
                            Text(memory.name).tag(Int?.some(memory.rawValue))
                        }
                    }
                    .labelsHidden()
                    .help("The memory the p-code is in")
                } else if (row.breakpoint.kind == .mdosCall) {
                    Text(row.breakpoint.endAddress == nil ? MDOSCall.name(code: Int(row.breakpoint.address)) : "")
                        .help("The address is a library's number, then the opcode: >0701 is Memory: Get pages")
                } else if (row.breakpoint.kind.hasBank) {
                    TextField("", value: binding(row.id).bank, format: .number)
                        .modifier(EmptyPrompt(text: "Any", isEmpty: row.breakpoint.bank == nil))
                        .multilineTextAlignment(.trailing)
                } else {
                    Text("")
                }
            }
            .width(125)
            .alignment(.trailing)

            TableColumn("Hits", value: \.hits) { row in
                Text("\(row.hits)")
                    .monospacedDigit()
                    .fontWeight(hitTarget == .breakpoint(row.id) ? .bold : .regular)
            }
            .width(70)
            .alignment(.trailing)
        }
    }

    private var checksList: some View {
        List(BreakpointCheck.allCases) { check in
            HStack {
                Toggle(check.label, isOn: Binding(
                    get: { model.checks.contains(check) },
                    set: { isOn in
                        if (isOn) {
                            model.checks.insert(check)
                        } else {
                            model.checks.remove(check)
                        }
                    }))
                    .disabled(!check.appliesToBoards && Console.current.isGeneve)
                Spacer()
                Text("\(model.hits(.check(check)))")
                    .monospacedDigit()
            }
            .fontWeight(hitTarget == .check(check) ? .bold : .regular)
            .listRowBackground(hitTarget == .check(check) ? Color.red.opacity(0.2) : nil)
        }
        .frame(minHeight: 240)
    }

    /// The ">" hides while empty, so the prompt shows alone and the column stays lined up.
    /// `decimal`: a VDP register number, "#" and no leading zeros.
    private func optionalHex<Value: FixedWidthInteger & UnsignedInteger & Codable>(_ value: Binding<Value?>, _ prompt: String, digits: Int, decimal: Bool = false) -> some View {
        let isEmpty = value.wrappedValue == nil
        return HStack(spacing: 2) {
            Text(decimal ? "#" : ">").opacity(isEmpty ? 0 : 1)
            // Sized to the digits, as the Address field, so the prefix sits next to the value
            Group {
                if (decimal) {
                    TextField("", value: value, format: IntegerFormatStyle<Value>())
                        .modifier(HexTextFieldSizeModifier(numCharacters: value.wrappedValue.map { max(2, String($0).count) } ?? 3))
                } else {
                    TextField("", value: value, format: HexFormatStyle(digits: digits))
                        .modifier(HexTextFieldSizeModifier(numCharacters: isEmpty ? 3 : digits))
                }
            }
            .modifier(EmptyPrompt(text: prompt, isEmpty: isEmpty))
        }
    }

    private func valueDigits(_ bp: Breakpoint) -> Int {
        let max = bp.kind == .cruRead || bp.kind == .cruWrite ? 0xffff : bp.valueMax
        return max <= 0xf ? 1 : max <= 0xff ? 2 : max <= 0xfff ? 3 : 4
    }

    /// A binding to the breakpoint with `id`, keeping addresses in the kind's range.
    private func binding(_ id: UUID) -> Binding<Breakpoint> {
        Binding(
            get: { model.breakpoints.first { $0.id == id } ?? Breakpoint(id: id) },
            set: { newValue in
                guard let index = model.breakpoints.firstIndex(where: { $0.id == id }) else { return }
                var bp = newValue
                let kind = bp.kind
                let even: UInt32 = kind.isEven ? ~1 : ~0
                bp.address = min(bp.address, kind.maxAddress) & even
                if (kind.hasRange), let end = bp.endAddress {
                    var top = kind.maxAddress
                    if (kind == .cruRead || kind == .cruWrite) {
                        top = min(top, bp.address + Breakpoint.maxCRUSpan)
                    }
                    bp.endAddress = max(bp.address, min(end, top) & even)
                } else {
                    bp.endAddress = nil
                }
                if (kind.hasValue) {
                    bp.value = bp.value.map { min($0, bp.valueMax) }
                    bp.mask = bp.mask.map { $0 & bp.valueMax }
                } else {
                    bp.value = nil
                    bp.mask = nil
                }
                // A p-code PC's bank is a kind of memory, not a number
                if (!kind.hasBank || (kind == .pcodePC) != (model.breakpoints[index].kind == .pcodePC)) {
                    bp.bank = nil
                }
                model.breakpoints[index] = bp
            })
    }
}


/// A BASIC variable breakpoint's condition, edited in a popover.
private struct BasicConditionButton: View {
    @Binding var breakpoint: Breakpoint
    @State private var isEditing = false

    var body: some View {
        Button(breakpoint.basicConditionText) { isEditing = true }
            .buttonStyle(.link)
            .popover(isPresented: $isEditing) {
                BasicConditionEditor(breakpoint: $breakpoint, isString: breakpoint.variable?.contains("$") == true)
                    .padding()
            }
    }
}

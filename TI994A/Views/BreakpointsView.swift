//
//  BreakpointsView.swift
//  TI994A
//

import SwiftUI


/// A table row, with keys that sort.
private struct BreakpointRow: Identifiable {
    let breakpoint: Breakpoint
    let hits: Int

    var id: UUID { breakpoint.id }
    var enabledKey: Int { breakpoint.isEnabled ? 1 : 0 }
    var kindKey: String { breakpoint.kind.label }
    var address: UInt16 { breakpoint.address }
    var bankKey: Int { breakpoint.bank ?? -1 }
}


struct BreakpointsView: View {
    @Bindable private var model = AppModel.shared.breakpointsViewModel
    @State private var selection = Set<UUID>()
    @State private var sortOrder: [KeyPathComparator<BreakpointRow>] = []

    private var rows: [BreakpointRow] {
        let rows = model.breakpoints.map { BreakpointRow(breakpoint: $0, hits: model.hits(.breakpoint($0.id))) }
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

            TableColumn("Type", value: \.kindKey) { row in
                Picker("", selection: binding(row.id).kind) {
                    ForEach(BreakpointKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .labelsHidden()
            }
            .width(min: 150, ideal: 170)

            TableColumn("Address", value: \.address) { row in
                HStack(spacing: 2) {
                    Text(row.breakpoint.kind == .vdpRegisterWrite ? "#" : ">")
                    HexField(value: binding(row.id).address, isEditable: true)
                }
            }
            .width(80)

            TableColumn("Bank", value: \.bankKey) { row in
                if (row.breakpoint.kind.hasBank) {
                    TextField("Any", value: binding(row.id).bank, format: .number)
                } else {
                    Text("")
                }
            }
            .width(60)

            TableColumn("Hits", value: \.hits) { row in
                Text("\(row.hits)")
                    .monospacedDigit()
                    .fontWeight(hitTarget == .breakpoint(row.id) ? .bold : .regular)
            }
            .width(60)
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
                Spacer()
                Text("\(model.hits(.check(check)))")
                    .monospacedDigit()
            }
            .fontWeight(hitTarget == .check(check) ? .bold : .regular)
            .listRowBackground(hitTarget == .check(check) ? Color.red.opacity(0.2) : nil)
        }
        .frame(minHeight: 240)
    }

    /// A binding to the breakpoint with `id`, keeping addresses in the kind's range.
    private func binding(_ id: UUID) -> Binding<Breakpoint> {
        Binding(
            get: { model.breakpoints.first { $0.id == id } ?? Breakpoint(id: id) },
            set: { newValue in
                guard let index = model.breakpoints.firstIndex(where: { $0.id == id }) else { return }
                var bp = newValue
                bp.address = min(bp.address, bp.kind.maxAddress)
                if (bp.kind == .cruRead || bp.kind == .cruWrite) {
                    bp.address &= 0xfffe
                }
                if (!bp.kind.hasBank) {
                    bp.bank = nil
                }
                model.breakpoints[index] = bp
            })
    }
}

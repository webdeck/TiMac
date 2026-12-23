//
//  ModuleExplorerView.swift
//  TiMac
//
//  The Module Explorer window: the inserted cartridge, its board state, and its banks.
//

import SwiftUI


struct ModuleExplorerView: View {
    @Bindable private var model = AppModel.shared.moduleExplorerViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.moduleExplorer, window.windowNumber)
                }
            }

            if let name = model.moduleName {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(name).font(.title2).bold()
                        if let image = model.imageName {
                            Text(image).font(.title3)
                        }
                        if let url = model.rpkURL {
                            HStack {
                                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Show in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                }
                            }
                        }
                        if let image = model.imageURLs.first {
                            HStack {
                                Text("Image: \(image.lastPathComponent)").lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Show in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting(model.imageURLs)
                                }
                            }
                        }
                        ModuleInfoList(info: model.infoRows, state: model.stateRows)
                            .frame(height: 300)
                        Text("Banks").bold()
                        ModuleBankList(model: model)
                    }
                    .frame(width: 340)

                    ModuleBankDump(model: model)
                }
                .padding(20)
            } else {
                VStack(spacing: 8) {
                    Text("No cartridge inserted").font(.title3)
                    Text("Use Cartridges > Open Cartridge… or Insert FinalGROM99.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}


/// The cartridge's description from its .rpk, then the board's live state.
private struct ModuleInfoList: View {
    let info: [ModuleInfoRow]
    let state: [ModuleInfoRow]

    var body: some View {
        ScrollView {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
                ForEach(info) { row in
                    InfoGridRow(row: row)
                }
                if (!state.isEmpty) {
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(state) { row in
                        InfoGridRow(row: row)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}


private struct InfoGridRow: View {
    let row: ModuleInfoRow

    var body: some View {
        GridRow {
            Text(row.label + ":")
                .bold()
                .gridColumnAlignment(.trailing)
            Text(row.value)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}


/// Every ROM, GROM and RAM bank. A dot marks the banks the board has selected.
private struct ModuleBankList: View {
    @Bindable var model: ModuleExplorerViewModel

    var body: some View {
        List(model.banks, selection: $model.selectedBankID) { bank in
            HStack {
                Text(model.mappedBankIDs.contains(bank.id) ? "●" : " ")
                    .foregroundStyle(.green)
                    .frame(width: 12)
                VStack(alignment: .leading, spacing: 1) {
                    Text(bank.title)
                    if let program = model.bankPrograms[bank.id] {
                        Text(program)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(bank.isWritable ? "RAM" : (bank.isGROM ? "GROM" : "ROM"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(verbatim: ">" + UInt16(truncatingIfNeeded: bank.address).hex())
                    .font(.body.monospaced())
            }
        }
        .listStyle(.bordered)
    }
}


/// The selected bank: its header and a 256-byte dump, editable for RAM while paused.
private struct ModuleBankDump: View {
    @Bindable var model: ModuleExplorerViewModel
    @State private var rowFocus = HexRowFocus()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let bank = model.selectedBank {
                Text(bank.title).font(.title3).bold()
                Text(Self.describe(bank))
                    .foregroundStyle(.secondary)
                Text(model.headerSummary.map { "Header: \($0)" } ?? "No header")
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                HStack {
                    Text(bank.isGROM ? "GROM Address:" : "Address:").bold()
                    TextField("", value: $model.startAddress, formatter: HexWordFormatter())
                        .hexWordSize()
                        .fixedSize()
                    Spacer()
                    PagingButtons(isDisassembly: model.showsDisassembly, canGoBack: model.canPageBack,
                                  canGoForward: model.canPageForward, back: model.pageBack, forward: model.pageForward)
                    if (model.showsDisassembly && model.hasListing) {
                        ListingToggle(isOn: $model.showsListing)
                    }
                    Picker("", selection: $model.showsDisassembly) {
                        Text("Hex").tag(false)
                        Text("Disassembly").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help(bank.isGROM ? "GPL disassembly" : "TMS9900 disassembly")
                }
                .padding(.top, 6)

                ModuleFindBar(model: model)

                VStack(alignment: .leading) {
                    if (model.isListing) {
                        ListingScroller {
                            MemoryDisassemblyView(lines: model.disassembly, pc: nil, finder: model.disassemblyFinder)
                        }
                    } else if (model.showsDisassembly) {
                        MemoryDisassemblyView(lines: model.disassembly, pc: nil, finder: model.disassemblyFinder)
                    } else {
                        ForEach(model.rows) { row in
                            MemoryRowView(row: row, focus: rowFocus) { text in
                                model.edit(row: row.id, text: text)
                            }
                            .equatable()
                        }
                    }
                }
                .font(.body.monospaced())
            }
            Spacer()
        }
        .focusedSceneValue(\.hexEditable, model)
        .focusedSceneValue(\.textFinder, model.showsDisassembly ? model.disassemblyFinder : nil)
        .onAppear {
            rowFocus.onSelect = { [model] row, columns, extend in
                model.selectInRow(row, columns: columns, extend: extend)
            }
        }
    }

    private static func describe(_ bank: CartridgeBank) -> String {
        let end = bank.address + bank.size - 1
        let space = bank.isGROM ? "GROM" : "CPU"
        let size = (bank.size % 1024 == 0) ? "\(bank.size / 1024)K" : "\(bank.size) bytes"
        let kind = bank.isWritable ? "RAM, editable while paused" : (bank.isGROM ? "GROM, read-only" : "ROM, read-only")
        return "\(space) >\(UInt16(bank.address).hex())–>\(UInt16(truncatingIfNeeded: end).hex()), \(size), \(kind)"
    }
}


/// The Find bar for the bank shown: bytes in hex, text in the disassembly.
private struct ModuleFindBar: View {
    let model: ModuleExplorerViewModel

    var body: some View {
        if (model.showsDisassembly) {
            TextFindBar(finder: model.disassemblyFinder)
        } else {
            HexFindBar(dump: model)
        }
    }
}

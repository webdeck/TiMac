//
//  DiskExplorerView.swift
//  TI994A
//
//  The HFDC's drives with activity lights, and the inserted disks' catalog, sectors and physical tracks.
//

import SwiftUI

struct DiskExplorerView: View {
    private let model = AppModel.shared.diskExplorerViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.diskExplorer, window.windowNumber)
                }
            }

            HStack(alignment: .top, spacing: 20) {
                DriveListView(model: model)
                    .frame(width: 210)
                DiskTabsView(model: model)
            }
            .padding(20)
        }
    }
}


/// The drives and their lights; reads only the statuses.
private struct DriveListView: View {
    @Bindable var model: DiskExplorerViewModel
    @AppStorage(DiskController.defaultsKey) private var diskController = DiskController.saved

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Drives").bold()
            ForEach(Array(DiskExplorerDrive.all.enumerated()).filter { $0.element.isShown(for: diskController) }, id: \.element) { index, drive in
                DriveRowView(drive: drive, status: model.statuses[index], isSelected: model.selectedDrive == drive)
                    .equatable()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.selectedDrive = drive
                    }
            }
            Spacer()
        }
    }
}


private struct DriveRowView: View, Equatable {
    let drive: DiskExplorerDrive
    let status: DriveStatus
    let isSelected: Bool

    /// Lights glow faintly while a disk is inserted
    private var isDim: Bool { status.mediaName != nil }

    /// Head position, and the sector of the last read or write
    private var position: String {
        let sector = (status.sector >= 0) ? String(status.sector) : "-"
        return "Trk \(status.cylinder)  Hd \(status.head)  Sec \(sector)"
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(spacing: 3) {
                ActivityLight(label: "R", color: .green, isOn: status.isReading, isDim: isDim)
                ActivityLight(label: "W", color: .red, isOn: status.isWriting, isDim: isDim)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(drive.name).font(.body.monospaced().bold())
                Text(status.mediaName ?? "Empty")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if (status.mediaName != nil) {
                    Text(verbatim: position)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(4)
        .background(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
        .cornerRadius(4)
    }
}


/// A read or write light.
private struct ActivityLight: View {
    let label: String
    let color: Color
    let isOn: Bool
    let isDim: Bool

    var body: some View {
        Text(label)
            .font(.system(size: 8, weight: .bold).monospaced())
            .foregroundStyle(isOn ? Color.black : Color.secondary)
            .frame(width: 13, height: 13)
            .background(Circle().fill(isOn ? color : (isDim ? color.opacity(0.3) : Color.gray.opacity(0.25))))
    }
}


/// The selected disk: its catalog, logical sectors, physical tracks, or the controllers' commands.
private struct DiskTabsView: View {
    @Bindable var model: DiskExplorerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.selectedDrive.name).bold()
                Text(model.diskDescription).foregroundStyle(.secondary)
                Spacer()
            }
            HStack {
                Picker("", selection: $model.tab) {
                    ForEach(DiskExplorerTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 340)
                Spacer()
                Button("Export Disk…") {
                    model.exportDisk()
                }
                .disabled(!model.canExportDisk)
                .help("Save the floppy as a V9T9 sector dump")
            }

            switch (model.tab) {
            case .catalog:
                CatalogView(model: model)
            case .sectors:
                SectorEditorView(model: model)
            case .track:
                TrackView(model: model)
            case .log:
                CommandLogView(model: model)
            }
        }
    }
}


/// The catalog's files, with their descriptor record and data sectors.
private struct CatalogView: View {
    let model: DiskExplorerViewModel
    @State private var selection: Int? = nil

    private var selectedRow: CatalogFileRow? {
        guard let id = selection, id < model.catalogFiles.count else { return nil }
        return model.catalogFiles[id]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: model.catalogHeader)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Table(model.catalogFiles, selection: $selection) {
                TableColumn("Name") { row in
                    Text(verbatim: row.directory.isEmpty ? row.file.name : "\(row.directory).\(row.file.name)").monospaced()
                }
                .width(min: 90, ideal: 120)
                TableColumn("Size") { row in
                    Text(verbatim: "\(row.file.sectors)").monospaced()
                }
                .width(40)
                TableColumn("Type") { row in
                    Text(verbatim: row.file.type).monospaced()
                }
                .width(100)
                TableColumn("P") { row in
                    Text(row.file.isProtected ? "P" : "")
                }
                .width(14)
                TableColumn("FDR") { row in
                    Text(verbatim: "\(row.file.fdrSector)").monospaced()
                }
                .width(40)
                TableColumn("Data sectors") { row in
                    Text(verbatim: row.chainText.isEmpty ? "-" : row.chainText)
                        .monospaced()
                        .foregroundStyle(row.file.dataSectors.count == row.file.sectors - 1 ? Color.primary : Color.orange)
                        .help(row.chainText)
                }
            }
            .contextMenu(forSelectionType: Int.self) { ids in
                if let id = ids.first, id < model.catalogFiles.count {
                    let row = model.catalogFiles[id]
                    Button("Show Descriptor Record") { model.showSector(row.file.fdrSector) }
                    Button("Show First Data Sector") { model.showSector(row.file.dataSectors.first ?? row.file.fdrSector) }
                        .disabled(row.file.dataSectors.isEmpty)
                    Divider()
                    Button("Export as TIFILES…") { model.exportFile(row) }
                }
            } primaryAction: { ids in
                if let id = ids.first, id < model.catalogFiles.count {
                    let row = model.catalogFiles[id]
                    model.showSector(row.file.dataSectors.first ?? row.file.fdrSector)
                }
            }

            HStack {
                Button("Show Descriptor Record") {
                    if let row = selectedRow { model.showSector(row.file.fdrSector) }
                }
                Button("Show First Data Sector") {
                    if let row = selectedRow, let first = row.file.dataSectors.first { model.showSector(first) }
                }
                .disabled(selectedRow?.file.dataSectors.isEmpty ?? true)
                Spacer()
                Button("Export as TIFILES…") {
                    if let row = selectedRow { model.exportFile(row) }
                }
            }
            .disabled(selectedRow == nil)
            Text("Double-click a file to open its first data sector. Orange data sectors don't cover the file's size.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}


private struct SectorEditorView: View {
    @Bindable var model: DiskExplorerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {

            HStack {
                Text("Sector:")
                TextField("", value: $model.sector, format: .number.grouping(.never))
                    .frame(width: 60)
                Stepper("", value: $model.sector, in: 0...max(0, model.sectorCount - 1))
                    .labelsHidden()
                Text("of \(model.sectorCount)").foregroundStyle(.secondary)
                Spacer()
                Button("Reload") {
                    model.loadSector()
                }
                Button("Write Sector") {
                    model.writeSector()
                }
                .disabled(model.isRunning || !model.isModified)
            }
            .disabled(model.sectorCount == 0)

            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.rows) { row in
                    SectorRowView(model: model, row: row, isEditable: !model.isRunning)
                }
            }
            .font(.body.monospaced())

            Text(model.isRunning ? "Pause the CPU to edit sectors." : model.message)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }
}


/// A physical track as recorded: every ID field and the data field after it.


/// A physical track as recorded: every ID field and the data field after it.
private struct TrackView: View {
    @Bindable var model: DiskExplorerViewModel

    private var summary: String {
        guard let dump = model.trackDump, model.trackMessage.isEmpty else {
            return model.trackMessage
        }
        var text = "\(dump.encodingName), \(dump.length) bytes, \(dump.fields.count) ID field\(dump.fields.count == 1 ? "" : "s")"
        let badID = dump.fields.filter { !$0.idCRCOK }.count
        let badData = dump.fields.filter { $0.dataMark != nil && !$0.dataCRCOK }.count
        let noData = dump.fields.filter { $0.dataMark == nil }.count
        let duplicates = dump.fields.filter { $0.isDuplicate }.count
        if (badID > 0) { text += ", \(badID) bad ID CRC" }
        if (badData > 0) { text += ", \(badData) bad data CRC" }
        if (noData > 0) { text += ", \(noData) without data" }
        if (duplicates > 0) { text += ", \(duplicates) duplicate ID\(duplicates == 1 ? "" : "s")" }
        if (dump.orphanDataMarks > 0) { text += ", \(dump.orphanDataMarks) data mark\(dump.orphanDataMarks == 1 ? "" : "s") without an ID" }
        return text
    }

    private var selectedField: FloppyTrackField? {
        guard let id = model.selectedFieldID, let fields = model.trackDump?.fields, id < fields.count else {
            return nil
        }
        return fields[id]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Cylinder:")
                TextField("", value: $model.trackCylinder, format: .number.grouping(.never))
                    .frame(width: 44)
                Stepper("", value: $model.trackCylinder, in: 0...max(0, model.trackCylinderCount - 1))
                    .labelsHidden()
                Text("Head:")
                Stepper(value: $model.trackHead, in: 0...max(0, model.trackHeadCount - 1)) {
                    Text(verbatim: "\(model.trackHead)").monospaced()
                }
                Toggle("Follow head", isOn: $model.followsHead)
                Spacer()
                Button("Reload") {
                    model.loadTrack()
                }
            }
            .disabled(model.trackCylinderCount == 0)

            Text(verbatim: summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let dump = model.trackDump, !dump.fields.isEmpty {
                TrackTimelineView(dump: dump, selectedID: model.selectedFieldID, activeID: model.activeFieldID) { id in
                    model.selectedFieldID = id
                }
            }

            Table(model.trackDump?.fields ?? [], selection: $model.selectedFieldID) {
                TableColumn("") { field in
                    Text(field.id == model.activeFieldID ? "▶" : "")
                }
                .width(14)
                TableColumn("Offset") { field in
                    Text(verbatim: String(format: "%5d", field.offset)).monospaced()
                }
                .width(50)
                TableColumn("Cyl") { field in
                    Text(verbatim: "\(field.cylinder)").monospaced()
                        .foregroundStyle(field.cylinder == model.trackCylinder ? Color.primary : Color.orange)
                }
                .width(36)
                TableColumn("Head") { field in
                    Text(verbatim: "\(field.head)").monospaced()
                        .foregroundStyle(field.head == model.trackHead ? Color.primary : Color.orange)
                }
                .width(36)
                TableColumn("Sec") { field in
                    Text(verbatim: "\(field.sector)\(field.isDuplicate ? " dup" : "")").monospaced()
                        .foregroundStyle(field.isDuplicate ? Color.orange : Color.primary)
                }
                .width(56)
                TableColumn("Size") { field in
                    Text(verbatim: "\(field.size)").monospaced()
                        .foregroundStyle(field.size == 256 ? Color.primary : Color.orange)
                }
                .width(40)
                TableColumn("ID CRC") { field in
                    CRCText(isOK: field.idCRCOK)
                }
                .width(50)
                TableColumn("Mark") { field in
                    Text(verbatim: field.dataMark.map { String(format: ">%02X%@", $0, $0 == 0xf8 ? " del" : "") } ?? "none")
                        .monospaced()
                        .foregroundStyle(field.dataMark == 0xfb ? Color.primary : Color.orange)
                }
                .width(60)
                TableColumn("Data CRC") { field in
                    if (field.dataMark == nil) {
                        Text("-")
                    } else {
                        CRCText(isOK: field.dataCRCOK)
                    }
                }
                .width(60)
            }
            .frame(height: 190)

            HStack {
                Picker("", selection: $model.trackShowsRaw) {
                    Text("Field Data").tag(false)
                    Text("Raw Track").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                if (!model.trackShowsRaw), let field = selectedField {
                    Text(verbatim: "Cylinder \(field.cylinder), head \(field.head), sector \(field.sector): \(field.data.count) of \(field.size) bytes")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let sector = model.logicalSector(of: field) {
                        Button("Open Sector \(sector)") {
                            model.showSector(sector)
                        }
                    }
                } else if (model.trackShowsRaw) {
                    Text("As Read Track returns it: bytes realigned at each mark (orange)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if (model.trackShowsRaw) {
                        ForEach(model.rawRows) { row in
                            RawTrackRowView(row: row)
                        }
                    } else {
                        ForEach(model.fieldRows) { row in
                            HStack(spacing: 8) {
                                Text(verbatim: row.offset).bold()
                                Text(verbatim: row.hex)
                                    .frame(width: 400, alignment: .leading)
                                Text(verbatim: row.ascii)
                            }
                        }
                    }
                }
                .font(.body.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Field and raw rows share ids; keep them from being reused for each other
            .id(model.trackShowsRaw)
        }
    }
}


/// Where the track's fields lie between index pulses: IDs, then their data.
private struct TrackTimelineView: View {
    let dump: FloppyTrackDump
    let selectedID: Int?
    let activeID: Int?
    let select: (Int) -> Void

    private func dataEnd(_ field: FloppyTrackField) -> Int {
        if let data = field.dataOffset {
            return data + field.data.count + 3
        }
        return field.offset + 7
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { geometry in
                let scale = geometry.size.width / CGFloat(max(1, dump.length))
                Canvas { context, size in
                    context.fill(Path(CGRect(x: 0, y: size.height / 2 - 1, width: size.width, height: 2)),
                                 with: .color(.secondary.opacity(0.4)))
                    for field in dump.fields {
                        let idRect = CGRect(x: CGFloat(field.offset) * scale, y: 3, width: max(2, 7 * scale), height: size.height - 6)
                        context.fill(Path(idRect), with: .color(field.idCRCOK ? (field.isDuplicate ? .orange : .blue) : .red))
                        if let data = field.dataOffset {
                            let rect = CGRect(x: CGFloat(data) * scale, y: 7, width: max(2, CGFloat(field.data.count + 3) * scale),
                                              height: size.height - 14)
                            let color: Color = !field.dataCRCOK ? .red : (field.dataMark == 0xfb ? .green : .orange)
                            context.fill(Path(rect), with: .color(color.opacity(0.8)))
                        }
                        if (field.id == selectedID || field.id == activeID) {
                            let rect = CGRect(x: CGFloat(field.offset) * scale - 1, y: 1,
                                              width: CGFloat(dataEnd(field) - field.offset) * scale + 2, height: size.height - 2)
                            context.stroke(Path(rect), with: .color(field.id == selectedID ? .accentColor : .primary),
                                           lineWidth: field.id == selectedID ? 2 : 1)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    let offset = Int(location.x / max(scale, 0.0001))
                    let hit = dump.fields.first(where: { offset >= $0.offset - 4 && offset <= dataEnd($0) })
                        ?? dump.fields.min(by: { abs($0.offset - offset) < abs($1.offset - offset) })
                    if let hit = hit {
                        select(hit.id)
                    }
                }
            }
            .frame(height: 26)
            HStack(spacing: 12) {
                Text("Index")
                Spacer()
                Legend(color: .blue, label: "ID")
                Legend(color: .green, label: "data")
                Legend(color: .orange, label: "other mark or duplicate")
                Legend(color: .red, label: "bad CRC")
                Spacer()
                Text(verbatim: "\(dump.length) bytes")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}


private struct Legend: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 8)
            Text(label)
        }
    }
}


/// One line of raw track bytes; address marks in orange.
private struct RawTrackRowView: View {
    let row: RawTrackRow

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: String(format: "%04X", row.id)).bold()
            row.bytes.enumerated().reduce(Text(verbatim: "")) { text, item in
                let piece = Text(verbatim: String(format: "%02X ", item.element))
                return text + (row.marks[item.offset] ? piece.foregroundStyle(Color.orange).bold() : piece)
            }
            .frame(width: 400, alignment: .leading)
            Text(verbatim: String(row.bytes.map { ($0 >= 0x20 && $0 < 0x7f) ? Character(UnicodeScalar($0)) : "." }))
        }
    }
}


/// The disk controllers' commands and results, newest last.
private struct CommandLogView: View {
    @Bindable var model: DiskExplorerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("\(model.selectedDrive.name) only", isOn: $model.logSelectedDriveOnly)
                Spacer()
                Text(verbatim: "\(model.logEntries.count) entries (last \(DiskCommandLog.capacity) kept)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Clear") {
                    model.clearLog()
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(model.logEntries) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(verbatim: String(format: "%.6f", entry.time / 1e9))
                                    .frame(width: 90, alignment: .trailing)
                                    .foregroundStyle(.secondary)
                                Text(verbatim: entry.source)
                                    .frame(width: 150, alignment: .leading)
                                    .foregroundStyle(.secondary)
                                Text(verbatim: entry.text)
                                    .foregroundStyle(entry.isError ? Color.red : Color.primary)
                            }
                            .id(entry.id)
                        }
                    }
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.logEntries.last?.id) { _, id in
                    if let id = id {
                        proxy.scrollTo(id, anchor: .bottom)
                    }
                }
                .onAppear {
                    if let id = model.logEntries.last?.id {
                        proxy.scrollTo(id, anchor: .bottom)
                    }
                }
            }
            Text("Times are emulated seconds since power-on. Entries are kept whether or not this window is open.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}


private struct CRCText: View {
    let isOK: Bool

    var body: some View {
        Text(isOK ? "OK" : "Bad")
            .foregroundStyle(isOK ? Color.primary : Color.red)
    }
}


private struct SectorRowView: View {
    let model: DiskExplorerViewModel
    let row: SectorRow
    let isEditable: Bool
    @State private var text = ""

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: row.offset).bold()
            if (isEditable) {
                TextField("", text: $text)
                    .frame(width: 400)
                    .onSubmit {
                        model.editRow(row.id, hex: text)
                    }
                    .onAppear { text = row.hex }
                    .onChange(of: row.hex) { _, newValue in text = newValue }
            } else {
                Text(verbatim: row.hex)
                    .frame(width: 400, alignment: .leading)
            }
            Text(verbatim: row.ascii)
        }
    }
}

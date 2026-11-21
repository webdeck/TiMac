//
//  DiskExplorerView.swift
//  TI994A
//
//  The HFDC's drives with activity lights, and a sector editor for the inserted disks.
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
                SectorEditorView(model: model)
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


/// The sector of the selected disk.
private struct SectorEditorView: View {
    @Bindable var model: DiskExplorerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.selectedDrive.name).bold()
                Text(model.diskDescription).foregroundStyle(.secondary)
                Spacer()
            }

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

            Text("Catalog").bold()
                .padding(.top, 4)
            ScrollView {
                Text(verbatim: model.catalog.isEmpty ? "No disk" : model.catalog)
                    .font(.caption.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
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

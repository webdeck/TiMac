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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Drives").bold()
            ForEach(Array(DiskExplorerDrive.all.enumerated()), id: \.element) { index, drive in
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

    var body: some View {
        HStack(spacing: 8) {
            // Activity light: bright while the drive is in use, dim while its motor runs
            Circle()
                .fill(status.isActive ? Color.red : (status.isMotorOn && status.mediaName != nil ? Color.red.opacity(0.3) : Color.gray.opacity(0.25)))
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(drive.name).font(.body.monospaced().bold())
                Text(status.mediaName ?? "Empty")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
        }
        .padding(4)
        .background(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
        .cornerRadius(4)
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

            HStack {
                Text(model.isRunning ? "Pause the CPU to edit sectors." : model.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Catalog") {
                    model.readCatalog()
                }
                .disabled(model.sectorCount == 0)
            }

            if (!model.catalog.isEmpty) {
                ScrollView {
                    Text(verbatim: model.catalog)
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            Spacer()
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

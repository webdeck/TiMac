//
//  DiskExplorerView.swift
//  TiMac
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
        // Scrolls when RAM disks make the list taller than the window
        ScrollView(.vertical) {
            list
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Drives").bold()
            ForEach(Array(DiskExplorerDrive.all.enumerated()).filter { $0.element.isShown(for: diskController) }, id: \.element) { index, drive in
                DriveRowView(drive: drive, status: model.statuses[index], isSelected: model.selectedDrive == drive)
                    .equatable()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.selectedDrive = drive
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.selectedDrive = drive }
            }
            ForEach([RAMDiskDrive.Card.cf, .ide, .scsi, .horizon, .myarc, .corcomp], id: \.self) { card in
                let drives = model.ramDrives.filter { $0.card == card }
                if (!drives.isEmpty) {
                    Text(card.rawValue).bold().padding(.top, 4)
                    ForEach(drives, id: \.name) { ram in
                        let drive = DiskExplorerDrive.ramDisk(ram.name)
                        DriveRowView(drive: drive, status: model.status(of: drive), isSelected: model.selectedDrive == drive)
                            .equatable()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                model.selectedDrive = drive
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { model.selectedDrive = drive }
                    }
                }
            }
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
                if case .ramDisk = drive {
                    // No head to show
                } else if (status.mediaName != nil) {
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
    @AppStorage(NouspikelIDE.enabledKey) private var ideEnabled = false
    @AppStorage(WHTSCSI.enabledKey) private var scsiEnabled = false

    /// The tab on screen: Catalog while a card's tab is chosen with the card off.
    private var tab: DiskExplorerTab {
        return DiskExplorerTab.shown(ideEnabled: ideEnabled, scsiEnabled: scsiEnabled).contains(model.tab) ? model.tab : .catalog
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.selectedDrive.name).bold()
                Text(model.diskDescription).foregroundStyle(.secondary)
                Spacer()
            }
            if (model.isCFSelected) {
                CFVolumeRow(model: model)
            }
            if (!model.floppyWarning.isEmpty) {
                Label(model.floppyWarning, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Picker("", selection: $model.tab) {
                    ForEach(DiskExplorerTab.shown(ideEnabled: ideEnabled, scsiEnabled: scsiEnabled)) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 340 + (ideEnabled ? 120 : 0) + (scsiEnabled ? 60 : 0))
                Spacer()
                Button("Show in Finder") {
                    model.revealDisk()
                }
                .disabled(model.selectedImageURL == nil)
                .help("Show the disk image file in the Finder")
                Button("Export Disk…") {
                    model.exportDisk()
                }
                .disabled(!model.canExportDisk)
                .help("Save the floppy, RAM disk or CF volume as a V9T9 sector dump")
            }

            switch (tab) {
            case .catalog:
                CatalogView(model: model)
            case .sectors:
                SectorEditorView(model: model)
            case .track:
                TrackView(model: model)
            case .log:
                CommandLogView(model: model)
            case .ide:
                IDECardTabView()
            case .clock:
                IDEClockTabView()
            case .scsi:
                SCSITabView()
            }
        }
    }
}


/// Picks the CF card's volume by number, or by name among the formatted ones.
private struct CFVolumeRow: View {
    @Bindable var model: DiskExplorerViewModel

    private var number: Binding<Int> {
        Binding(get: { model.cfVolume }, set: { model.selectCFVolume($0) })
    }

    var body: some View {
        HStack {
            Text("Volume:")
            TextField("Volume", value: number, format: .number.grouping(.never))
                .labelsHidden()
                .frame(width: 50)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("Volume number")
            Stepper("Volume", value: number, in: 1...max(1, model.cfVolumeCount))
                .labelsHidden()
            Text("of \(model.cfVolumeCount)").foregroundStyle(.secondary)
            Picker("Volume name", selection: number) {
                if (!model.cfVolumes.contains { $0.number == model.cfVolume }) {
                    Text("\(model.cfVolume)  (not formatted)").tag(model.cfVolume)
                }
                ForEach(model.cfVolumes) { Text($0.title).tag($0.number) }
            }
            .labelsHidden()
            .fixedSize()
            Spacer()
            Button("Load Disk into Volume…") {
                model.chooseDiskForCFVolume()
            }
            .help("Replace this volume with a floppy image (.dsk, .hfe). Pause the CPU first.")
        }
        .disabled(model.cfVolumeCount == 0)
    }
}


/// Label and value rows in a grid, the values monospaced and selectable.
private struct StateRows: View {
    let rows: [(String, String)]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    Text(row.0).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    Text(verbatim: row.1).monospaced().textSelection(.enabled)
                }
            }
        }
    }
}


/// The SCSI card: its CRU bits and banks, the 5380, and each device. Read only and refreshed as `IDECardTabView`.
private struct SCSITabView: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let card = MemoryBus.shared.scsi
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    let (rows, devices) = Self.snapshot(card)
                    GroupBox("Card") {
                        StateRows(rows: rows).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(devices, id: \.title) { device in
                        GroupBox(device.title) {
                            StateRows(rows: device.rows).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private static func snapshot(_ card: WHTSCSI) -> (card: [(String, String)], devices: [(title: String, rows: [(String, String)])]) {
        guard card.isEnabled else { return ([("State", "Not fitted: reset the console after turning it on")], []) }
        return card.explorerRows()
    }
}


/// The IDE card: its CRU bits, SRAM mapping, interrupt, and each drive's task file. Read only, so it
/// keeps its layout paused or running; refreshed four times a second.
private struct IDECardTabView: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    let (card, drives) = Self.snapshot()
                    GroupBox("Card") {
                        StateRows(rows: card).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(drives.enumerated()), id: \.offset) { index, rows in
                        GroupBox(DiskDrivesModel.ideDriveNames[index]) {
                            StateRows(rows: rows).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private static func hex(_ value: UInt8) -> String { String(format: ">%02X", Int(value)) }

    static func snapshot() -> ([(String, String)], [[(String, String)]]) {
        let ide = MemoryBus.shared.ide
        guard ide.isEnabled else {
            return ([("State", "Not fitted: reset the console after turning it on")], [])
        }
        return TMS9900CPU.shared.synchronized {
            var card: [(String, String)] = [("CRU base", String(format: ">%04X", Int(ide.cruAddress) * 2))]
            for bit in 0..<8 {
                card.append(("Bit \(bit)", "\((ide.latch >> UInt8(bit)) & 1)  \(NouspikelIDE.bitNames[bit])"))
            }
            card.append(("SRAM page", String(format: ">%02X (>%05X)", ide.page, ide.page << 13)))
            card.append(("SRAM", ide.hasDSR ? "holds a DSR" : "empty"))
            card.append(("IDE interrupt", ide.ideInterrupt ? "INTRQ" : "none"))
            card.append(("INTA", ide.isInterruptAsserted ? "asserted" : "clear"))
            let volumes = ide.volumes.map { "IDE\($0.number) \(DiskDrivesModel.ideDriveNames[$0.drive]) partition \($0.partition)" }
            card.append(("Volumes", volumes.isEmpty ? "none" : volumes.joined(separator: ", ")))
            let drives = ide.drives.map { drive -> [(String, String)] in
                guard let image = drive.image else { return [("Image", "none")] }
                return [
                    ("Image", (drive.url?.lastPathComponent ?? "") + (image.isWritable ? "" : " (read-only)")),
                    ("Sectors", "\(image.sectorCount) (\(image.cylinders)/\(image.heads)/\(image.sectorsPerTrack))"),
                    ("Status", hex(drive.status) + "  " + statusBits(drive.status)),
                    ("Error", hex(drive.error)),
                    ("Sector count", hex(drive.sectorCount)),
                    ("Sector number", hex(drive.sectorNumber)),
                    ("Cylinder", String(format: ">%02X%02X", Int(drive.cylinderHigh), Int(drive.cylinderLow))),
                    ("Device/head", hex(drive.deviceHead) + ((drive.deviceHead & 0x40) != 0 ? "  LBA" : "  CHS")),
                    ("Device control", hex(drive.deviceControl)),
                    ("Last command", hex(drive.command) + "  " + drive.commandName),
                    ("INTRQ", drive.irq ? "on" : "off"),
                ]
            }
            return (card, drives)
        }
    }

    private static func statusBits(_ status: UInt8) -> String {
        let names = ["ERR", "IDX", "CORR", "DRQ", "DSC", "DWF", "DRDY", "BSY"]
        return (0..<8).reversed().filter { (status >> UInt8($0)) & 1 != 0 }.map { names[$0] }.joined(separator: " ")
    }
}


/// The IDE card's clock chip: its time and registers as the TI would read them.
private struct IDEClockTabView: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            ScrollView {
                GroupBox("Clock") {
                    StateRows(rows: Self.snapshot()).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 4)
            }
        }
    }

    static func snapshot() -> [(String, String)] {
        let ide = MemoryBus.shared.ide
        guard ide.isEnabled else {
            return [("State", "Not fitted: reset the console after turning it on")]
        }
        return TMS9900CPU.shared.synchronized {
            let formatter = DateFormatter()
            formatter.dateFormat = "EEE yyyy-MM-dd HH:mm:ss"
            var rows = [("Chip", ide.clockChip.name), ("Time", formatter.string(from: ide.clockDate))]
            let registers = ide.clockRegisters
            for start in stride(from: 0, to: registers.count, by: 8) {
                let line = registers[start..<min(start + 8, registers.count)].map { String(format: "%02X", Int($0)) }.joined(separator: " ")
                rows.append((String(format: "Registers >%02X", start), line))
            }
            return rows
        }
    }
}


/// The path of the directory the catalog shows: the drive, then each directory, each
/// a link back to it but the last.
private struct CatalogPathBar: View {
    let model: DiskExplorerViewModel

    var body: some View {
        let names = [model.selectedDrive.name] + model.catalogPath
        HStack(spacing: 4) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                if (index > 0) {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if (index == names.count - 1) {
                    Label(name, systemImage: index == 0 ? "internaldrive" : "folder.fill")
                        .monospaced()
                        .bold()
                } else {
                    Button {
                        model.showCatalogDirectory(Array(model.catalogPath.prefix(index)))
                    } label: {
                        Label(name, systemImage: index == 0 ? "internaldrive" : "folder")
                            .monospaced()
                    }
                    .buttonStyle(.link)
                    .help("Show \(names.prefix(index + 1).joined(separator: "."))")
                }
            }
            Spacer()
        }
    }
}


/// The catalog's files, with their descriptor record and data sectors.
private struct CatalogView: View {
    @Bindable var model: DiskExplorerViewModel
    @State private var selection: Int? = nil

    private var selectedRow: CatalogFileRow? {
        guard let id = selection, id < model.catalogFiles.count else { return nil }
        return model.catalogFiles[id]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: model.catalogHeader)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer()
                if (model.canImportFiles && model.isRunning) {
                    Text("Pause the CPU to import or change files.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("New Directory…") {
                    model.createDirectory()
                }
                .disabled(!model.canCreateDirectory || model.isRunning)
                .help(model.isRunning ? "Pause the CPU to change files"
                      : (model.canCreateDirectory ? "Make a directory in \(([model.selectedDrive.name] + model.catalogPath).joined(separator: "."))"
                         : "A floppy holds up to three directories, in its root (Myarc HFDC)"))
                Button(model.catalogIsPSystem ? "Import Files…" : "Import TIFILES…") {
                    model.chooseImportFiles()
                }
                .disabled(!model.canImportFiles || model.isRunning)
                .help(model.isRunning ? "Pause the CPU to import files"
                      : model.catalogIsPSystem ? "Add files to \(model.selectedDrive.name): plain text (.txt, .pas, .text) becomes a p-System text file (or drop them on the list)"
                      : "Add TIFILES files to \(([model.selectedDrive.name] + model.catalogPath).joined(separator: ".")) (or drop them on the list)")
            }
            if (model.catalogHasDirectories) {
                CatalogPathBar(model: model)
            }
            Table(model.catalogFiles, selection: $selection) {
                TableColumn("Name") { row in
                    if (row.isDirectory) {
                        Label {
                            Text(verbatim: row.file.name).monospaced()
                        } icon: {
                            Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                        }
                    } else {
                        Text(verbatim: row.file.name).monospaced()
                    }
                }
                .width(min: 90, ideal: 120)
                TableColumn("Size") { row in
                    Text(verbatim: row.isDirectory ? "" : "\(row.file.sectors)").monospaced()
                }
                .width(40)
                TableColumn("Type") { row in
                    Text(verbatim: row.file.type).monospaced()
                }
                .width(100)
                TableColumn("Contents") { row in
                    Text(verbatim: row.kind).help(row.kind)
                }
                .width(min: 90, ideal: 150)
                TableColumn("P") { row in
                    Text(row.file.isProtected ? "P" : "")
                }
                .width(14)
                TableColumn("FDR") { row in
                    // A directory's descriptor record (DDR)
                    Text(verbatim: "\(row.file.fdrSector)").monospaced()
                }
                .width(40)
                TableColumn("Data sectors") { row in
                    Text(verbatim: row.chainText.isEmpty ? "-" : row.chainText)
                        .monospaced()
                        .foregroundStyle((row.isDirectory || row.file.dataSectors.count == row.file.expectedDataSectors) ? Color.primary : Color.orange)
                        .help(row.chainText)
                }
            }
            .contextMenu(forSelectionType: Int.self) { ids in
                if let id = ids.first, id < model.catalogFiles.count {
                    let row = model.catalogFiles[id]
                    if (row.isDirectory) {
                        Button("Open") { model.openCatalogDirectory(row) }
                        Button("Show Directory Record") { model.showSector(row.file.fdrSector) }
                    } else {
                        Button("View Contents") { model.viewContents(row) }
                            .disabled(row.file.dataSectors.isEmpty)
                        if (row.kind.hasPrefix("E/A")) {
                            Button("Load into Memory…") { model.loadIntoMemory(row) }
                        }
                        Divider()
                        Button(model.catalogIsPSystem ? "Show Directory Sector" : "Show Descriptor Record") { model.showSector(row.file.fdrSector) }
                        Button("Show First Data Sector") { model.showSector(row.file.dataSectors.first ?? row.file.fdrSector) }
                            .disabled(row.file.dataSectors.isEmpty)
                        Divider()
                        Button("Export as TIFILES…") { model.exportFile(row) }
                            .disabled(model.catalogIsPSystem)
                        if (row.kind.hasPrefix("Archive")) {
                            Button("Extract Archive into New Directory…") { model.extractArchive(row) }
                                .disabled(!model.canCreateDirectory || model.isRunning)
                        }
                    }
                    Divider()
                    Button("Rename…") { model.renameCatalogRow(row) }
                        .disabled(model.isRunning)
                    if (!row.isDirectory) {
                        Button(row.file.isProtected ? "Unprotect" : "Protect") { model.toggleCatalogRowProtection(row) }
                            .disabled(model.isRunning || model.catalogIsPSystem)
                    }
                    Button("Delete…") { model.deleteCatalogRow(row) }
                        .disabled(model.isRunning)
                }
            } primaryAction: { ids in
                if let id = ids.first, id < model.catalogFiles.count {
                    let row = model.catalogFiles[id]
                    if (row.isDirectory) {
                        model.openCatalogDirectory(row)
                    } else if (row.file.dataSectors.isEmpty) {
                        model.showSector(row.file.fdrSector)
                    } else {
                        model.viewContents(row)
                    }
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard model.canImportFiles, !urls.isEmpty else { return false }
                // After the drop finishes, since importing may ask about names
                DispatchQueue.main.async { model.importFiles(urls) }
                return true
            }
            .onDeleteCommand {
                if let row = selectedRow, !model.isRunning { model.deleteCatalogRow(row) }
            }
            .onChange(of: model.catalogPath) {
                selection = nil
            }
            .onChange(of: model.catalogFiles) { old, new in
                // Rows are ids by position: follow the selected file when rows are added or removed above it.
                // Async, because the table writes back its own row index after this.
                guard let id = selection, id < old.count else { return }
                let row = old[id]
                if let moved = new.firstIndex(where: { $0.directory == row.directory && $0.file.name == row.file.name
                                                       && $0.isDirectory == row.isDirectory }), moved != id {
                    DispatchQueue.main.async { selection = moved }
                }
            }
            .sheet(item: Binding(get: { model.viewedFile }, set: { model.viewedFile = $0 })) { file in
                FileContentsView(model: model, file: file)
            }
            // Find selects the file found; a click is where the next Find starts
            .onChange(of: model.catalogFinder.found) { _, found in
                if let id = found as? Int, id != selection { selection = id }
            }
            .onChange(of: selection) { _, id in
                model.catalogFinder.found = id.map { AnyHashable($0) }
            }
            .textFind(model.catalogFinder) { [model] in
                model.catalogFiles.map { (AnyHashable($0.id), "\($0.file.name) \($0.file.type) \($0.kind) \($0.chainText)") }
            }

            HStack {
                Button("View Contents") {
                    if let row = selectedRow { model.viewContents(row) }
                }
                .disabled(selectedRow?.isDirectory ?? true || selectedRow?.file.dataSectors.isEmpty ?? true)
                Button("Load into Memory…") {
                    if let row = selectedRow { model.loadIntoMemory(row) }
                }
                .disabled(!(selectedRow?.kind.hasPrefix("E/A") ?? false))
                .help("Load the selected Editor/Assembler option 3 or 5 program straight into memory, and start it")
                Button(selectedRow?.isDirectory == true ? "Show Directory Record" : (model.catalogIsPSystem ? "Show Directory Sector" : "Show Descriptor Record")) {
                    if let row = selectedRow { model.showSector(row.file.fdrSector) }
                }
                Button("Show First Data Sector") {
                    if let row = selectedRow, let first = row.file.dataSectors.first { model.showSector(first) }
                }
                .disabled(selectedRow?.file.dataSectors.isEmpty ?? true)
                Spacer()
                Button("Rename…") {
                    if let row = selectedRow { model.renameCatalogRow(row) }
                }
                .disabled(model.isRunning)
                .help(model.isRunning ? "Pause the CPU to change files" : "Rename the selected file or directory")
                Button("Delete…") {
                    if let row = selectedRow { model.deleteCatalogRow(row) }
                }
                .disabled(model.isRunning)
                .help(model.isRunning ? "Pause the CPU to change files" : "Delete the selected file, or directory with everything in it")
                Button("Export as TIFILES…") {
                    if let row = selectedRow { model.exportFile(row) }
                }
                .disabled(selectedRow?.isDirectory ?? true || model.catalogIsPSystem)
                Button("Extract Archive…") {
                    if let row = selectedRow { model.extractArchive(row) }
                }
                .disabled(!(selectedRow?.kind.hasPrefix("Archive") ?? false) || !model.canCreateDirectory || model.isRunning)
                .help(model.isRunning ? "Pause the CPU to change files" : "Extract the selected archive's files into a new directory")
            }
            .disabled(selectedRow == nil)
            Text((model.catalogHasDirectories ? "Double-click a directory to open it, or a file to view its contents." : "Double-click a file to view its contents.")
                 + (model.catalogIsPSystem ? " p-System files have no protect flag or TIFILES export."
                    : " Orange data sectors don't cover the file's size.")
                 + (model.catalogMessage.isEmpty ? "" : "  " + model.catalogMessage))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}


/// A catalog file decoded: text, INT items, a BASIC listing, or a memory dump.
private struct FileContentsView: View {
    let model: DiskExplorerViewModel
    let file: ViewedFile
    @Environment(\.dismiss) private var dismiss
    /// The selected file of an archive
    @State private var selectedMember: Int? = nil

    /// The file's GIF, drawn by ImageIO through NSImage
    private var gifImage: NSImage? {
        guard let bytes = file.contents.image else { return nil }
        return NSImage(data: Data(bytes))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if (file.pages.count > 1) {
                    Button {
                        model.closeArchiveMember()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .help("Back to the archive")
                }
                Text(verbatim: file.name)
                    .font(.headline)
            }
            Text(verbatim: file.contents.description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if let image = gifImage {
                // Whole multiples of the image's pixels where they fit, so pixels stay square
                GeometryReader { geometry in
                    let size = image.size
                    let fit = min(geometry.size.width / max(1, size.width), geometry.size.height / max(1, size.height))
                    let scale = fit >= 1 ? floor(fit) : fit
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(fit >= 1 ? .none : .high)
                        .frame(width: size.width * scale, height: size.height * scale)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(Color.black)
                .border(Color.secondary.opacity(0.3))
                .frame(height: 410)
            }
            if let members = file.contents.members {
                ArchiveMembersTable(model: model, members: members, selection: $selectedMember)
            } else {
                linesView
            }
            HStack {
                if let members = file.contents.members {
                    Button("View Contents") {
                        if let index = selectedMember { model.openArchiveMember(index) }
                    }
                    .disabled(selectedMember == nil || selectedMember! >= members.count)
                    Button("Export as TIFILES…") {
                        if let index = selectedMember { model.exportArchiveMember(index) }
                    }
                    .disabled(selectedMember == nil || selectedMember! >= members.count)
                } else {
                    Text("\(file.contents.lines.count) line\(file.contents.lines.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(file.contents.lines.joined(separator: "\n"), forType: .string)
                }
                Button("Save as Text…") {
                    model.saveViewedFileText()
                }
                if (file.contents.image != nil) {
                    Button("Save as GIF…") {
                        model.saveViewedFileImage()
                    }
                }
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 900, height: 600)
        .onChange(of: file.pages.count) {
            selectedMember = nil
        }
    }

    private var linesView: some View {
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(file.contents.lines.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line.isEmpty ? " " : line)
                            .fixedSize()
                    }
                }
                .font(.body.monospaced())
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color.secondary.opacity(0.3))
            .overlay {
                if (file.contents.lines.isEmpty) {
                    Text("Empty").foregroundStyle(.secondary)
                }
            }
    }
}


/// The files in an archive, opened with a double-click.
private struct ArchiveMembersTable: View {
    let model: DiskExplorerViewModel
    let members: [TIArchive.Member]
    @Binding var selection: Int?

    private struct Row: Identifiable {
        let id: Int
        let member: TIArchive.Member
    }

    var body: some View {
        Table(members.enumerated().map { Row(id: $0.offset, member: $0.element) }, selection: $selection) {
            TableColumn("Name") { row in
                Text(verbatim: row.member.file.name).monospaced()
            }
            .width(min: 90, ideal: 120)
            TableColumn("Sectors") { row in
                Text(verbatim: "\(row.member.file.sectors - 1)").monospaced()
            }
            .width(56)
            TableColumn("Type") { row in
                Text(verbatim: row.member.file.type).monospaced()
            }
            .width(110)
            TableColumn("Contents") { row in
                Text(verbatim: row.member.kind).help(row.member.kind)
            }
            .width(min: 120, ideal: 200)
            TableColumn("P") { row in
                Text(row.member.file.isProtected ? "P" : "")
            }
            .width(14)
        }
        .contextMenu(forSelectionType: Int.self) { ids in
            if let id = ids.first {
                Button("View Contents") { model.openArchiveMember(id) }
                Button("Export as TIFILES…") { model.exportArchiveMember(id) }
            }
        } primaryAction: { ids in
            if let id = ids.first {
                model.openArchiveMember(id)
            }
        }
    }
}


private struct SectorEditorView: View {
    @Bindable var model: DiskExplorerViewModel
    /// Sector rows get a field only while edited; moving past a row's end opens the next
    @State private var rowFocus = HexRowFocus(rowCount: 16)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {

            HStack {
                Button {
                    model.goBack()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .help("Back to the sector the last link was followed from")
                .disabled(!model.canGoBack)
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
            }
            .disabled(model.sectorCount == 0)

            HexFindBar(dump: model)

            Text(verbatim: model.sectorDescription.title)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.rows) { row in
                            SectorRowView(model: model, row: row, isEditable: !model.isRunning, focus: rowFocus)
                        }
                    }
                    .font(.body.monospaced())

                    Text(model.isRunning ? "Pause the CPU, then click a row to edit it." : (model.message.isEmpty ? "Click a row to edit it. Edits are written at once (Edit > Undo puts them back)." : model.message))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .fixedSize(horizontal: true, vertical: false)

                SectorDetailsView(model: model)
            }
        }
        .focusedSceneValue(\.hexEditable, model)
        .onAppear {
            rowFocus.openRow = { [model] row in model.editingRow = row }
            rowFocus.onSelect = { [model] row, columns, extend in
                model.selectInRow(row, columns: columns, extend: extend)
            }
        }
    }
}


/// Colors for a sector field's bytes and its row in the details.
private enum SectorFieldColors {
    static func color(_ kind: TISectorFieldKind) -> Color {
        switch (kind) {
        case .name: return .blue
        case .signature: return .purple
        case .number: return .teal
        case .flags: return .orange
        case .date: return .brown
        case .pointer: return .green
        case .bitmap: return .indigo
        case .record: return .cyan
        case .length: return .pink
        case .unused: return .gray
        }
    }

    /// Neighboring fields alternate shades; the selected or hovered field stands out.
    static func background(_ field: TISectorField?, isHighlighted: Bool) -> Color {
        guard let field = field else { return .clear }
        if (isHighlighted) {
            return Color.accentColor.opacity(0.55)
        }
        if (field.kind == .unused) {
            return Color.gray.opacity(field.id % 2 == 0 ? 0.06 : 0.12)
        }
        return color(field.kind).opacity(field.id % 2 == 0 ? 0.16 : 0.30)
    }
}


/// The shown sector's fields: offsets, names, values, links, and records' raw bytes.
private struct SectorDetailsView: View {
    let model: DiskExplorerViewModel

    var body: some View {
        let fields = model.sectorDescription.fields
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(fields) { field in
                        SectorFieldRow(model: model, field: field,
                                       isHighlighted: field.id == model.selectedSectorField || field.id == model.hoveredSectorField)
                            .id(field.id)
                    }
                }
                .padding(4)
            }
            .id(model.sector)
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color.secondary.opacity(0.3))
            .onChange(of: model.selectedSectorField) { _, newValue in
                if let id = newValue {
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
        .overlay {
            if (fields.isEmpty) {
                Text(model.sectorCount == 0 ? "No disk" : "Nothing decoded")
                    .foregroundStyle(.secondary)
            }
        }
    }
}


private struct SectorFieldRow: View {
    let model: DiskExplorerViewModel
    let field: TISectorField
    let isHighlighted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(SectorFieldColors.color(field.kind))
                    .frame(width: 8, height: 8)
                Text(verbatim: field.offsetText)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .leading)
                Text(verbatim: field.name)
                    .bold()
                Spacer(minLength: 4)
                if let link = field.link, link < model.sectorCount, link != model.sector {
                    Button("→ " + String(link)) {
                        model.openLink(link)
                    }
                    .buttonStyle(.link)
                    .help("Open sector \(link)")
                }
            }
            if (!field.value.isEmpty) {
                Text(verbatim: field.value)
                    .textSelection(.enabled)
                    .padding(.leading, 78)
            }
            if (field.showsRaw) {
                Text(verbatim: field.hex)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.leading, 78)
                Text(verbatim: field.ascii)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.leading, 78)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isHighlighted ? Color.accentColor.opacity(0.25) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectedSectorField = (model.selectedSectorField == field.id) ? nil : field.id
        }
        .onHover { inside in
            if (inside) {
                model.hoveredSectorField = field.id
            } else if (model.hoveredSectorField == field.id) {
                model.hoveredSectorField = nil
            }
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

            HexFindBar(dump: model.trackHex)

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
            ScrollViewReader { proxy in
                let selection = model.trackHex.selection
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if (model.trackShowsRaw) {
                            ForEach(model.rawRows) { row in
                                RawTrackRowView(row: row, selected: Self.columns(selection, rowStart: row.id, count: row.bytes.count))
                            }
                        } else {
                            ForEach(model.fieldRows) { row in
                                let columns = Self.columns(selection, rowStart: row.id * 16, count: 16)
                                HStack(spacing: 8) {
                                    Text(verbatim: row.offset).bold()
                                    HexRowMetrics.highlighted(row.hex, columns: columns, pitch: 3)
                                        .frame(width: 400, alignment: .leading)
                                    HexRowMetrics.highlighted(row.ascii, columns: columns, pitch: 1)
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
                .onChange(of: selection) { _, selection in
                    if let start = selection?.lowerBound {
                        withAnimation { proxy.scrollTo(model.trackShowsRaw ? start & ~15 : start / 16, anchor: .center) }
                    }
                }
            }
        }
        .focusedSceneValue(\.hexEditable, model.trackHex)
    }

    /// The columns of a row's bytes that are selected.
    static func columns(_ selection: Range<Int>?, rowStart: Int, count: Int) -> Range<Int>? {
        guard let selection else { return nil }
        let overlap = selection.clamped(to: rowStart..<(rowStart + count))
        return overlap.isEmpty ? nil : (overlap.lowerBound - rowStart)..<(overlap.upperBound - rowStart)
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
    /// Bytes Find selected
    let selected: Range<Int>?

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: String(format: "%04X", row.id)).bold()
            Text(hex)
                .frame(width: 400, alignment: .leading)
            HexRowMetrics.highlighted(String(row.bytes.map { ($0 >= 0x20 && $0 < 0x7f) ? Character(UnicodeScalar($0)) : "." }),
                                      columns: selected, pitch: 1)
        }
    }

    /// Marks in bold orange, the selection on the selection color
    private var hex: AttributedString {
        var text = AttributedString()
        for (i, byte) in row.bytes.enumerated() {
            var piece = AttributedString(String(format: "%02X", byte))
            if (row.marks[i]) {
                piece.foregroundColor = .orange
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            var space = AttributedString(" ")
            if let selected, selected.contains(i) {
                piece.backgroundColor = HexRowMetrics.selectionColor
                if (selected.contains(i + 1)) { space.backgroundColor = HexRowMetrics.selectionColor }
            }
            text += piece + space
        }
        return text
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
                        let found = model.logFinder.found as? Int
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
                            .background(entry.id == found ? HexRowMetrics.selectionColor : Color.clear)
                            .id(entry.id)
                        }
                    }
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.logEntries.last?.id) { _, id in
                    // Not while Find shows a line
                    if let id = id, model.logFinder.found == nil || !model.logFinder.isShown {
                        proxy.scrollTo(id, anchor: .bottom)
                    }
                }
                .onAppear {
                    if let id = model.logEntries.last?.id {
                        proxy.scrollTo(id, anchor: .bottom)
                    }
                }
            }
            .textFind(model.logFinder) { [model] in
                model.logEntries.map { (AnyHashable($0.id), "\($0.source) \($0.text)") }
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
    let focus: HexRowFocus

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: row.offset).bold()
            // The field lies over the cells, so the row keeps its height while edited
            HStack(spacing: 0) {
                ForEach(0..<16, id: \.self) { column in
                    byteCell(column, text: String(format: "%02X", model.byte(at: row.id * 16 + column)), width: Self.cellWidth)
                }
            }
            .overlay(alignment: .leading) {
                if (isEditable && model.editingRow == row.id) {
                    HexRowField(hex: row.hex, row: row.id, focus: focus) { text in
                        model.editRow(row.id, hex: text)
                        if (model.editingRow == row.id) {
                            model.editingRow = nil
                        }
                    }
                    .padding(.leading, Self.charWidth / 2 - Self.fieldInset)   // the cells center their digits
                    .frame(width: 16 * Self.cellWidth, alignment: .leading)
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
            HStack(spacing: 0) {
                ForEach(0..<16, id: \.self) { column in
                    byteCell(column, text: String(asciiCharacter(row.id * 16 + column)), width: Self.asciiWidth)
                }
            }
        }
    }

    static let charWidth = HexRowMetrics.charWidth
    /// Two digits and a space: the edit field's pitch, so its text lines up with the cells.
    static let cellWidth = 3 * charWidth
    static let fieldInset = HexRowMetrics.fieldInset
    static let asciiWidth: CGFloat = 9

    private func asciiCharacter(_ offset: Int) -> Character {
        let byte = model.byte(at: offset)
        return (byte >= 0x20 && byte < 0x7f) ? Character(UnicodeScalar(byte)) : "."
    }

    private func field(_ offset: Int) -> TISectorField? {
        let map = model.fieldOfByte
        guard offset < map.count, map[offset] >= 0 else { return nil }
        let fields = model.sectorDescription.fields
        return (map[offset] < fields.count) ? fields[map[offset]] : nil
    }

    private func byteCell(_ column: Int, text: String, width: CGFloat) -> some View {
        let offset = row.id * 16 + column
        let field = field(offset)
        let isHighlighted = field != nil && (field?.id == model.selectedSectorField || field?.id == model.hoveredSectorField)
        let isSelected = model.selection?.contains(model.sector * 256 + offset) ?? false
        return Text(verbatim: text)
            .frame(width: width)
            .background(isSelected ? HexRowMetrics.selectionColor : SectorFieldColors.background(field, isHighlighted: isHighlighted))
            .contentShape(Rectangle())
            .help(field.map { "\($0.offsetText) \($0.name)" + ($0.value.isEmpty ? "" : ": \($0.value)") } ?? "")
            .onHover { inside in
                if (inside) {
                    model.hoveredSectorField = field?.id
                } else if (model.hoveredSectorField == field?.id) {
                    model.hoveredSectorField = nil
                }
            }
            .onTapGesture {
                let extend = NSEvent.modifierFlags.contains(.shift)
                if (!extend) {
                    model.selectedSectorField = field?.id
                }
                if (extend || !isEditable) {
                    // Shift-click extends the selection, across rows
                    model.selectInRow(row.id, columns: column..<(column + 1), extend: extend)
                    return
                }
                if (isEditable) {
                    // Opens the row with the clicked byte (or its character) selected
                    focus.focus(row: row.id, token: column)
                }
            }
    }
}

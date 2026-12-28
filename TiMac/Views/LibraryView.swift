//
//  LibraryView.swift
//  TiMac
//

import SwiftUI

/// Window > Library: the sidebar's kinds, categories, tags and collections, the items, and the selected one.
struct LibraryView: View {
    @Bindable private var model = LibraryModel.shared
    @State private var isTargeted = false

    var body: some View {
        Group {
            if (model.folder == nil) {
                ContentUnavailableView {
                    Label("No Library", systemImage: "books.vertical")
                } description: {
                    Text(model.status.isEmpty ? "Choose the folder that holds your carts, FinalGROM99, disks, tapes, manuals and roms folders. TiMac leaves the files where they are." : model.status)
                } actions: {
                    Button("Choose Library Folder…") { model.chooseFolder() }
                }
            } else {
                HSplitView {
                    LibrarySidebar(model: model)
                        .frame(minWidth: 180, idealWidth: 210, maxWidth: 300)
                    VStack(spacing: 0) {
                        if (model.filter == .suggestions) { LibrarySuggestions(model: model) } else { table }
                        Divider()
                        footer
                    }
                    .frame(minWidth: 420, maxWidth: .infinity)
                    LibraryDetail(model: model)
                        .frame(minWidth: 260, idealWidth: 320, maxWidth: 460)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if (isTargeted) { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3).allowsHitTesting(false) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard model.folder != nil else { return false }
            model.review(urls)
            return true
        } isTargeted: { isTargeted = $0 && model.folder != nil }
        .sheet(isPresented: Binding(get: { model.review != nil }, set: { if (!$0) { model.cancelReview() } })) {
            LibraryReviewSheet(model: model)
        }
        .onAppear { model.openIfNeeded() }
    }

    private var table: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search titles, contents and manuals", text: $model.searchText)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Search")
                if (!model.searchText.isEmpty) {
                    Button("Clear") { model.searchText = "" }
                }
            }
            .padding(8)
            Table(model.shown, selection: $model.selection, sortOrder: $model.sortOrder) {
                TableColumn("Title", value: \.title) { item in
                    Text(item.title).help(item.path)
                }
                .width(min: 140, ideal: 240)
                TableColumn("Kind", value: \.kind.singular) { Text($0.kind.singular) }
                    .width(min: 70, ideal: 90)
                TableColumn("Category", value: \.category) { Text($0.category) }
                    .width(min: 80, ideal: 130)
                TableColumn("Version", value: \.version) { item in
                    Text(item.version.isEmpty ? item.date : item.version)
                }
                .width(min: 50, ideal: 70)
            }
            .contextMenu(forSelectionType: Int64.self) { ids in
                let items = ids.compactMap(model.item)
                if let item = items.first, items.count == 1 {
                    Button("Open") { model.open([item], name: item.title) }
                    Button("Insert") { model.insert(item) }
                    ForEach(model.sets(with: item)) { set in Button("Open Set “\(set.name)”") { model.open(set) } }
                } else if (items.count > 1) {
                    Button("Link as Set…") { model.link(items) }
                }
                Button("Show in Finder") { model.showInFinder(items) }
                Divider()
                Button("Move to Category…") { model.moveWithPrompt(items) }
                Button("Add Tag…") { model.addTagWithPrompt(items) }
                Button("Move to Trash…") { model.removeWithPrompt(items) }
            } primaryAction: { ids in
                if let item = ids.first.flatMap(model.item), ids.count == 1 { model.open([item], name: item.title) }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(model.filter == .suggestions ? model.suggestedSets.count : model.shown.count) shown").fixedSize()
                if let reading = model.reading, model.status.isEmpty || !model.isScanning {
                    Text("Reading \(reading.item), page \(reading.page) of \(reading.pageCount)").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .help("\(reading.remaining) manuals to read, so that searches find what is in them")
                    Spacer()
                    Button("Pause Reading") { model.setReadsManuals(false) }.controlSize(.small).fixedSize()
                } else {
                    Text(model.status).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(model.status)
                    Spacer()
                    if (model.isScanning) {
                        ProgressView().controlSize(.small)
                        Button("Stop") { model.stopScan() }.controlSize(.small).fixedSize()
                    }
                }
            }
            HStack {
                Button("Add…") { model.chooseFiles() }
                    .disabled(model.isAdding)
                    .help("Add files, folders or zips, as dropping them here does")
                Menu("Library") {
                    Button("Scan Again") { model.scan() }.disabled(model.isScanning)
                    if (model.readsManuals) {
                        Button("Pause Reading Manuals") { model.setReadsManuals(false) }
                    } else {
                        Button("Go On Reading Manuals") { model.setReadsManuals(true) }
                    }
                    Divider()
                    Button("Export Catalog…") { model.exportCatalog() }
                    Button("Choose Library Folder…") { model.chooseFolder() }
                }
                Spacer()
                Button("Return to Previous Setup") { model.returnToPreviousSetup() }
                    .disabled(!model.hasPreviousSetup)
                    .help("Bring back what was set up before the first item was opened")
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
    }
}

private struct LibrarySidebar: View {
    @Bindable var model: LibraryModel

    var body: some View {
        List(selection: Binding(get: { model.filter }, set: { model.filter = $0 ?? .all })) {
            Section("Library") {
                row("All Items", "books.vertical", model.items.count { !$0.isMissing }, .all)
                ForEach(LibraryKind.allCases) { kind in
                    let count = model.items.count { $0.kind == kind && !$0.isMissing }
                    if (count > 0) { row(kind.title, symbol(kind), count, .kind(kind)) }
                }
                let review = model.items.count { $0.needsReview && !$0.isMissing }
                if (review > 0) { row("Needs Review", "questionmark.circle", review, .needsReview) }
                let missing = model.items.count(where: \.isMissing)
                if (missing > 0) { row("Missing", "exclamationmark.triangle", missing, .missing) }
            }
            let sets = model.sets.filter { $0.state == .accepted }, suggested = model.suggestedSets.count
            if (!sets.isEmpty || suggested > 0) {
                Section("Sets") {
                    if (suggested > 0) { row("Suggestions", "lightbulb", suggested, .suggestions) }
                    ForEach(sets) { row($0.name, "link", $0.items.count, .set($0.id)) }
                }
            }
            Section("Categories") {
                OutlineGroup(model.categories, children: \.children) { category in
                    row(category.title, "folder", category.count, .category(category.id))
                }
            }
            if (!model.tags.isEmpty) {
                Section("Tags") {
                    ForEach(model.tags, id: \.name) { row($0.name, "tag", $0.count, .tag($0.name)) }
                }
            }
            if (!model.collections.isEmpty) {
                Section("Collections") {
                    ForEach(model.collections, id: \.name) { row($0.name, "shippingbox", $0.count, .collection($0.name)) }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ title: String, _ symbol: String, _ count: Int, _ filter: LibraryFilter) -> some View {
        Label(title, systemImage: symbol)
            .badge(count)
            .tag(filter)
    }

    private func symbol(_ kind: LibraryKind) -> String {
        switch kind {
        case .cartridge: return "rectangle.portrait.on.rectangle.portrait"
        case .finalGROM: return "sdcard"
        case .disk: return "opticaldiscdrive"
        case .tape: return "recordingtape"
        case .manual: return "book"
        case .rom: return "memorychip"
        case .package: return "shippingbox"
        }
    }
}

/// What is known about the selected item, or the set shown, with everything that can be done to it
private struct LibraryDetail: View {
    @Bindable var model: LibraryModel

    var body: some View {
        ScrollView {
            Group {
                if let item = model.selectedItems.first, model.selection.count == 1 {
                    LibraryItemDetail(model: model, item: item)
                        .id(item.id)
                } else if (model.selection.count > 1) {
                    VStack(spacing: 10) {
                        Text("\(model.selection.count) items selected").foregroundStyle(.secondary)
                        Button("Link as Set…") { model.link(model.selectedItems) }
                        Button("Move to Category…") { model.moveWithPrompt(model.selectedItems) }
                        Button("Add Tag…") { model.addTagWithPrompt(model.selectedItems) }
                    }
                    .frame(maxWidth: .infinity)
                } else if case .set(let id) = model.filter, let set = model.set(id) {
                    LibrarySetDetail(model: model, set: set)
                        .id(set.id)
                } else {
                    Text("Select an item to see its details.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(12)
        }
    }
}

/// A text field that saves when Return is pressed or it loses the focus
private struct LibraryField: View {
    let label: String
    let value: String
    let save: (String) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(label, text: $text)
            .accessibilityLabel(label)
            .focused($isFocused)
            .onAppear { text = value }
            .onChange(of: value) { text = value }
            .onSubmit(commit)
            .onChange(of: isFocused) { if (!isFocused) { commit() } }
    }

    private func commit() {
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if (new != value) { save(new) }
    }
}

private struct LibraryItemDetail: View {
    @Bindable var model: LibraryModel
    let item: LibraryItem
    @State private var notes = ""
    @FocusState private var isEditingNotes: Bool

    private func edit(_ change: (inout LibraryItem) -> Void) {
        guard var item = model.item(item.id) else { return }
        change(&item)
        model.save(item)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LibraryField(label: "Title", value: item.title) { title in
                edit { item in
                    if (!title.isEmpty) { item.title = title }
                    item.isTitleEdited = !title.isEmpty
                }
            }
            .font(.title3.bold())
            HStack {
                if ([.cartridge, .finalGROM, .disk, .tape, .manual].contains(item.kind)) {
                    Button("Open") { model.open([item], name: item.title) }
                        .keyboardShortcut(.defaultAction)
                        .help("Set the machine up for it: its hardware, and nothing else inserted")
                }
                if ([.cartridge, .finalGROM, .disk, .tape].contains(item.kind)) {
                    Button("Insert") { model.insert(item) }
                        .help("Insert it in the machine as it is")
                }
                Button("Show in Finder") { model.showInFinder([item]) }
            }
            .disabled(item.isMissing)
            if (item.isMissing) {
                HStack {
                    Label("Its file is gone from the library folder.", systemImage: "exclamationmark.triangle")
                    Button("Forget It") { model.forget([item]) }
                }
            }
            if let passage = model.passage(in: item) {
                Text(passage).font(.callout).italic().textSelection(.enabled).help("Where the search found it")
            }
            LibraryImages(model: model, item: item)
            information
            hardware
            sets
            VStack(alignment: .leading, spacing: 4) {
                Text("Tags").font(.headline)
                LibraryField(label: "Tags, separated by commas", value: item.tags.joined(separator: ", ")) { text in
                    edit { $0.tags = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
                }
                Text("Notes").font(.headline).padding(.top, 6)
                TextEditor(text: $notes)
                    .font(.body)
                    .frame(height: 70)
                    .accessibilityLabel("Notes")
                    .focused($isEditingNotes)
                    .onAppear { notes = item.notes }
                    .onChange(of: isEditingNotes) { if (!isEditingNotes) { saveNotes() } }
                    .onDisappear(perform: saveNotes)
            }
            if (!item.contents.isEmpty) {
                Text("Contents").font(.headline)
                Text(item.contents.split(separator: "\n").prefix(300).joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func saveNotes() {
        if (notes != model.item(item.id)?.notes) { edit { $0.notes = notes } }
    }

    private var information: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
            if (item.kind != .rom) {
                GridRow {
                    Text("Category").foregroundStyle(.secondary)
                    HStack {
                        Text(item.category.isEmpty ? "None" : item.category)
                        if (item.kind != .package) { Button("Move…") { model.moveWithPrompt([item]) } }
                        if (item.needsReview) { Button("It’s Right") { edit { $0.needsReview = false } }.help("The category was a guess") }
                    }
                    .controlSize(.small)
                }
            }
            ForEach(rows, id: \.0) { row in
                GridRow {
                    Text(row.0).foregroundStyle(.secondary)
                    Text(row.1).textSelection(.enabled)
                }
            }
            ForEach(fields, id: \.0) { field in
                GridRow {
                    Text(field.0).foregroundStyle(.secondary)
                    LibraryField(label: field.0, value: item[keyPath: field.1]) { text in edit { $0[keyPath: field.1] = text } }
                }
            }
        }
    }

    private var fields: [(String, WritableKeyPath<LibraryItem, String>)] {
        [("Version", \.version), ("Date", \.date), ("Year", \.year), ("Publisher", \.publisher)]
    }

    private var rows: [(String, String)] {
        [("Kind", item.kind.singular), ("Collection", item.collection), ("Format", item.format),
         ("File", item.path), ("With", item.companions.joined(separator: ", ")),
         ("Size", item.size > 0 ? ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file) : ""),
         ("Copied from", item.source)].filter { !$0.1.isEmpty }
    }

    @ViewBuilder private var hardware: some View {
        if ([.cartridge, .finalGROM, .disk, .tape].contains(item.kind)) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Hardware Needed").font(.headline)
                ForEach(item.neededHardware) { hardware in
                    HStack {
                        Text(hardware.title)
                        if (item.hardware[hardware] == .detected) {
                            Text("a guess").foregroundStyle(.secondary)
                            Button("Confirm") { model.setHardware(hardware, .confirmed, of: item) }
                        }
                        Button("Not Needed") { model.setHardware(hardware, .rejected, of: item) }
                    }
                    .controlSize(.small)
                }
                Menu("Add Hardware") {
                    ForEach(LibraryHardware.allCases.filter { !item.neededHardware.contains($0) }) { hardware in
                        Button(hardware.title) { model.setHardware(hardware, .confirmed, of: item) }
                    }
                }
                .fixedSize()
                .help("Open turns on what is listed here")
                if (item.kind == .finalGROM) {
                    Toggle("Run on the FinalGROM 99", isOn: Binding(get: { model.runsOnFinalGROM(item) }, set: { on in edit { $0.usesFinalGROM = on } }))
                        .disabled(model.runsOnFinalGROM(item) && !item.usesFinalGROM)
                        .help("Otherwise it is inserted as a cartridge of its own. Images over 32 MB always run on the FinalGROM 99")
                }
                if (item.kind == .disk || item.kind == .tape) {
                    Picker("Cartridge", selection: Binding(get: { item.cartridge }, set: { id in edit { $0.cartridge = id } })) {
                        Text("Automatic").tag(Int64?.none)
                        ForEach(model.languageCartridges(with: item.cartridge)) { Text($0.title + "  (" + $0.fileName + ")").tag(Int64?.some($0.id)) }
                    }
                    .help("The cartridge Open inserts with it. Automatic picks Extended BASIC or Editor/Assembler by the programs on the disk")
                }
            }
        }
    }

    @ViewBuilder private var sets: some View {
        let sets = model.sets(with: item)
        if (!sets.isEmpty) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Sets").font(.headline)
                ForEach(sets) { set in
                    HStack {
                        Button(set.name) { model.showSet(set) }.buttonStyle(.link)
                        Button("Open Set") { model.open(set) }
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}

/// A picture, opened in its own app by a double-click
private struct LibraryPicture: View {
    let model: LibraryModel
    let image: LibraryImage

    var body: some View {
        AsyncImage(url: model.url(image)) { phase in
            if let picture = phase.image {
                picture.resizable().scaledToFit()
            } else {
                Image(systemName: phase.error == nil ? "photo" : "exclamationmark.triangle").foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel([image.kind.title, image.caption].filter { !$0.isEmpty }.joined(separator: ": "))
        .help(image.caption.isEmpty ? image.kind.title : image.caption)
        .onTapGesture(count: 2) { model.url(image).map { _ = NSWorkspace.shared.open($0) } }
    }
}

/// An item's pictures: drop, paste or choose more
private struct LibraryImages: View {
    @Bindable var model: LibraryModel
    let item: LibraryItem
    @State private var isTargeted = false

    var body: some View {
        let images = model.images[item.id] ?? []
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(images.enumerated()), id: \.element.id) { position, image in
                LibraryPicture(model: model, image: image)
                    .frame(maxWidth: .infinity, maxHeight: position == 0 ? 200 : 110)
                HStack {
                    Picker("Kind of picture", selection: Binding(get: { image.kind }, set: { kind in edit(image) { $0.kind = kind } })) {
                        ForEach(LibraryImage.Kind.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    LibraryField(label: "Caption", value: image.caption) { text in edit(image) { $0.caption = text } }
                    Button("Move Up", systemImage: "chevron.up") { model.move(image, by: -1) }.disabled(position == 0)
                    Button("Move Down", systemImage: "chevron.down") { model.move(image, by: 1) }.disabled(position == images.count - 1)
                    Button("Move Picture to Trash", systemImage: "trash") { model.remove(image) }
                }
                .controlSize(.small)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
            HStack {
                Button("Add Pictures…") { model.chooseImages(for: item) }
                Button("Paste") { model.pasteImage(to: item) }
                Text("or drop them here").foregroundStyle(.secondary)
            }
            .controlSize(.small)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isTargeted ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .dropDestination(for: URL.self) { urls, _ in
            let pictures = urls.filter(LibraryModel.isImage)
            guard !pictures.isEmpty else { return false }
            do { try model.addImages(pictures, to: item) } catch { LibraryModel.showError("Unable to add the pictures", error.localizedDescription) }
            return true
        } isTargeted: { isTargeted = $0 }
    }

    private func edit(_ image: LibraryImage, _ change: (inout LibraryImage) -> Void) {
        var image = image
        change(&image)
        model.change { try $0.save(image) }
    }
}

private struct LibrarySetDetail: View {
    @Bindable var model: LibraryModel
    let set: LibrarySet

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LibraryField(label: "Name of the set", value: set.name) { name in
                guard !name.isEmpty else { return }
                var changed = set
                changed.name = name
                model.save(changed)
            }
            .font(.title3.bold())
            HStack {
                Button("Open Set") { model.open(set) }
                    .keyboardShortcut(.defaultAction)
                Button("Unlink…") {
                    if (LibraryModel.confirm("Unlink “\(set.name)”?", "The set goes; its items stay in the library.", button: "Unlink")) { model.removeSet(set) }
                }
            }
            let images = set.items.flatMap { model.images[$0] ?? [] }
            if (!images.isEmpty) {
                ScrollView(.horizontal) {
                    HStack { ForEach(images) { LibraryPicture(model: model, image: $0).frame(height: 110) } }
                }
            }
            Text("The first disk goes in DSK1.").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(model.items(of: set).enumerated()), id: \.element.id) { position, item in
                HStack {
                    VStack(alignment: .leading) {
                        Button(item.title) { model.selection = [item.id] }.buttonStyle(.link)
                        Text(item.kind.singular + "  " + item.fileName).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Group {
                        Button("Move Up", systemImage: "chevron.up") { move(position, -1) }.disabled(position == 0)
                        Button("Move Down", systemImage: "chevron.down") { move(position, 1) }.disabled(position == set.items.count - 1)
                        Button("Remove from Set", systemImage: "minus.circle") { remove(item) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Change the set")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func move(_ position: Int, _ offset: Int) {
        guard set.items.indices.contains(position + offset) else { return }
        var changed = set
        changed.items.swapAt(position, position + offset)
        model.save(changed)
    }

    private func remove(_ item: LibraryItem) {
        var changed = set
        changed.items.removeAll { $0 == item.id }
        model.save(changed)
    }
}

/// The sets TiMac thinks of, to accept or reject
private struct LibrarySuggestions: View {
    @Bindable var model: LibraryModel

    var body: some View {
        let sets = model.suggestedSets
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Items that look like one program. Accept a set to open it all at once.").foregroundStyle(.secondary)
                Spacer()
                Button("Accept All") { model.answer(sets, .accepted) }.disabled(sets.isEmpty)
            }
            .padding(8)
            List(sets) { set in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(set.name).font(.headline)
                        ForEach(model.items(of: set)) { item in
                            Text(item.kind.singular + ": " + item.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    Spacer()
                    Button("Accept") { model.answer([set], .accepted) }
                    Button("Reject") { model.answer([set], .rejected) }
                }
                .padding(.vertical, 3)
            }
        }
    }
}

/// What was dropped, before it is copied into the library
private struct LibraryReviewSheet: View {
    @Bindable var model: LibraryModel

    var body: some View {
        let review = model.review ?? LibraryReview()
        VStack(alignment: .leading, spacing: 10) {
            Text("Add to Library").font(.title2.bold())
            if (review.additions.isEmpty) {
                Text("Nothing here is new to the library.").foregroundStyle(.secondary)
            } else {
                Text("Check what TiMac made of them. Nothing has been copied yet.").foregroundStyle(.secondary)
            }
            List {
                ForEach(Binding(get: { model.review?.additions ?? [] }, set: { model.review?.additions = $0 })) { $addition in LibraryAdditionRow(model: model, addition: $addition) }
                if (!review.identical.isEmpty) {
                    Section("Already in the library") { ForEach(review.identical, id: \.self) { Text($0).font(.caption) } }
                }
                if (!review.leftOut.isEmpty) {
                    Section("Left out") { ForEach(review.leftOut, id: \.self) { Text($0).font(.caption) } }
                }
            }
            HStack {
                if (review.additions.contains { $0.existing != nil }) {
                    Menu("Same Titles") {
                        ForEach(LibraryAddition.Choice.allCases) { choice in
                            Button("\(choice.title) for All") {
                                for index in review.additions.indices where review.additions[index].existing != nil { model.review?.additions[index].choice = choice }
                            }
                        }
                    }
                    .fixedSize()
                }
                Spacer()
                Button("Cancel", role: .cancel) { model.cancelReview() }.keyboardShortcut(.cancelAction)
                Button("Add \(review.addedCount)") {
                    let problems = model.addReviewed().problems
                    if (!problems.isEmpty) { LibraryModel.showError("Not everything was added", problems.prefix(12).joined(separator: "\n")) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(review.addedCount == 0)
            }
        }
        .padding()
        .frame(width: 720, height: 430)
    }
}

private struct LibraryAdditionRow: View {
    let model: LibraryModel
    @Binding var addition: LibraryAddition

    var body: some View {
        HStack(alignment: .top) {
            Toggle("Add \(addition.item.title)", isOn: $addition.isIncluded).labelsHidden()
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    LibraryField(label: "Title", value: addition.item.title) { title in
                        guard !title.isEmpty else { return }
                        addition.item.title = title
                        addition.item.isTitleEdited = true
                    }
                    .disabled(addition.isImage)
                    Text(addition.isImage ? "Picture" : addition.item.kind.singular).foregroundStyle(.secondary)
                }
                Text(addition.origin).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if let existing = addition.existing.flatMap(model.item) {
                    HStack {
                        Text("The library has another “\(existing.title)”" + about(existing))
                        Picker("Same title", selection: $addition.choice) {
                            ForEach(LibraryAddition.Choice.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        if (addition.choice == .replace && addition.matches.count > 1) {
                            Picker("File to replace", selection: $addition.existing) {
                                ForEach(addition.matches.compactMap(model.item)) { Text($0.path).tag(Optional($0.id)) }
                            }
                            .labelsHidden()
                        }
                    }
                    .font(.caption)
                }
            }
            Spacer()
            if (addition.isImage) {
                Text(addition.imageItem.flatMap(model.item).map { "of “\($0.title)”" } ?? (addition.imageAddition == nil ? "Drop it on its item instead" : "of an item added here"))
                    .foregroundStyle(addition.isUnsure ? .orange : .secondary)
            } else if (addition.item.kind != .rom) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 2) {
                        LibraryField(label: "Category", value: addition.item.category) { setCategory($0) }
                            .frame(width: 150)
                        Menu("Categories") {
                            ForEach(model.categoryNames(kindFolder: addition.item.kind.folder ?? ""), id: \.self) { name in Button(name) { setCategory(name) } }
                        }
                        .labelsHidden()
                        .menuStyle(.borderlessButton)
                        .frame(width: 20)
                    }
                    if (addition.isUnsure) { Text("Not sure where it goes").font(.caption).foregroundStyle(.orange) }
                }
            }
        }
        .padding(.vertical, 2)
        .opacity(addition.isAdded || addition.isUnsure ? 1 : 0.5)
    }

    /// The version or date of the one there, and of this one
    private func about(_ item: LibraryItem) -> String {
        func name(_ item: LibraryItem) -> String {
            item.version.isEmpty ? (item.date.isEmpty ? LibraryRules.day(Date(timeIntervalSince1970: item.modified)) : item.date) : "v" + item.version
        }
        return " (\(name(item))); this one is \(name(addition.item))"
    }

    private func setCategory(_ text: String) {
        guard LibraryRules.categoryName(text) != nil else { return }
        addition.item.category = text
        addition.item.needsReview = false
    }
}

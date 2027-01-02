//
//  MCPLibraryTool.swift
//  TiMac
//
//  The MCP server's `library` tool: the Library window's search, items and scan.
//

import Foundation

extension MCPTools {
    static let library = MCPTools(
        name: "library",
        description: """
            The library (Window > Library): the user's cartridges, disks, tapes and manuals, indexed. \
            action: state (default: folder, counts, scan), use (path, the library folder, absolute or in the \
            automation folder: saves it and scans), scan (waits for the result), search (text, all words; also lists the categories, collections and sets with such a name; kind, \
            category and limit narrow it), show (item, an id: everything known about it), export (path, the \
            catalog as CSV), open (item, or set, an id: \
            opens it as a favorite not in the list and says what was inserted and turned on), return (back to the \
            setup before), insert (item, with the machine as it is), sets (state: suggested, accepted or rejected), \
            link (items, and name: makes a set, or set: adds them to that one), answer (set, state), hardware (item, hardware, state: detected, \
            confirmed, rejected or none), favorite (item, name: the favorite whose settings it opens with, or empty for the current ones), finalgrom (item, enabled: run a .bin on the FinalGROM 99), \
            attach_screenshot (to the item running), add_image (item, path, name: its kind, \
            \(LibraryImage.Kind.allCases.map(\.rawValue).joined(separator: ", ")), else guessed from the file's name), move_image (item, image, \
            offset), remove_image (item, image), \
            add (paths, as a drop on the window: replies with the review sheet, numbered), review (number with any of \
            category, state: keepBoth, replace (item: which, when several have the title) or skip, enabled; changes one line; without number, category is for all of them, name is the set's, and enabled links them as that set, or adds them to the one there with that name), add_reviewed, cancel_review, \
            move (item, category: moves its file), rename_category (category, name: its new last part), rename_collection (collection, name), move_category (category, name: the one to put it in, or empty for the top level), tag (item, name), trash (item, without asking), read and pause_reading (the manuals' text). use and export need -AutomationMenu YES and the folder granted.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "use", "scan", "search", "show", "export", "open", "return", "insert", "sets", "link", "answer", "hardware", "favorite", "finalgrom", "attach_screenshot", "add_image", "move_image", "remove_image", "add", "review", "add_reviewed", "cancel_review", "move", "rename_category", "rename_collection", "move_category", "tag", "trash", "read", "pause_reading"]],
                "text": ["type": "string"],
                "kind": ["type": "string", "enum": LibraryKind.allCases.map(\.rawValue)],
                "category": ["type": "string"],
                "collection": ["type": "string"],
                "item": ["type": "integer"],
                "limit": ["type": "integer", "description": "search: items to return (default 50)"],
                "path": ["type": "string"],
                "set": ["type": "integer"],
                "items": ["type": "array", "items": ["type": "integer"]],
                "name": ["type": "string"],
                "state": ["type": "string"],
                "hardware": ["type": "string", "enum": LibraryHardware.allCases.map(\.rawValue)],
                "enabled": ["type": "boolean"],
                "image": ["type": "integer"],
                "offset": ["type": "integer"],
                "paths": ["type": "array", "items": ["type": "string"]],
                "number": ["type": "integer"],
            ],
        ],
        run: { arguments, reply in
            MainActor.assumeIsolated {
                let model = LibraryModel.shared
                model.openIfNeeded()
                func category() -> String { arguments["category"] as? String ?? "" }
                func string(_ name: String) -> String { arguments[name] as? String ?? "" }
                func file(_ given: String? = nil) throws -> URL {
                    let path = given ?? string("path")
                    let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : Automation.folder?.appendingPathComponent(path)
                    guard let url, !path.isEmpty else { throw LibraryError("path is required, in the automation folder") }
                    return url
                }
                @MainActor func item() throws -> LibraryItem {
                    guard let id = arguments["item"] as? Int, let item = model.item(Int64(id)) else { throw LibraryError("item isn’t an item’s id") }
                    return item
                }
                @MainActor func set() throws -> LibrarySet {
                    guard let id = arguments["set"] as? Int, let set = model.set(Int64(id)) else { throw LibraryError("set isn’t a set’s id") }
                    return set
                }
                @MainActor func finish(_ result: Result<String, Error>) {
                    switch result {
                    case .success(let message): reply(text(message), false)
                    case .failure(let error): reply(text(error.localizedDescription), true)
                    }
                }
                @MainActor func scan() {
                    model.scan { result in
                        switch result {
                        case .success(let summary): reply(text(summary.text), false)
                        case .failure(let error): reply(text(error.localizedDescription), true)
                        }
                    }
                }
                do {
                    switch string("action") {
                    case "", "state":
                        let kinds = LibraryKind.allCases.map { kind in "\(kind.title): \(model.items.count { $0.kind == kind && !$0.isMissing })" }
                        reply(text(([model.folder?.path ?? "No library folder is chosen", model.status,
                                          model.reading.map { "Reading \($0.item), page \($0.page) of \($0.pageCount), \($0.remaining) left" }
                                              ?? (model.readsManuals ? "Not reading" : "Reading is paused")] + kinds).joined(separator: "\n")), false)
                    case "use":
                        try model.use(file())
                        scan()
                    case "scan": scan()
                    case "search":
                        guard let index = model.index else { throw LibraryError("No library folder is chosen") }
                        let query = string("text"), category = string("category")
                        let found = query.isEmpty ? model.items : try index.search(query).compactMap(model.item)
                        let matching = found.filter { item in
                            !item.isMissing && (string("kind").isEmpty || item.kind.rawValue == string("kind"))
                                && (category.isEmpty || item.category == category || item.category.hasPrefix(category + "/"))
                        }
                        let lines = matching.prefix(arguments["limit"] as? Int ?? 50).map { "\($0.id)  \($0.title)  [\($0.kind.rawValue)]  \($0.path)" }
                        let rows = model.rows(named: query).map { row in
                            switch row.filter {
                            case .set(let id): return "set \(id)  \(row.title)"
                            case .collection: return "collection  \(row.title)"
                            default: return "category  \(row.title)"
                            }
                        }
                        reply(text((["\(matching.count) found"] + rows + lines).joined(separator: "\n")), false)
                    case "show": reply(text(model.describe(try item())), false)
                    case "open":
                        if (arguments["set"] != nil) { model.open(try set(), completion: finish) } else { model.open([try item()], name: try item().title, completion: finish) }
                    case "return":
                        guard model.hasPreviousSetup else { throw LibraryError("There is no previous setup") }
                        model.returnToPreviousSetup(completion: finish)
                    case "insert":
                        Automation.lastMessage = ""
                        model.insert(try item())
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { reply(text(Automation.lastMessage.isEmpty ? "Inserted" : Automation.lastMessage), false) }
                    case "sets":
                        let sets = model.sets.filter { string("state").isEmpty || $0.state.rawValue == string("state") }
                        let lines = sets.prefix(arguments["limit"] as? Int ?? 50).map { set in
                            "\(set.id)  \(set.name)  [\(set.state.rawValue)]  " + model.items(of: set).map { "\($0.id) \($0.path)" }.joined(separator: ", ")
                        }
                        reply(text((["\(sets.count) sets"] + lines).joined(separator: "\n")), false)
                    case "link":
                        let items = (arguments["items"] as? [Int] ?? []).compactMap { model.item(Int64($0)) }
                        if (arguments["set"] != nil) {
                            guard !items.isEmpty else { throw LibraryError("link needs items") }
                            model.add(items, to: try set())
                            return reply(text(model.status), false)
                        }
                        guard items.count > 1, !string("name").isEmpty else { throw LibraryError("link needs items (two or more) and name") }
                        model.link(items, name: string("name"))
                        reply(text("Linked"), false)
                    case "answer":
                        guard let state = LibrarySet.State(rawValue: string("state")) else { throw LibraryError("state is accepted or rejected") }
                        model.answer([try set()], state)
                        reply(text("\(state.rawValue)"), false)
                    case "hardware":
                        guard let hardware = LibraryHardware(rawValue: string("hardware")) else { throw LibraryError("Unknown hardware") }
                        model.setHardware(hardware, LibraryHardware.State(rawValue: string("state")), of: try item())
                        reply(text(model.describe(try item())), false)
                    case "favorite":
                        let name = string("name"), favorite = FavoritesModel.shared.favorites.first { $0.name == name }
                        guard favorite != nil || name.isEmpty else { throw LibraryError("There is no favorite named \(name)") }
                        var changed = try item()
                        changed.favorite = favorite?.id
                        model.save(changed)
                        reply(text(model.describe(try item())), false)
                    case "attach_screenshot": reply(text(try model.attachScreenshotToRunningItem()), false)
                    case "add_image":
                        try model.addImages([file()], to: item(), kind: LibraryImage.Kind(rawValue: string("name")))
                        reply(text(model.describe(try item())), false)
                    case "move_image", "remove_image":
                        guard let image = model.images[try item().id]?.first(where: { Int($0.id) == arguments["image"] as? Int }) else { throw LibraryError("image isn’t one of the item’s images") }
                        if (string("action") == "move_image") { model.move(image, by: arguments["offset"] as? Int ?? 0) } else { model.remove(image) }
                        reply(text(model.describe(try item())), false)
                    case "read", "pause_reading":
                        model.setReadsManuals(string("action") == "read")
                        reply(text(model.readsManuals ? "Reading" : "Paused"), false)
                    case "add":
                        let urls = try (arguments["paths"] as? [String] ?? []).map { try file($0) }
                        guard !urls.isEmpty, model.folder != nil, !model.isAdding, model.review == nil else { throw LibraryError("paths is required, and no review may be open") }
                        model.review(urls) { reply(text(model.describeReview()), false) }
                    case "review" where arguments["number"] == nil && model.review != nil:
                        if (!category().isEmpty) { try model.setReviewCategory(category()) }
                        if (!string("name").isEmpty) { model.review?.setName = string("name") }
                        if let enabled = arguments["enabled"] as? Bool { model.review?.isLinked = enabled }
                        reply(text(model.describeReview()), false)
                    case "review":
                        guard let number = arguments["number"] as? Int, model.review?.additions.indices.contains(number) == true else { throw LibraryError("number isn’t a line of the review") }
                        if (!category().isEmpty) {
                            model.review?.additions[number].item.category = category()
                            model.review?.additions[number].item.needsReview = false
                        }
                        if let choice = LibraryAddition.Choice(rawValue: string("state")) { model.review?.additions[number].choice = choice }
                        if let existing = (arguments["item"] as? Int).map(Int64.init) {
                            guard model.review?.additions[number].matches.contains(existing) == true else { throw LibraryError("item isn’t one with the same title") }
                            model.review?.additions[number].existing = existing
                        }
                        if let enabled = arguments["enabled"] as? Bool { model.review?.additions[number].isIncluded = enabled }
                        reply(text(model.describeReview()), false)
                    case "add_reviewed":
                        guard model.review != nil else { throw LibraryError("There is no review") }
                        guard !model.isReviewSetMissing else { throw LibraryError("There is no set with that name") }
                        let result = model.addReviewed()
                        reply(text(([result.summary] + result.problems).joined(separator: "\n")), false)
                    case "cancel_review":
                        model.cancelReview()
                        reply(text("Canceled"), false)
                    case "move":
                        Automation.lastMessage = ""
                        model.move([try item()], toCategory: category())
                        reply(text(Automation.lastMessage.isEmpty ? model.describe(try item()) : Automation.lastMessage), false)
                    case "rename_category":
                        try model.renameCategory(category(), to: string("name"))
                        reply(text(model.status), false)
                    case "rename_collection":
                        try model.renameCollection(string("collection"), to: string("name"))
                        reply(text(model.status), false)
                    case "move_category":
                        try model.moveCategory(category(), into: string("name").isEmpty ? nil : string("name"))
                        reply(text(model.status), false)
                    case "tag":
                        model.addTag(string("name"), to: [try item()])
                        reply(text(model.describe(try item())), false)
                    case "trash":
                        let problems = model.trash([try item()])
                        reply(text(problems.isEmpty ? "Moved to the Trash" : problems.joined(separator: "\n")), false)
                    case "finalgrom":
                        var changed = try item()
                        changed.usesFinalGROM = arguments["enabled"] as? Bool ?? true
                        model.save(changed)
                        reply(text(model.describe(try item())), false)
                    case "export":
                        let url = try file()
                        try model.catalog().write(to: url, options: .atomic)
                        reply(text("Exported \(model.items.count) items to \(url.path)"), false)
                    default: throw LibraryError("Unknown action \(string("action"))")
                    }
                } catch {
                    reply(text(error.localizedDescription), true)
                }
            }
        })
}

extension LibraryModel {
    /// The review sheet as the tool shows it
    func describeReview() -> String {
        guard let review else { return "There is no review" }
        let lines = review.additions.enumerated().map { number, addition in
            let place = addition.isImage ? "picture of \(addition.imageItem.flatMap(item)?.title ?? (addition.imageAddition == nil ? "?" : "one added"))" : "\(addition.item.kind.rawValue)  \(addition.item.category)"
            return "\(number)  \(addition.item.title)  [\(place)]  \(addition.origin)" + (addition.isUnsure ? "  unsure" : "")
                + (addition.existing.flatMap(item).map { "  same title as \($0.path): \(addition.choice.rawValue)" } ?? "") + (addition.isIncluded ? "" : "  off")
        }
        let set = review.linkedCount > 0 ? ["set of \(review.linkedCount)  \(review.setName)" + (self.set(named: review.setName).map { "  there: \($0.id)" } ?? "") + (review.isLinked ? "" : "  off")] : []
        return (["\(review.addedCount) to add"] + set + lines + review.identical.map { "identical: " + $0 } + review.leftOut.map { "left out: " + $0 }).joined(separator: "\n")
    }

    /// With what was recognized in it in braces
    private static func describe(_ image: LibraryImage) -> String {
        let text = image.text.map { "{\($0.replacingOccurrences(of: "\n", with: " | "))}" } ?? "(not read yet)"
        return "\(image.id) \(image.file) [\(image.kind.rawValue)] \(image.caption) \(text)"
    }

    /// An item as the tool shows it
    func describe(_ item: LibraryItem) -> String {
        let favorite = item.favorite.map { id in FavoritesModel.shared.favorites.first { $0.id == id }?.name ?? "a removed favorite" } ?? ""
        return [("Title", item.title), ("Kind", item.kind.rawValue), ("Category", item.category), ("Collection", item.collection),
         ("Tags", item.tags.joined(separator: ", ")), ("Version", item.version), ("Date", item.date), ("Year", item.year),
         ("Publisher", item.publisher), ("Format", item.format), ("Hardware", item.hardware.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue) (\($0.value.rawValue))" }.joined(separator: ", ")),
         ("Settings", favorite),
         ("Runs on", runsOnFinalGROM(item) ? "FinalGROM 99" : ""), ("Sets", sets(with: item).map { "\($0.id) \($0.name)" }.joined(separator: ", ")),
         ("Images", (images[item.id] ?? []).map(Self.describe).joined(separator: "; ")), ("Path", item.path), ("With", item.companions.joined(separator: ", ")),
         ("Size", String(item.size)), ("SHA-256", item.sha256), ("Copied from", item.source), ("Notes", item.notes),
         ("Missing", item.isMissing ? "yes" : ""), ("Contents", item.contents.replacingOccurrences(of: "\n", with: "; "))]
            .filter { !$0.1.isEmpty }.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
    }
}

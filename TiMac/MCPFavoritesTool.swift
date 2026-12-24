//
//  MCPFavoritesTool.swift
//  TiMac
//
//  The MCP server's `favorites` tool: the Favorites menu's list and its .tifavorite files.
//

import Foundation

extension MCPTools {
    static let favorites = MCPTools(
        name: "favorites",
        description: """
            The Favorites menu: setups holding every setting and the cartridge, disks and tapes inserted. \
            action: list (default), show (one's setup), add (the current setup, as name), apply (switch to it: \
            resets the console, no confirmation), update (replace it with the current setup), rename (to \
            new_name), duplicate, move (to position, from 1), remove, export and import (path, a \
            .tifavorite file in the automation folder; -AutomationMenu YES). name picks the favorite.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["list", "show", "add", "apply", "update", "rename", "duplicate", "move", "remove", "export", "import"]],
                "name": ["type": "string"],
                "new_name": ["type": "string"],
                "position": ["type": "integer"],
                "path": ["type": "string"],
            ],
        ],
        run: { arguments, reply in
            MainActor.assumeIsolated {
                let model = FavoritesModel.shared
                let action = arguments["action"] as? String ?? "list"
                let name = arguments["name"] as? String ?? ""
                @MainActor func list() -> String {
                    model.favorites.isEmpty ? "No favorites" : model.favorites.enumerated().map {
                        "\($0.offset + 1). \($0.element.name)\($0.element.id == model.currentID ? " (current)" : "")"
                    }.joined(separator: "\n")
                }
                func file() throws -> URL {
                    guard let path = arguments["path"] as? String, !path.isEmpty else { throw StateError("path is required") }
                    let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : Automation.folder?.appendingPathComponent(path)
                    guard let url else { throw StateError("No automation folder is open") }
                    return url.pathExtension.isEmpty ? url.appendingPathExtension(Favorite.fileExtension) : url
                }
                do {
                    switch action {
                    case "list": break
                    case "add":
                        guard !name.isEmpty else { throw StateError("name is required") }
                        try model.add(name: name)
                    case "import": try model.importFile(file())
                    default:
                        guard let favorite = model.favorites.first(where: { $0.name == name }) else { throw StateError("No favorite is named \(name)") }
                        switch action {
                        case "show":
                            reply(text(favorite.summary.map { "\($0.title): \($0.value)" }.joined(separator: "\n")), false)
                            return
                        case "apply":
                            try model.apply(favorite) { warnings in
                                reply(text((["Switched to \(name)"] + warnings).joined(separator: "\n")), false)
                            }
                            return
                        case "update": try model.update(favorite.id)
                        case "rename": model.rename(favorite.id, to: arguments["new_name"] as? String ?? "")
                        case "duplicate": model.duplicate(favorite.id)
                        case "move":
                            guard let position = arguments["position"] as? Int, (1...model.favorites.count).contains(position),
                                  let from = model.favorites.firstIndex(where: { $0.id == favorite.id }) else { throw StateError("position is from 1 to \(model.favorites.count)") }
                            model.move(from: [from], to: position - 1 > from ? position : position - 1)
                        case "remove": model.remove(favorite.id)
                        case "export": try model.export(favorite, to: file())
                        default: throw StateError("Unknown action \(action)")
                        }
                    }
                    reply(text(list()), false)
                } catch {
                    reply(text(error.localizedDescription), true)
                }
            }
        })
}

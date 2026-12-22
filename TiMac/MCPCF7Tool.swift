//
//  MCPCF7Tool.swift
//  TiMac
//
//  The MCP server's `cf7` tool: the CF7+ or nanoPEB CompactFlash adapter and its card's volumes.
//

import Foundation

extension MCPTools {
    static func cf7StateText() -> String {
        let card = MemoryBus.shared.cf7
        guard card.isEnabled else {
            return "CF adapter: not fitted" + (CF7Card.Adapter.allCases.filter { !$0.hasROM }.map { "; no ROM for the \($0.name)" }.joined())
        }
        return TMS9900CPU.shared.synchronized {
            var lines = [card.statusText]
            lines.append("Card select \(card.isSelected ? "on" : "off"), \(card.is8Bit ? "8" : "16")-bit transfers")
            let d = card.drive
            guard let image = d.image else { return lines.joined(separator: "\n") }
            lines.append(String(format: "%d sectors%@; status >%02X error >%02X feature >%02X, last %@", image.sectorCount,
                                image.isWritable ? "" : " (read-only)", Int(d.status), Int(d.error), Int(d.feature), d.commandName))
            lines.append("Mounts: " + card.mounts.enumerated().map { "DSK\($0.offset + 1) = volume \($0.element)" }.joined(separator: ", "))
            for volume in 1...max(1, min(50, card.volumeCount)) {
                if let name = card.volumeName(volume) { lines.append("Volume \(volume): \(name)") }
            }
            if (card.volumeCount > 50) { lines.append("(volumes past 50 not listed)") }
            return lines.joined(separator: "\n")
        }
    }

    static let cf7 = MCPTools(
        name: "cf7",
        description: """
            The CF7+ or nanoPEB CompactFlash adapter, whose card's 400K volumes are DSK1-DSK3. action state \
            (default): CRU, transfer mode, mounts, formatted volumes. set: adapter (none, cf7, nanopeb), cru \
            (">1000"-">1F00"); a change resets the console without asking. insert: path of a card image \
            (absolute or in the automation folder; "" ejects). new_image: path, volumes (3-1000), all \
            formatted. import: replaces volume with the floppy image at path (CPU paused). export: saves \
            volume to path as a sector dump.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "set", "insert", "new_image", "import", "export"]],
                "adapter": ["type": "string", "enum": ["none", "cf7", "nanopeb"]], "cru": ["type": "string"],
                "path": ["type": "string"], "volumes": ["type": "integer"], "volume": ["type": "integer"],
            ],
        ],
        run: { arguments, reply in
            let action = arguments["action"] as? String ?? "state"
            switch action {
            case "state":
                reply(text(cf7StateText()), false)
            case "set":
                let old = CF7Card.Configuration.saved
                var config = old
                if let name = arguments["adapter"] as? String {
                    config.adapter = CF7Card.Adapter(rawValue: name)
                    guard name == "none" || config.adapter?.hasROM == true else {
                        reply(text(config.adapter.map { "The \($0.name) needs \($0.rom.fileName) in the ROMs folder" }
                                   ?? "adapter must be none, cf7 or nanopeb"), true)
                        return
                    }
                }
                if let value = arguments["cru"] {
                    guard let base = cruBase(value), SettingsModel.tipiCRUChoices.contains(base) else {
                        reply(text("cru must be >1000 to >1F00"), true)
                        return
                    }
                    config.cruBase = base
                } else if (config.adapter != nil && config.adapter != old.adapter) {
                    config.cruBase = SettingsModel.freeCF7CRU(config)
                }
                if config.adapter != nil, let conflict = SettingsModel.cruConflict(cf7: config) {
                    reply(text(conflict), true)
                    return
                }
                guard config != old else {
                    reply(text(cf7StateText()), false)
                    return
                }
                config.save()
                TMS9900CPU.shared.resetSystem {
                    MemoryBus.shared.fitMemoryCards()
                    MCPServer.onMain { reply(text(cf7StateText()), false) }
                }
            case "insert":
                if (arguments["path"] as? String == "") {
                    MainActor.assumeIsolated { DiskDrivesModel.shared.ejectCF() }
                } else {
                    guard let url = serialURL(arguments["path"]) else {
                        reply(text("path is required"), true)
                        return
                    }
                    guard MainActor.assumeIsolated({ DiskDrivesModel.shared.insertCF(url: url, showErrors: false) }) else {
                        reply(text("Can't open \(url.path) as a card image (or the sandbox has no access)"), true)
                        return
                    }
                }
                reply(text(cf7StateText()), false)
            case "new_image", "import", "export":
                guard let url = serialURL(arguments["path"]) else {
                    reply(text("path is required"), true)
                    return
                }
                let problem: String?
                let done: String
                if (action == "new_image") {
                    let volumes = arguments["volumes"] as? Int ?? 40
                    problem = DiskDrivesModel.createCFImage(url: url, volumes: volumes)
                    done = "Created \(url.path): \(volumes) volumes"
                } else {
                    guard let volume = arguments["volume"] as? Int, volume >= 1, volume <= MemoryBus.shared.cf7.volumeCount else {
                        reply(text("volume must be 1 to the card's \(MemoryBus.shared.cf7.volumeCount)"), true)
                        return
                    }
                    if (action == "import") {
                        problem = DiskDrivesModel.loadCFVolume(volume, from: url)
                        done = "Loaded \(url.lastPathComponent) into volume \(volume)"
                    } else {
                        let bytes = TMS9900CPU.shared.synchronized {
                            (0..<CF7VolumeFormat.sectorsPerVolume).flatMap {
                                MemoryBus.shared.cf7.readSector(volume: volume, $0) ?? [UInt8](repeating: 0, count: 256)
                            }
                        }
                        do {
                            try Data(bytes).write(to: url)
                            problem = nil
                        } catch {
                            problem = error.localizedDescription
                        }
                        done = "Saved volume \(volume) to \(url.path)"
                    }
                }
                reply(text(problem ?? done), problem != nil)
            default:
                reply(text("action must be state, set, insert, new_image, import or export"), true)
            }
        })
}

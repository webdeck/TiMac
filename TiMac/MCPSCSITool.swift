//
//  MCPSCSITool.swift
//  TiMac
//
//  The MCP server's `scsi` tool: the WHT SCSI host adapter and its devices.
//

import Foundation

extension MCPTools {
    static func scsiStateText() -> String {
        let card = MemoryBus.shared.scsi
        let config = WHTSCSI.Configuration.saved
        guard card.isEnabled else {
            return "SCSI card: not fitted (saved: \(config.isEnabled ? "on" : "off"), CRU >\(String(format: "%04X", config.cruBase)), DSR \(config.version)"
                + (WHTSCSI.hasROM ? ")" : "; no DSR ROM in the ROMs folder)")
        }
        let (rows, devices) = card.explorerRows()
        return (["SCSI card: " + card.statusText] + rows.map { "\($0.0): \($0.1)" }
            + devices.map { device in "\(device.title): " + device.rows.map { "\($0.0) \($0.1)" }.joined(separator: "; ") })
            .joined(separator: "\n")
    }

    static let scsi = MCPTools(
        name: "scsi",
        description: """
            The Western Horizon SCSI host adapter (SCS1-SCS7 are SCSI IDs 0-6). action state (default): CRU bits, \
            banks, the 5380's registers, the bus and each device. set: enabled, cru (">1000"-">1F00"), dsr (1.5 \
            or 1.6b), block_mode (switch SW2-1, which DSR 1.6b reads); a change resets the console without asking. insert: id (0-6) and path (a raw or CHD hard \
            disk, or an .iso or .cue CD; absolute or in the automation folder). eject: id. new_image: path, \
            size_mb (16, 32, 64, 128 or 260), name: a raw image holding an empty volume.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "set", "insert", "eject", "new_image"]],
                "enabled": ["type": "boolean"], "cru": ["type": "string"], "dsr": ["type": "string", "enum": ["1.5", "1.6b"]], "block_mode": ["type": "boolean"],
                "id": ["type": "integer"], "path": ["type": "string"], "size_mb": ["type": "integer"], "name": ["type": "string"],
            ],
        ],
        run: { arguments, reply in
            let action = arguments["action"] as? String ?? "state"
            switch action {
            case "state":
                reply(text(scsiStateText()), false)
            case "set":
                var config = WHTSCSI.Configuration.saved
                let old = config
                if let enabled = arguments["enabled"] as? Bool { config.isEnabled = enabled }
                if config.isEnabled && !WHTSCSI.hasROM {
                    reply(text("The SCSI card's DSR ROM isn't in the ROMs folder"), true)
                    return
                }
                if let value = arguments["cru"] {
                    guard let base = cruBase(value), SettingsModel.tipiCRUChoices.contains(base) else {
                        reply(text("cru must be >1000 to >1F00"), true)
                        return
                    }
                    config.cruBase = base
                } else if config.isEnabled && !old.isEnabled {
                    config.cruBase = SettingsModel.freeSCSICRU(preferred: config.cruBase)
                }
                if let version = arguments["dsr"] as? String {
                    guard WHTSCSI.versions.contains(where: { $0.name == version }) else {
                        reply(text("dsr must be 1.5 or 1.6b"), true)
                        return
                    }
                    config.version = version
                }
                if let on = arguments["block_mode"] as? Bool { config.blockMode = on }
                if config.isEnabled, let conflict = SettingsModel.cruConflict(scsiCRU: config.cruBase) {
                    reply(text(conflict), true)
                    return
                }
                guard config != old else {
                    reply(text(scsiStateText()), false)
                    return
                }
                config.save()
                // The card is refitted when the reset happens: reply after it, with the new state
                TMS9900CPU.shared.resetSystem {
                    MemoryBus.shared.fitMemoryCards()
                    MCPServer.onMain { reply(text(scsiStateText()), false) }
                }
            case "insert", "eject":
                guard let id = arguments["id"] as? Int, (0..<WHTSCSI.deviceCount).contains(id) else {
                    reply(text("id must be 0 to 6"), true)
                    return
                }
                if action == "eject" {
                    MainActor.assumeIsolated { DiskDrivesModel.shared.ejectSCSI(id) }
                } else {
                    guard let url = serialURL(arguments["path"]) else {
                        reply(text("path is required"), true)
                        return
                    }
                    guard MainActor.assumeIsolated({ DiskDrivesModel.shared.insertSCSI(id, url: url, showErrors: false) }) else {
                        reply(text("Can't open \(url.path) as a SCSI device (or the sandbox has no access)"), true)
                        return
                    }
                }
                reply(text(scsiStateText()), false)
            case "new_image":
                guard let url = serialURL(arguments["path"]) else {
                    reply(text("path is required"), true)
                    return
                }
                let mb = arguments["size_mb"] as? Int ?? 32
                guard let size = DiskDrivesModel.ideImageSizes.first(where: { $0.name == "\(mb) MB" }) else {
                    reply(text("size_mb must be 16, 32, 64, 128 or 260"), true)
                    return
                }
                let name = arguments["name"] as? String ?? "SCSIDISK"
                if let problem = DiskDrivesModel.createIDEImage(url: url, sectors: size.sectors, volumeName: name) {
                    reply(text("Can't create \(url.path): \(problem)"), true)
                } else {
                    reply(text("Created \(url.path): \(size.name), volume \(name)"), false)
                }
            default:
                reply(text("action must be state, set, insert, eject or new_image"), true)
            }
        })
}

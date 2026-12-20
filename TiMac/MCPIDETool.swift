//
//  MCPIDETool.swift
//  TiMac
//
//  The MCP server's `ide` tool: the Nouspikel IDE card, its drives, SRAM and clock.
//

import Foundation

extension MCPTools {
    static func ideStateText() -> String {
        let ide = MemoryBus.shared.ide
        let config = NouspikelIDE.Configuration.saved
        guard ide.isEnabled else {
            return "IDE card: not fitted (saved: \(config.isEnabled ? "on" : "off"), CRU >\(String(format: "%04X", config.cruBase)), \(config.clockChip.name))"
        }
        return TMS9900CPU.shared.synchronized {
            var lines = ["IDE card: " + ide.statusText]
            let bits = (0..<8).map { (ide.latch >> UInt8($0)) & 1 == 1 ? "1" : "0" }.joined()
            lines.append("CRU bits 0-7: \(bits), page \(ide.page), INTA \(ide.isInterruptAsserted ? "asserted" : "clear")")
            for drive in ide.drives {
                let name = DiskDrivesModel.ideDriveNames[drive.index]
                guard let image = drive.image else {
                    lines.append("\(name): empty")
                    continue
                }
                lines.append(String(format: "%@: %@, %d sectors%@; status >%02X error >%02X count >%02X sector >%02X cyl >%02X%02X dh >%02X, last %@",
                                    name, drive.url?.lastPathComponent ?? "", image.sectorCount, image.isWritable ? "" : " (read-only)",
                                    Int(drive.status), Int(drive.error), Int(drive.sectorCount), Int(drive.sectorNumber),
                                    Int(drive.cylinderHigh), Int(drive.cylinderLow), Int(drive.deviceHead), drive.commandName))
            }
            for v in ide.volumes {
                lines.append("IDE\(v.number): \(DiskDrivesModel.ideDriveNames[v.drive]) partition \(v.partition), start \(v.start), \(v.count) sectors")
            }
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            lines.append("Clock \(ide.clockChip.name): \(formatter.string(from: ide.clockDate)); registers "
                         + ide.clockRegisters.prefix(16).map { String(format: "%02X", Int($0)) }.joined(separator: " "))
            return lines.joined(separator: "\n")
        }
    }

    static let ide = MCPTools(
        name: "ide",
        description: """
            The Nouspikel IDE card (devices IDE1-IDE8). action state (default): CRU bits, SRAM, drives and their \
            task files, the volumes, the clock. set: enabled, cru (">1000"-">1F00"), clock (rtc65271, bq4847, \
            bq4842, bq4852); a change resets the console without asking. master, slave: an image path (absolute \
            or in the automation folder; "" ejects). new_image: path, size_mb (16, 32, 64, 128 or 260), name: \
            a raw image holding an empty volume. clear_sram. import_sram: path (an SRAM image, up to 512K).
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "set", "new_image", "clear_sram", "import_sram"]],
                "enabled": ["type": "boolean"], "cru": ["type": "string"],
                "clock": ["type": "string", "enum": ["rtc65271", "bq4847", "bq4842", "bq4852"]],
                "master": ["type": "string"], "slave": ["type": "string"],
                "path": ["type": "string"], "size_mb": ["type": "integer"], "name": ["type": "string"],
            ],
        ],
        run: { arguments, reply in
            switch arguments["action"] as? String ?? "state" {
            case "state":
                reply(text(ideStateText()), false)
            case "set":
                var config = NouspikelIDE.Configuration.saved
                let old = config
                if let enabled = arguments["enabled"] as? Bool { config.isEnabled = enabled }
                if let value = arguments["cru"] {
                    guard let base = cruBase(value), SettingsModel.tipiCRUChoices.contains(base) else {
                        reply(text("cru must be >1000 to >1F00"), true)
                        return
                    }
                    config.cruBase = base
                } else if config.isEnabled && !old.isEnabled {
                    config.cruBase = SettingsModel.freeIDECRU(preferred: config.cruBase)
                }
                if let name = arguments["clock"] as? String {
                    let names = ["rtc65271": NouspikelIDE.ClockChip.rtc65271, "bq4847": .bq4847, "bq4842": .bq4842, "bq4852": .bq4852]
                    guard let chip = names[name] else {
                        reply(text("clock must be rtc65271, bq4847, bq4842 or bq4852"), true)
                        return
                    }
                    config.clockChip = chip
                }
                if config.isEnabled, let conflict = SettingsModel.cruConflict(ideCRU: config.cruBase) {
                    reply(text(conflict), true)
                    return
                }
                var problems: [String] = []
                for (index, key) in ["master", "slave"].enumerated() {
                    guard let path = arguments[key] as? String else { continue }
                    MainActor.assumeIsolated {
                        if path.isEmpty {
                            DiskDrivesModel.shared.ejectIDE(index)
                        } else if let url = serialURL(path), !DiskDrivesModel.shared.insertIDE(index, url: url, showErrors: false) {
                            problems.append("Can't open \(url.path) as an IDE drive (or the sandbox has no access)")
                        }
                    }
                }
                let answer = { reply(text((problems + [ideStateText()]).joined(separator: "\n")), !problems.isEmpty) }
                if (config != old) {
                    config.save()
                    // The card is refitted when the reset happens: reply after it, with the new state
                    TMS9900CPU.shared.resetSystem {
                        MemoryBus.shared.fitMemoryCards()
                        MCPServer.onMain(answer)
                    }
                } else {
                    answer()
                }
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
                let name = arguments["name"] as? String ?? "IDEDISK"
                if let problem = DiskDrivesModel.createIDEImage(url: url, sectors: size.sectors, volumeName: name) {
                    reply(text("Can't create \(url.path): \(problem)"), true)
                } else {
                    reply(text("Created \(url.path): \(size.name), volume \(name)"), false)
                }
            case "clear_sram":
                TMS9900CPU.shared.synchronized { MemoryBus.shared.ide.clear() }
                reply(text("SRAM cleared"), false)
            case "import_sram":
                guard let url = serialURL(arguments["path"]), let data = try? Data(contentsOf: url) else {
                    reply(text("path must name a readable file"), true)
                    return
                }
                TMS9900CPU.shared.synchronized { MemoryBus.shared.ide.load(data.prefix(NouspikelIDE.sramSize)) }
                reply(text("Imported \(min(data.count, NouspikelIDE.sramSize)) bytes"), false)
            default:
                reply(text("action must be state, set, new_image, clear_sram or import_sram"), true)
            }
        })
}

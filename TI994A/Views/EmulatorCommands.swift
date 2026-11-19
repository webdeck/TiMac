//
//  EmulatorCommands.swift
//  TI994A
//
//  Created by Mike Riccio on 7/25/24.
//

import SwiftUI

struct EmulatorCommands: Commands {
    private let model = AppModel.shared.cpuViewModel
    private let cartridge = CartridgeModel.shared

    private let windowScale = EmulatorWindowScale.shared

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            ForEach(EmulatorWindowScale.scales, id: \.self) { scale in
                Toggle("Screen Size \(scale)×", isOn: Binding(
                    get: { windowScale.scale == scale },
                    set: { if $0 { windowScale.setScale(scale) } }
                ))
                .keyboardShortcut(KeyEquivalent(Character("\(scale)")), modifiers: [.command, .option])
                .disabled(!windowScale.fits(scale))
            }
            Divider()
        }
        CommandMenu("Emulator") {
            Button(model.isRunning ? "Pause" : "Resume") {
                if (model.isRunning) {
                    model.pause()
                } else {
                    model.resume()
                }
            }
            .keyboardShortcut("p")

            Button("Step") {
                model.step()
            }
            .keyboardShortcut("s")
            .disabled(model.isRunning)

            Divider()

            Button("Reset Console") {
                if (confirmReset("Reset the console?", detail: "The running program will be lost")) {
                    cartridge.resetConsole()
                }
            }
            .keyboardShortcut("r")

            Button("Reset FinalGROM99") {
                if (confirmReset("Reset the FinalGROM99?", detail: "This will reset the console and return to the FinalGROM99 menu")) {
                    cartridge.resetFinalGROM99()
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(!cartridge.isFinalGROM99Inserted)

            Divider()

            Button("Open Cartridge…") {
                cartridge.openCartridge()
            }
            .keyboardShortcut("o")
        }
    }

    /// Asks before a menu reset, since a stray ⌘R would otherwise throw away the running program.
    private func confirmReset(_ message: String, detail: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        return (alert.runModal() == .alertFirstButtonReturn)
    }
}

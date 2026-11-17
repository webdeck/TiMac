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

    var body: some Commands {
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
                cartridge.resetConsole()
            }
            .keyboardShortcut("r")

            Button("Reset FinalGROM99") {
                cartridge.resetFinalGROM99()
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
}

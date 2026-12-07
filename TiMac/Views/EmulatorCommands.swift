//
//  EmulatorCommands.swift
//  TiMac
//
//  Created by Mike Riccio on 7/25/24.
//

import SwiftUI

struct EmulatorCommands: Commands {
    private let model = AppModel.shared.cpuViewModel
    private let cartridge = CartridgeModel.shared

    private let windowScale = EmulatorWindowScale.shared
    private let paster = TextPaster.shared
    @AppStorage(SettingsModel.cpuTurboMode) private var cpuTurboMode = false

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()
            if (paster.isPasting) {
                Button("Stop Pasting") {
                    paster.stop()
                }
                .keyboardShortcut(".")
            } else {
                // ⌘V also pastes into the TI while the emulator window is key
                Button("Paste to TI Keyboard") {
                    paster.pasteClipboard()
                }
                .keyboardShortcut("v", modifiers: [.command, .option, .shift])
                .disabled(!model.isRunning)
            }
        }
        CommandGroup(before: .toolbar) {
            ForEach(EmulatorWindowScale.scales, id: \.self) { scale in
                Toggle("Screen Size \(scale)×", isOn: Binding(
                    get: { windowScale.scale == scale },
                    set: { if $0 { windowScale.setScale(scale) } }
                ))
                .keyboardShortcut(KeyEquivalent(Character("\(scale)")), modifiers: [.command, .option])
                .disabled(!windowScale.fits(scale))
            }
            Button(windowScale.isFullScreen ? "Exit Full Screen" : "Enter Full Screen") {
                windowScale.toggleFullScreen()
            }
            .keyboardShortcut("f", modifiers: [.command, .control])
            .disabled(!windowScale.hasWindow)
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

            Button("Step Over") {
                model.stepOver()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(model.isRunning || !model.canStepOver)

            Toggle("Turbo Mode", isOn: Binding(
                get: { cpuTurboMode },
                set: { cpuTurboMode = $0; SettingsModel.setCPUTurboMode($0) }
            ))

            Divider()

            Button("Reset Console") {
                if (cartridge.confirmReset("Reset the console?", detail: "The running program will be lost")) {
                    cartridge.resetConsole()
                }
            }
            .keyboardShortcut("r")

            Button("Load Interrupt") {
                if (cartridge.confirmReset("Issue a LOAD interrupt?", detail: "The CPU jumps through the vector at >FFFC", button: "Load")) {
                    model.loadInterrupt()
                }
            }

            Divider()

            Button("Save State…") {
                EmulatorStateModel.shared.saveWithPanel()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(model.isRunning)

            Button("Restore State…") {
                EmulatorStateModel.shared.restoreWithPanel()
            }
            .keyboardShortcut("o", modifiers: [.command, .option])
            .disabled(model.isRunning)

            Divider()

            Button("Open Cartridge…") {
                cartridge.openCartridge()
            }
            .keyboardShortcut("o")

            Button("Remove Cartridge") {
                if (cartridge.confirmReset("Remove the cartridge?", detail: "This will reset the console", button: "Remove")) {
                    cartridge.removeCartridge()
                }
            }
            .disabled(cartridge.loadedModuleName == nil)

            Button("Insert FinalGROM99") {
                cartridge.insertFinalGROM99()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(cartridge.isFinalGROM99Inserted)

            Button("Reset FinalGROM99") {
                if (cartridge.confirmReset(CartridgeModel.resetFinalGROM99Message, detail: CartridgeModel.resetFinalGROM99Detail)) {
                    cartridge.resetFinalGROM99()
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(!cartridge.isFinalGROM99Inserted)

            Button("Insert StrangeCart") {
                cartridge.insertStrangeCart()
            }
            .disabled(cartridge.isStrangeCartInserted)
        }
    }
}

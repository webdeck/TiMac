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
    private let objectFiles = ObjectFileModel.shared

    private let windowScale = EmulatorWindowScale.shared
    private let paster = TextPaster.shared
    private let recorder = MovieRecorder.shared
    @AppStorage(SettingsModel.cpuSpeed) private var cpuSpeed = SettingsModel.getCPUSpeed()
    @AppStorage(SettingsModel.pauseWhenInactive) private var pauseWhenInactive = false
    @AppStorage(ScreenSpeaker.speaksChangesKey) private var speaksScreenChanges = false
    @AppStorage(DisplayFilterSettings.filterKey) private var displayFilter = DisplayFilter.sharp
    @AppStorage(DisplayFilterSettings.scanlinesKey) private var scanlines = false
    @AppStorage(ConsoleModel.defaultsKey) private var consoleModel = ConsoleModel.defaultModel
    @AppStorage(GRAMKracker.enabledKey) private var gramKrackerEnabled = false

    /// The Geneve has no cartridge port, and E/A programs need the TI's console
    private var isGeneve: Bool { consoleModel.hasTMS9995 && consoleModel.isAvailable }

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Screen Text") {
                ScreenCapture.copyText()
            }
            .keyboardShortcut("c", modifiers: [.command, .control])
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
            Divider()
            Button("Speak Screen") {
                ScreenSpeaker.shared.speakScreen()
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            Button("Stop Speaking") {
                ScreenSpeaker.shared.stop()
            }
            .keyboardShortcut("s", modifiers: [.command, .control, .shift])
            Toggle("Speak Screen Changes", isOn: $speaksScreenChanges)
                .onChange(of: speaksScreenChanges) { ScreenSpeaker.shared.update() }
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
            Menu("Display Filter") {
                ForEach(DisplayFilter.allCases, id: \.self) { filter in
                    Toggle(filter.title, isOn: Binding(get: { displayFilter == filter }, set: { if $0 { displayFilter = filter } }))
                }
            }
            Toggle("Scanlines", isOn: $scanlines)
            Divider()
            Button("Save Screenshot…") {
                ScreenCapture.saveWithPanel()
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            Button("Attach Screenshot to Library Item") { LibraryModel.shared.attachScreenshot() }
                .keyboardShortcut("p", modifiers: [.command, .control])
                .disabled(LibraryModel.shared.runningItem == nil)
            Button(recorder.isRecording ? "Stop Recording" : "Record Movie…") {
                if (recorder.isRecording) { recorder.stop() } else { recorder.startWithPanel() }
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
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

            Button("Step Back") {
                model.stepBack()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(!model.canStepBack)

            Picker("Speed", selection: Binding(
                get: { cpuSpeed },
                set: { cpuSpeed = $0; SettingsModel.setCPUSpeed($0) }
            )) {
                ForEach(CPUSpeed.allCases) { Text($0.title).tag($0) }
            }

            Toggle("Pause When Inactive", isOn: $pauseWhenInactive)

            Divider()

            Button("Reset Console") {
                if (cartridge.confirmReset("Reset the console?", detail: "The running program will be lost")) {
                    cartridge.resetConsole()
                }
            }
            .keyboardShortcut("r")

            Button("Reset with Scrambled RAM") {
                if (cartridge.confirmReset("Reset the console and scramble its RAM?", detail: "Memory is filled with random bytes, except RAM kept in a file")) {
                    TMS9900CPU.shared.resetSystem(scramblingRAM: true)
                }
            }

            Button("Load Interrupt") {
                if (cartridge.confirmReset("Issue a LOAD interrupt?", detail: "The CPU jumps through the vector at >FFFC", button: "Load")) {
                    model.loadInterrupt()
                }
            }

            Divider()

            Button("Load E/A Program…") {
                ObjectFileModel.shared.openWithPanel()
            }
            .disabled(isGeneve)

            RecentFilesMenu(title: "Load Recent E/A Program", kind: .program) { url in
                ObjectFileModel.shared.open([url])
            }
            .disabled(isGeneve)

            Button("Load Symbols…") {
                objectFiles.loadSymbolsWithPanel()
            }

            Button("Remove Symbols") {
                objectFiles.removeSymbols()
            }
            .disabled(!objectFiles.hasSymbols)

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

            RecentFilesMenu(title: "Restore Recent State", kind: .state, isEnabled: !model.isRunning) { url in
                EmulatorStateModel.shared.restore(from: url, confirm: true)
            }
        }
        CommandMenu("Cartridges") {
            Group {
            Button("Open Cartridge…") {
                cartridge.openCartridge()
            }
            .keyboardShortcut("o")

            RecentFilesMenu(title: "Open Recent", kind: .cartridge) { url in
                cartridge.openCartridgeFile(url, confirm: true)
            }

            Button("Remove Cartridge") {
                if (cartridge.confirmReset("Remove the cartridge?", detail: "This will reset the console", button: "Remove")) {
                    cartridge.removeCartridge()
                }
            }
            .disabled(cartridge.loadedModuleName == nil)

            Divider()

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

            Button("Choose FinalGROM99 Folder…") {
                cartridge.chooseFinalGROM99Folder()
            }

            Divider()

            Button("Insert StrangeCart") {
                cartridge.insertStrangeCartWithoutFlash()
            }

            Button("Insert StrangeCart with Flash Image…") {
                cartridge.insertStrangeCartChoosingFlash()
            }

            RecentFilesMenu(title: "Insert Recent StrangeCart", kind: .strangeCartFlash) { url in
                cartridge.insertStrangeCart(flash: url)
            }

            Picker("StrangeCart Image", selection: Binding(get: { cartridge.strangeCartSelection }, set: { index in
                cartridge.confirmSelectStrangeCartImage(index)
            })) {
                let images = cartridge.strangeCartBoard?.images ?? []
                ForEach(images.indices, id: \.self) { index in
                    Text("\(index) \(images[index].name)\(images[index].isBuiltIn ? " (firmware)" : "")").tag(index)
                }
            }
            .disabled(cartridge.strangeCartBoard == nil)

            Button("Choose StrangeCart SCD1 Folder…") {
                cartridge.chooseStrangeCartSCD1Folder()
            }

            Divider()

            Button(gramKrackerEnabled ? "Disable GRAM Kracker" : "Enable GRAM Kracker") {
                cartridge.setGRAMKrackerEnabled(!gramKrackerEnabled)
            }

            if (gramKrackerEnabled) {
                ForEach(GRAMKracker.Switch.allCases) { sw in
                    GRAMKrackerSwitchMenu(sw: sw)
                }

                Button("Clear GRAM…") {
                    cartridge.clearGRAM()
                }

                Button("Save GRAM…") {
                    cartridge.saveGRAM()
                }

                Button("Restore GRAM…") {
                    cartridge.restoreGRAMWithPanel()
                }

                RecentFilesMenu(title: "Restore Recent GRAM", kind: .gram) { url in
                    cartridge.restoreGRAM(from: url)
                }
            }
            }
            .disabled(isGeneve)
        }
    }
}


/// A GRAM Kracker front switch as a submenu of its positions. Applies at once, as the real switches do.
struct GRAMKrackerSwitchMenu: View {
    let sw: GRAMKracker.Switch
    @AppStorage private var value: Int

    init(sw: GRAMKracker.Switch) {
        self.sw = sw
        _value = AppStorage(wrappedValue: sw.defaultValue, sw.key)
    }

    var body: some View {
        Picker(sw.title, selection: Binding(get: { value }, set: { newValue in
            CartridgeModel.shared.setGRAMKrackerSwitch(sw, to: newValue)
        })) {
            ForEach(sw.options, id: \.0) { Text($0.1).tag($0.0) }
        }
        .disabled(sw == .loader && !GRAMKracker.shared.hasLoader)
    }
}

//
//  SettingsView.swift
//  TiMac
//
//  Created by Mike Riccio on 7/24/24.
//

import SwiftUI

struct SettingsView: View {
    /// The tabs' names, also their tags; MCP `open_window` sets the selection through the same key
    static let tabKey = "SettingsTab"
    static var tabs: [String] {
        ["Emulator", "Keyboard", "Joysticks", "Video", "Memory", "Disks", "TIPI", "Cartridges", "Updates", "ROMs"] + (SettingsModel.isDebugEnabled ? ["Debugging"] : [])
    }
    @AppStorage(tabKey) private var tab = "Emulator"
    @AppStorage(ConsoleModel.defaultsKey) private var consoleModel = ConsoleModel.defaultModel

    var body: some View {
        TabView(selection: $tab) {
            EmulatorSettingsView()
                .settingsPage()
                .tabItem {
                    Image(consoleModel == .ti99_4 ? "TabConsole4" : "TabConsole4A")  // line drawings of the console
                    Text("Emulator")
                }
                .tag("Emulator")
            KeyboardSettingsView()
                .settingsPage()
                .tabItem {
                    Image(systemName: "keyboard")
                    Text("Keyboard")
                }
                .tag("Keyboard")
            JoystickSettingsView()
                .settingsPage()
                .tabItem {
                    Image("TabJoysticks")  // a line drawing of the TI's joysticks
                    Text("Joysticks")
                }
                .tag("Joysticks")
            VideoSettingsView()
                .settingsPage()
                .tabItem {
                    Image(systemName: "tv")
                    Text("Video")
                }
                .tag("Video")
            MemoryExpansionSettingsView()
                .settingsPage()
                .tabItem {
                    Image("TabMemoryExp")  // a line drawing of a 16-pin DRAM chip
                    Text("Memory")
                }
                .tag("Memory")
            DiskSettingsView()
                .settingsPage()
                .tabItem {
                    Image(systemName: "internaldrive")
                    Text("Disks")
                }
                .tag("Disks")
            TIPISettingsView()
                .settingsPage()
                .tabItem {
                    Image(systemName: "externaldrive.connected.to.line.below")
                    Text("TIPI")
                }
                .tag("TIPI")
            CartridgesSettingsView()
                .settingsPage()
                .tabItem {
                    Image("TabCartridges")  // a line drawing of a TI cartridge
                    Text("Cartridges")
                }
                .tag("Cartridges")
            UpdatesSettingsView()
                .settingsPage()
                .tabItem {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text("Updates")
                }
                .tag("Updates")
            BIOSSettingsView()
                .settingsPage()
                .tabItem {
                    Image(systemName: "memorychip")
                    Text("ROMs")
                }
                .tag("ROMs")
            if SettingsModel.isDebugEnabled {
                DebugSettingsView()
                    .settingsPage()
                    .tabItem {
                        Image(systemName: "ant.circle")
                        Text("Debugging")
                    }
                    .tag("Debugging")
            }
        }
        .onAppear {
            // Tabs' earlier names
            let renamed = ["BIOS": "ROMs", "Memory Exp": "Memory", "FinalGROM99": "Cartridges", "StrangeCart": "Cartridges", "GRAM Kracker": "Cartridges"]
            renamed[tab].map { tab = $0 }
        }
        // Wide enough for every tab in the toolbar: the overflow menu shows hidden tabs disabled
        .frame(width: SettingsModel.isDebugEnabled ? 830 : 750)
        .frame(minHeight: 300, idealHeight: 690, maxHeight: .infinity)
        .padding(EdgeInsets(top: 20, leading: 15, bottom: 20, trailing: 15))
        .background(ResizableWindow())
    }
}

/// SwiftUI's Settings window can't be resized, whatever its content allows
private struct ResizableWindow: NSViewRepresentable {
    final class View: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.styleMask.insert(.resizable)
        }
    }

    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ view: View, context: Context) { }
}

private extension View {
    /// A tab's content at the top left, with a scroll bar when the window is too short for it
    func settingsPage() -> some View {
        ScrollView {
            frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.trailing, 12)     // clear of the scroll bar
        }
    }
}


/// The cartridge devices: the FinalGROM 99, the StrangeCart and the GRAM Kracker
struct CartridgesSettingsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NotOnGeneveCaption(what: "It has no cartridge port.",
                               sgcpu: "It has no cartridge port, and its HSGPL is always fitted.",
                               ti998: "Insert cartridges from the Cartridges menu; what's here is for the TI-99/4A.")
            Group {
                Text("FinalGROM99").font(.headline)
                FinalGROM99SettingsView()
                Divider()
                Text("StrangeCart").font(.headline)
                StrangeCartSettingsView()
                Divider()
                Text("GRAM Kracker").font(.headline)
                GRAMKrackerSettingsView()
                Divider()
                Text("PGRAM and HSGPL Cards").font(.headline)
                GROMCardsSettingsView()
            }
            .notOnGeneve(norSGCPU: true)
        }
    }
}


/// Disables what a TI-99 has and the Geneve 9640 and TI-99/8 don't, while one is the machine, and the same for the SGCPU
private struct NotOnGeneve: ViewModifier {
    let norSGCPU: Bool
    @AppStorage(ConsoleModel.defaultsKey) private var consoleModel = ConsoleModel.defaultModel

    func body(content: Content) -> some View {
        content.disabled((consoleModel.hasTMS9995 || norSGCPU && consoleModel.isSGCPU) && consoleModel.isAvailable)
    }
}

extension View {
    func notOnGeneve(norSGCPU: Bool = false) -> some View { modifier(NotOnGeneve(norSGCPU: norSGCPU)) }
}

/// Says that a peripheral isn't fitted because of the chosen system
private struct NotFittedLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct NotOnGeneveCaption: View {
    let what: String
    /// The same for the SGCPU, when it has none either
    var sgcpu: String? = nil
    /// And the TI-99/8
    var ti998: String
    @AppStorage(ConsoleModel.defaultsKey) private var consoleModel = ConsoleModel.defaultModel

    var body: some View {
        if (consoleModel.isGeneve && consoleModel.isAvailable) {
            NotFittedLabel("Not used by the Geneve 9640. \(what)")
        } else if (consoleModel.isTI998 && consoleModel.isAvailable) {
            NotFittedLabel("Not used by the TI-99/8. \(ti998)")
        } else if let sgcpu, consoleModel.isSGCPU && consoleModel.isAvailable {
            NotFittedLabel("Not used by the SGCPU. \(sgcpu)")
        }
    }
}


struct EmulatorSettingsView: View {
    @AppStorage(SettingsModel.speechEnabled) var speechEnabled = true
    @AppStorage(SettingsModel.cassetteAudioEnabled) var cassetteAudioEnabled = true
    @AppStorage(TMS9900CPU.singleStepBoardKey) var singleStepBoard = false
    @AppStorage(DebugOpcodes.enabledKey) var debugOpcodes = false
    @AppStorage(SettingsModel.masterVolume) var masterVolume = 1.0
    @AppStorage(SettingsModel.appearance) var appearance = SettingsModel.Appearance.auto
    @AppStorage(ConsoleModel.defaultsKey) var consoleModel = ConsoleModel.defaultModel
    @AppStorage(GeneveBoard.bootROMKey) private var geneveBootROM = GeneveBoard.BootROM.defaultVersion
    @AppStorage(GeneveBoard.turboKey) private var genModTurbo = true
    @AppStorage(GeneveBoard.tiModeKey) private var genModTIMode = true
    @AppStorage(AppModel.explorerUpdatesPerSecondKey) var explorerUpdatesPerSecond = 20
    @AppStorage(PCodeCard.enabledKey) private var pcodeCardEnabled = false
    @AppStorage(RS232Card.enabledKeys[0]) private var rs232Card1Enabled = false
    @AppStorage(RS232Card.enabledKeys[1]) private var rs232Card2Enabled = false
    @AppStorage(RS232Card.makeKey) private var rs232Make = RS232Card.Make.ti.rawValue
    @AppStorage(ThermalPrinter.enabledKey) private var thermalPrinterEnabled = false
    @AppStorage(HostDevicesCard.enabledKey) private var hostDevicesEnabled = false
    @AppStorage(SIDMaster99.enabledKey) private var sidMasterEnabled = false
    @AppStorage(FORTi.enabledKey) private var fortiEnabled = false
    @AppStorage(SIDMaster99.chipKey) private var sidMasterChip = SIDMaster99.Chip.mos6581.rawValue
    @AppStorage(Grommy2.enabledKey) var grommy2Enabled = false
    @AppStorage(Grommy2.versionKey) var grommy2Version = Grommy2.Version.v0_7_91.rawValue
    @AppStorage(Grommy2.addressWiresKey) var grommy2AddressWires = false
    @AppStorage(Grommy2.bank1SwitchKey) var grommy2Bank1Switch = false
    @AppStorage(Grommy2.failsafeSwitchKey) var grommy2FailsafeSwitch = false
    @State private var isDraggingVolume = false
    @State private var grommy2Status = ""

    /// A new console resets it, so it's asked first; on Cancel the picker stays put.
    /// The alert runs after the click is handled, not inside the binding's setter.
    private var consoleSelection: Binding<ConsoleModel> {
        Binding(get: { consoleModel }, set: { newValue in
            guard newValue != consoleModel else { return }
            DispatchQueue.main.async {
                if let conflict = SettingsModel.cruConflict(console: newValue.isAvailable ? newValue : .ti99_4a), newValue.hasEVPC {
                    CartridgeModel.showError("CRU address conflict", conflict)
                    return
                }
                guard SettingsModel.confirmResettingChange("Change the console to the \(newValue.title)?") else { return }
                consoleModel = newValue
                SettingsModel.setConsoleModel(newValue)
            }
        })
    }

    /// The Geneve's boot ROM; changing it resets the machine, so it's asked first.
    private var geneveBootROMSelection: Binding<GeneveBoard.BootROM> {
        Binding(get: { GeneveBoard.BootROM.saved(for: consoleModel) }, set: { newValue in
            guard newValue != GeneveBoard.BootROM.saved(for: consoleModel) else { return }
            DispatchQueue.main.async {
                guard SettingsModel.confirmResettingChange("Change the Geneve's boot ROM to \(newValue.rawValue)?") else { return }
                geneveBootROM = newValue
                TMS9900CPU.shared.resetSystem { MemoryBus.shared.geneve?.applySettings() }
            }
        })
    }

    private var genModTurboSelection: Binding<Bool> {
        Binding(get: { genModTurbo }, set: { newValue in
            genModTurbo = newValue
            TMS9900CPU.shared.synchronized { MemoryBus.shared.geneve?.setTurbo(newValue) }
        })
    }

    /// The real switch resets the machine too.
    private var genModTIModeSelection: Binding<Bool> {
        Binding(get: { genModTIMode }, set: { newValue in
            DispatchQueue.main.async {
                guard SettingsModel.confirmResettingChange("Turn the GenMod's TI mode \(newValue ? "on" : "off")?") else { return }
                genModTIMode = newValue
                TMS9900CPU.shared.resetSystem { MemoryBus.shared.geneve?.applySettings() }
            }
        })
    }

    /// Which consoles lack their ROMs.
    private var consoleCaption: String {
        var lines: [String] = []
        if (!consoleModel.isAvailable) {
            lines.append("\(consoleModel.title) ROMs not found, so the TI-99/4A is running.")
        }
        for model in ConsoleModel.allCases where !model.isAvailable {
            lines.append("\(model.title) needs \(model.missingZipNames.joined(separator: " and ")) in the BIOS folder.")
        }
        return lines.joined(separator: "\n")
    }

    /// Off, or fitted with a firmware version. Fitting or removing the board resets the console, so it's
    /// asked first; changing the version only changes the version query's reply.
    private var grommy2Selection: Binding<String> {
        Binding(get: { grommy2Enabled ? grommy2Version : "" }, set: { newValue in
            let enable = !newValue.isEmpty
            if enable { grommy2Version = newValue }
            guard enable != grommy2Enabled else { return }
            DispatchQueue.main.async {
                guard SettingsModel.confirmResettingChange(enable ? "Install the Grommy2 in place of the system GROMs?"
                                                                  : "Remove the Grommy2?") else { return }
                grommy2Enabled = enable
                TMS9900CPU.shared.resetSystem {
                    Grommy2.shared.setEnabled(enable)
                }
                refreshGrommy2Status()
            }
        })
    }

    private func refreshGrommy2Status() {
        grommy2Status = TMS9900CPU.shared.synchronized { Grommy2.shared.statusText }
    }

    @ViewBuilder private var grommy2Group: some View {
        Picker("Grommy2:", selection: grommy2Selection) {
            Text("Off").tag("")
            ForEach(Grommy2.Version.allCases) { Text("On (Firmware \($0.rawValue))").tag($0.rawValue) }
        }
        .automationPickerStyle()
        .fixedSize()
        .help("Replaces the console's system GROMs")
        if grommy2Enabled {
            HStack {
                Toggle("A12/A13 wires", isOn: $grommy2AddressWires)
                    .onChange(of: grommy2AddressWires) { _, newValue in
                        TMS9900CPU.shared.synchronized { Grommy2.shared.hasAddressWires = newValue }
                        refreshGrommy2Status()
                    }
                    .help("Banking mode 0 picks the bank from the GROM base (TePhOS uses it for the Review Module Library).")
                Toggle("/BANK1", isOn: $grommy2Bank1Switch)
                    .help("Low at power-up: boot from bank 1.")
                Toggle("/FAILSAFE", isOn: $grommy2FailsafeSwitch)
                    .help("Low at power-up: boot the failsafe GROM.")
            }
            HStack {
                Button("Power Cycle Grommy2") {
                    guard SettingsModel.confirmResettingChange("Power cycle the Grommy2? Its switches are read again.") else { return }
                    TMS9900CPU.shared.resetSystem { Grommy2.shared.powerUp() }
                    refreshGrommy2Status()
                }
                Button("Restore Stock GROMs to Bank 0") {
                    guard SettingsModel.confirmResettingChange("Replace flash bank 0 and the failsafe GROM with the console's GROMs?") else { return }
                    // The running program may be reading bank 0, so restore inside a reset
                    TMS9900CPU.shared.resetSystem { Grommy2.shared.restoreStockGROMs() }
                    refreshGrommy2Status()
                }
                .help("Copies the console's GROMs into flash bank 0 and the failsafe GROM.")
            }
            Text(grommy2Status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .onAppear { refreshGrommy2Status() }
                .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in refreshGrommy2Status() }
        }
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                Picker("Console:", selection: consoleSelection) {
                    ForEach(ConsoleModel.allCases) { model in
                        Text(model.title).tag(model)
                            .selectionDisabled(!model.isAvailable)
                    }
                }
                .automationPickerStyle()
                .fixedSize()
                if (!consoleCaption.isEmpty) {
                    Text(consoleCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if (consoleModel.hasEVPC && consoleModel.isAvailable) { EVPCSettingsView() }

                if (consoleModel.isGeneve) {
                    Picker("Boot ROM:", selection: geneveBootROMSelection) {
                        ForEach(GeneveBoard.BootROM.versions(for: consoleModel)) { Text($0.rawValue).tag($0) }
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    .help("The Geneve's boot EPROM (0.98 is the usual one), or the flash memory that replaces it and can hold MDOS")

                    if (consoleModel == .genmod) {
                        HStack(spacing: 16) {
                            Toggle("Turbo", isOn: genModTurboSelection)
                                .help("Runs the MEMEX card's memory without wait states")
                            Toggle("TI mode", isOn: genModTIModeSelection)
                                .help("Uses the Geneve's own 512K for the first 512K, which GPL needs; off, the MEMEX has it")
                        }
                    }

                    if (geneveBootROM.pfm != nil) {
                        HStack {
                            Text("A new PFM holds boot ROM 2.00. Program it with MDOS's PFM tools.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Erase PFM…") {
                                guard SettingsModel.confirmResettingChange("Erase the \(geneveBootROM.rawValue) and put boot ROM 2.00 back in it?") else { return }
                                TMS9900CPU.shared.resetSystem { MemoryBus.shared.geneve?.erasePFM() }
                            }
                            .help("Makes the flash memory as new, for when the Geneve no longer starts from it")
                        }
                    }
                }

                grommy2Group
                    .notOnGeneve(norSGCPU: true)
                NotOnGeneveCaption(what: "The Grommy2 replaces the GROMs inside a TI console.",
                                   sgcpu: "The Grommy2 replaces the GROMs inside a TI console.",
                                   ti998: "The Grommy2 replaces the GROMs inside a TI-99/4A.")

                HStack(spacing: 16) {
                    Toggle("RS232/PIO card 1 (>1300)", isOn: Binding(get: { rs232Card1Enabled && RS232Card.hasROM },
                                                                     set: { SettingsModel.switchRS232Card(0, $0) }))
                    Toggle("RS232/PIO card 2 (>1500)", isOn: Binding(get: { rs232Card2Enabled && RS232Card.hasROM },
                                                                     set: { SettingsModel.switchRS232Card(1, $0) }))
                }
                .disabled(!RS232Card.hasROM)
                .help("RS232/PIO interface cards: card 1 has RS232/1, RS232/2 and PIO/1; card 2 has RS232/3, RS232/4 and PIO/2")
                Picker("RS232/PIO card type:", selection: Binding(get: { _ = rs232Make; return SettingsModel.getRS232Make() },
                                                                  set: { SettingsModel.switchRS232Make($0) })) {
                    ForEach(RS232Card.Make.allCases) {
                        Text($0.name).tag($0)
                            .selectionDisabled($0 != .ti && $0.dsr == nil)
                    }
                }
                .automationPickerStyle()
                .fixedSize()
                .help("Both cards' make. CorComp's and Myarc's have the same ports, but their parallel ports are wired differently. Myarc's adds the name P for RS232/1, 19200 baud and the PIO options .HS and .IB")
                Text(RS232Card.hasROM ? "Connect their ports to files, pipes, serial devices, TCP or a printer in Window > Serial Explorer.\(RS232Card.Make.allCases.allSatisfy { $0 == .ti || $0.dsr != nil } ? "" : " The CorComp and Myarc cards need their DSRs (4K files) in the ROMs folder.")"
                                      : "The RS232/PIO card needs \(BIOSStore.ROMSet.rs232.zipName) in the ROMs folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Thermal Printer (>1800)", isOn: Binding(get: { thermalPrinterEnabled && ThermalPrinter.hasROM },
                                                                set: { SettingsModel.switchThermalPrinter($0) }))
                    .notOnGeneve(norSGCPU: true)
                    .disabled(!ThermalPrinter.hasROM)
                    .help("The TI Thermal Printer (PHP1900), a sidecar: LIST \"TP\", OPEN #1:\"TP\"")
                NotOnGeneveCaption(what: "The Thermal Printer plugs into the side of a TI console.",
                                   sgcpu: "The Thermal Printer plugs into the side of a TI console.",
                                   ti998: "The Thermal Printer plugs into the side of a TI-99/4A.")
                Text(ThermalPrinter.hasROM ? "See the paper, feed it (or hold End) and choose where jobs go in Window > Thermal Printer."
                                           : "The Thermal Printer needs \(BIOSStore.ROMSet.thermal.zipName) in the ROMs folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Clipboard and clock devices (CLIP, CLOCK)", isOn: Binding(get: { hostDevicesEnabled },
                                                                                  set: { SettingsModel.switchHostDevices($0) }))
                    .help("OPEN #1:\"CLIP\" reads and writes the Mac clipboard, LIST \"CLIP\" copies a program to it, and OPEN #1:\"CLOCK\" reads the date and time")
                Text("While this is on, any TI program can read and replace the Mac clipboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("P-Code card", isOn: Binding(get: { pcodeCardEnabled && PCodeCard.hasROMs },
                                                    set: { SettingsModel.switchPCodeCard($0) }))
                    .disabled(!PCodeCard.hasROMs)
                    .help("The UCSD p-System, at CRU >1F00")
                    .notOnGeneve()
                NotOnGeneveCaption(what: "The P-Code card works only with a TI console.",
                                   ti998: "The P-Code card works only with a TI-99/4A.")
                Text(PCodeCard.hasROMs ? "Starts the UCSD p-System at power-up. It needs 32K memory expansion and a disk controller. With a TIPI below >1100, it finds no disks: move the TIPI to >1200 or above, or turn it off."
                                       : "The P-Code card needs \(BIOSStore.ROMSet.pcode.zipName) in the ROMs folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Single-step debugger board", isOn: $singleStepBoard)
                    .onChange(of: singleStepBoard) { oldValue, newValue in
                        TMS9900CPU.shared.singleStepBoard = newValue
                    }
                    .help("Single-step hardware for the Editor/Assembler's DEBUG program: its S command then runs one instruction and returns to DEBUG, even in the console ROM, while E still runs freely. DEBUG turns the board on for each step through CRU >13C0, and the board sends LOAD after one instruction.")
                    .notOnGeneve()
                NotOnGeneveCaption(what: "The debugger board works only with a TI console.",
                                   ti998: "The debugger board works only with a TI-99/4A.")

                Toggle("Classic99 debug opcodes", isOn: $debugOpcodes)
                    .onChange(of: debugOpcodes) { _, newValue in
                        DebugOpcodes.shared.isOn = newValue
                    }
                    .help("Opcodes >0110 to >0114 and >0120 to >012F change the speed, stop as a breakpoint does, quit TiMac, or print a register to the CPU Explorer's Debug Log. A real TMS9900 ignores them.")

                Divider()
                    .padding(.vertical, 6)

                HStack {
                    Text("Volume:")
                    Image(systemName: "speaker.fill")
                    Slider(value: $masterVolume, in: 0.0...1.0) { isEditing in
                        isDraggingVolume = isEditing
                        if (!isEditing) {
                            // Beep once when the drag ends rather than on every step
                            SettingsModel.playVolumePreview()
                        }
                    }
                    .frame(width: 200)
                    .onChange(of: masterVolume) { oldValue, newValue in
                        SettingsModel.setMasterVolume(newValue)
                        if (!isDraggingVolume) {
                            // Clicks on the track and keyboard changes have no drag end
                            SettingsModel.playVolumePreview()
                        }
                    }
                    Image(systemName: "speaker.wave.3.fill")
                }

                Toggle("Enable Speech Synthesizer", isOn: $speechEnabled)
                    .onChange(of: speechEnabled) { oldValue, newValue in
                        SettingsModel.setSpeechEnabled(newValue)
                    }
                    .disabled(!TMS5220Speech.shared.isROMLoaded)
                if (!TMS5220Speech.shared.isROMLoaded) {
                    Text("No speech ROMs (ti99_speech.zip) in the BIOS folder")
                        .foregroundColor(.gray)
                }

                HStack {
                    Toggle("SID Master 99", isOn: $sidMasterEnabled)
                        .onChange(of: sidMasterEnabled) { _, newValue in
                            SIDMaster99.shared.setEnabled(newValue)
                        }
                        .help("A MOS SID sound chip, written at >5800->5FFF")
                    Picker("", selection: $sidMasterChip) {
                        ForEach(SIDMaster99.Chip.allCases) { chip in
                            Text(chip.title).tag(chip.rawValue)
                        }
                    }
                    .automationPickerStyle()
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!sidMasterEnabled)
                    .onChange(of: sidMasterChip) { _, newValue in
                        SIDMaster99.shared.setChip(SIDMaster99.Chip(rawValue: newValue) ?? .mos6581)
                    }
                    .help("The SID chip fitted: the 6581's filter is darker and varies; the 8580's is cleaner")
                }
                Text("A SID sound chip card. It has no DSR: programs write its registers at >5800->5FFF. Any CRU access at >1000 or above (a disk or other card) deselects it and resets the SID until the next one below >1000.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("FORTi Sound Card", isOn: $fortiEnabled)
                    .onChange(of: fortiEnabled) { _, newValue in
                        FORTi.shared.setEnabled(newValue)
                    }
                    .help("Four more TMS9919 sound chips, written at >8402, >8404, >8408 and >8410")
                Text("Four sound chips, written at >8402, >8404, >8408 and >8410 (several at once at the sums, such as >8406), with no DSR. Chips 1 and 3 play on the left, 2 and 4 on the right. The console's chip hears every write too.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Play Cassette Audio", isOn: $cassetteAudioEnabled)
                    .onChange(of: cassetteAudioEnabled) { oldValue, newValue in
                        SettingsModel.setCassetteAudioEnabled(newValue)
                    }

                Divider()
                    .padding(.vertical, 6)

                HStack(alignment: .top) {
                    Text("Appearance:")
                    AppearanceSelector(selection: $appearance)
                }
                .onChange(of: appearance) { oldValue, newValue in
                    SettingsModel.setAppearance(newValue)
                }

                Picker("Explorer Windows Update:", selection: $explorerUpdatesPerSecond) {
                    ForEach(AppModel.explorerUpdateRates, id: \.self) { rate in
                        Text(rate == 1 ? "Once a second" : "\(rate) times a second").tag(rate)
                    }
                }
                .automationPickerStyle()
                .fixedSize()
                .onChange(of: explorerUpdatesPerSecond) { _, newValue in
                    AppModel.explorerUpdatesPerSecond = newValue
                }
                Text("How often the CPU, Memory, VDP and other explorer windows show new values while the emulator runs. On a slower Mac, fewer updates leave more time for the emulator's screen and sound. They always update at once when you pause, step or reset.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer()
            })

            Spacer()
        }
    }
}

/// Light, Dark and Auto as window thumbnails with a label under each, like the system's
/// Appearance setting. The selected one gets an accent ring and a bold label.
struct AppearanceSelector: View {
    @Binding var selection: SettingsModel.Appearance

    var body: some View {
        HStack(spacing: 14) {
            ForEach(SettingsModel.Appearance.allCases) { appearance in
                let isSelected = (appearance == selection)
                Button {
                    selection = appearance
                } label: {
                    VStack(spacing: 4) {
                        AppearanceThumbnail(appearance: appearance)
                            .padding(2)
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3))
                        Text(appearance.rawValue)
                            .font(.caption)
                            .fontWeight(isSelected ? .semibold : .regular)
                            .foregroundStyle(isSelected ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(appearance.rawValue)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// A desktop with a menu bar and a small window, drawn in light or dark colors; Auto shows
/// light on the left half and dark on the right.
private struct AppearanceThumbnail: View {
    let appearance: SettingsModel.Appearance
    private static let size = CGSize(width: 64, height: 42)

    var body: some View {
        Group {
            switch appearance {
            case .light: Desktop(isDark: false)
            case .dark: Desktop(isDark: true)
            case .auto:
                Desktop(isDark: false)
                    .overlay(alignment: .trailing) {
                        Desktop(isDark: true)
                            .frame(width: Self.size.width / 2, alignment: .trailing)
                            .clipped()
                    }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private struct Desktop: View {
        let isDark: Bool

        var body: some View {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: isDark ? [Color(red: 0.15, green: 0.15, blue: 0.45), Color(red: 0.05, green: 0.05, blue: 0.2)]
                                              : [Color(red: 0.65, green: 0.8, blue: 1.0), Color(red: 0.25, green: 0.5, blue: 0.95)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                // Menu bar
                Rectangle()
                    .fill(isDark ? Color.black.opacity(0.5) : Color.white.opacity(0.7))
                    .frame(height: 5)
                // Window: title bar with traffic lights over a content area
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 2) {
                        Circle().fill(Color.red)
                        Circle().fill(Color.yellow)
                        Circle().fill(Color.green)
                    }
                    .frame(height: 4)
                    .padding(3)
                    Rectangle()
                        .fill(isDark ? Color(white: 0.22) : Color.white)
                }
                .background(isDark ? Color(white: 0.3) : Color(white: 0.92))
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .frame(width: 40, height: 28)
                .offset(x: 14, y: 10)
                .shadow(radius: 1)
            }
            .frame(width: AppearanceThumbnail.size.width, height: AppearanceThumbnail.size.height)
        }
    }
}



/// The expansion box cards that hold cartridges: the PGRAM and the HSGPL
/// The EVPC's DIP switches, read by its DSR at power-up
private struct EVPCSettingsView: View {
    @AppStorage(EVPCCard.usesNOVRAMKey) private var usesNOVRAM = false
    @AppStorage(EVPCCard.isNTSCKey) private var isNTSC = false
    @AppStorage(EVPCCard.germanKey) private var isGerman = false
    @AppStorage(EVPCCard.unshiftedKey) private var isUnshifted = false

    var body: some View {
        Picker("EVPC setup:", selection: $usesNOVRAM) {
            Text("DIP switches").tag(false)
            Text("CALL EVPC (NOVRAM)").tag(true)
        }
        .automationPickerStyle()
        .fixedSize()
        Group {
            Toggle("60 Hz", isOn: $isNTSC)
            Toggle("German character set", isOn: $isGerman)
            Toggle("VDP RAM not shifted", isOn: $isUnshifted)
        }
        .disabled(usesNOVRAM)
        Text("The EVPC reads these when the console is reset. CALL EVPC, in TI BASIC, needs memory expansion.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}


struct GROMCardsSettingsView: View {
    @AppStorage(PGRAMCard.sizeKey) private var pgramSize = 0
    @AppStorage(PGRAMCard.cruBaseKey) private var pgramCRU = 0x1700
    @AppStorage(PGRAMCard.activeKey) private var isPGRAMActive = true
    @AppStorage(HSGPLCard.enabledKey) private var isHSGPLEnabled = false
    @AppStorage(HSGPLCard.flashModeKey) private var isFlashMode = true

    /// Each of these resets the console, so it's asked first
    private func setting<T: Equatable>(_ value: T, _ question: String, _ set: @escaping @MainActor (T) -> String?) -> Binding<T> {
        Binding(get: { value }, set: { newValue in
            guard newValue != value else { return }
            DispatchQueue.main.async {
                guard SettingsModel.confirmResettingChange(question) else { return }
                if let error = set(newValue) { CartridgeModel.showError("CRU address conflict", error) }
            }
        })
    }

    private func loadChip(_ name: String) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Image for \(name)"
        panel.prompt = "Load"
        guard let url = Automation.run(panel).first else { return }
        guard let data = try? Data(contentsOf: url) else {
            CartridgeModel.showError("Unable to load the flash chip", "\(url.lastPathComponent) couldn't be read.")
            return
        }
        guard SettingsModel.confirmResettingChange("Replace what's in the HSGPL's \(name) chip?") else { return }
        var isLoaded = false
        TMS9900CPU.shared.synchronized { isLoaded = MemoryBus.shared.hsgpl.load(chip: name, data) }
        if (isLoaded) {
            TMS9900CPU.shared.resetSystem {}
        } else {
            CartridgeModel.showError("Unable to load the flash chip", "\(url.lastPathComponent) isn't 512K, or a MAME nvram file of a chip.")
        }
    }

    var body: some View {
        VStack(alignment: .leading) {
            Picker("PGRAM:", selection: setting(pgramSize, "Change the PGRAM card?") { SettingsModel.setGROMCards(pgramSize: $0) }) {
                Text("None").tag(0)
                Text("PGRAM (72K)").tag(72)
                Text("PGRAM+ (192K)").tag(192)
            }
            .automationPickerStyle()
            .fixedSize()
            .help("Battery-backed RAM for one cartridge, or four, with a clock. It needs its own loader disk.")
            if (pgramSize != 0) {
                HStack {
                    Picker("CRU Address:", selection: setting(pgramCRU, "Change the PGRAM's CRU address?") { SettingsModel.setGROMCards(pgramCRU: UInt16($0)) }) {
                        ForEach(PGRAMCard.cruChoices, id: \.self) { Text(String(format: ">%04X", Int($0))).tag(Int($0)) }
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    Toggle("Switched on", isOn: setting(isPGRAMActive, "Flip the PGRAM's switch?") { SettingsModel.setGROMCards(pgramActive: $0) })
                        .help("The card's own switch: off, the console starts without what is in its RAM")
                    Button("Clear RAM…") {
                        guard SettingsModel.confirmResettingChange("Erase the PGRAM's memory?") else { return }
                        TMS9900CPU.shared.resetSystem { MemoryBus.shared.pgram.clear() }
                    }
                }
            }
            Picker("HSGPL:", selection: setting(isHSGPLEnabled, isHSGPLEnabled ? "Remove the HSGPL card?" : "Fit the HSGPL card at CRU >1B00?") { SettingsModel.setGROMCards(hsgpl: $0) }) {
                Text("Off").tag(false)
                Text("On").tag(true)
            }
            .automationPickerStyle()
            .fixedSize()
            .help("SNUG's High-Speed GPL card: flash for 16 cartridges, and GRAM. Its flash starts empty.")
            if (isHSGPLEnabled) {
                HStack {
                    Picker("Switch:", selection: setting(isFlashMode, "Flip the HSGPL's switch?") { SettingsModel.setGROMCards(flashMode: $0) }) {
                        Text("Flash").tag(true)
                        Text("Normal").tag(false)
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    .help("Flash keeps the console's own GROMs, to fill the card. In Normal the card replaces them, so the console starts only with its GROMs in the flash.")
                }
                HStack {
                    Text("Load flash chip:")
                    ForEach([("u1_grom", "GROM 0–7…"), ("u4_grom", "GROM 8–15…"), ("u6_rom6", "ROM…"), ("u9_dsr", "DSR…")], id: \.0) { name, title in
                        Button(title) { loadChip(name) }.accessibilityLabel("Load \(name)")
                    }
                }
                .help("A 512K image of a chip, or MAME's nvram file of it")
            }
        }
    }
}


/// The GRAM Kracker: fitted or not, its switches, and its GRAM (clear, save, restore).
struct GRAMKrackerSettingsView: View {
    @AppStorage(GRAMKracker.enabledKey) var gramKrackerEnabled = false
    @State private var gramKrackerStatus = ""

    /// Fitting or removing the GRAM Kracker resets the console, so it's asked first.
    private var gramKrackerSelection: Binding<Bool> {
        Binding(get: { gramKrackerEnabled }, set: { enable in
            guard enable != gramKrackerEnabled else { return }
            DispatchQueue.main.async {
                CartridgeModel.shared.setGRAMKrackerEnabled(enable)
            }
        })
    }

    /// A front switch: applies at once, as the real switches do.
    private func gramKrackerSwitch(_ sw: GRAMKracker.Switch) -> Binding<Int> {
        Binding(get: { _ = gramKrackerStatus; return sw.storedValue }, set: { newValue in
            CartridgeModel.shared.setGRAMKrackerSwitch(sw, to: newValue)
        })
    }

    private func refreshGRAMKrackerStatus() {
        gramKrackerStatus = TMS9900CPU.shared.synchronized { GRAMKracker.shared.statusText }
    }

    /// Fitted or not, the five switches, and Clear GRAM.
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading) {
                gramKrackerGroup
                Spacer()
            }
            Spacer()
        }
    }

    @ViewBuilder private var gramKrackerGroup: some View {
        Picker("GRAM Kracker:", selection: gramKrackerSelection) {
            Text("Off").tag(false)
            Text("On").tag(true)
        }
        .automationPickerStyle()
        .fixedSize()
        .help("Miller's Graphics GRAM Kracker: GRAM in place of the GROMs, RAM at >6000, and a slot for the cartridge")
        if gramKrackerEnabled {
            ForEach(GRAMKracker.Switch.allCases) { sw in
                Picker("\(sw.title):", selection: gramKrackerSwitch(sw)) {
                    ForEach(sw.options, id: \.0) { Text($0.1).tag($0.0) }
                }
                .automationPickerStyle()
                .fixedSize()
                .disabled(sw == .loader && !GRAMKracker.shared.hasLoader)
            }
            Button("Clear GRAM…") {
                CartridgeModel.shared.clearGRAM()
            }
            HStack {
                Button("Save GRAM…") { saveGRAM() }
                    .help("Save the GRAM and RAM banks to a file, in MAME's 80K nvram format")
                Button("Restore GRAM…") { restoreGRAM() }
                    .help("Replace the GRAM and RAM banks with a saved file (MAME's gkracker nvram works too)")
            }
            Text(gramKrackerStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
                .onAppear { refreshGRAMKrackerStatus() }
                .onChange(of: CartridgeModel.shared.settingsChanges) { refreshGRAMKrackerStatus() }
        }
    }

    private func saveGRAM() {
        CartridgeModel.shared.saveGRAM()
    }

    private func restoreGRAM() {
        CartridgeModel.shared.restoreGRAMWithPanel()
    }
}


/// What's on the joystick port, and the Mac keys and controller buttons that work the TI's joysticks
struct JoystickSettingsView: View {
    @State private var joystickPort = JoystickPortDevice.current
    // The saved choice, watched for changes made elsewhere (a favorite, a saved state, the MCP server)
    @AppStorage(MBX.defaultsKey) private var isMBXChosen = false
    @AppStorage(MechatronicsMouse.defaultsKey) private var isMouseChosen = false
    @AppStorage(IRHandsets.defaultsKey) private var areHandsetsChosen = false
    @AppStorage(GeneveMouse.defaultsKey) private var geneveMouse = false
    @AppStorage(IRHandsets.keyboardKey) private var handsetsUseKeyboard = true
    @AppStorage(TMS9901CRU.alphaLockBlocksJoystickUpKey) private var alphaLockBlocksJoystickUp = false
    @AppStorage(ConsoleModel.defaultsKey) private var consoleModel = ConsoleModel.defaultModel
    @State private var keyCodes = KeyboardMatrix.shared.joystickKeyCodes
    @State private var actions = JoystickPortDevice.current == .mbx
        ? GameControllerJoysticks.shared.mbxButtonActions : GameControllerJoysticks.shared.buttonActions

    // The MBX's buttons have their own choices, shown while it's on the joystick port
    private var isMBX: Bool { joystickPort == .mbx }
    private var actionsPath: ReferenceWritableKeyPath<GameControllerJoysticks, [GameControllerJoysticks.ButtonAction]> {
        isMBX ? \.mbxButtonActions : \.buttonActions
    }
    private var defaultActions: [GameControllerJoysticks.ButtonAction] {
        isMBX ? GameControllerJoysticks.defaultMBXButtonActions : GameControllerJoysticks.defaultButtonActions
    }

    @State private var editing: String?     // the picture's key or button with the popover open
    @State private var message: String?

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Joystick Port:", selection: $joystickPort) {
                    ForEach(JoystickPortDevice.allCases.filter {
                        ($0 != .mbx || MBX.hasROM) && ($0 != .irHandsets || consoleModel == .ti99_4 || joystickPort == .irHandsets)
                    }, id: \.self) {
                        Text($0.title).tag($0)
                            .selectionDisabled($0 == .mbx && consoleModel.hasTMS9995 && consoleModel.isAvailable)
                    }
                }
                .automationPickerStyle()
                .fixedSize()
                .onChange(of: joystickPort) { oldValue, newValue in
                    // Unchanged when the console switched: the Geneve hides another saved choice, and keeps it
                    if (newValue != .current) { JoystickPortDevice.select(newValue) }
                    editing = nil
                    actions = GameControllerJoysticks.shared[keyPath: actionsPath]
                }
                .onAppear { joystickPort = .current }
                .onChange(of: [isMBXChosen, isMouseChosen, areHandsetsChosen]) { joystickPort = .current }
                // Names the MBX first: the menu's other devices can be chosen
                if (MBX.hasROM && consoleModel.hasTMS9995 && consoleModel.isAvailable) {
                    NotFittedLabel(consoleModel.isTI998 ? "The MBX plugs into a TI-99/4A and can't be used by the TI-99/8."
                                                        : "The MBX plugs into a TI console and can't be used by the Geneve 9640.")
                }

                if (joystickPort == .irHandsets) {
                    Toggle("Letter and Number Keys Type on the Handsets", isOn: $handsetsUseKeyboard)
                        .help("Handset 1 has the left half of the keyboard and handset 2 the right, with NEXT on Shift and B. Off, the keys go to the console.")
                    Text("The TI-99/4's canceled infrared handsets. Joysticks 1 and 2 below steer theirs.")
                        .foregroundColor(.gray)
                }
                let isGeneve = consoleModel.isGeneve && consoleModel.isAvailable
                Toggle("Geneve Mouse", isOn: isGeneve ? $geneveMouse : .constant(false))
                    .disabled(!isGeneve)
                    .help("The Geneve 9640's own mouse. A click on the emulator screen captures the pointer; Escape releases it.")
                    .onChange(of: geneveMouse) { _, _ in MouseCapture.shared.releaseUnlessWanted() }

                // Only the TI-99/4A has the bug; other consoles show it off and keep the saved choice
                let hasAlphaLockBug = (consoleModel.isAvailable ? consoleModel : .ti99_4a) == .ti99_4a
                Toggle("Alpha Lock Blocks Joystick Up (as on hardware)",
                       isOn: hasAlphaLockBug ? $alphaLockBlocksJoystickUp : .constant(false))
                    .disabled(!hasAlphaLockBug)
                    .onChange(of: alphaLockBlocksJoystickUp) { oldValue, newValue in
                        TMS9901CRU.shared.alphaLockBlocksJoystickUp = newValue
                    }

                Divider()
                    .padding(.vertical, 2)

                Text("Joystick Keys").bold()
                HStack(spacing: 40) {
                    ForEach(0..<GameControllerJoysticks.joystickCount, id: \.self) { joystickView($0) }
                }

                // Always there, so nothing moves when it's filled in
                Text(message ?? " ")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(message == nil)

                Text("Click a direction or Fire to choose the Mac keys that work it. While recording, Delete clears the key and Escape cancels.")
                    .foregroundColor(.gray)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()
                    .padding(.vertical, 2)

                Text(isMBX ? "Game Controllers with the MBX" : "Game Controllers").bold()
                ControllerDiagram { buttonView($0) }
                Text("Click a button to choose what it does. The d-pad and left thumbstick always steer." + (isMBX ? " The right thumbstick is the knob." : ""))
                    .foregroundColor(.gray)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Restore Defaults") {
                    KeyRecorder.shared.stop()
                    KeyboardMatrix.shared.setJoystickKeyCodes(KeyboardMatrix.defaultJoystickKeyCodes)
                    GameControllerJoysticks.shared[keyPath: actionsPath] = defaultActions
                    keyCodes = KeyboardMatrix.shared.joystickKeyCodes
                    actions = defaultActions
                    message = nil
                }
                .disabled((keyCodes == KeyboardMatrix.defaultJoystickKeyCodes) && (actions == defaultActions))
                Spacer()
            }
            Spacer()
        }
        .onChange(of: editing) { KeyRecorder.shared.stop() }
        .onDisappear {
            KeyRecorder.shared.stop()
            message = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            KeyRecorder.shared.stop()
        }
    }

    // MARK: - The joysticks

    /// The TI's joystick: its fire button above the stick, with a key on each side of the stick
    private func joystickView(_ stick: Int) -> some View {
        VStack(spacing: 6) {
            VStack(spacing: 14) {
                keyView(stick, 0, width: 3 * KeyCap.size.width + 8)
                VStack(spacing: 4) {
                    keyView(stick, 4)
                    HStack(spacing: 4) {
                        keyView(stick, 1)
                        ZStack {
                            Circle().stroke(.secondary, lineWidth: 1.5)
                            Circle().fill(.secondary).padding(12)
                        }
                        .padding(4)
                        .frame(width: KeyCap.size.width, height: KeyCap.size.height)
                        .accessibilityHidden(true)
                        keyView(stick, 2)
                    }
                    keyView(stick, 3)
                }
            }
            .padding(14)
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary, lineWidth: 1.5))
            Text("Joystick \(stick + 1)")
        }
    }

    private func keyView(_ stick: Int, _ row: Int, width: CGFloat = KeyCap.size.width) -> some View {
        let id = "key\(stick).\(row)"
        let codes = lineSlots(stick, row).map { keyCodes[$0] }.filter { $0 != KeyboardMatrix.noKey }
        return Button { toggle(id) } label: {
            KeyCap(legend: GameControllerJoysticks.rowNames[row], assigned: codes.map { KeyCap.shortName(MacKey(rawValue: $0)) }.joined(separator: " "),
                   isAssigned: !codes.isEmpty, isEditing: editing == id, width: width)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(lineName(stick, row)): \(codes.map(KeyRecorder.name).joined(separator: ", ").nonEmpty ?? "None")")
        .popover(isPresented: isEditing(id), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(lineName(stick, row)).bold()
                ForEach(Array(lineSlots(stick, row).enumerated()), id: \.offset) { index, slot in
                    KeyRecorderRow(id: "key\(slot)", label: "\(lineName(stick, row)) key \(index + 1)", code: keyCodes[slot]) {
                        setKey($0, slot: slot)
                    } onClear: {
                        KeyRecorder.shared.stop()
                        setKey(KeyboardMatrix.noKey, slot: slot)
                    }
                }
            }
            .padding()
        }
    }

    private func lineName(_ stick: Int, _ row: Int) -> String { "Joystick \(stick + 1) \(GameControllerJoysticks.rowNames[row])" }

    private func lineSlots(_ stick: Int, _ row: Int) -> [Int] {
        (0..<KeyboardMatrix.joystickKeysPerLine).map { KeyboardMatrix.joystickKeySlot(stick: stick, row: row, index: $0) }
    }

    private func setKey(_ code: Int, slot: Int) {
        let previous = code == KeyboardMatrix.noKey ? nil : keyCodes.firstIndex(of: code)
        KeyboardMatrix.shared.setJoystickKey(code, slot: slot)
        keyCodes = KeyboardMatrix.shared.joystickKeyCodes
        message = nil
        // A key taken from another line
        let (line, oldLine) = (slot / KeyboardMatrix.joystickKeysPerLine, (previous ?? slot) / KeyboardMatrix.joystickKeysPerLine)
        guard line != oldLine else { return }
        let names = [oldLine, line].map { line in
            let (stick, row) = line.quotientAndRemainder(dividingBy: GameControllerJoysticks.rowNames.count)
            return lineName(stick, row)
        }
        let text = "\(KeyRecorder.name(code)) moved from \(names[0]) to \(names[1])."
        message = text
        AccessibilityNotification.Announcement(text).post()
    }

    private func toggle(_ id: String) { editing = (editing == id) ? nil : id }

    private func isEditing(_ id: String) -> Binding<Bool> {
        Binding(get: { editing == id }, set: { if !$0 && (editing == id) { editing = nil } })
    }

    // MARK: - The game controller

    private func buttonView(_ button: Int) -> some View {
        let id = "button\(button)"
        let name = GameControllerJoysticks.buttonNames[button]
        let lineNames = isMBX ? GameControllerJoysticks.mbxButtonNames : GameControllerJoysticks.rowNames
        let (shown, spoken): (String, String) = switch actions[button] {
        case .none:          ("", "Nothing")
        case .line(let row): (lineNames[row], lineNames[row])
        case .key(let code): (KeyCap.shortName(MacKey(code)), "\(KeyRecorder.name(Int(code))) key")
        }
        // Shoulders and triggers are wide
        let size = button < 4 ? KeyCap.size : CGSize(width: 118, height: 46)
        return Button { toggle(id) } label: {
            KeyCap(legend: ControllerDiagram<EmptyView>.marks[button], assigned: shown, isAssigned: !shown.isEmpty,
                   isEditing: editing == id, width: size.width, height: size.height)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name): \(spoken)")
        .popover(isPresented: isEditing(id), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(name).bold()
                actionPicker(button)
                if case .key(let code) = actions[button] {
                    KeyRecorderButton(id: id, label: "\(name) key", code: Int(code)) {
                        setAction($0 == KeyboardMatrix.noKey ? .none : .key(CGKeyCode($0)), button)
                    }
                }
            }
            .padding()
        }
    }

    private func actionPicker(_ button: Int) -> some View {
        // The picker's Key choice starts as the space bar
        let selection = Binding(get: { () -> Int in
            if case .key = actions[button] { return 1000 }
            return actions[button].saved
        }, set: { choice in
            KeyRecorder.shared.stop()
            setAction(choice == 1000 ? .key(.kVK_Space) : .init(saved: choice), button)
        })
        return Picker(GameControllerJoysticks.buttonNames[button], selection: selection) {
            if (isMBX) {
                ForEach(GameControllerJoysticks.mbxButtonNames.indices, id: \.self) { Text(GameControllerJoysticks.mbxButtonNames[$0]).tag($0) }
            } else {
                ForEach([0, 4, 3, 1, 2], id: \.self) { Text(GameControllerJoysticks.rowNames[$0]).tag($0) }
            }
            Text("Key").tag(1000)
            Text("Nothing").tag(-1)
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
    }

    private func setAction(_ action: GameControllerJoysticks.ButtonAction, _ button: Int) {
        GameControllerJoysticks.shared[keyPath: actionsPath][button] = action
        actions = GameControllerJoysticks.shared[keyPath: actionsPath]
    }
}


/// A game controller's outline, with each button's control where the button is
private struct ControllerDiagram<Control: View>: View {
    /// Xbox and PlayStation marks, in the order of `GameControllerJoysticks.buttonNames`
    static var marks: [String] { ["A ✕", "B ○", "X □", "Y △", "L1", "R1", "L2", "R2"] }
    @ViewBuilder let control: (Int) -> Control

    private static var centers: [CGPoint] {
        [CGPoint(x: 368, y: 190), CGPoint(x: 430, y: 138), CGPoint(x: 306, y: 138), CGPoint(x: 368, y: 86),
         CGPoint(x: 189, y: 24), CGPoint(x: 331, y: 24), CGPoint(x: 65, y: 24), CGPoint(x: 455, y: 24)]
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Self.outline
                .stroke(.secondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .accessibilityHidden(true)
            ForEach(Self.centers.indices, id: \.self) { button in
                control(button)
                    .position(Self.centers[button])
            }
        }
        .frame(width: 520, height: 314)
    }

    private static var outline: Path {
        var path = Path()
        // Body and grips, left half mirrored from the right
        path.move(to: CGPoint(x: 120, y: 52))
        path.addLine(to: CGPoint(x: 400, y: 52))
        path.addCurve(to: CGPoint(x: 492, y: 122), control1: CGPoint(x: 450, y: 52), control2: CGPoint(x: 482, y: 76))
        path.addCurve(to: CGPoint(x: 516, y: 280), control1: CGPoint(x: 508, y: 180), control2: CGPoint(x: 522, y: 235))
        path.addCurve(to: CGPoint(x: 450, y: 286), control1: CGPoint(x: 510, y: 314), control2: CGPoint(x: 474, y: 316))
        path.addCurve(to: CGPoint(x: 380, y: 240), control1: CGPoint(x: 428, y: 256), control2: CGPoint(x: 412, y: 240))
        path.addLine(to: CGPoint(x: 140, y: 240))
        path.addCurve(to: CGPoint(x: 70, y: 286), control1: CGPoint(x: 108, y: 240), control2: CGPoint(x: 92, y: 256))
        path.addCurve(to: CGPoint(x: 4, y: 280), control1: CGPoint(x: 46, y: 316), control2: CGPoint(x: 10, y: 314))
        path.addCurve(to: CGPoint(x: 28, y: 122), control1: CGPoint(x: -2, y: 235), control2: CGPoint(x: 12, y: 180))
        path.addCurve(to: CGPoint(x: 120, y: 52), control1: CGPoint(x: 38, y: 76), control2: CGPoint(x: 70, y: 52))
        path.closeSubpath()
        // Left thumbstick
        path.addEllipse(in: CGRect(x: 80, y: 86, width: 64, height: 64))
        path.addEllipse(in: CGRect(x: 92, y: 98, width: 40, height: 40))
        // D-pad
        let (x, y, arm, half) = (CGFloat(200), CGFloat(184), CGFloat(34), CGFloat(11))
        path.addLines([(-half, -arm), (half, -arm), (half, -half), (arm, -half), (arm, half), (half, half),
                       (half, arm), (-half, arm), (-half, half), (-arm, half), (-arm, -half), (-half, -half)].map { CGPoint(x: x + $0.0, y: y + $0.1) })
        path.closeSubpath()
        return path
    }
}


/// Waits for one key press for the KeyRecorderButton that was clicked
@MainActor
@Observable
final class KeyRecorder {
    static let shared = KeyRecorder()

    private(set) var recordingID: String?
    @ObservationIgnored private var monitor: Any?

    /// With `allowsCombinations`, any key can be recorded, Delete and Escape too, with the modifiers held (as a
    /// MacKey); a modifier is recorded alone when it goes up.
    func start(_ id: String, allowsCombinations: Bool = false, onRecord: @escaping (Int) -> Void) {
        stop()
        recordingID = id
        var heldModifier: CGKeyCode?
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, !event.modifierFlags.contains(.command) else { return event }
            let code = CGKeyCode(event.keyCode)
            if (event.type == .flagsChanged) {
                // Shift, Control and Option, when they go down
                let flags: [CGKeyCode: NSEvent.ModifierFlags] = [.kVK_Shift: .shift, .kVK_Control: .control, .kVK_Option: .option]
                guard let base = code.baseModifier, let flag = flags[base] else { return event }
                if (allowsCombinations) {
                    if (event.modifierFlags.contains(flag)) {
                        heldModifier = base
                        return nil
                    }
                    guard heldModifier == base else { return nil }
                } else if !event.modifierFlags.contains(flag) {
                    return event
                }
                stop()
                onRecord(Int(base))
                return nil
            }
            stop()
            if (allowsCombinations) {
                let flags = event.modifierFlags
                onRecord(MacKey(code, (flags.contains(.shift) ? MacKey.shift : 0) | (flags.contains(.control) ? MacKey.control : 0)
                                | (flags.contains(.option) ? MacKey.option : 0)).rawValue)
                return nil
            }
            switch code {
            case .kVK_Escape: break
            case .kVK_Delete: onRecord(KeyboardMatrix.noKey)
            default:          onRecord(Int(code))
            }
            return nil
        }
    }

    func stop() {
        recordingID = nil
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }

    static func modifierSymbols(_ code: Int) -> String {
        (code & MacKey.control != 0 ? "⌃" : "") + (code & MacKey.option != 0 ? "⌥" : "") + (code & MacKey.shift != 0 ? "⇧" : "")
    }

    /// The key's name on the Mac's keyboard layout, after its modifiers' symbols (code is a key code or a MacKey)
    static func name(_ code: Int) -> String {
        modifierSymbols(code) + keyName(MacKey(rawValue: code).code)
    }

    private static func keyName(_ key: CGKeyCode) -> String {
        switch key {
        case .kVK_Space:   return "Space"
        case .kVK_Return:  return "Return"
        case .kVK_Tab:     return "Tab"
        case .kVK_Escape:  return "Escape"
        case .kVK_Delete:  return "Delete"
        case .kVK_Shift:   return "Shift"
        case .kVK_Control: return "Control"
        case .kVK_Option:  return "Option"
        case .kVK_ANSI_KeypadEnter: return "Keypad Enter"
        case .kVK_ANSI_KeypadClear: return "Keypad Clear"
        case .kVK_ForwardDelete:    return "Forward Delete"
        case .kVK_Help:             return "Help"
        case .kVK_Home:             return "Home"
        case .kVK_End:              return "End"
        case .kVK_PageUp:           return "Page Up"
        case .kVK_PageDown:         return "Page Down"
        default: break
        }
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true)
        event?.flags = []
        guard let scalar = event.flatMap({ NSEvent(cgEvent: $0) })?.charactersIgnoringModifiers?.unicodeScalars.first else {
            return "Key \(key)"
        }
        switch Int(scalar.value) {
        case NSUpArrowFunctionKey:    return "↑"
        case NSDownArrowFunctionKey:  return "↓"
        case NSLeftArrowFunctionKey:  return "←"
        case NSRightArrowFunctionKey: return "→"
        case NSF1FunctionKey...NSF35FunctionKey: return "F\(Int(scalar.value) - NSF1FunctionKey + 1)"
        default: break
        }
        let isKeypad = (CGKeyCode.kVK_ANSI_KeypadDecimal...(.kVK_ANSI_Keypad9)).contains(key)
        return (isKeypad ? "Keypad " : "") + String(scalar).uppercased()
    }
}


/// Shows a key; a click records the next key pressed in its place
struct KeyRecorderButton: View {
    let id: String
    let label: String
    let code: Int
    var allowsCombinations = false
    let onRecord: (Int) -> Void

    var body: some View {
        let recorder = KeyRecorder.shared
        let isRecording = recorder.recordingID == id
        let name = code == KeyboardMatrix.noKey ? "None" : KeyRecorder.name(code)
        Button {
            if (isRecording) { recorder.stop() } else { recorder.start(id, allowsCombinations: allowsCombinations, onRecord: onRecord) }
        } label: {
            Text(isRecording ? "Press a key" : (code == KeyboardMatrix.noKey ? "–" : name))
                .frame(width: 96)
        }
        .accessibilityLabel("\(label): \(isRecording ? "press a key" : name)")
    }
}


struct UpdatesSettingsView: View {
    @ObservedObject private var updater = UpdaterModel.shared

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Check for updates on launch", isOn: $updater.checksOnLaunch)
                Text("At most once a day.")
                    .foregroundColor(.gray)
                Toggle("Include beta versions", isOn: $updater.includeBetas)
                Button("Check for Updates Now") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
                    .padding(.top, 8)
                if let date = updater.lastCheckDate {
                    Text("Last checked: \(date.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    Text("Last checked: Never")
                }
                Text("TiMac \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))")
                    .foregroundColor(.gray)
                Spacer()
            }
            Spacer()
        }
    }
}


/// A file or folder setting's buttons: `title` while none is chosen (a default folder isn't a choice), else
/// Choose New… (or Choose New Folder…) and Reveal in Finder
struct ChooseButtons: View {
    var title = "Choose…"
    let path: String?
    let choose: () -> Void

    var body: some View {
        Button(path == nil ? title : title.replacingOccurrences(of: "Choose", with: "Choose New"), action: choose)
        if let path = path { RevealButton(url: URL(fileURLWithPath: path)) }
    }
}

struct RevealButton: View {
    let url: URL

    var body: some View {
        Button("Reveal in Finder") { DiskDrivesModel.revealInFinder(url) }
    }
}


struct BIOSSettingsView: View {
    @State private var folderPath = BIOSStore.shared.folderURL?.path
    @State private var statuses = BIOSStore.shared.statuses
    @State private var strangeCartFirmware = BIOSStore.shared.strangeCartFirmware

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                Text("ROMs Folder:").bold()
                HStack(alignment: .center) {
                    if let path = folderPath {
                        Text(path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("None").italic()
                    }
                    ChooseButtons(title: "Choose Folder…", path: folderPath) {
                        chooseFolder()
                    }
                }
                Text("MAME's ROM set zips. ti99_4a.zip is required; ti99_speech.zip, ti99_fdc.zip, ti99_ccdcc.zip, ti99_ccfdc.zip, ti99_ddcc1.zip, ti99_hfdc.zip, ti99_tipi.zip, ti99_gkracker.zip, ti99_myarcmem.zip, ti99_pcode.zip, ti99_rs232.zip, ti99_thermal.zip and ti99_whtscsi.zip add the speech synthesizer, the TI Disk Controller, the two CorComp cards, the Myarc Disk Controller, the HFDC, the TIPI, the GRAM Kracker loader, the Myarc memory card, the P-Code card, the RS232/PIO card, the Thermal Printer and the Western Horizon SCSI card. They can also come from ti99_complete.zip, which holds them all. The CorComp Memory Plus DSR isn't in MAME: put its 16K .bin (v3.1 or v2.42) in the folder, under any name. The SCSI card's 64K DSR 1.6b and the CorComp Rev A's other 8K DSRs (ccfdc_v89mg_title.bin, cc_mgbank1.bin, cc_mgbank1_title.bin) go there the same way, and so does CorComp's 1984 DSR for either card (two 8K .bin files, or one of 16K without its menu) and the Foundation 128K card's 8K DSR (any of three, .bin or .rom), the CorComp RS232 card's 4K DSR of 1985 and the Myarc's (either of two, .epr or .bin). Each ROM is checked by its SHA1. Choosing a folder resets the console.")
                    .foregroundColor(.gray)
                    .fixedSize(horizontal: false, vertical: true)

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    ForEach(BIOSStore.ROMSet.allCases.sorted { $0.zipName < $1.zipName }, id: \.self) { set in
                        GridRow {
                            Image(systemName: statuses[set]?.isFound == true ? "checkmark.circle.fill" : "xmark.circle")
                                .foregroundColor(statuses[set]?.isFound == true ? .green : .red)
                            Text(set.zipName)
                            Text(set.title).foregroundColor(.gray)
                            statusText(statuses[set]?.description ?? "Not checked", isError: statuses[set]?.isError == true,
                                       hashes: statuses[set]?.isFound == true ? BIOSStore.shared.hashSummary(set) : "")
                                .help(BIOSStore.shared.hashDetails(set))
                        }
                    }
                    GridRow {
                        let error = BIOSStore.shared.strangeCartFirmwareError
                        let isGood = strangeCartFirmware != nil && error == nil
                        Image(systemName: isGood ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundColor(isGood ? .green : .red)
                        Text(strangeCartFirmware?.name ?? "firmware-*.bin")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: 230, alignment: .leading)
                        Text("StrangeCart firmware").foregroundColor(.gray)
                        statusText(error ?? (isGood ? "Found" : "Not found"), isError: error != nil,
                                   hashes: isGood ? "\(BIOSStore.short(strangeCartFirmware?.sha1 ?? "")) (\(strangeCartFirmware?.version ?? ""))" : "")
                            .help(strangeCartFirmware?.sha1 ?? "")
                    }
                    if (!BIOSStore.shared.unrecognizedFiles.isEmpty) {
                        GridRow {
                            Image(systemName: "xmark.circle")
                                .foregroundColor(.red)
                            Text("Other .bin files")
                            Text("Not used").foregroundColor(.gray)
                            statusText("SHA1 not accepted: \(BIOSStore.shared.unrecognizedFiles.joined(separator: ", "))", isError: true)
                        }
                    }
                }
                .padding(.top, 8)

                Spacer()
            })

            Spacer()
        }
    }

    /// The width is fixed because Grid measures its height before wrapping text to a column's
    /// width, and the end of the list couldn't be scrolled to.
    private func statusText(_ text: String, isError: Bool, hashes: String = "") -> some View {
        (Text(text).foregroundColor(isError ? .red : nil)
            + Text(hashes.isEmpty ? "" : "  \(hashes)").font(.caption.monospaced()).foregroundColor(.gray))
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 260, alignment: .leading)
    }

    /// AppKit's alert, so the ROM set table fits (SwiftUI's alert is narrow and text only).
    private func showError(_ problem: BIOSStore.FolderProblem) {
        Automation.show(BIOSStore.makeAlert(title: "Unable to Use Folder", problem: problem))
    }

    private func chooseFolder() {
        guard !NSApp.isShowingModal else { return }
        guard let url = BIOSStore.runFolderPanel() else { return }
        let report = BIOSStore.readFolder(url)
        guard report.hasRequiredROMs else {
            showError(.missingConsoleROMs(report))
            return
        }
        do {
            try BIOSStore.shared.use(report)
        } catch {
            showError(BIOSStore.FolderProblem(message: "\(url.path) can't be remembered: \(error.localizedDescription)"))
            return
        }
        // Replace the ROMs on the CPU thread, inside the reset
        TMS9900CPU.shared.resetSystem {
            MemoryBus.shared.loadBIOS()
        }
        folderPath = url.path
        statuses = BIOSStore.shared.statuses
        strangeCartFirmware = BIOSStore.shared.strangeCartFirmware
    }
}


struct FinalGROM99SettingsView: View {
    @State private var folderPath = SettingsModel.getFinalGROM99FolderURL()?.path
    @State private var showingImporter = false
    @State private var showingError = false
    @State private var errorMessage = ""

    var body: some View {
        let cartridge = CartridgeModel.shared
        let isInserted = cartridge.isFinalGROM99Inserted
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                if !isInserted {
                    Text("To use the FinalGROM 99, insert it (Cartridges > Insert FinalGROM99).")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Insert FinalGROM99") {
                        cartridge.insertFinalGROM99()
                    }
                    .padding(.bottom, 8)
                } else {
                    Button("Reset FinalGROM99") {
                        if (cartridge.confirmReset(CartridgeModel.resetFinalGROM99Message,
                                                   detail: CartridgeModel.resetFinalGROM99Detail)) {
                            cartridge.resetFinalGROM99()
                        }
                    }
                    .disabled(!cartridge.isFinalGROM99ImageLoaded)
                    .help("Returns to the FinalGROM 99's image browser. Enabled while an image is running.")
                    .padding(.bottom, 8)
                }
                Group {
                    Text("Modules Folder:").bold()
                    HStack(alignment: .center) {
                        if let path = folderPath {
                            Text(path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else {
                            Text("None").italic()
                        }
                        ChooseButtons(title: "Choose Folder…", path: folderPath) {
                            if (Automation.isEnabled) {
                                Automation.run(NSOpenPanel()).first.map { useFolder(.success($0)) }
                            } else {
                                showingImporter = true
                            }
                        }
                    }
                }
                .onChange(of: cartridge.settingsChanges) { folderPath = SettingsModel.getFinalGROM99FolderURL()?.path }
                Text("The FinalGROM 99 lists the modules in this folder, like the cartridge's SD card. Choosing a folder while it's inserted resets the FinalGROM 99 and the console.")
                    .foregroundColor(.gray)
                    .fixedSize(horizontal: false, vertical: true)
                
                Spacer()
            })
            
            Spacer()
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.folder], onCompletion: useFolder)
        .alert("Unable to use folder", isPresented: $showingError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage)
        }
    }

    private func useFolder(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            // after the file importer has closed, so the alert isn't refused as a second modal
            DispatchQueue.main.async {
                if (CartridgeModel.shared.useFinalGROM99Folder(url)) {
                    folderPath = url.path
                }
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
            showingError = true
        }
    }
}


struct StrangeCartSettingsView: View {
    @State private var flashPath = SettingsModel.getStrangeCartFlashURL()?.path
    @State private var scd1Path = SettingsModel.getStrangeCartSCD1FolderURL().path
    @State private var importing: Importing? = nil
    @State private var errorMessage: String? = nil

    private enum Importing { case flash, scd1 }

    var body: some View {
        let cartridge = CartridgeModel.shared
        let board = cartridge.strangeCartBoard
        VStack(alignment: .leading) {
            if board == nil {
                Text("To use the StrangeCart, insert it (Cartridges > Insert StrangeCart, or Insert StrangeCart with Flash Image…). Its built-in images come from the StrangeCart firmware (firmware-*.bin) in the ROMs folder.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Insert StrangeCart") {
                    cartridge.insertStrangeCart()
                }
                .padding(.bottom, 8)
            } else if let board = board {
                Picker("Image:", selection: Binding(get: { cartridge.strangeCartSelection }, set: { index in
                    cartridge.confirmSelectStrangeCartImage(index)
                })) {
                    ForEach(board.images.indices, id: \.self) { index in
                        let image = board.images[index]
                        Text("\(index) \(image.name)\(image.isBuiltIn ? " (firmware)" : "")\(image.armSize > 0 ? " (needs ARM code)" : "")")
                            .tag(index)
                    }
                }
                .automationPickerStyle()
                .frame(maxWidth: 380)
                .padding(.bottom, 8)
            }
            Text("Flash Image:").bold()
            HStack {
                if let path = flashPath {
                    Text(path).lineLimit(1).truncationMode(.middle)
                } else {
                    Text("None").italic()
                }
                ChooseButtons(path: flashPath) { choose(.flash) }
                Button("Clear") { useFlash(nil) }
                    .disabled(flashPath == nil)
            }
            Text("An SC21 image of the StrangeCart's serial flash (made with its flash_creator). Its images follow the firmware's.")
                .foregroundColor(.gray)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)
            Text("SCD1 Folder:").bold()
            HStack {
                Text(scd1Path).lineLimit(1).truncationMode(.middle)
                ChooseButtons(title: "Choose Folder…", path: SettingsModel.isStrangeCartSCD1FolderChosen ? scd1Path : nil) { choose(.scd1) }
            }
            Text("SAVE SCD1.NAME, OLD SCD1.NAME, DELETE \"SCD1.NAME\" and CALL DIR use this folder. A change applies when the StrangeCart is next inserted.")
                .foregroundColor(.gray)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .onChange(of: cartridge.settingsChanges) {
            flashPath = SettingsModel.getStrangeCartFlashURL()?.path
            scd1Path = SettingsModel.getStrangeCartSCD1FolderURL().path
        }
        .fileImporter(isPresented: Binding(get: { importing != nil }, set: { if !$0 { importing = nil } }),
                      allowedContentTypes: importing == .scd1 ? [.folder] : [.data]) { result in
            let kind = importing
            switch result {
            case .success(let url): kind == .scd1 ? useSCD1(url) : useFlash(url)
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        .alert("Unable to use file", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func choose(_ kind: Importing) {
        if (Automation.isEnabled) {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = (kind == .scd1)
            panel.canChooseFiles = (kind == .flash)
            Automation.run(panel).first.map { kind == .scd1 ? useSCD1($0) : useFlash($0) }
        } else {
            importing = kind
        }
    }

    private func useFlash(_ url: URL?) {
        do {
            try SettingsModel.setStrangeCartFlash(url)
            flashPath = url?.path
            if let url = url {
                RecentFiles.shared.note(url, kind: .strangeCartFlash)
            }
            CartridgeModel.shared.reloadStrangeCart()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func useSCD1(_ url: URL) {
        do {
            try SettingsModel.setStrangeCartSCD1Folder(url)
            scd1Path = url.path
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}


struct TIPISettingsView: View {
    @AppStorage(SettingsModel.tipiEnabled) var tipiEnabled = false
    @AppStorage(SettingsModel.tipiAddress) var tipiAddress = "tipi"
    @AppStorage(SettingsModel.tipiBuiltIn) var tipiBuiltIn = true
    @AppStorage(TIPIDSR.mouseDefaultsKey) var tipiMouse = false
    @AppStorage(ConsoleModel.defaultsKey) private var consoleModel = ConsoleModel.defaultModel
    @AppStorage(SettingsModel.tipiCRUAddress) var tipiCRUAddress = Int(SettingsModel.getTIPICRUAddress())
    @State private var tipiFolderPath = SettingsModel.getTIPIFolderURL()?.path
    @State private var showingFolderImporter = false
    @State private var folderError: String?
    @FocusState private var tipiAddressIsFocused
    @State private var showingInvalidAddress = false
    /// Set when the user starts a connection, so its failure is reported with an alert.
    @State private var reportsConnectionFailure = false
    @Environment(\.openURL) private var openURL

    private var isBuiltIn: Bool { tipiBuiltIn && TIPILocalServer.isAvailable }

    /// A new address resets the console, so it's asked first; on Cancel the picker stays put.
    private var tipiCRUSelection: Binding<Int> {
        Binding(get: { tipiCRUAddress }, set: { newValue in
            guard newValue != tipiCRUAddress else { return }
            DispatchQueue.main.async {
                guard !SettingsModel.reportCRUConflict(tipiCRU: UInt16(newValue)),
                      SettingsModel.confirmTIPICRUChange(UInt16(newValue)) else { return }
                tipiCRUAddress = newValue
                SettingsModel.setTIPICRUAddress(UInt16(newValue))
            }
        })
    }

    /// One option of the built-in/remote choice. Each is its own one-item radio group so the
    /// two options can sit in separate boxes with their own fields.
    private func tipiModeRadio(_ title: String, builtIn: Bool) -> some View {
        Picker("", selection: Binding(get: { isBuiltIn }, set: { tipiBuiltIn = $0 })) {
            Text(title).tag(builtIn)
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
    }

    private var isAddressValid: Bool {
        isBuiltIn || SettingsModel.validTIPIHost(tipiAddress) != nil
    }

    /// Applies the address with surrounding spaces and newlines removed. An invalid one
    /// leaves the TIPI on its previous address; on Return (`committed`) that's reported,
    /// and a valid one reconnects even if unchanged.
    private func applyAddress(committed: Bool) {
        // the field losing focus to the built-in option mustn't report the built-in's slow start
        guard !isBuiltIn else { return }
        let trimmed = tipiAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != tipiAddress {
            tipiAddress = trimmed
        }
        let previous = TIPIDSR.tipiAddress
        if SettingsModel.setTIPIAddress(trimmed, force: committed) {
            if committed || TIPIDSR.tipiAddress != previous {
                reportsConnectionFailure = true
            }
        } else if committed {
            showingInvalidAddress = true
        }
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                Toggle("Enable TIPI", isOn: $tipiEnabled)
                    .onChange(of: tipiEnabled) { oldValue, newValue in
                        tipiAddressIsFocused = newValue && !isBuiltIn
                        // the built-in TIPI takes a moment to start, so its first attempts fail
                        reportsConnectionFailure = newValue && !isBuiltIn
                        SettingsModel.setTIPIEnabled(newValue)
                        MouseCapture.shared.releaseUnlessWanted()
                    }
                    .onChange(of: tipiBuiltIn) { oldValue, newValue in
                        reportsConnectionFailure = false
                        tipiAddressIsFocused = !newValue
                        SettingsModel.setTIPIBuiltIn(newValue)
                    }
                if (tipiEnabled && consoleModel.isTI998 && consoleModel.isAvailable) {
                    Text("The TI-99/8's Extended BASIC II stops at a blank screen while the TIPI is on. Cartridges can use the TIPI. For BASIC II, turn it off.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Picker("CRU Address:", selection: tipiCRUSelection) {
                    ForEach(SettingsModel.tipiCRUChoices, id: \.self) { address in
                        Text(">" + String(format: "%04X", address)
                             + (address == 0x1100 ? " (disk controller)" : (address == 0x1e00 ? " (SuperAMS)" : "")))
                            .tag(Int(address))
                    }
                }
                .automationPickerStyle()
                .fixedSize()
                .help("At >1100, with Settings > Disks on None, the TIPI stands in for the disk controller: it handles CALL FILES and sets up disk buffers. >1E00 needs the SuperAMS off. Changing this resets the console.")

                Toggle("Send the Mac Mouse to the TIPI", isOn: $tipiMouse)
                    .disabled(!tipiEnabled)
                    .help("A click on the emulator screen captures the pointer (Escape releases it), and TIPI passes its motion and buttons to TI programs that read the TIPI mouse. Works alongside the joysticks or the Mechatronics mouse.")
                    .onChange(of: tipiMouse) { oldValue, newValue in
                        MouseCapture.shared.releaseUnlessWanted(tipi: newValue)
                    }

                Button("Open TIPI Web Page") {
                    if let url = SettingsModel.tipiWebPageURL(address: tipiAddress) {
                        openURL(url)
                    }
                }
                .disabled(!tipiEnabled || !isAddressValid)

                if tipiEnabled && isAddressValid {
                    TIPIConnectionStatusLine(reportsFailure: $reportsConnectionFailure)
                }

                GroupBox {
                    VStack(alignment: .leading) {
                        tipiModeRadio("Use the built-in TIPI", builtIn: true)
                            .disabled(!TIPILocalServer.isAvailable)
                            .help(TIPILocalServer.isAvailable
                                  ? "Runs TIPI's services inside the app, on this Mac, instead of on a Raspberry Pi."
                                  : "This build doesn't include the TIPI runtime (tools/build-tipi-runtime.sh).")
                        Group {
                            HStack(alignment: .center) {
                                Text("TIPI Folder:").bold()
                                Text(tipiFolderPath ?? "None")
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    // A favorite or saved state brings its own
                                    .onChange(of: CartridgeModel.shared.settingsChanges) { tipiFolderPath = SettingsModel.getTIPIFolderURL()?.path }
                                ChooseButtons(title: "Choose Folder…", path: SettingsModel.isTIPIFolderChosen ? tipiFolderPath : nil) {
                                    if (Automation.isEnabled) {
                                        Automation.run(NSOpenPanel()).first.map { useTIPIFolder(.success($0)) }
                                    } else {
                                        showingFolderImporter = true
                                    }
                                }
                            }
                            Text("Holds tipi_disk (TIPI.), tipi.config and the logs, as /home/tipi does on a Pi. Choosing a folder restarts the TIPI.")
                                .foregroundColor(.gray)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.leading, 20)
                        .disabled(!isBuiltIn)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
                .disabled(!tipiEnabled)

                GroupBox {
                    VStack(alignment: .leading) {
                        tipiModeRadio("Connect to a remote TIPI", builtIn: false)
                        Group {
                            HStack(alignment: .center) {
                                Text("Remote TIPI Address:").bold()
                                TextField(
                                    "",
                                    text: $tipiAddress,
                                    onEditingChanged: { _ in
                                        applyAddress(committed: false)
                                    },
                                    onCommit: {
                                        applyAddress(committed: true)
                                    }
                                )
                                .focused($tipiAddressIsFocused)
                                .disableAutocorrection(true)
                                .border(isAddressValid || !tipiEnabled ? Color.secondary : Color.red)
                            }
                            if tipiEnabled && !isAddressValid {
                                Text("Enter a host name or IP address, without a port. The TIPI stays on its previous address until then.")
                                    .foregroundColor(.red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.leading, 20)
                        .disabled(isBuiltIn)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
                .disabled(!tipiEnabled)

                Spacer()
            })

            Spacer()
        }
        .fileImporter(isPresented: $showingFolderImporter, allowedContentTypes: [.folder], onCompletion: useTIPIFolder)
        .alert("Unable to use folder", isPresented: Binding(get: { folderError != nil }, set: { if !$0 { folderError = nil } })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(folderError ?? "")
        }
        .alert("Invalid TIPI address", isPresented: $showingInvalidAddress) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("“\(tipiAddress)” isn't a host name or IP address. Enter one without a port, such as tipi.local or 192.168.1.20. The TIPI stays on its previous address.")
        }
    }

    private func useTIPIFolder(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                try SettingsModel.setTIPIFolder(url)
                tipiFolderPath = url.path
            } catch {
                folderError = "\(url.lastPathComponent): \(error.localizedDescription)"
            }
        case .failure(let error):
            folderError = error.localizedDescription
        }
    }
}


/// The TIPI connection's state under the address. A failure of a connection the user started
/// (a new address, Return, or turning the TIPI on) is also reported with an alert, once.
private struct TIPIConnectionStatusLine: View {
    @Binding var reportsFailure: Bool
    @State private var status = TIPIDSR.status
    @State private var host = TIPIDSR.hostDescription
    @State private var failureMessage = ""
    @State private var showingFailure = false

    var body: some View {
        Group {
            switch status {
            case .off:
                EmptyView()
            case .connecting:
                Text("Connecting to \(host)…")
                    .foregroundColor(.gray)
            case .connected:
                Text("Connected to \(host).")
                    .foregroundColor(.green)
            case .failed(let reason):
                Text("Can't connect to \(host): \(reason) Retrying.")
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: TIPIDSR.statusDidChange)) { _ in
            refresh()
        }
        .onAppear { refresh() }
        .alert("Can't connect to the TIPI", isPresented: $showingFailure) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(failureMessage)
        }
    }

    private func refresh() {
        status = TIPIDSR.status
        host = TIPIDSR.hostDescription
        switch status {
        case .connected:
            reportsFailure = false
        case .failed(let reason) where reportsFailure:
            reportsFailure = false
            failureMessage = "\(host): \(reason)\n\nThe emulator keeps trying, and connects when the TIPI is available."
            showingFailure = true
        default:
            break
        }
    }
}


/// The VDP fitted to the console.
struct VideoSettingsView: View {
    @AppStorage(VDPType.defaultsKey) var vdpType = VDPType.defaultType
    // Read so the view follows the Emulator tab's console choice
    @AppStorage(ConsoleModel.defaultsKey) var consoleModel = ConsoleModel.defaultModel
    @AppStorage(VDPRenderClock.refreshRateKey) var refreshRate = 60
    @AppStorage(VDP.noSpriteLimitKey) var noSpriteLimit = false
    @AppStorage(DisplayFilterSettings.filterKey) var displayFilter = DisplayFilter.sharp
    @AppStorage(DisplayFilterSettings.scanlinesKey) var scanlines = false
    @AppStorage(DisplayFilterSettings.darknessKey) var darkness = DisplayFilterSettings.defaultDarkness
    @AppStorage(DisplayFilterSettings.screenshotsKey) var filterScreenshots = false
    @AppStorage(DisplayFilterSettings.moviesKey) var filterMovies = false

    /// A new VDP resets the console, so it's asked first; on Cancel the picker stays put.
    /// The alert runs after the click is handled, not inside the binding's setter.
    private var vdpSelection: Binding<VDPType> {
        Binding(get: { vdpType }, set: { newValue in
            guard newValue != vdpType else { return }
            DispatchQueue.main.async {
                guard SettingsModel.confirmResettingChange("Change the VDP to the \(newValue.title)?") else { return }
                vdpType = newValue
                SettingsModel.setVDPType(newValue)
            }
        })
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                let model = consoleModel.isAvailable ? consoleModel : .ti99_4a
                if let required = model.requiredVDP {
                    // The saved choice is kept for when the console changes back
                    Text("VDP: \(required.title)")
                    Text(model.isGeneve ? "The Geneve 9640 has a V9938." : model.hasEVPC ? "The EVPC card has a V9938." : model.isTI998 ? "The TI-99/8 has a TMS9118, which works as a TMS9918A." : "The \(model.title) has only a TMS9918 (no bitmap mode).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("VDP:", selection: vdpSelection) {
                        ForEach(VDPType.allCases) { type in
                            Text(type.title).tag(type)
                        }
                    }
                    .automationPickerStyle()
                    .fixedSize()
                }

                // Takes effect at the next frame, no reset: the chips differ only in timing
                Picker("Refresh rate:", selection: $refreshRate) {
                    Text("60 Hz (NTSC)").tag(60)
                    Text("50 Hz (PAL)").tag(50)
                }
                .automationPickerStyle()
                .fixedSize()
                .onChange(of: refreshRate) { _, newValue in
                    VDPRenderClock.refreshRate = newValue
                }

                Toggle("Show more than 4 sprites on a line", isOn: $noSpriteLimit)
                    .onChange(of: noSpriteLimit) { _, newValue in
                        VDP.hasNoSpriteLimit = newValue
                    }
                    .help("For the TMS9918, TMS9918A and built-in VDPs. The fifth sprite is still reported. F18A and PICO9918 chips have their own limit.")

                Spacer().frame(height: 10)

                Picker("Display filter:", selection: $displayFilter) {
                    ForEach(DisplayFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .automationPickerStyle()
                .fixedSize()

                Toggle("Scanlines", isOn: $scanlines)
                HStack {
                    Text("Scanline darkness:")
                    Slider(value: $darkness, in: DisplayFilterSettings.darknessRange)
                        .frame(width: 200)
                        .accessibilityLabel("Scanline darkness")
                    Text("\(Int((darkness * 100).rounded()))%")
                        .monospacedDigit()
                }
                .disabled(!scanlines)

                Text("Include the filter and scanlines in:")
                Toggle("Screenshots", isOn: $filterScreenshots)
                Toggle("Movies (from the next recording)", isOn: $filterMovies)

                Spacer().frame(height: 10)

                Text("The pico9918-core VDPs come from visrealm's PICO9918 (MIT licensed). The F18A, PICO9918 and PICO9918 PRO start as a TMS9918A; programs unlock their enhanced modes (80 columns, 30 rows, the 64-colour palette, the GPU). The built-in TMS9918A is the emulator's original VDP. The V9938 adds 80 columns, 256-color bitmaps and 128K of video RAM, for software written for it. 50 Hz runs the VDP as a PAL TMS9929A does (313 lines a frame): the VDP interrupt, and so most games, run 5/6 as fast.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer()
            })

            Spacer()
        }
    }
}


struct DiskSettingsView: View {
    @AppStorage(DiskController.defaultsKey) var diskController = DiskController.saved
    @AppStorage(SettingsModel.tipiCRUAddress) var tipiCRUAddress = Int(SettingsModel.getTIPICRUAddress())
    @AppStorage(CorCompDiskController.headStepKey) var corcompHeadStep = CorCompDiskController.defaultHeadStep
    @AppStorage(CorCompDiskController.dsrKey(revA: false)) var corcompDSR = ""
    @AppStorage(CorCompDiskController.dsrKey(revA: true)) var corcompRevADSR = ""
    @AppStorage(MyarcDiskController.chipKey) var myarcWD1772 = false
    @AppStorage(MyarcDiskController.turboKey) var myarcTurbo = false
    @AppStorage(MyarcDiskController.headStepKey) var myarcHeadStep = 0
    @AppStorage(ConsoleModel.defaultsKey) private var consoleModel = ConsoleModel.defaultModel
    @AppStorage(BwGDiskController.slowStepKey) var bwgSlowStep = false
    @AppStorage(BwGDiskController.showClockKey) var bwgShowClock = false
    @AppStorage(BwGDiskController.drivesKey) var bwgDrives = BwGDiskController.driveCount

    /// One drive's two head step switches; the DSR reads them as it runs
    private func corcompHeadStep(_ drive: Int) -> Binding<Int> {
        Binding(get: { (corcompHeadStep >> (2 * drive)) & 3 },
                set: { corcompHeadStep = (corcompHeadStep & ~(3 << (2 * drive))) | ($0 << (2 * drive)) })
    }

    /// The console starts a DSR at power-up, so a change asks to reset it
    private var corcompDSRSelection: Binding<String> {
        let revA = (diskController == .corcompRevA)
        let current = CorCompDiskController.loadedDSR(revA ? corcompRevADSR : corcompDSR, revA: revA).name
        return Binding(get: { current }, set: { newValue in
            guard newValue != current else { return }
            DispatchQueue.main.async {
                guard SettingsModel.confirmReset("Use the DSR “\(CorCompDiskController.loadedDSR(newValue, revA: revA).title)”?") else { return }
                if (revA) { corcompRevADSR = newValue } else { corcompDSR = newValue }
                SettingsModel.setDiskController(revA ? .corcompRevA : .corcomp)
            }
        })
    }

    /// One drive's head step switch (closed: 20 ms on the WD1770, 2 ms on the WD1772)
    private func myarcHeadStep(_ drive: Int) -> Binding<Bool> {
        Binding(get: { (myarcHeadStep & (1 << drive)) != 0 },
                set: { myarcHeadStep = $0 ? (myarcHeadStep | (1 << drive)) : (myarcHeadStep & ~(1 << drive)) })
    }

    /// The chip is picked at reset, as MAME does, so a change asks to reset the console
    private var myarcChipSelection: Binding<Bool> {
        Binding(get: { myarcWD1772 }, set: { newValue in
            guard newValue != myarcWD1772 else { return }
            DispatchQueue.main.async {
                guard SettingsModel.confirmReset("Change the Myarc Disk Controller's chip to the \(newValue ? "WD1772" : "WD1770")?") else { return }
                myarcWD1772 = newValue
                SettingsModel.setDiskController(.myarcDDCC)
            }
        })
    }

    /// A new choice resets the console, so it's asked first; on Cancel the radio group stays put.
    /// The alert runs after the click is handled, not inside the binding's setter.
    private var diskControllerSelection: Binding<DiskController> {
        Binding(get: { diskController }, set: { newValue in
            guard newValue != diskController else { return }
            DispatchQueue.main.async {
                guard newValue == .none || !SettingsModel.reportCRUConflict(diskController: newValue),
                      SettingsModel.confirmDiskControllerChange(newValue) else { return }
                diskController = newValue
                SettingsModel.setDiskController(newValue)
            }
        })
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                Picker("Disk Controller:", selection: diskControllerSelection) {
                    ForEach(DiskController.allCases) { controller in
                        Text(controller.title).tag(controller)
                    }
                }
                .automationPickerStyle()
                .fixedSize()
                if (tipiCRUAddress == 0x1100 && diskController != .hx5102) {
                    Text("The TIPI is at CRU >1100 (Settings > TIPI), in the disk controller's place. Move it to fit a controller.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if (diskController == .corcomp || diskController == .corcompRevA) {
                    let dsrs = CorCompDiskController.dsrs(revA: diskController == .corcompRevA)
                    Picker("DSR:", selection: corcompDSRSelection) {
                        ForEach(dsrs, id: \.name) { dsr in
                            Text(dsr.title).tag(dsr.name)
                                .selectionDisabled(!CorCompDiskController.hasROMs(dsr))
                        }
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    if (!dsrs.allSatisfy(CorCompDiskController.hasROMs)) {
                        Text("The first DSR is MAME's. The others need their .bin files in the ROMs folder (see Settings > ROMs).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(0..<CorCompDiskController.driveCount, id: \.self) { drive in
                        Picker("DSK\(drive + 1) head step:", selection: corcompHeadStep(drive)) {
                            ForEach(0..<4, id: \.self) { Text(CorCompDiskController.headStepTitles[$0]).tag($0) }
                        }
                        .automationPickerStyle()
                        .fixedSize()
                    }
                }
                if (diskController == .myarcDDCC) {
                    Picker("Controller chip:", selection: myarcChipSelection) {
                        Text("WD1770").tag(false)
                        Text("WD1772").tag(true)
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    Toggle("Turbo switch", isOn: $myarcTurbo)
                    ForEach(0..<MyarcDiskController.driveCount, id: \.self) { drive in
                        Picker("DSK\(drive + 1) head step:", selection: myarcHeadStep(drive)) {
                            Text("6 ms").tag(false)
                            Text(myarcWD1772 ? "2 ms" : "20 ms").tag(true)
                        }
                        .automationPickerStyle()
                        .fixedSize()
                    }
                }
                if (diskController == .hx5102 && !(consoleModel.isTI998 && consoleModel.isAvailable)) {
                    if (consoleModel.isAvailable && (consoleModel.hasTMS9995 || consoleModel.isSGCPU)) {
                        NotFittedLabel("The HX5102 plugs into a TI-99/8, or a TI-99/4A's Hexbus Interface, so it isn't connected to this console.")
                    } else if (!BIOSStore.shared.isAvailable(.hexbus)) {
                        NotFittedLabel("On a TI-99/4A, the HX5102 needs the Hexbus Interface's DSR (hexbus-4a-dsr.bin) in the ROMs folder, so it isn't connected.")
                    }
                }
                if (diskController == .bwg) {
                    if (consoleModel.isGeneve && consoleModel.isAvailable) {
                        NotFittedLabel("The BwG's wait states don't work in a Geneve, so it isn't fitted there.")
                    }
                    Picker("Head step:", selection: $bwgSlowStep) {
                        Text("6 ms").tag(false)
                        Text("20 ms").tag(true)
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    Picker("Drives:", selection: $bwgDrives) {
                        Text("DSK1").tag(1)
                        ForEach(2...BwGDiskController.driveCount, id: \.self) { Text("DSK1–DSK\($0)").tag($0) }
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    Toggle("Show date and time", isOn: $bwgShowClock)
                    Text("The card's DIP switches; it reads them when the console is reset.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("All the cards sit at CRU >1100, so only one is fitted. The TI Disk Controller (FD1771) has single-density drives DSK1–DSK3 and runs software that programs its chip directly, such as copy-protected disks. The CorComp cards (WD2793, Rev A WD1773), the Myarc Disk Controller (WD1770 or WD1772) and SNUG's BwG (WD1773) have double-density drives DSK1–DSK4. The Myarc HFDC has floppy drives DSK1–DSK4 and hard disks WDS1–WDS3. TI's HX5102 isn't a card but a drive for the Hexbus, DSK1–DSK4: the TI-99/8 has a Hexbus port, and a TI-99/4A gets TI's Hexbus Interface (CRU >1700) with it. Changing this resets the console.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if (consoleModel.isTI998 && consoleModel.isAvailable && diskController != .hx5102) {
                    Text("The TI-99/8's Extended BASIC II stops at a blank screen while a TI-99/4A disk controller is fitted, as in MAME: it keeps its file requests outside VDP memory, where the controller looks for them. Cartridges can use the controller. For BASIC II, choose the HX5102 Hexbus Drive.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()
                    .padding(.vertical, 6)
                IDESettingsGroup()
                Divider()
                    .padding(.vertical, 6)
                SCSISettingsGroup()
                Divider()
                    .padding(.vertical, 6)
                CF7SettingsGroup()
                    .notOnGeneve(norSGCPU: true)
                NotOnGeneveCaption(what: "CompactFlash adapters plug into a TI console.",
                                   sgcpu: "CompactFlash adapters plug into a TI console.",
                                   ti998: "CompactFlash adapters plug into a TI-99/4A.")
                Spacer().frame(height: 10)

                Text("Insert and eject disk images from the Disks menu. Floppy images can be V9T9 sector dumps (.dsk), PC99 track dumps (.dsk, .tdf), or HFE flux images (.hfe); hard disks are uncompressed MAME CHD images (.chd). Each floppy drive takes the type its image needs: 40-track 5.25\", 80-track 5.25\", or 3.5\" high density.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer()
            })

            Spacer()
        }
    }
}


/// The CompactFlash adapter: none, CF7+ or nanoPEB, its CRU base (each resets the console) and its card.
struct CF7SettingsGroup: View {
    @AppStorage(CF7Card.adapterKey) var adapterName = ""
    @AppStorage(CF7Card.cruBaseKey) var cruBase = Int(CF7Card.defaultCRUBase)
    private var disks: DiskDrivesModel { DiskDrivesModel.shared }
    private var adapter: CF7Card.Adapter? { CF7Card.Adapter(rawValue: adapterName).flatMap { $0.hasROM ? $0 : nil } }

    var body: some View {
        Picker("CompactFlash adapter:", selection: Binding(get: { adapter }, set: {
            SettingsModel.switchCF7(CF7Card.Configuration(adapter: $0, cruBase: CF7Card.defaultCRUBase))
        })) {
            Text("None").tag(CF7Card.Adapter?.none)
            ForEach(CF7Card.Adapter.allCases) { Text($0.name).tag(CF7Card.Adapter?.some($0)) }
        }
        .automationPickerStyle()
        .fixedSize()
        .help("The CF7+ and nanoPEB keep DSK1–DSK3 in 400K volumes on a CompactFlash card; CALL MOUNT(drive,volume) picks them. The nanoPEB also has a serial port, RS232, in RS232/PIO card 1's place.")
        if adapter != nil {
            Picker("CRU Address:", selection: Binding(get: { cruBase }, set: {
                SettingsModel.switchCF7(CF7Card.Configuration(adapter: adapter, cruBase: UInt16($0)))
            })) {
                ForEach(SettingsModel.tipiCRUChoices, id: \.self) { Text(String(format: ">%04X", Int($0))).tag(Int($0)) }
            }
            .automationPickerStyle()
            .fixedSize()
            HStack {
                Text("Card:")
                Text(disks.cfName ?? "Empty")
                    .foregroundStyle(disks.cfName == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 220, alignment: .leading)
                Button("Insert…") { disks.chooseCF() }
                if let url = disks.cfURL { RevealButton(url: url) }
                Button("Eject") { disks.ejectCF() }
                    .disabled(disks.cfName == nil)
                Button("New…") { disks.newCFImage() }
            }
            Text("The real adapters are at CRU >1100, the disk controller's place, and CFMGR only works there. The card at the lowest address answers DSK1–DSK3.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}


/// The Nouspikel IDE card: on/off, CRU base, clock chip (each resets the console), its two drives and its SRAM.
struct IDESettingsGroup: View {
    @AppStorage(NouspikelIDE.enabledKey) var enabled = false
    @AppStorage(NouspikelIDE.cruBaseKey) var cruBase = Int(NouspikelIDE.defaultCRUBase)
    @AppStorage(NouspikelIDE.clockKey) var clock = NouspikelIDE.ClockChip.bq4847.rawValue
    private var disks: DiskDrivesModel { DiskDrivesModel.shared }

    private func resetting<T: Equatable>(_ value: Binding<T>, _ question: @escaping (T) -> String,
                                         conflicts: ((T) -> Bool)? = nil) -> Binding<T> {
        Binding(get: { value.wrappedValue }, set: { newValue in
            guard newValue != value.wrappedValue else { return }
            DispatchQueue.main.async {
                if let conflicts, conflicts(newValue) { return }
                guard SettingsModel.confirmResettingChange(question(newValue)) else { return }
                value.wrappedValue = newValue
                TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
            }
        })
    }

    /// Turning the card on moves it to a free base first (a TIPI at >1000)
    private var enabledSelection: Binding<Bool> {
        Binding(get: { enabled }, set: { newValue in
            guard newValue != enabled else { return }
            DispatchQueue.main.async {
                let base = newValue ? SettingsModel.freeIDECRU(preferred: UInt16(cruBase)) : UInt16(cruBase)
                if newValue && SettingsModel.reportCRUConflict(ideCRU: base) { return }
                guard SettingsModel.confirmResettingChange(newValue ? String(format: "Fit the IDE card at CRU >%04X?", Int(base))
                                                                    : "Remove the IDE card?") else { return }
                cruBase = Int(base)
                enabled = newValue
                TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
            }
        })
    }

    var body: some View {
        Picker("IDE card:", selection: enabledSelection) {
            Text("Off").tag(false)
            Text("Nouspikel IDE").tag(true)
        }
        .automationPickerStyle()
        .fixedSize()
        .help("Thierry Nouspikel's IDE card: two drives (IDE1–IDE8 with partitions), a clock, and 512K of battery-backed SRAM that holds its DSR. Load the DSR with its loader (IDELOAD); the SRAM is kept between launches.")
        if enabled {
            Picker("CRU Address:", selection: resetting($cruBase, { String(format: "Move the IDE card to CRU >%04X?", $0) },
                                                        conflicts: { SettingsModel.reportCRUConflict(ideCRU: UInt16($0)) })) {
                ForEach(SettingsModel.tipiCRUChoices, id: \.self) { Text(String(format: ">%04X", Int($0))).tag(Int($0)) }
            }
            .automationPickerStyle()
            .fixedSize()
            Picker("Clock chip:", selection: resetting($clock, { "Change the IDE card's clock to the \(NouspikelIDE.ClockChip(rawValue: $0)?.name ?? "")?" })) {
                ForEach(NouspikelIDE.ClockChip.allCases) { Text($0.name).tag($0.rawValue) }
            }
            .automationPickerStyle()
            .fixedSize()
            .help("IDE DSR v18 uses the bq4847 or the bq4852. The bq4842 and bq4852 hold the SRAM themselves (128K or 512K).")
            ForEach(0..<2, id: \.self) { index in
                HStack {
                    Text("\(DiskDrivesModel.ideDriveNames[index]):")
                    Text(disks.ideNames[index] ?? "Empty")
                        .foregroundStyle(disks.ideNames[index] == nil ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 220, alignment: .leading)
                    ChooseButtons(path: disks.ideURL(index)?.path) { disks.chooseIDE(index) }
                    Button("Eject") { disks.ejectIDE(index) }
                        .disabled(disks.ideNames[index] == nil)
                }
            }
            HStack {
                Button("New IDE Image…") { disks.newIDEImage() }
                Button("Import SRAM…") { importSRAM() }
                Button("Clear SRAM…") { clearSRAM() }
            }
            Text("Drives are raw images (.img, .hda) or MAME CHDs with 512-byte sectors; the DSR reads them at power-up, so reset after changing one. New IDE Image makes an empty volume, ready to use.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func importSRAM() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Import IDE Card SRAM"
        panel.prompt = "Import"
        guard let url = Automation.run(panel).first, let data = try? Data(contentsOf: url) else { return }
        guard SettingsModel.confirmResettingChange("Replace the IDE card's SRAM with \(url.lastPathComponent)?") else { return }
        TMS9900CPU.shared.resetSystem {
            MemoryBus.shared.ide.load(data.prefix(NouspikelIDE.sramSize))
            MemoryBus.shared.fitMemoryCards()
        }
        Automation.report("Imported IDE SRAM \(url.lastPathComponent)")
    }

    private func clearSRAM() {
        guard SettingsModel.confirmResettingChange("Erase the IDE card's SRAM (its DSR)?") else { return }
        TMS9900CPU.shared.resetSystem {
            MemoryBus.shared.ide.clear()
            MemoryBus.shared.fitMemoryCards()
        }
    }
}


/// The WHT SCSI host adapter: on/off, CRU base and DSR version (each resets the console). Its devices are in the Disks menu.
struct SCSISettingsGroup: View {
    @AppStorage(WHTSCSI.enabledKey) var enabled = false
    @AppStorage(WHTSCSI.cruBaseKey) var cruBase = Int(WHTSCSI.defaultCRUBase)
    @AppStorage(WHTSCSI.versionKey) var version = WHTSCSI.versions[0].name
    @AppStorage(WHTSCSI.blockModeKey) var blockMode = false

    private func apply(_ question: String, _ change: @escaping (inout WHTSCSI.Configuration) -> Void) {
        DispatchQueue.main.async {
            var config = WHTSCSI.Configuration.saved
            change(&config)
            guard config != .saved else { return }
            if config.isEnabled && SettingsModel.reportCRUConflict(scsiCRU: config.cruBase) { return }
            guard SettingsModel.confirmResettingChange(question) else { return }
            config.save()
            TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
        }
    }

    var body: some View {
        let hasROM = WHTSCSI.hasROM
        Picker("SCSI card:", selection: Binding(get: { enabled && hasROM }, set: { on in
            // Turning the card on moves it to a free base first
            let base = on ? SettingsModel.freeSCSICRU(preferred: UInt16(cruBase)) : UInt16(cruBase)
            apply(on ? String(format: "Fit the SCSI card at CRU >%04X?", Int(base)) : "Remove the SCSI card?") {
                $0.isEnabled = on
                $0.cruBase = base
            }
        })) {
            Text("Off").tag(false)
            Text("Western Horizon SCSI").tag(true)
        }
        .automationPickerStyle()
        .fixedSize()
        .disabled(!hasROM)
        .help("The Western Horizon Technologies SCSI host adapter: hard disks and CD-ROMs at SCSI IDs 0–6, which its DSR calls SCS1–SCS7.")
        if !hasROM {
            Text("Needs its DSR in the ROMs folder: ti99_whtscsi.zip (1.5) or the 64K 1.6b .bin.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if enabled {
            Picker("CRU Address:", selection: Binding(get: { cruBase }, set: { base in
                apply(String(format: "Move the SCSI card to CRU >%04X?", base)) { $0.cruBase = UInt16(base) }
            })) {
                ForEach(SettingsModel.tipiCRUChoices, id: \.self) { Text(String(format: ">%04X", Int($0))).tag(Int($0)) }
            }
            .automationPickerStyle()
            .fixedSize()
            Picker("DSR:", selection: Binding(get: { version }, set: { name in
                apply("Change the SCSI card's DSR to \(name)?") { $0.version = name }
            })) {
                ForEach(WHTSCSI.versions.filter { BIOSStore.shared.data($0.rom) != nil || $0.name == version }, id: \.name) { Text($0.name).tag($0.name) }
            }
            .automationPickerStyle()
            .fixedSize()
            if version == "1.6b" {
                Toggle("Block mode transfers (SW2-1)", isOn: Binding(get: { blockMode }, set: { on in
                    apply("Turn the SCSI card's block mode switch \(on ? "on" : "off")?") { $0.blockMode = on }
                }))
                .help("DSR 1.6b moves sectors with the controller's block mode DMA when this switch is on, and by programmed I/O when it is off.")
            }
            Button("New SCSI Image…") { DiskDrivesModel.shared.newSCSIImage() }
            Text("Insert devices from the Disks menu: raw images (.img, .hda) or MAME CHDs with 512-byte sectors, and CDs as .iso or .cue. The DSR also answers to WDS1–WDS8; the HFDC's WDS1–WDS3 come first when its CRU address is lower.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}


struct DebugSettingsView: View {
    @AppStorage(SettingsModel.debugInstructions) var debugInstructions = false
    @AppStorage(SettingsModel.debugVDP) var debugVDP = false
    @AppStorage(SettingsModel.debugMemoryBus) var debugMemoryBus = false
    @AppStorage(SettingsModel.debugCRU) var debugCRU = false
    @AppStorage(SettingsModel.debugSound) var debugSound = false
    @AppStorage(SettingsModel.debugSpeech) var debugSpeech = false
    @AppStorage(SettingsModel.debugModules) var debugModules = false
    @AppStorage(SettingsModel.debugTIPI) var debugTIPI = false
    @AppStorage(SettingsModel.debugHFDC) var debugHFDC = false

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                Text("Warning: Enabling debugging can dramatically slow emulation").bold()
                
                Toggle("CPU Instructions", isOn: $debugInstructions)
                    .onChange(of: debugInstructions) { oldValue, newValue in
                        SettingsModel.setDebugInstructions(newValue)
                    }
                
                Toggle("VDP", isOn: $debugVDP)
                    .onChange(of: debugVDP) { oldValue, newValue in
                        SettingsModel.setDebugVDP(newValue)
                    }

                Toggle("Memory Bus", isOn: $debugMemoryBus)
                    .onChange(of: debugMemoryBus) { oldValue, newValue in
                        SettingsModel.setDebugMemoryBus(newValue)
                    }

                Toggle("CRU", isOn: $debugCRU)
                    .onChange(of: debugCRU) { oldValue, newValue in
                        SettingsModel.setDebugCRU(newValue)
                    }

                Toggle("Sound", isOn: $debugSound)
                    .onChange(of: debugSound) { oldValue, newValue in
                        SettingsModel.setDebugSound(newValue)
                    }

                Toggle("Speech", isOn: $debugSpeech)
                    .onChange(of: debugSpeech) { oldValue, newValue in
                        SettingsModel.setDebugSpeech(newValue)
                    }

                Toggle("Modules", isOn: $debugModules)
                    .onChange(of: debugModules) { oldValue, newValue in
                        SettingsModel.setDebugModules(newValue)
                    }

                Toggle("TIPI", isOn: $debugTIPI)
                    .onChange(of: debugTIPI) { oldValue, newValue in
                        SettingsModel.setDebugTIPI(newValue)
                    }

                Toggle("HFDC", isOn: $debugHFDC)
                    .onChange(of: debugHFDC) { oldValue, newValue in
                        SettingsModel.setDebugHFDC(newValue)
                    }
                
                Spacer().frame(height: 20)
                
                Button("Show Logs Folder in Finder") {
                    let logsUrl = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("Logs", isDirectory: true)
                    NSWorkspace.shared.activateFileViewerSelecting([logsUrl])
                }
                
                Spacer()
            })
            
            Spacer()
        }
    }
}


#Preview {
    SettingsView()
}


/// The memory expansion (None, 32k, SuperAMS, Myarc card) and the Horizon RAMdisk. Every change
/// resets the console, so software sizes the memory at start-up and finds the DSRs.
struct MemoryExpansionSettingsView: View {
    @AppStorage(SettingsModel.memory32kEnabled) var memory32kEnabled = true
    @AppStorage(SettingsModel.samsEnabled) var samsEnabled = false
    @AppStorage(SettingsModel.samsSize) var samsSize = 1
    @AppStorage(SettingsModel.myarcMemSize) var myarcMemSize = 0
    @AppStorage(SettingsModel.myarcMemCRUBase) var myarcMemCRUBase = Int(MyarcMemory.defaultCRUBase)
    @AppStorage(SettingsModel.myarcMemKeepRAM) var myarcMemKeepRAM = false
    @AppStorage(SettingsModel.corcompMemSize) var corcompMemSize = 0
    @AppStorage(SettingsModel.corcompMemCRUBase) var corcompMemCRUBase = Int(CorCompMemory.defaultCRUBase)
    @AppStorage(SettingsModel.corcompMemVersion) var corcompMemVersion = CorCompMemory.versions[0].name
    @AppStorage(SettingsModel.corcompMemKeepRAM) var corcompMemKeepRAM = false
    @AppStorage(SettingsModel.foundationMemEnabled) var foundationMemEnabled = false
    @AppStorage(SettingsModel.foundationMemVersion) var foundationMemVersion = FoundationMemory.versions[0].name
    @AppStorage(HorizonRAMDisk.enabledKey) var horizonEnabled = false
    @AppStorage(HorizonRAMDisk.cruBaseKey) var horizonCRUBase = Int(HorizonRAMDisk.defaultCRUBase)
    @AppStorage(HorizonRAMDisk.chipSizeKey) var horizonChipSize = 128
    @AppStorage(HorizonRAMDisk.chipCountKey) var horizonChipCount = HorizonRAMDisk.defaultChipCount
    @AppStorage(HorizonRAMDisk.dsr32KKey) var horizonDSR32K = false
    @AppStorage(HorizonRAMDisk.opt32KKey) var horizon32K = false
    @AppStorage(HorizonRAMDisk.ramboKey) var horizonRAMBO = false
    @AppStorage(HorizonRAMDisk.splitKey) var horizonSplit = HorizonRAMDisk.Split.single
    @AppStorage(HorizonRAMDisk.phoenixCRUBaseKey) var horizonPhoenixCRUBase = Int(HorizonRAMDisk.phoenixCRUChoices[0])
    @AppStorage(HorizonRAMDisk.hiddenKey) var horizonHidden = false

    /// The memory expansion as one choice. The SuperAMS and the other cards replace the 32k
    /// expansion, so with them chosen the 32k setting stays on and is simply unused.
    private enum MemoryExpansion: Hashable, Identifiable {
        case none, memory32k
        case sams(megabytes: Int)
        case myarc(kilobytes: Int)
        case corcomp(kilobytes: Int)
        case foundation

        static let allCases: [MemoryExpansion] =
            [.none, .memory32k] + SAMSMemory.sizesInMB.map { .sams(megabytes: $0) }
            + MyarcMemory.sizesInKB.map { .myarc(kilobytes: $0) }
            + CorCompMemory.sizesInKB.map { .corcomp(kilobytes: $0) } + [.foundation]

        var id: Self { self }

        var title: String {
            switch self {
            case .none:                  return "None"
            case .memory32k:             return "32k"
            case .sams(let megabytes):   return "\(megabytes)MB SuperAMS"
            case .myarc(let kilobytes):  return "Myarc \(kilobytes)K"
            case .corcomp(let kilobytes): return "CorComp \(kilobytes)K"
            case .foundation:            return "Foundation 128K"
            }
        }
    }

    private static var hasMyarcROM: Bool { BIOSStore.shared.data(.myarcMemDSR) != nil }
    /// The version `CorCompMemory.loadDSR` uses: the preferred one, or the other when it's missing.
    private static func loadedCorCompVersion(_ preferred: String) -> String {
        let found = CorCompMemory.versions.filter { BIOSStore.shared.data($0.rom) != nil }.map(\.name)
        return found.contains(preferred) ? preferred : found.first ?? preferred
    }

    private static var hasFoundationROM: Bool { FoundationMemory.available(preferred: "") != nil }
    private static var hasCorCompROM: Bool { CorCompMemory.versions.contains { BIOSStore.shared.data($0.rom) != nil } }

    /// The expansion the settings describe now.
    private var currentMemoryExpansion: MemoryExpansion {
        if MyarcMemory.sizesInKB.contains(myarcMemSize) { return .myarc(kilobytes: myarcMemSize) }
        if CorCompMemory.sizesInKB.contains(corcompMemSize) { return .corcomp(kilobytes: corcompMemSize) }
        if foundationMemEnabled { return .foundation }
        if samsEnabled { return .sams(megabytes: SAMSMemory.sizesInMB.contains(samsSize) ? samsSize : 1) }
        return memory32kEnabled ? .memory32k : .none
    }

    private var memoryExpansion: Binding<MemoryExpansion> {
        Binding(
            get: { currentMemoryExpansion },
            set: { expansion in
                guard expansion != currentMemoryExpansion else { return }
                // Asked after the click is handled; the reset lets software size the new card at start-up
                DispatchQueue.main.async {
                    var sams = false, myarcSize: Int? = nil, corcompSize: Int? = nil
                    if case .sams = expansion { sams = true }
                    if case .myarc(let kilobytes) = expansion { myarcSize = kilobytes }
                    if case .corcomp(let kilobytes) = expansion { corcompSize = kilobytes }
                    let myarcBase = SettingsModel.freeMyarcCRU(preferred: UInt16(myarcMemCRUBase))
                    let corcompBase = SettingsModel.freeCorCompCRU(preferred: UInt16(corcompMemCRUBase))
                    if SettingsModel.reportCRUConflict(samsEnabled: sams,
                                                       myarcCRU: myarcSize.map { _ in myarcBase },
                                                       corcompCRU: corcompSize.map { _ in corcompBase },
                                                       foundation: expansion == .foundation) { return }
                    let movesMyarc = myarcSize != nil && Int(myarcBase) != myarcMemCRUBase
                    let movesCorComp = corcompSize != nil && Int(corcompBase) != corcompMemCRUBase
                    let drops32K = horizon32K && expansion != .none
                    guard SettingsModel.confirmResettingChange("Change the memory expansion to \(expansion.title)?"
                                                               + (movesMyarc ? " It goes at CRU \(base(Int(myarcBase))), as >\(String(format: "%04X", myarcMemCRUBase)) is taken." : "")
                                                               + (movesCorComp ? " It goes at CRU \(base(Int(corcompBase))) (DSK6), as >\(String(format: "%04X", corcompMemCRUBase)) is taken." : "")
                                                               + (drops32K ? " The Horizon's 32K is turned off." : "")) else { return }
                    if movesMyarc { myarcMemCRUBase = Int(myarcBase) }
                    if movesCorComp { corcompMemCRUBase = Int(corcompBase) }
                    memory32kEnabled = (expansion != .none)
                    if case .sams(let megabytes) = expansion { samsSize = megabytes }
                    samsEnabled = sams
                    myarcMemSize = myarcSize ?? 0
                    corcompMemSize = corcompSize ?? 0
                    foundationMemEnabled = (expansion == .foundation)
                    if drops32K { horizon32K = false }
                    let has32k = memory32kEnabled, size = samsSize
                    TMS9900CPU.shared.resetSystem {
                        SettingsModel.setMemory32kEnabled(has32k)
                        SettingsModel.setSAMSSize(size)
                        SettingsModel.setSAMSEnabled(sams)
                        MemoryBus.shared.fitMemoryCards()
                    }
                }
            })
    }

    /// A setting that refits the cards: asked first, as it resets the console. `conflicts` reports
    /// a CRU clash and returns true to refuse.
    private func resetting<T: Equatable>(_ value: Binding<T>, _ question: @escaping (T) -> String,
                                         conflicts: ((T) -> Bool)? = nil) -> Binding<T> {
        Binding(get: { value.wrappedValue }, set: { newValue in
            guard newValue != value.wrappedValue else { return }
            DispatchQueue.main.async {
                if let conflicts, conflicts(newValue) { return }
                guard SettingsModel.confirmResettingChange(question(newValue)) else { return }
                value.wrappedValue = newValue
                TMS9900CPU.shared.resetSystem { MemoryBus.shared.fitMemoryCards() }
            }
        })
    }

    private func base(_ value: Int) -> String { String(format: ">%04X", value) }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading) {
                Picker("Memory Expansion:", selection: memoryExpansion) {
                    ForEach(MemoryExpansion.allCases) { expansion in
                        if case .myarc = expansion {
                            Text(expansion.title).tag(expansion)
                                .selectionDisabled(!Self.hasMyarcROM)
                        } else if case .corcomp = expansion {
                            Text(expansion.title).tag(expansion)
                                .selectionDisabled(!Self.hasCorCompROM)
                        } else if case .foundation = expansion {
                            Text(expansion.title).tag(expansion)
                                .selectionDisabled(!Self.hasFoundationROM)
                        } else {
                            Text(expansion.title).tag(expansion)
                        }
                    }
                }
                .automationPickerStyle()
                .fixedSize()
                .notOnGeneve(norSGCPU: true)
                .help("The SuperAMS and the Myarc, CorComp and Foundation cards replace the 32k expansion; the Myarc and CorComp cards' DSRs add a RAM disk, and the Foundation's DSR makes files of the RAM past 32K (MEM96 or DSKX) or a RAM disk of it (RD), depending on the DSR")
                NotOnGeneveCaption(what: "It has its own 512K, and 64K of faster RAM.",
                                   sgcpu: "It has its own mapper and 1 MB.", ti998: "It has its own mapper and 64K.")
                if !Self.hasMyarcROM {
                    Text("The Myarc card needs \(BIOSStore.ROMSet.myarcMem.zipName) in the ROMs folder.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if MyarcMemory.sizesInKB.contains(myarcMemSize) {
                    Picker("Myarc CRU Address:", selection: resetting($myarcMemCRUBase, { "Move the Myarc card to CRU \(base($0))?" },
                                                                    conflicts: { SettingsModel.reportCRUConflict(myarcCRU: UInt16($0)) })) {
                        ForEach(MyarcMemory.cruChoices, id: \.self) { Text(base(Int($0))).tag(Int($0)) }
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    .help("The original card answers >1000; a revised one has a jumper for >1000 or >1900. The DSR, written for >1000, is patched for the address chosen.")
                    HStack {
                        Toggle("Keep RAM when off", isOn: resetting($myarcMemKeepRAM, { $0 ? "Keep the Myarc card's RAM in a file? Its saved RAM is loaded now." : "Stop keeping the Myarc card's RAM?" }))
                            .help("A later card kept its RAM disk with the console off, on its own external power supply. TiMac saves the RAM to a file and loads it at launch.")
                        Button("Clear RAM…") { clearMyarcRAM() }
                    }
                }
                if !Self.hasCorCompROM {
                    Text("The CorComp card needs its DSR (v3.1 or v2.42, a 16K .bin) in the ROMs folder.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if CorCompMemory.sizesInKB.contains(corcompMemSize) {
                    Picker("CorComp CRU Address:", selection: resetting($corcompMemCRUBase, { "Move the CorComp card to CRU \(base($0))?" },
                                                                      conflicts: { SettingsModel.reportCRUConflict(corcompCRU: UInt16($0)) })) {
                        ForEach(CorCompMemory.cruChoices, id: \.self) {
                            Text(base(Int($0)) + ($0 == 0x1400 ? " (DSK6)" : "")).tag(Int($0))
                        }
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    .help("The card's jumper: >1000, or >1400 for a second card, which is always DSK6.")
                    Picker("CorComp DSR:", selection: resetting(Binding(get: { Self.loadedCorCompVersion(corcompMemVersion) },
                                                                        set: { corcompMemVersion = $0 }),
                                                                { "Use the CorComp DSR v\($0)?" })) {
                        ForEach(CorCompMemory.versions, id: \.name) { version in
                            Text("v" + version.name).tag(version.name)
                                .selectionDisabled(BIOSStore.shared.data(version.rom) == nil)
                        }
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    HStack {
                        Toggle("Keep RAM when off", isOn: resetting($corcompMemKeepRAM, { $0 ? "Keep the CorComp card's RAM in a file? Its saved RAM is loaded now." : "Stop keeping the CorComp card's RAM?" }))
                            .help("The card's power pack kept its RAM disk with the console off. TiMac saves the RAM to a file and loads it at launch.")
                        Button("Clear RAM…") { clearCorCompRAM() }
                    }
                }

                if !Self.hasFoundationROM {
                    Text("The Foundation card needs its DSR (an 8K .bin or .rom file) in the ROMs folder.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if foundationMemEnabled {
                    Picker("Foundation DSR:", selection: resetting(Binding(get: { FoundationMemory.available(preferred: foundationMemVersion) ?? foundationMemVersion },
                                                                           set: { foundationMemVersion = $0 }),
                                                                   { name in "Use the Foundation DSR \(FoundationMemory.versions.first { $0.name == name }?.title ?? name)?" })) {
                        ForEach(FoundationMemory.versions, id: \.name) { version in
                            Text(version.title).tag(version.name)
                                .selectionDisabled(BIOSStore.shared.data(version.rom) == nil)
                        }
                    }
                    .automationPickerStyle()
                    .fixedSize()
                    .help("What the card's ROM makes of the RAM past 32K: files of records (MEM96), a RAM disk of three files (DSKX), or Myarc's RAM disk (RD), which also loads Myarc Extended BASIC II. Each lays out the RAM its own way.")
                }

                Divider()
                    .padding(.vertical, 6)

                horizonGroup
                Spacer()
            }
            Spacer()
        }
    }

    @ViewBuilder private var horizonGroup: some View {
        Picker("Horizon RAMdisk:", selection: resetting($horizonEnabled, { $0 ? "Fit the Horizon 4000B RAMdisk?" : "Remove the Horizon RAMdisk?" },
                                                       conflicts: { enabled in horizonConflict { $0.isEnabled = enabled } })) {
            Text("Off").tag(false)
            Text("Horizon 4000B").tag(true)
        }
        .automationPickerStyle()
        .fixedSize()
        .help("Battery-backed RAM in 2K pages at >5800, with its DSR (the ROS) in RAM at >4000; install a ROS with its CFG program. The RAM is kept between launches.")
        if horizonEnabled {
            Picker("Split:", selection: resetting($horizonSplit, { $0 == .single ? "Make the Horizon one card again?" : "Split the Horizon in two?" },
                                                  conflicts: { split in horizonConflict { $0.split = split } })) {
                ForEach(HorizonRAMDisk.Split.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .automationPickerStyle()
            .fixedSize()
            .help("Each half has 16 of the 32 chip sockets and 16K of the ROS chip. Two RAMdisks: at two CRU addresses. Phoenix: at one, for old Geneve software; the CRU bits it writes pick the half.")
            if (horizonSplit != .phoenix) {
                Picker("CRU Address:", selection: resetting($horizonCRUBase, { "Move the Horizon to CRU \(base($0))?" },
                                                            conflicts: { cru in horizonConflict { $0.cruBase = UInt16(cru) } })) {
                    ForEach(SettingsModel.tipiCRUChoices, id: \.self) { Text(base(Int($0))).tag(Int($0)) }
                }
                .automationPickerStyle()
                .fixedSize()
            }
            if (horizonSplit != .single) {
                Picker("Phoenix CRU Address:", selection: resetting($horizonPhoenixCRUBase, { "Move the Horizon's Phoenix CRU address to \(base($0))?" },
                                                                    conflicts: { cru in horizonConflict { $0.phoenixCRUBase = UInt16(cru) } })) {
                    ForEach(HorizonRAMDisk.phoenixCRUChoices, id: \.self) { Text(base(Int($0))).tag(Int($0)) }
                }
                .automationPickerStyle()
                .fixedSize()
                if (horizonChipCount <= 8) {
                    Text("The first 8 chips are the Phoenix half's, so the other half has no RAM.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Picker("RAM chips:", selection: resetting($horizonChipSize, { "Change the Horizon's chips to \($0)Kx8?" })) {
                ForEach(HorizonRAMDisk.chipSizesInKB, id: \.self) { Text("\($0)Kx8").tag($0) }
            }
            .automationPickerStyle()
            .fixedSize()
            Picker("Number of chips:", selection: resetting($horizonChipCount, { "Fit \($0) chips in the Horizon?" })) {
                ForEach(HorizonRAMDisk.chipCounts, id: \.self) { count in
                    Text("\(count) (\(Self.sizeText(HorizonRAMDisk.ramSize(chipSizeInKB: horizonChipSize, chipCount: count))))").tag(count)
                }
            }
            .automationPickerStyle()
            .fixedSize()
            if (horizonSplit == .single) {
                Picker("ROS:", selection: resetting($horizonDSR32K, { "Change the Horizon's ROS to \($0 ? "32K" : "8K")?" })) {
                    Text("8K").tag(false)
                    Text("32K").tag(true)
                }
                .automationPickerStyle()
                .fixedSize()
            }
            Toggle("32K expansion on the card", isOn: resetting($horizon32K, { $0 ? "Use the Horizon's 32K expansion?" : "Turn off the Horizon's 32K expansion?" }))
                .disabled(currentMemoryExpansion != .none && !horizon32K)
                .help(currentMemoryExpansion == .none ? "RAM at >2000 and >A000 on the Horizon"
                                                      : "Only with Memory Expansion None: two expansions would both answer")
            Toggle("RAMBO", isOn: resetting($horizonRAMBO, { $0 ? "Turn on RAMBO?" : "Turn off RAMBO?" }))
                .help("CRU bit 15 maps four pages at >6000->7FFF, over the cartridge (writes still reach the cartridge)")
            Toggle("Hide switch", isOn: Binding(get: { horizonHidden }, set: { hidden in
                horizonHidden = hidden
                TMS9900CPU.shared.synchronized { MemoryBus.shared.hideHorizon(hidden) }
            }))
            .help("Takes the RAMdisk off the bus at once, without a reset, for starting without a damaged ROS. Its RAM is kept, and its 32K expansion stays on.")
            HStack {
                Button("Clear RAM…") { clearHorizonRAM() }
                Button("Save RAM…") { saveHorizonRAM() }
                    .help("Save the RAM and the ROS to a file, in MAME's horizon nvram format")
                Button("Restore RAM…") { restoreHorizonRAM() }
                    .help("Replace the RAM and the ROS with a saved file (MAME's horizon nvram works too, with the same chips and ROS size)")
            }
            // The card's page and latches change as software runs
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(TMS9900CPU.shared.synchronized { MemoryBus.shared.horizon.statusText })
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    static func sizeText(_ bytes: Int) -> String {
        bytes >= 0x100000 && bytes % 0x100000 == 0 ? "\(bytes / 0x100000) MB" : "\(bytes / 1024)K"
    }

    /// Reports a CRU clash the Horizon would have with `change`
    private func horizonConflict(_ change: (inout HorizonRAMDisk.Configuration) -> Void) -> Bool {
        var config = HorizonRAMDisk.Configuration.saved
        change(&config)
        return SettingsModel.reportCRUConflict(horizon: config)
    }

    private func clearMyarcRAM() {
        guard SettingsModel.confirmResettingChange("Erase the Myarc card's RAM?") else { return }
        TMS9900CPU.shared.resetSystem { MemoryBus.shared.myarcMemory.clear() }
    }

    private func clearCorCompRAM() {
        guard SettingsModel.confirmResettingChange("Erase the CorComp card's RAM?") else { return }
        TMS9900CPU.shared.resetSystem { MemoryBus.shared.corcompMemory.clear() }
    }

    private func clearHorizonRAM() {
        guard SettingsModel.confirmResettingChange("Erase the Horizon's RAM and ROS?") else { return }
        TMS9900CPU.shared.resetSystem { MemoryBus.shared.horizon.clear() }
    }

    private func saveHorizonRAM() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "Save Horizon RAM"
        panel.prompt = "Save"
        panel.nameFieldStringValue = "horizon.nvram"
        guard let url = Automation.run(panel).first else { return }
        do {
            try TMS9900CPU.shared.synchronized { MemoryBus.shared.horizon.nvramData }.write(to: url, options: .atomic)
            Automation.report("Saved Horizon RAM \(url.lastPathComponent)")
        } catch {
            CartridgeModel.showError("Unable to save the Horizon RAM", "\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    private func restoreHorizonRAM() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Restore Horizon RAM"
        panel.prompt = "Restore"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard let url = Automation.run(panel).first else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count >= MemoryBus.shared.horizon.dsrSize else {
            CartridgeModel.showError("Unable to restore the Horizon RAM", "\(url.lastPathComponent) is shorter than the ROS.")
            return
        }
        guard SettingsModel.confirmResettingChange("Replace the Horizon's RAM and ROS with \(url.lastPathComponent)?") else { return }
        TMS9900CPU.shared.resetSystem { MemoryBus.shared.horizon.load(data) }
        Automation.report("Restored Horizon RAM \(url.lastPathComponent)")
    }
}

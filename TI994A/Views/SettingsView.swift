//
//  SettingsView.swift
//  TI994A
//
//  Created by Mike Riccio on 7/24/24.
//

import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            EmulatorSettingsView()
                .tabItem {
                    Image(systemName: "cpu")
                    Text("Emulator")
                }
            FinalGROM99SettingsView()
                .tabItem {
                    Image(systemName: "folder")
                    Text("FinalGROM99")
                }
            TIPISettingsView()
                .tabItem {
                    Image(systemName: "externaldrive.connected.to.line.below")
                    Text("TIPI")
                }
            HFDCSettingsView()
                .tabItem {
                    Image(systemName: "internaldrive")
                    Text("HFDC")
                }
            DebugSettingsView()
                .tabItem {
                    Image(systemName: "ant.circle")
                    Text("Debugging")
                }
        }
        .frame(width: 600, height: 400)
        .padding(EdgeInsets(top: 20, leading: 15, bottom: 20, trailing: 15))
    }
}


struct EmulatorSettingsView: View {
    @AppStorage(SettingsModel.memory32kEnabled) var memory32kEnabled = true
    @AppStorage(SettingsModel.samsEnabled) var samsEnabled = false
    @AppStorage(SettingsModel.cpuTurboMode) var cpuTurboMode = false
    @AppStorage(SettingsModel.speechEnabled) var speechEnabled = true
    @AppStorage(SettingsModel.masterVolume) var masterVolume = 1.0
    @State private var isDraggingVolume = false

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                Toggle("Enable 32k Memory Expansion", isOn: $memory32kEnabled)
                    .onChange(of: memory32kEnabled) { oldValue, newValue in
                        SettingsModel.setMemory32kEnabled(newValue)
                    }
                    .disabled(samsEnabled)
                Toggle("Enable 1MB SuperAMS Memory Expansion", isOn: $samsEnabled)
                    .onChange(of: samsEnabled) { oldValue, newValue in
                        SettingsModel.setSAMSEnabled(newValue)
                    }
                if (samsEnabled) {
                    Text("The SuperAMS replaces the 32k Memory Expansion")
                        .foregroundColor(.gray)
                }
                Toggle("Enable CPU Turbo Mode", isOn: $cpuTurboMode)
                    .onChange(of: cpuTurboMode) { oldValue, newValue in
                        SettingsModel.setCPUTurboMode(newValue)
                    }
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
                    Text("Speech ROM (spchrom.bin) not found in the app bundle")
                        .foregroundColor(.gray)
                }

                Spacer()
            })
            
            Spacer()
        }
    }
}


struct FinalGROM99SettingsView: View {
    @State private var folderPath = SettingsModel.getFinalGROM99FolderURL()?.path
    @State private var showingImporter = false
    @State private var showingError = false
    @State private var errorMessage = ""

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                Text("Modules Folder:").bold()
                HStack(alignment: .center) {
                    if let path = folderPath {
                        Text(path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("None").italic()
                    }
                    Button("Choose Folder…") {
                        showingImporter = true
                    }
                }
                Text("The FinalGROM 99 lists the modules in this folder, like the cartridge's SD card. Choosing a folder resets the FinalGROM 99 and the console.")
                    .foregroundColor(.gray)
                    .fixedSize(horizontal: false, vertical: true)
                
                Spacer()
            })
            
            Spacer()
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                do {
                    try SettingsModel.setFinalGROM99Folder(url)
                    folderPath = url.path
                } catch {
                    errorMessage = "\(url.lastPathComponent): \(error.localizedDescription)"
                    showingError = true
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
                showingError = true
            }
        }
        .alert("Unable to use folder", isPresented: $showingError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage)
        }
    }
}


struct TIPISettingsView: View {
    @AppStorage(SettingsModel.tipiEnabled) var tipiEnabled = false
    @AppStorage(SettingsModel.tipiAddress) var tipiAddress = "tipi"
    @FocusState private var tipiAddressIsFocused
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                Toggle("Enable TIPI", isOn: $tipiEnabled)
                    .onChange(of: tipiEnabled) { oldValue, newValue in
                        tipiAddressIsFocused = newValue
                        SettingsModel.setTIPIEnabled(newValue)
                    }
                
                HStack(alignment: .center) {
                    Text("TIPI Address:").bold()
                        .foregroundColor(tipiEnabled ? .black : .gray)
                    TextField(
                        "",
                        text: $tipiAddress,
                        onEditingChanged: { _ in
                            SettingsModel.setTIPIAddress(tipiAddress)
                        },
                        onCommit: {
                            SettingsModel.setTIPIAddress(tipiAddress)
                        }
                    )
                    .focused($tipiAddressIsFocused)
                    .disabled(!tipiEnabled)
                    .disableAutocorrection(true)
                    .border(.secondary)
                }
                
                HStack(alignment: .center) {
                    Button("Open TIPI Web Page") {
                        if let url = URL(string: "http://\(tipiAddress):9900/") {
                            openURL(url)
                        }
                    }
                    .disabled(!tipiEnabled)
                }
                
                Spacer()
            })
            
            Spacer()
        }
    }
}


struct HFDCSettingsView: View {
    @AppStorage(SettingsModel.hfdcEnabled) var hfdcEnabled = true

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                Toggle("Enable Myarc Hard and Floppy Disk Controller", isOn: $hfdcEnabled)
                    .onChange(of: hfdcEnabled) { oldValue, newValue in
                        SettingsModel.setHFDCEnabled(newValue)
                    }
                Text("The card sits at CRU >1100 with floppy drives DSK1–DSK4 and hard disks WDS1–WDS3. Changing this resets the console.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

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

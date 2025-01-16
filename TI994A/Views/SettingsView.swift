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
            TIPISettingsView()
                .tabItem {
                    Image(systemName: "externaldrive.connected.to.line.below")
                    Text("TIPI")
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
    @AppStorage(SettingsModel.cpuTurboMode) var cpuTurboMode = false

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, content: {
                Toggle("Enable 32k Memory Expansion", isOn: $memory32kEnabled)
                    .onChange(of: memory32kEnabled) { oldValue, newValue in
                        SettingsModel.setMemory32kEnabled(newValue)
                    }
                Toggle("Enable CPU Turbo Mode", isOn: $cpuTurboMode)
                    .onChange(of: cpuTurboMode) { oldValue, newValue in
                        SettingsModel.setCPUTurboMode(newValue)
                    }

                Spacer()
            })
            
            Spacer()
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


struct DebugSettingsView: View {
    @AppStorage(SettingsModel.debugInstructions) var debugInstructions = false
    @AppStorage(SettingsModel.debugVDP) var debugVDP = false
    @AppStorage(SettingsModel.debugMemoryBus) var debugMemoryBus = false
    @AppStorage(SettingsModel.debugCRU) var debugCRU = false
    @AppStorage(SettingsModel.debugSound) var debugSound = false
    @AppStorage(SettingsModel.debugModules) var debugModules = false
    @AppStorage(SettingsModel.debugTIPI) var debugTIPI = false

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
                    .onChange(of: debugVDP) { oldValue, newValue in
                        SettingsModel.setDebugVDP(newValue)
                    }

                Toggle("CRU", isOn: $debugCRU)
                    .onChange(of: debugCRU) { oldValue, newValue in
                        SettingsModel.setDebugCRU(newValue)
                    }

                Toggle("Sound", isOn: $debugSound)
                    .onChange(of: debugSound) { oldValue, newValue in
                        SettingsModel.setDebugSound(newValue)
                    }

                Toggle("Modules", isOn: $debugModules)
                    .onChange(of: debugModules) { oldValue, newValue in
                        SettingsModel.setDebugModules(newValue)
                    }

                Toggle("TIPI", isOn: $debugTIPI)
                    .onChange(of: debugTIPI) { oldValue, newValue in
                        SettingsModel.setDebugTIPI(newValue)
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

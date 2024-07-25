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
        .frame(width: 400, height: 250)
    }
}


struct TIPISettingsView: View {
    @AppStorage(SettingsModel.tipiEnabled) var tipiEnabled = false
    @AppStorage(SettingsModel.tipiAddress) var tipiAddress = "tipi"
    @FocusState private var tipiAddressIsFocused

    var body: some View {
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
        })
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
        })
    }
}


#Preview {
    SettingsView()
}

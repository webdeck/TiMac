//
//  TI994AApp.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI
import Logging
import FileLogging
import Pathman


final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }
}

@main
struct TI994AApp: App {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var model = AppModel.shared

    init() {
        let logsUrl = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        let fileFactory = FileLogHandlerFactory(directory: DirectoryPath(logsUrl.path))
        LoggingSystem.bootstrap(fileFactory.makeFileLogHandler)

        TMS9900CPU.shared.reset()
        TMS9918AVDP.shared.reset()
    }
    
    var body: some Scene {
        Window("TI-99/4A", id: AppWindowId.emulator.rawValue) {
            TI994AView(keyboard: KeyboardMatrix.shared)
                .onAppear {
                    model.setWindowOpen(.emulator, true)
                    TMS9900CPU.shared.resume()
                }
                .onDisappear() {
                    TMS9900CPU.shared.pause()
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("1")
        .commands {
            EmulatorCommands()
        }

        Window("CPU Explorer", id: AppWindowId.cpuExplorer.rawValue) {
            TMS9900View()
                .onAppear {
                    handleWindowOnAppear(.cpuExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("2")

        Window("VDP Explorer", id: AppWindowId.vdpExplorer.rawValue) {
            TMS9918AView()
                .onAppear {
                    handleWindowOnAppear(.vdpExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("3")

        Window("Memory Explorer", id: AppWindowId.memoryExplorer.rawValue) {
            MemoryPoolView(pool: MemoryBus.shared.mainMemory, id: .memoryExplorer, title: "CPU", address: UInt16(0x8300))
                .onAppear {
                    handleWindowOnAppear(.memoryExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("4")

        Window("GROM Explorer", id: AppWindowId.gromExplorer.rawValue) {
            MemoryPoolView(pool: MemoryBus.shared.gromMemory, id: .gromExplorer, title: "GROM", wordOriented: false)
                .onAppear {
                    handleWindowOnAppear(.gromExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("5")
        
        Window("Timing Stats", id: AppWindowId.timingStats.rawValue) {
            TimingStatsView()
                .onAppear {
                    handleWindowOnAppear(.timingStats)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("6")
        
        Window("Slow Opcode Stats", id: AppWindowId.slowOpcodeStats.rawValue) {
            SlowOpcodeStatsView()
                .onAppear {
                    handleWindowOnAppear(.slowOpcodeStats)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("7")
        
        Window("Module Picker", id: AppWindowId.modulePicker.rawValue) {
            ModulePickerView()
                .onAppear {
                    handleWindowOnAppear(.modulePicker)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("o")
        
        Settings {
            SettingsView()
        }
    }
    
    
    // This helper method is called when a window is opened via Environment values.
    func openWindow(_ id: AppWindowId) {
        openWindow(id: id.rawValue)
        model.setWindowOpen(id, true)
    }
    
    func closeWindow(_ id: AppWindowId) {
        model.setWindowOpen(id, false)
        dismissWindow(id: id.rawValue)
    }
    
    func handleWindowOnAppear(_ id: AppWindowId) {
        if (model.isWindowOpen(id)) {
            openWindow(id) // Use the SwiftUI Environment value to open the window
            // AppModel.refreshAllModels() is now synchronous, no Task wrapper needed.
            model.refreshAllModels()
        }
    }
}

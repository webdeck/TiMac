//
//  TiMacApp.swift
//  TiMac
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI
import Logging
import FileLogging
import Pathman
import SDL2


final class AppDelegate: NSObject, NSApplicationDelegate {
    // Before any window opens, so none shows in the wrong appearance first
    func applicationWillFinishLaunching(_ notification: Notification) {
        SettingsModel.setAppearance(SettingsModel.getAppearance())
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        TIPILocalServer.shared.update()
        MCPServer.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        TIPILocalServer.shared.stop()
        // Close the audio device and join its thread: exiting while
        // it enqueues buffers can trip an AudioToolbox dispatch_sync assertion
        SDL_Quit()
    }

    /// Cartridges, disk images and tapes opened from Finder or `open -a TiMac file…`, at launch or later.
    /// Unlike SwiftUI's onOpenURL, which gets only the first, this gets every file opened at once;
    /// each one's alert waits for the one before it.
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(Self.open)
    }

    /// One opened file (also the MCP server's `open` tool)
    @MainActor static func open(_ url: URL) {
        if (Automation.isEnabled) && url.hasDirectoryPath {
            Automation.folder = url
            Automation.report("Folder \(url.path)")
        } else if (DiskDrivesModel.isDiskImage(url)) {
            DiskDrivesModel.shared.openDiskImageURL(url)
        } else if (TapeDecksModel.isTape(url)) {
            TapeDecksModel.shared.openTapeURL(url)
        } else {
            CartridgeModel.shared.openCartridgeURL(url)
        }
    }
}

@main
struct TiMacApp: App {
    // Opens files handed to the app (see AppDelegate.application(_:open:))
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    private let model = AppModel.shared
    // Opening a file (Finder, open -a) makes SwiftUI take this view away and show it again
    // in the same window, so it resumes only a CPU that was running when the view went away
    @State private var resumeOnAppear = true

    init() {
        let logsUrl = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        let fileFactory = FileLogHandlerFactory(directory: DirectoryPath(logsUrl.path))
        LoggingSystem.bootstrap(fileFactory.makeFileLogHandler)

        // View has its own Enter Full Screen for the emulator window (AppKit's acts only on the key window)
        UserDefaults.standard.register(defaults: ["NSFullScreenMenuItemEverywhere": false])

        // Insert the previously selected cartridge now, before the console starts.
        // Creating the cartridge model is what loads it.
        _ = CartridgeModel.launchUptime
        _ = CartridgeModel.shared
        _ = DiskDrivesModel.shared
        _ = TapeDecksModel.shared

        TMS9900CPU.shared.reset()
        VDP.current.reset()

        GameControllerJoysticks.shared.start()
    }
    
    var body: some Scene {
        Window("TI-99/4A", id: AppWindowId.emulator.rawValue) {
            TiMacView(keyboard: KeyboardMatrix.shared)
                .onAppear {
                    model.setWindowOpen(.emulator, true)
                    let openWindow = self.openWindow
                    DiskMenuLights.shared.openDiskExplorer = { openWindow(id: AppWindowId.diskExplorer.rawValue) }
                    model.openWindowAction = { id in
                        openWindow(id: id.rawValue)
                        model.setWindowOpen(id, true)
                    }
                    // Go through the view model so the Emulator menu's enabled state
                    // tracks the CPU even when the CPU Explorer window is closed.
                    if (!resumeOnAppear) {
                        // Paused when the view went away (opening a file does that): stay paused
                    } else if (BIOSStore.shared.hasRequiredROMs) {
                        model.cpuViewModel.resume()
                    } else {
                        // First launch, or the saved BIOS folder can't be used: ask for one
                        // once the window is up, and start the CPU when its ROMs are loaded
                        let model = self.model
                        DispatchQueue.main.async {
                            BIOSStore.chooseFolderAtLaunch(reason: BIOSStore.shared.savedFolderProblem)
                            model.cpuViewModel.resume()
                        }
                    }
                }
                .onDisappear() {
                    resumeOnAppear = model.cpuViewModel.isRunning
                    model.cpuViewModel.pause()
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("1")
        .commands {
            EmulatorCommands()
            DiskCommands()
            TapeCommands()
            AutomationCommands()
        }

        Window("CPU Explorer", id: AppWindowId.cpuExplorer.rawValue) {
            TMS9900View()
                .fixedWindowContentSize(width: 560, height: 420)
                .onAppear {
                    handleWindowOnAppear(.cpuExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("2")

        Window("VDP Explorer", id: AppWindowId.vdpExplorer.rawValue) {
            VDPView()
                .fixedWindowContentSize(width: 980, height: 760)
                .onAppear {
                    handleWindowOnAppear(.vdpExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("3")

        Window("Memory Explorer", id: AppWindowId.memoryExplorer.rawValue) {
            MemoryExplorerWindowContent(model: model.cpuMemoryViewModel)
                .onAppear {
                    handleWindowOnAppear(.memoryExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("4")

        Window("GROM Explorer", id: AppWindowId.gromExplorer.rawValue) {
            MemoryPoolView(model: model.gromMemoryViewModel, id: .gromExplorer, title: "GROM")
                .frame(width: 670, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)   // as tall as its rows
                .onAppear {
                    handleWindowOnAppear(.gromExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("5")
        
        Window("Timing Stats", id: AppWindowId.timingStats.rawValue) {
            TimingStatsView()
                .frame(width: 320, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)   // as tall as its text
                .onAppear {
                    handleWindowOnAppear(.timingStats)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("6")
        
        Window("Slow Opcode Stats", id: AppWindowId.slowOpcodeStats.rawValue) {
            SlowOpcodeStatsView()
                .frame(width: 560, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)   // as tall as its text
                .onAppear {
                    handleWindowOnAppear(.slowOpcodeStats)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("7")

        Window("Disk Explorer", id: AppWindowId.diskExplorer.rawValue) {
            DiskExplorerView()
                .fixedWindowContentSize(width: 1300, height: 700)
                .onAppear {
                    handleWindowOnAppear(.diskExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("8")

        Window("Module Explorer", id: AppWindowId.moduleExplorer.rawValue) {
            ModuleExplorerView()
                .fixedWindowContentSize(width: 1000, height: 640)
                .onAppear {
                    handleWindowOnAppear(.moduleExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("9")

        Window("Breakpoints", id: AppWindowId.breakpoints.rawValue) {
            BreakpointsView()
                .frame(minWidth: 830, minHeight: 560)
                .onAppear {
                    handleWindowOnAppear(.breakpoints)
                }
        }
        .keyboardShortcut("b")

        Window("About TiMac", id: AppWindowId.about.rawValue) {
            AboutView()
        }
        .windowResizability(.contentSize)
        .commandsRemoved()   // not listed in the Window menu
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About TiMac") { openWindow(id: AppWindowId.about.rawValue) }
            }
        }

        Settings {
            SettingsView()
        }
    }
    
    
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
            openWindow(id)
            model.refreshAllModels(force: true)
        }
    }
}

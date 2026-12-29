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
        SettingsModel.forgetWideOpenPanel()
    }

    /// A file that starts the app is opened before `applicationDidFinishLaunching`
    @MainActor static var hasLaunched = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.hasLaunched = true
        NSWindow.allowsAutomaticWindowTabbing = false
        TIPILocalServer.shared.update()
        JoystickPortDevice.plugIn()
        MCPServer.shared.start()
        ScreenSpeaker.shared.update()
        SerialConnections.restoreAll()
        ObjectFileModel.shared.restoreROMListings()
        _ = UpdaterModel.shared     // starts Sparkle's scheduled checks
    }

    // Emulator > Pause When Inactive. Only a pause made here is undone.
    private var pausedWhileInactive = false

    func applicationDidResignActive(_ notification: Notification) {
        let cpu = AppModel.shared.cpuViewModel
        guard UserDefaults.standard.bool(forKey: SettingsModel.pauseWhenInactive), TMS9900CPU.shared.isRunning else { return }
        pausedWhileInactive = true
        cpu.pause()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard pausedWhileInactive else { return }
        pausedWhileInactive = false
        AppModel.shared.cpuViewModel.resume()
    }

    func applicationWillTerminate(_ notification: Notification) {
        MovieRecorder.shared.finishBeforeQuitting()
        TIPILocalServer.shared.stop()
        GRAMKracker.shared.saveNow()
        MemoryBus.shared.geneve?.pfm.saveNow()
        MemoryBus.shared.horizon.saveNow()
        MemoryBus.shared.ide.saveNow()
        MemoryBus.shared.pgram.saveNow()
        MemoryBus.shared.hsgpl.saveNow()
        MemoryBus.shared.evpc.saveNow()
        MemoryBus.shared.myarcMemory.saveNow()
        MemoryBus.shared.corcompMemory.saveNow()
        // Ends printer jobs and closes files, pipes and devices
        for port in SerialPorts.all { try? port.attach(nil) }
        // Close the audio device and join its thread: exiting while
        // it enqueues buffers can trip an AudioToolbox dispatch_sync assertion
        SDL_Quit()
    }

    /// Cartridges, disk images, tapes, saved states and E/A programs opened from Finder or `open -a TiMac file…`, at launch or later.
    /// Unlike SwiftUI's onOpenURL, which gets only the first, this gets every file opened at once;
    /// each one's alert waits for the one before it.
    func application(_ application: NSApplication, open urls: [URL]) {
        // Object files opened together are one program
        let isOther = { url in Self.isKnownType(url) || !ObjectFileModel.isObjectFile(url) }
        let programs = urls.filter { !isOther($0) }
        urls.filter(isOther).forEach(Self.open)
        if (!programs.isEmpty) {
            ObjectFileModel.shared.open(programs)
        }
    }

    /// One opened file (also the MCP server's `open` tool)
    @MainActor static func open(_ url: URL) {
        if (Automation.isEnabled) && url.hasDirectoryPath {
            Automation.folder = url
            Automation.report("Folder \(url.path)")
        } else if (EmulatorStateModel.isStateFile(url)) {
            EmulatorStateModel.shared.openStateURL(url)
        } else if (FavoritesModel.isFavoriteFile(url)) {
            FavoritesModel.shared.openURL(url)
        } else if (DiskDrivesModel.isDiskImage(url)) {
            DiskDrivesModel.shared.openDiskImageURL(url)
        } else if (TapeDecksModel.isTape(url)) {
            TapeDecksModel.shared.openTapeURL(url)
        } else if (!isKnownType(url) && ObjectFileModel.isObjectFile(url)) {
            ObjectFileModel.shared.open([url])
        } else {
            CartridgeModel.shared.openCartridgeURL(url)
        }
    }

    /// A folder, or a file whose extension says what it is
    @MainActor static func isKnownType(_ url: URL) -> Bool {
        url.hasDirectoryPath || url.pathExtension.lowercased() == "rpk" || BinModule.isBin(url) || DiskDrivesModel.isDiskImage(url)
            || TapeDecksModel.isTape(url) || EmulatorStateModel.isStateFile(url) || FavoritesModel.isFavoriteFile(url)
    }
}

@main
struct TiMacApp: App {
    // Opens files handed to the app (see AppDelegate.application(_:open:))
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openSettings) private var openSettings
    private let model = AppModel.shared
    // If SwiftUI takes this view away and shows it again (opening a file did, see body),
    // resume only a CPU that was running when the view went away
    @State private var resumeOnAppear = true

    init() {
        LogRing.shared.start()  // first, so bug reports have all the output
        let logsUrl = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        let fileFactory = FileLogHandlerFactory(directory: DirectoryPath(logsUrl.path))
        LoggingSystem.bootstrap(fileFactory.makeFileLogHandler)

        // View has its own Enter Full Screen for the emulator window (AppKit's acts only on the key window)
        // Tooltips (the GPL Explorer's register roles) after 0.75 s, half AppKit's 1.5 s (in ms)
        UserDefaults.standard.register(defaults: ["NSFullScreenMenuItemEverywhere": false,
                                                  "NSInitialToolTipDelay": 750])

        // Insert the previously selected cartridge now, before the console starts.
        // Creating the cartridge model is what loads it.
        _ = CartridgeModel.launchUptime
        _ = CartridgeModel.shared
        _ = DiskDrivesModel.shared
        _ = TapeDecksModel.shared

        Console.selectBoard()   // the saved model may be the Geneve
        TMS9900CPU.shared.reset()
        VDP.current.reset()

        GameControllerJoysticks.shared.start()
    }
    
    var body: some Scene {
        // AppDelegate opens files. Without this SwiftUI also closes and reopens a window for each one
        // (on every scene: with only the emulator's excluded, it opens the BASIC Explorer)
        windows.handlesExternalEvents(matching: [])
    }

    @SceneBuilder private var windows: some Scene {
        Window("TI-99/4A", id: AppWindowId.emulator.rawValue) {
            TiMacView(keyboard: KeyboardMatrix.shared)
                .dropDestination(for: URL.self) { urls, _ in
                    let folders = urls.filter(\.isFolder)
                    // After the drop finishes, since inserting may ask which drive
                    DispatchQueue.main.async { folders.forEach(DiskDrivesModel.shared.openFolderURL) }
                    return !folders.isEmpty
                }
                .onAppear {
                    model.setWindowOpen(.emulator, true)
                    let openWindow = self.openWindow
                    DiskMenuLights.shared.openDiskExplorer = { openWindow(id: AppWindowId.diskExplorer.rawValue) }
                    model.openWindowAction = { id in
                        openWindow(id: id.rawValue)
                        model.setWindowOpen(id, true)
                    }
                    model.openSettingsAction = { [openSettings] in openSettings() }
                    let dismissWindow = self.dismissWindow
                    model.closeWindowAction = { id in
                        model.setWindowOpen(id, false)
                        dismissWindow(id: id.rawValue)
                    }
                    // Go through the view model so the Emulator menu's enabled state
                    // tracks the CPU even when the CPU Explorer window is closed.
                    if (!resumeOnAppear) {
                        // Paused when the view went away: stay paused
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
        .keyboardShortcut("e")
        .commands {
            HexEditCommands()
            EmulatorCommands()
            DiskCommands()
            TapeCommands()
            FavoritesCommands()
            AutomationCommands()
        }

        // The Window menu lists these in this order: keep them alphabetical
        Window("BASIC Explorer", id: AppWindowId.basicExplorer.rawValue) {
            BasicView()
                .frame(minWidth: 1010, minHeight: 560)
                .onAppear {
                    handleWindowOnAppear(.basicExplorer)
                }
        }
        .keyboardShortcut("b", modifiers: [.command, .option, .shift])

        Window("Breakpoints", id: AppWindowId.breakpoints.rawValue) {
            BreakpointsView()
                .frame(minWidth: 1010, minHeight: 560)
                .onAppear {
                    handleWindowOnAppear(.breakpoints)
                }
        }
        .keyboardShortcut("b", modifiers: [.command, .shift])

        Window("CPU Explorer", id: AppWindowId.cpuExplorer.rawValue) {
            TMS9900View()
                // Room for the TMS9995's decrementer and interrupts
                .fixedWindowContentSize(width: 560, height: model.cpuViewModel.hasTMS9995 ? 660 : 520)
                .onAppear {
                    handleWindowOnAppear(.cpuExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("e", modifiers: [.command, .shift])

        Window("CRU Explorer", id: AppWindowId.cruExplorer.rawValue) {
            CRUView()
                .fixedWindowContentSize(width: 560, height: 640)
                .onAppear {
                    handleWindowOnAppear(.cruExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("c", modifiers: [.command, .option, .shift])

        Window("Disk Explorer", id: AppWindowId.diskExplorer.rawValue) {
            DiskExplorerView()
                .fixedWindowContentSize(width: 1300, height: 700)
                .onAppear {
                    handleWindowOnAppear(.diskExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("d", modifiers: [.command, .shift])

        Window("Favorites", id: AppWindowId.favorites.rawValue) {
            FavoritesView()
                .frame(minWidth: 620, minHeight: 320)
                .onAppear {
                    handleWindowOnAppear(.favorites)
                }
        }

        Window("GPL Explorer", id: AppWindowId.gplExplorer.rawValue) {
            GPLView()
                .fixedWindowContentSize(width: 640, height: 565)
                .onAppear {
                    handleWindowOnAppear(.gplExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("e", modifiers: [.command, .option, .shift])

        Window("GROM Explorer", id: AppWindowId.gromExplorer.rawValue) {
            MemoryPoolView(model: model.gromMemoryViewModel, id: .gromExplorer, title: "GROM")
                .frame(width: model.gromMemoryViewModel.isListing ? 860 : 670, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)   // as tall as its rows
                .onAppear {
                    handleWindowOnAppear(.gromExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("g", modifiers: [.command, .shift, .option])

        Window("Heat Map", id: AppWindowId.heatMap.rawValue) {
            HeatMapView()
                .frame(minWidth: 1000, minHeight: 560)
                .onAppear {
                    handleWindowOnAppear(.heatMap)
                }
        }
        .keyboardShortcut("h", modifiers: [.command, .shift])

        Window("Library", id: AppWindowId.library.rawValue) {
            LibraryView()
                .frame(minWidth: 960, minHeight: 480)
                .onAppear {
                    handleWindowOnAppear(.library)
                }
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])

        Window("MBX Explorer", id: AppWindowId.mbxExplorer.rawValue) {
            MBXView()
                .fixedWindowContentSize(width: 900, height: 680)
                .onAppear {
                    handleWindowOnAppear(.mbxExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("k", modifiers: [.command, .option, .shift])

        Window("MBX Keypad", id: AppWindowId.mbxKeypad.rawValue) {
            MBXKeypadView()
                .onAppear {
                    handleWindowOnAppear(.mbxKeypad)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("k", modifiers: [.command, .option])

        Window("Memory Explorer", id: AppWindowId.memoryExplorer.rawValue) {
            MemoryExplorerWindowContent(model: model.cpuMemoryViewModel)
                .onAppear {
                    handleWindowOnAppear(.memoryExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("m", modifiers: [.command, .option, .shift])

        Window("Module Explorer", id: AppWindowId.moduleExplorer.rawValue) {
            ModuleExplorerView()
                .fixedWindowContentSize(width: 1000, height: 640)
                .onAppear {
                    handleWindowOnAppear(.moduleExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("m", modifiers: [.command, .shift])

        Window("MDOS Explorer", id: AppWindowId.mdosExplorer.rawValue) {
            MDOSView()
                .fixedWindowContentSize(width: 900, height: 720)
                .onAppear {
                    handleWindowOnAppear(.mdosExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("d", modifiers: [.command, .option, .shift])

        Window("p-Code Explorer", id: AppWindowId.pcodeExplorer.rawValue) {
            PCodeView()
                .fixedWindowContentSize(width: 760, height: 500)
                .onAppear {
                    handleWindowOnAppear(.pcodeExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("p", modifiers: [.command, .shift])

        Window("Sound Explorer", id: AppWindowId.soundExplorer.rawValue) {
            SoundView()
                .fixedWindowContentSize(width: 860, height: 640)
                .onAppear {
                    handleWindowOnAppear(.soundExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("s", modifiers: [.command, .option, .shift])

        Window("Speech Explorer", id: AppWindowId.speechExplorer.rawValue) {
            SpeechView()
                .fixedWindowContentSize(width: 860, height: 640)
                .onAppear {
                    handleWindowOnAppear(.speechExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("p", modifiers: [.command, .option, .shift])

        Window("Serial Explorer", id: AppWindowId.serialExplorer.rawValue) {
            SerialExplorerView()
                .fixedWindowContentSize(width: 860, height: 680)
                .onAppear {
                    handleWindowOnAppear(.serialExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("r", modifiers: [.command, .option, .shift])

        Window("Thermal Printer", id: AppWindowId.thermalPrinter.rawValue) {
            ThermalPrinterView()
                .fixedWindowContentSize(width: 560, height: 640)
                .onAppear {
                    handleWindowOnAppear(.thermalPrinter)
                }
        }
        .windowResizability(.contentSize)

        Window("VDP Explorer", id: AppWindowId.vdpExplorer.rawValue) {
            VDPView()
                .fixedWindowContentSize(width: 980, height: 800)
                .onAppear {
                    handleWindowOnAppear(.vdpExplorer)
                }
        }
        .windowResizability(.contentSize)
        .keyboardShortcut("v", modifiers: [.command, .shift])

        Window("Timing Stats", id: AppWindowId.timingStats.rawValue) {
            TimingStatsView()
                .frame(width: 320, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)   // as tall as its text
                .onAppear {
                    debugWindowOnAppear(.timingStats)
                }
        }
        .windowResizability(.contentSize)
        .commandsRemoved()   // listed by the group below only with -Debug YES
        .commands {
            CommandGroup(before: .windowList) {
                // SceneBuilder doesn't allow `if`, so these windows always exist; only their menu items depend on the flag
                if SettingsModel.isDebugEnabled {
                    Button("Slow Opcode Stats") { openWindow(.slowOpcodeStats) }
                    Button("Timing Stats") { openWindow(.timingStats) }
                }
            }
        }

        Window("Slow Opcode Stats", id: AppWindowId.slowOpcodeStats.rawValue) {
            SlowOpcodeStatsView()
                .frame(width: 560, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)   // as tall as its text
                .onAppear {
                    debugWindowOnAppear(.slowOpcodeStats)
                }
        }
        .windowResizability(.contentSize)
        .commandsRemoved()   // listed with Timing Stats

        Window("About TiMac", id: AppWindowId.about.rawValue) {
            AboutView()
        }
        .windowResizability(.contentSize)
        .commandsRemoved()   // not listed in the Window menu
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About TiMac") { openWindow(id: AppWindowId.about.rawValue) }
                CheckForUpdatesButton()
            }
        }

        Window("Report a Bug", id: AppWindowId.bugReport.rawValue) {
            BugReportView()
        }
        .windowResizability(.contentSize)
        .commandsRemoved()   // listed in the Help menu
        .commands {
            CommandGroup(replacing: .help) {
                Button("Report a Bug…") { openWindow(.bugReport) }
            }
        }

        Settings {
            SettingsView()
        }
        // The content has a fixed width and a flexible height
        .windowResizability(.contentSize)
        .defaultSize(width: 780, height: 730)
    }
    
    
    func openWindow(_ id: AppWindowId) {
        openWindow(id: id.rawValue)
        model.setWindowOpen(id, true)
    }

    func closeWindow(_ id: AppWindowId) {
        model.setWindowOpen(id, false)
        dismissWindow(id: id.rawValue)
    }

    /// A debug window restored at launch without -Debug YES closes again
    func debugWindowOnAppear(_ id: AppWindowId) {
        if SettingsModel.isDebugEnabled {
            handleWindowOnAppear(id)
        } else {
            closeWindow(id)
        }
    }

    func handleWindowOnAppear(_ id: AppWindowId) {
        if (model.isWindowOpen(id)) {
            openWindow(id)
            model.refreshAllModels(force: true)
        }
    }
}


/// An explorer's tabs, as the Disk Explorer shows them: a segmented picker, whose selected tab
/// takes the accent color (a grouped TabView's barely shows under Liquid Glass), over a box holding
/// only the selected tab's content.
struct ExplorerTabs<Tab: Hashable, Content: View>: View {
    @SwiftUI.Binding var selection: Tab
    let tabs: [Tab]
    let title: (Tab) -> String
    @ViewBuilder let content: (Tab) -> Content

    var body: some View {
        VStack(spacing: 8) {
            Picker("", selection: $selection) {
                ForEach(tabs, id: \.self) { tab in
                    Text(title(tab)).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .font(.body)
            content(selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(.quinary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

//
//  AppModel.swift
//  TiMac
//
//  Created by Mike Riccio on 2/2/24.
//

import SwiftUI
import QuartzCore

enum AppWindowId: String, CaseIterable {
    case emulator = "main"
    case cpuExplorer = "cpuExplorer"
    case cruExplorer = "cruExplorer"
    case gplExplorer = "gplExplorer"
    case pcodeExplorer = "pcodeExplorer"
    case mdosExplorer = "mdosExplorer"
    case mbxExplorer = "mbxExplorer"
    case basicExplorer = "basicExplorer"
    case vdpExplorer = "vdpExplorer"
    case memoryExplorer = "memoryExplorer"
    case gromExplorer = "gromExplorer"
    case timingStats = "timingStats"
    case slowOpcodeStats = "slowOpcodeStats"
    case diskExplorer = "diskExplorer"
    case moduleExplorer = "moduleExplorer"
    case soundExplorer = "soundExplorer"
    case speechExplorer = "speechExplorer"
    case serialExplorer = "serialExplorer"
    case thermalPrinter = "thermalPrinter"
    case heatMap = "heatMap"
    case breakpoints = "breakpoints"
    case mbxKeypad = "mbxKeypad"
    case favorites = "favorites"
    case library = "library"
    case about = "about"
    case bugReport = "bugReport"
}


/// Owns the per-window view models and the display link that refreshes them.
///
/// Everything here runs on the main thread. The display link callback calls each
/// visible view model's `refresh()` synchronously, so a slow tick simply delays the
/// next one instead of queuing up work behind the main thread.
@MainActor
final class AppModel: NSObject {
    static let shared = AppModel()

    /// How often explorer windows show new values while running (Settings > Video): fewer leave
    /// a slower Mac's main thread more time for the emulator window. 20, 10, 5 or 1.
    static let explorerUpdatesPerSecondKey = "ExplorerUpdatesPerSecond"
    static let explorerUpdateRates = [20, 10, 5, 1]
    static var explorerUpdatesPerSecond: Int = {
        let saved = UserDefaults.standard.integer(forKey: explorerUpdatesPerSecondKey)
        return explorerUpdateRates.contains(saved) ? saved : 20
    }()

    /// Explorer windows refresh at most this often. The emulator screen itself is
    /// refreshed on every display link tick (it self-gates on new VDP frames).
    /// 4 ms short of the period: display link ticks jitter, and a tick that came a little early
    /// waited for the next one, which can turn 20 a second into 15.
    private var explorerRefreshIntervalNanoseconds: UInt64 {
        return 1_000_000_000 / UInt64(Self.explorerUpdatesPerSecond) - 4_000_000
    }

    private var displayLink: CADisplayLink?
    private var refreshableModels = [AppWindowId: [any RefreshableViewModel]]()
    private var lastRefreshTime = [AppWindowId: UInt64]()
    private var isWindowOpen = [AppWindowId:Bool]()
    private var windowIdToNumberMap = [AppWindowId:Int]()
    private var windowNumberToIdMap = [Int:AppWindowId]()
    private var activeWindow: AppWindowId?


    // MARK: - View models
    //
    // Exactly one view model exists per window. They are created on first use and
    // registered once, so reopening a window never adds refresh work.

    private(set) lazy var emulatorViewModel =
        register(TiMacViewModel(), for: .emulator)
    private(set) lazy var cpuViewModel =
        register(TMS9900ViewModel(), for: .cpuExplorer)
    private(set) lazy var cruViewModel =
        register(CRUViewModel(), for: .cruExplorer)
    private(set) lazy var speechViewModel =
        register(SpeechViewModel(), for: .speechExplorer)
    private(set) lazy var serialViewModel =
        register(SerialViewModel(), for: .serialExplorer)
    private(set) lazy var thermalPrinterViewModel =
        register(ThermalPrinterViewModel(), for: .thermalPrinter)
    private(set) lazy var soundViewModel =
        register(SoundViewModel(), for: .soundExplorer)
    private(set) lazy var gplViewModel =
        register(GPLViewModel(), for: .gplExplorer)
    private(set) lazy var pcodeViewModel =
        register(PCodeViewModel(), for: .pcodeExplorer)
    private(set) lazy var mdosViewModel =
        register(MDOSViewModel(), for: .mdosExplorer)
    private(set) lazy var mbxViewModel =
        register(MBXViewModel(), for: .mbxExplorer)
    private(set) lazy var mbxMemoryViewModel =
        register(MemoryPoolViewModel(pool: self.mbxMemory, wordOriented: false, startAddress: 0x3800, editor: .mbx, disassembler: .m6809), for: .mbxExplorer)
    private let mbxMemory = MBXMemoryPool()
    private(set) lazy var basicViewModel =
        register(BasicViewModel(), for: .basicExplorer)
    private(set) lazy var vdpViewModel =
        register(VDPViewModel(), for: .vdpExplorer)
    private(set) lazy var vdpMemoryViewModel =
        register(MemoryPoolViewModel(pool: VDP.current.vram, wordOriented: false, editor: .vram), for: .vdpExplorer)
    /// The V9938's 128K and its expansion RAM, by 16K pages.
    private(set) lazy var v9938MemoryViewModel =
        register(MemoryPoolViewModel(pool: PICO9918VDP.shared.vram, wordOriented: false, onlyCard: V9938VRAMPages.name, cards: { [V9938VRAMPages()] }, editor: .vram), for: .vdpExplorer)
    /// The whole pico9918-core debug map while an F18A-class chip is unlocked (VRAM otherwise).
    private(set) lazy var vdpDebugMemoryViewModel =
        register(MemoryPoolViewModel(pool: VDP.current.debugMemory ?? VDP.current.vram, wordOriented: false, editor: .vdpDebug), for: .vdpExplorer)
    private(set) lazy var cpuMemoryViewModel =
        register(MemoryPoolViewModel(pool: MemoryBus.shared.mainMemory, wordOriented: true, startAddress: 0x8300, cards: { MemoryBus.shared.pagedCards + MemoryBus.shared.dsrViews }, editor: .cpu, disassembler: .tms9900), for: .memoryExplorer)
    private(set) lazy var gromMemoryViewModel =
        register(MemoryPoolViewModel(pool: MemoryBus.shared.gromMemory, wordOriented: false, editor: .grom, disassembler: .gpl,
                                     hexPageBank: GromMemoryPool.gromMemoryBankSize), for: .gromExplorer)
    private(set) lazy var heatMapViewModel =
        register(HeatMapViewModel(), for: .heatMap)
    private(set) lazy var timingStatsViewModel =
        register(TimingStatsViewModel(emulatorViewModel: emulatorViewModel), for: .timingStats)
    private(set) lazy var slowOpcodeStatsViewModel =
        register(SlowOpcodeStatsViewModel(), for: .slowOpcodeStats)
    private(set) lazy var diskExplorerViewModel =
        register(DiskExplorerViewModel(), for: .diskExplorer)
    private(set) lazy var moduleExplorerViewModel =
        register(ModuleExplorerViewModel(), for: .moduleExplorer)
    private(set) lazy var breakpointsViewModel =
        register(BreakpointsViewModel(), for: .breakpoints)

    /// SwiftUI's openWindow, set by the app.
    var openWindowAction: ((AppWindowId) -> Void)?
    /// SwiftUI's dismissWindow, set by the app.
    var closeWindowAction: ((AppWindowId) -> Void)?
    /// SwiftUI's openSettings, set by the app.
    var openSettingsAction: (() -> Void)?

    /// A breakpoint stopped the CPU: show which one, then bring the CPU Explorer to the front.
    func showBreakpointHit() {
        // The menu's Pause/Resume follows the view model even while the CPU Explorer is closed
        cpuViewModel.pause()
        breakpointsViewModel.refresh()
        NSApp.activate()
        openWindowAction?(.breakpoints)
        // A breakpoint of the MBX's 6809 shows in its own explorer
        var isMBX = false
        if case .breakpoint(let id) = breakpointsViewModel.lastHit?.target {
            isMBX = breakpointsViewModel.breakpoints.first { $0.id == id }?.kind.isMBX ?? false
        }
        openWindowAction?(isMBX ? .mbxExplorer : .cpuExplorer)
        refreshAllModels(force: true)
    }

    private func register<Model: RefreshableViewModel>(_ model: Model, for windowId: AppWindowId) -> Model {
        refreshableModels[windowId, default: []].append(model)
        return model
    }


    override private init() {
        super.init()

        NotificationCenter.default.addObserver(self,
            selector: #selector(onWillCloseWindowNotification(_:)),
            name: NSWindow.willCloseNotification,
            object: nil)
        NotificationCenter.default.addObserver(self,
            selector: #selector(onDidChangeOcclusionStateNotification(_:)),
            name: NSWindow.didChangeOcclusionStateNotification,
            object: nil)
        NotificationCenter.default.addObserver(self,
            selector: #selector(onDidBecomeKeyNotification(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil)
    }

    @objc func onWillCloseWindowNotification(_ notification: NSNotification) {
        if let window = notification.object as? NSWindow  {
            setWindowOpen(window.windowNumber, false)
        }
    }

    @objc func onDidChangeOcclusionStateNotification(_ notification: NSNotification) {
        if let window = notification.object as? NSWindow  {
            setWindowOpen(window.windowNumber, window.occlusionState.contains(.visible))
        }
    }

    @objc func onDidBecomeKeyNotification(_ notification: NSNotification) {
        if let window = notification.object as? NSWindow  {
            if (window.isKeyWindow) {
                setActiveWindow(window.windowNumber)
            }
        }
    }


    // MARK: - Window tracking

    func isWindowOpen(_ windowId: AppWindowId) -> Bool {
        if let result = isWindowOpen[windowId] {
            return result
        }
        return false
    }

    func isWindowOpen(_ windowNumber: Int) -> Bool {
        if let windowId = windowNumberToIdMap[windowNumber] {
            return isWindowOpen(windowId)
        }
        return false
    }

    func setWindowOpen(_ windowId: AppWindowId, _ isOpen: Bool) {
        isWindowOpen[windowId] = isOpen
    }

    func setWindowOpen(_ windowNumber: Int, _ isOpen: Bool) {
        if let windowId = windowNumberToIdMap[windowNumber] {
            setWindowOpen(windowId, isOpen)
        }
    }


    func getWindowNumber(_ windowId: AppWindowId) -> Int? {
        return windowIdToNumberMap[windowId]
    }

    // Side effect - marks window as open, since that's the only way it gets a window ID number
    func registerWindow(_ windowId: AppWindowId, _ windowNumber: Int) {
        windowIdToNumberMap[windowId] = windowNumber
        windowNumberToIdMap[windowNumber] = windowId
        isWindowOpen[windowId] = true
        // A window reopened from the Window menu wasn't open at onAppear, so nothing refreshed it;
        // while paused no refresh follows, and the Disk Explorer showed every drive Empty
        refreshableModels[windowId]?.forEach { $0.refresh() }
    }

    func getActiveWindow() -> AppWindowId? {
        return activeWindow
    }

    func setActiveWindow(_ windowNumber: Int) {
        if let windowId = windowNumberToIdMap[windowNumber] {
            activeWindow = windowId
        }
    }


    // MARK: - Refresh pump

    /// Starts a display link on the main run loop. Prefer the emulator window's own
    /// link so the cadence follows whichever display that window is on.
    func startRefreshing() {
        guard displayLink == nil else { return }

        let emulatorWindow = windowIdToNumberMap[.emulator].flatMap { NSApp.window(withWindowNumber: $0) }
        guard let link = emulatorWindow?.displayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
                ?? NSScreen.main?.displayLink(target: self, selector: #selector(displayLinkDidFire(_:))) else {
            return
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
        emulatorViewModel.isTimingFrames = true
    }

    func stopRefreshing() {
        displayLink?.invalidate()
        displayLink = nil
        emulatorViewModel.isTimingFrames = false
    }

    @objc private func displayLinkDidFire(_ link: CADisplayLink) {
        refreshAllModels()
    }

    /// Pulls fresh emulator state into every view model whose window is visible.
    ///
    /// Explorer windows are throttled to `explorerRefreshIntervalNanoseconds`; pass
    /// `force: true` after pause, step, or reset so they update immediately.
    func refreshAllModels(force: Bool = false) {
        let now = DispatchTime.now().uptimeNanoseconds

        DiskMenuLights.shared.refresh()
        TIPIMenuLight.shared.refresh()
        TapeDecksModel.shared.refresh()
        TapeMenuLights.shared.refresh()
        if (CartridgeModel.isInitialized) {
            CartridgeModel.shared.refreshFinalGROM99State()
        }

        for (windowId, models) in refreshableModels where isWindowOpen(windowId) {
            if (windowId != .emulator && !force) {
                if let last = lastRefreshTime[windowId], (now - last) < explorerRefreshIntervalNanoseconds {
                    continue
                }
            }
            lastRefreshTime[windowId] = now

            for model in models {
                model.refresh()
            }
        }
    }
}


struct HostingWindowFinder: NSViewRepresentable {
    var callback: (NSWindow?) -> ()

    func makeNSView(context: Self.Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            self.callback(view?.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}


extension AppModel : NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow {
            setWindowOpen(window.windowNumber, false)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow {
            setWindowOpen(window.windowNumber, true)
            setActiveWindow(window.windowNumber)
        }
    }

    func windowDidExpose(_ notification: Notification) {
        if let window = notification.object as? NSWindow {
            setWindowOpen(window.windowNumber, true)
        }
    }
}


extension View {
    /// Pins a window's content to a fixed size.
    ///
    /// Windows use `.windowResizability(.contentSize)`, which re-measures the content
    /// on every update to recompute the window's size limits. Live explorer windows
    /// update many times a second, so measuring all their text each time was the main
    /// remaining main-thread cost. A fixed frame reports its size without measuring
    /// its children, and it also keeps the window from changing width as the
    /// displayed text changes.
    func fixedWindowContentSize(width: CGFloat, height: CGFloat) -> some View {
        frame(width: width, height: height, alignment: .topLeading)
    }
}

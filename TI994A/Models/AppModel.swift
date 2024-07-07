//
//  AppModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/2/24.
//

import SwiftUI

enum AppWindowId: String {
    case emulator = "main"
    case cpuExplorer = "cpuExplorer"
    case vdpExplorer = "vdpExplorer"
    case memoryExplorer = "memoryExplorer"
    case gromExplorer = "gromExplorer"
    case timingStats = "timingStats"
    case slowOpcodeStats = "slowOpcodeStats"
    case modulePicker = "modulePicker"
}


class AppModel: NSObject {
    static let shared = AppModel()
    
    private var displayLink: DisplayLink?
    private var refreshableModels = [AppWindowId:[UUID:RefreshableViewModel]]()
    private var isWindowOpen = [AppWindowId:Bool]()
    private var windowIdToNumberMap = [AppWindowId:Int]()
    private var windowNumberToIdMap = [Int:AppWindowId]()
    private var activeWindow: AppWindowId?

    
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
    
    deinit {
        stopRefreshing()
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
    }
    
    
    func getActiveWindow() -> AppWindowId? {
        return activeWindow
    }
    
    func setActiveWindow(_ windowNumber: Int) {
        if let windowId = windowNumberToIdMap[windowNumber] {
            activeWindow = windowId
        }
    }
    
    
    func startRefreshing() {
        if (displayLink == nil) {
            displayLink = DisplayLink(onQueue: DispatchQueue.global(qos: .userInteractive))!
            displayLink!.callback = Self.refreshAllModels
            displayLink!.start()

        }
    }
    
    func stopRefreshing() {
        if (displayLink != nil) {
            displayLink!.cancel()
            displayLink = nil
        }
    }
    
    func addRefreshableViewModel(windowId: AppWindowId, model: RefreshableViewModel) {
        var models = refreshableModels[windowId, default: [:]]
        models[model.uuid] = model
        refreshableModels[windowId] = models
    }
    
    func refreshAllModels() {
        DispatchQueue.main.async {            
            for (windowId, models) in self.refreshableModels {
                if (self.isWindowOpen(windowId)) {
                    for (_, model) in models {
                        model.refresh()
                    }
                }
            }
        }
    }
    
    static func refreshAllModels() {
        shared.refreshAllModels()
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

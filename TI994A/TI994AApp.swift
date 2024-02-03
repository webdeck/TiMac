//
//  TI994AApp.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }
}

@main
struct TI994AApp: App {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var model = AppModel()

    init() {
        TMS9900CPU.shared.reset()
    }
    
    var body: some Scene {
        Window("TI-99/4A", id: model.windowIdEmulatorr) {
            TI994AView(keyboard: KeyboardModel.shared)
                .onAppear {
                    TMS9900CPU.shared.resume()
                }
        }
        .windowResizability(.contentSize)
        
        Window("CPU Explorer", id: model.windowIdCPUExplorer) {
            TMS9900View(TMS9900CPU.shared)
                .onAppear {
                    if (model.isShowingCPUExplorer) {
                        openWindow(id: model.windowIdCPUExplorer)
                    } else {
                        dismissWindow(id: model.windowIdCPUExplorer)
                    }
                }
        }
        .windowResizability(.contentSize)

        Window("VDP Explorer", id: model.windowIdVDPExplorer) {
            MemoryPoolView(pool: MemoryModel.shared.vdpMemory, title: "VDP", wordOriented: false)
                .onAppear {
                    if (model.isShowingVDPExplorer) {
                        openWindow(id: model.windowIdVDPExplorer)
                    } else {
                        dismissWindow(id: model.windowIdVDPExplorer)
                    }
                }
        }
        .windowResizability(.contentSize)

        Window("Memory Explorer", id: model.windowIdMemoryExplorer) {
            MemoryPoolView(pool: MemoryModel.shared.mainMemory, title: "CPU", address: UInt16(0x8300))
                .onAppear {
                    if (model.isShowingMemoryExplorer) {
                        openWindow(id: model.windowIdMemoryExplorer)
                    } else {
                        dismissWindow(id: model.windowIdMemoryExplorer)
                    }
                }
        }
        .windowResizability(.contentSize)
        
        Window("GROM Explorer", id: model.windowIdGROMExplorer) {
            MemoryPoolView(pool: MemoryModel.shared.gromMemory, title: "GROM", wordOriented: false)
                .onAppear {
                    if (model.isShowingGROMExplorer) {
                        openWindow(id: model.windowIdGROMExplorer)
                    } else {
                        dismissWindow(id: model.windowIdGROMExplorer)
                    }
                }
        }
        .windowResizability(.contentSize)
    }
}

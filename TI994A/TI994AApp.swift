//
//  TI994AApp.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

@main
struct TI994AApp: App {
    init() {
        TMS9900CPU.shared.reset()
    }
    
    var body: some Scene {
        WindowGroup("TI-99/4A", id: "emulator") {
            TI994AView(memory: MemoryModel.shared, keyboard: KeyboardModel.shared)
        }
        .windowResizability(.contentSize)
        Window("Explorer", id: "explorer") {
            ExplorerView()
        }
        .windowResizability(.contentSize)
    }
}

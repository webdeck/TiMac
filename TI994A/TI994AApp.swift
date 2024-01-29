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
        WindowGroup {
            ContentView()
        }
    }
}

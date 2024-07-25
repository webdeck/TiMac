//
//  EmulatorCommands.swift
//  TI994A
//
//  Created by Mike Riccio on 7/25/24.
//

import SwiftUI


struct EmulatorCommands: Commands {
    @ObservedObject private var model = TMS9900ViewModel.shared

    var body: some Commands {
        CommandMenu("Emulator") {
            Button("Pause") {
                model.pause()
            }
            .keyboardShortcut("p")
            .disabled(!model.isRunning)
            
            Button("Resume") {
                model.resume()
            }
            .keyboardShortcut("r")
            .disabled(model.isRunning)
            
            Button("Step") {
                model.step()
            }
            .keyboardShortcut("s")
            .disabled(model.isRunning)

        }
    }
}

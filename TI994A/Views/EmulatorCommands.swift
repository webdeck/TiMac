//
//  EmulatorCommands.swift
//  TI994A
//
//  Created by Mike Riccio on 7/25/24.
//

import SwiftUI
import Observation // Import Observation framework

struct EmulatorCommands: Commands {
    // Changed @ObservedObject to @State for @Observable ViewModel
    @State private var model = TMS9900ViewModel.shared

    var body: some Commands {
        CommandMenu("Emulator") {
            Button("Pause") {
                model.pause()
            }
            .keyboardShortcut("p")
            .disabled(!model.isRunning) // Accessing @Observable properties directly

            Button("Resume") {
                model.resume()
            }
            .keyboardShortcut("r")
            .disabled(model.isRunning) // Accessing @Observable properties directly
            
            Button("Step") {
                model.step()
            }
            .keyboardShortcut("s")
            .disabled(model.isRunning) // Accessing @Observable properties directly

        }
    }
}

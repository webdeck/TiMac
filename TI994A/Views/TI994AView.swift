//
//  TI994AView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/31/24.
//

import SwiftUI
import SpriteKit

struct TI994AView: View {
    private var keyboard: KeyboardMatrix
    
    @ObservedObject private var model = TI994AViewModel.shared
    
    @State private var windowNumber: Int = 0


    init(keyboard: KeyboardMatrix) {
        self.keyboard = keyboard
    }
    
    
    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    windowNumber = window.windowNumber
                    AppModel.shared.registerWindow(.emulator, windowNumber)
                }
            }
            #if false
            SpriteView(scene: model.scene, options: [.allowsTransparency], debugOptions: [.showsFPS, .showsNodeCount])
                .frame(width: 256*2+40, height: 192*2+40)
            #endif
            
            model.backgroundImage
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
            
            if (model.isScreenVisible) {
                model.screenImage
                    .resizable()
                    .frame(width: 256*2, height: 192*2)
            }
        }
        .frame(minWidth: 256*2+40, maxWidth: 256*2+40, minHeight: 192*2+40, maxHeight: 192*2+40)
        .onAppear{
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                return self.handleKeyEvent(event: event)
            }
            NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
                return self.handleKeyEvent(event: event)
            }
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                return self.handleKeyModifierEvent(event: event)
            }
        }
    }
    
    func handleKeyEvent(event: NSEvent) -> NSEvent? {
        if (event.windowNumber != self.windowNumber) {
            return event // only capture events for this window
        }
        if event.modifierFlags.contains(.command) {
            return event // let command keys be handled for menu options, etc...
        }
        
        let keyCode = CGKeyCode(Int(event.keyCode))
        if (keyCode.isModifier && keyCode.baseModifier == .kVK_Command) {
            return event // let command keys be handled for menu options, etc...
        }
        if (event.isARepeat) {
            return nil
        }
        if (keyboard.setKeyPressed(keyCode: keyCode, isPressed: keyCode.isPressed, modifierFlags: event.modifierFlags)) {
            return nil
        }
        return event
    }
    
    func handleKeyModifierEvent(event: NSEvent) -> NSEvent? {
        if (event.windowNumber != self.windowNumber) {
            return event // only capture events for this window
        }
        if event.modifierFlags.contains(.command) {
            return event // let command keys be handled for menu options, etc...
        }
        
        let keyCode = CGKeyCode(Int(event.keyCode))
        if (keyCode.isModifier) {
            if let modifier = keyCode.baseModifier {
                if (modifier == .kVK_Command) {
                    return event // let command keys be handled for menu options, etc...
                }
                if (keyboard.setKeyPressed(keyCode: modifier, isPressed: modifier.isPressed, modifierFlags: event.modifierFlags)) {
                    return nil
                }
            }
        }
        
        return event
    }

}

#Preview {
    TI994AView(keyboard: KeyboardMatrix.shared)
}

//
//  TiMacView.swift
//  TiMac
//
//  Created by Mike Riccio on 1/31/24.
//

import SwiftUI

struct TiMacView: View {
    private var keyboard: KeyboardMatrix
    private let model = AppModel.shared.emulatorViewModel
    private let windowScale = EmulatorWindowScale.shared

    @State private var windowNumber: Int = 0
    @AppStorage(DisplayFilterSettings.filterKey) private var filter = DisplayFilter.sharp
    @AppStorage(DisplayFilterSettings.scanlinesKey) private var scanlines = false
    @AppStorage(DisplayFilterSettings.darknessKey) private var darkness = DisplayFilterSettings.defaultDarkness


    init(keyboard: KeyboardMatrix) {
        self.keyboard = keyboard
    }
    
    
    private var scale: CGFloat { windowScale.displayScale }

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    windowNumber = window.windowNumber
                    AppModel.shared.registerWindow(.emulator, windowNumber)
                    windowScale.attach(to: window)
                    TitlebarLights.attach(to: window)
                }
            }
            
            Color.black
                .ignoresSafeArea()
            
            model.backgroundImage
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
            
            let settings = DisplayFilterSettings(filter: filter, scanlines: scanlines, darkness: darkness)
            if (settings.isActive), DisplayFilterRenderer.isAvailable {
                // Draws the border too, and in full screen scanlines around it
                FilteredScreenView(frame: model.frame, settings: settings, scale: scale)
            } else if (model.isScreenVisible), let screenImage = model.screenImage {
                // Whole-number scales, so nearest-neighbor keeps the pixels square and sharp.
                // A frame with its border fills the window: 276 TI pixels (552 core pixels)
                // by 240 lines. Otherwise the 256×192 screen sits on the border layer.
                screenImage
                    .resizable()
                    .interpolation(.none)
                    .frame(width: (model.screenIncludesBorder ? EmulatorWindowScale.baseWidth : 256) * scale,
                           height: (model.screenIncludesBorder ? EmulatorWindowScale.baseHeight : 192) * scale)
            }
        }
        // The screen is hidden from accessibility, so hit tests find the keyboard text input.
        // Text written to it through accessibility is typed on the TI keyboard.
        .accessibilityHidden(true)
        .overlay(KeyboardTextInputView())
        .frame(width: windowScale.contentSize.width, height: windowScale.contentSize.height)
        .navigationTitle(model.consoleTitle)
        .onAppear{
            keyboard.setCapsLock(NSEvent.modifierFlags.contains(.capsLock))
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                return self.handleKeyEvent(event: event)
            }
            NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
                return self.handleKeyEvent(event: event)
            }
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                return self.handleKeyModifierEvent(event: event)
            }
            // With the Mechatronics mouse or the TIPI mouse on, a click on the screen captures the pointer
            NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                                        .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { event in
                guard (event.windowNumber == self.windowNumber), let window = event.window else {
                    return event
                }
                return MouseCapture.shared.handle(event, in: window)
            }
            NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                // queue: .main runs this on the main thread, which the compiler can't see
                MainActor.assumeIsolated { MouseCapture.shared.release() }
            }
            // Key-up events for keys held while the window loses focus go to another window
            // or app, so release them here. Caps Lock may change while away, so resync it.
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { notification in
                if ((notification.object as? NSWindow)?.windowNumber == self.windowNumber) {
                    // Not during a paste: it holds its own keys, gets no key-ups from the Mac, and
                    // would wait forever for a released key
                    MainActor.assumeIsolated {
                        if (!TextPaster.shared.isPasting) {
                            self.keyboard.releaseAllKeys()
                        }
                        MouseCapture.shared.release()
                    }
                }
            }
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { notification in
                if ((notification.object as? NSWindow)?.windowNumber == self.windowNumber) {
                    self.keyboard.setCapsLock(NSEvent.modifierFlags.contains(.capsLock))
                    // Mouse motion events reach the window only when it asks for them
                    (notification.object as? NSWindow)?.acceptsMouseMovedEvents = true
                }
            }
        }
    }
    
    func handleKeyEvent(event: NSEvent) -> NSEvent? {
        // Escape releases a captured mouse whichever window has the keyboard
        if (event.keyCode == CGKeyCode.kVK_Escape) && MouseCapture.shared.isCaptured {
            if (event.type == .keyDown) {
                MouseCapture.shared.release()
            }
            return nil
        }
        if (event.windowNumber != self.windowNumber) {
            return event // only capture events for this window
        }
        if event.modifierFlags.contains(.command) {
            // ⌘V types the clipboard into the TI (the Edit menu's Paste has no target here)
            if (event.type == .keyDown) && (event.charactersIgnoringModifiers == "v")
                && event.modifierFlags.intersection([.shift, .option, .control]).isEmpty {
                TextPaster.shared.pasteClipboard()
                return nil
            }
            return event // let command keys be handled for menu options, etc...
        }
        if (event.type == .keyDown) && windowScale.isFullScreen {
            // The pointer stays out of the picture until the mouse moves
            NSCursor.setHiddenUntilMouseMoves(true)
        }
        
        let keyCode = CGKeyCode(Int(event.keyCode))
        if (keyCode.isModifier && keyCode.baseModifier == .kVK_Command) {
            return event // let command keys be handled for menu options, etc...
        }
        if (event.isARepeat) {
            return nil
        }
        // Use the event's own state, not the live hardware state: that can already have changed
        // by the time a quick tap is handled, and synthetic events never show up in it.
        // Taps too quick for KSCAN are held a little longer.
        if (keyboard.applyKeyEvent(keyCode: keyCode, isPressed: (event.type == .keyDown), modifierFlags: event.modifierFlags)) {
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
                // Caps Lock's flag is its latched state, as the TI's Alpha Lock key latches mechanically
                if (modifier == .kVK_CapsLock) {
                    keyboard.setCapsLock(event.modifierFlags.contains(.capsLock))
                    return nil
                }
                // The modifier flags cover both left and right keys
                if let flag = Self.modifierFlag(for: modifier),
                   keyboard.applyKeyEvent(keyCode: modifier, isPressed: event.modifierFlags.contains(flag), modifierFlags: event.modifierFlags, isModifier: true) {
                    return nil
                }
            }
        }
        
        return event
    }

    private static func modifierFlag(for baseModifier: CGKeyCode) -> NSEvent.ModifierFlags? {
        switch baseModifier {
        case .kVK_Shift:    return .shift
        case .kVK_Option:   return .option
        case .kVK_Control:  return .control
        case .kVK_Function: return .function
        default:            return nil
        }
    }

}

#Preview {
    TiMacView(keyboard: KeyboardMatrix.shared)
}

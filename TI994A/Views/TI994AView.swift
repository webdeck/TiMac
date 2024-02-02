//
//  TI994AView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/31/24.
//

import SwiftUI

struct TI994AView: View {
    @ObservedObject private var memory: MemoryModel
    private var keyboard: KeyboardModel
    @State private var windowNumber: Int = 0

    init(memory: MemoryModel, keyboard: KeyboardModel) {
        self.memory = memory
        self.keyboard = keyboard
    }
    
    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    windowNumber = window.windowNumber
                  }
            }
            
            // TODO: Implement VDP
            VStack(alignment: .center) {
                ForEach((0...23), id: \.self) { row in
                    let rowAddr: UInt16 = UInt16(row * 32)
                    Text(toASCII(address: rowAddr, length: 32))
                        .font(.system(size: 12).monospaced())
                }
            }
            .padding(0.0)
        }        
        .frame(minWidth: 256*2, maxWidth: 256*2, minHeight: 192*2, maxHeight: 192*2)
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
    
    func toASCII(address: UInt16, length: UInt16) -> String {
        var s = ""
        let lastAddr = address.addingReportingOverflow(length - 1).partialValue
        for addr in address...lastAddr {
            let byte = memory.vdpMemory.getByte(addr)
            if (byte >= 32 && byte < 127) {
                s = s + String(Character(UnicodeScalar(byte)))
            } else {
                s = s + "\u{2727}"
            }
        }
        return s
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
        if (keyboard.setKeyPressed(keyCode: keyCode, isPressed: keyCode.isPressed)) {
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
                if (keyboard.setKeyPressed(keyCode: modifier, isPressed: modifier.isPressed)) {
                    return nil
                }
            }
        }
        
        return event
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


#Preview {
    TI994AView(memory: MemoryModel.shared, keyboard: KeyboardModel.shared)
}

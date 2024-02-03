//
//  TI994AView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/31/24.
//

import SwiftUI

struct TI994AView: View {
    private var keyboard: KeyboardModel
    private var displayLink: DisplayLink
    
    @ObservedObject private var renderer: TI994AViewRenderer
    
    @State private var windowNumber: Int = 0


    init(keyboard: KeyboardModel) {
        self.keyboard = keyboard
        self.displayLink = DisplayLink(onQueue: DispatchQueue.global(qos: .userInteractive))!
        self.renderer = TI994AViewRenderer.shared
        displayLink.callback = renderNewFrame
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
                    Text(renderer.screenContents[row])
                        .font(.system(size: 12).monospaced())
                }
                HStack {
                    Text("FPS: \(renderer.fps)")
                        .font(.footnote)
                    Spacer()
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
            displayLink.start()
        }
        .onDisappear() {
            displayLink.cancel()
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


class TI994AViewRenderer: ObservableObject {
    static let shared = TI994AViewRenderer()
    
    @Published var screenContents: [String] = Array<String>(repeating: "", count: 24)
    @Published var fps: Int = 0
    
    private var memory = MemoryModel.shared
    private var cru = TMS9901CRU.shared
    
    private var frameCurrentSecond = DispatchTime.now().uptimeNanoseconds / NSEC_PER_SEC
    private var frameCount: Int = 0
    private let maxFrameTimeNanoseconds = dispatch_time_t(16_666_666)
    
    private init () {
        updateScreenContents()
    }
    
    func updateScreenContents() {
        for row in 0..<24 {
            screenContents[row] = toASCII(address: UInt16(row * 32), length: UInt16(32))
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
    
    
    func renderNewFrame() {
        let startTime = DispatchTime.now().uptimeNanoseconds
        updateScreenContents()
        let endTime = DispatchTime.now().uptimeNanoseconds
        
        let renderTimeNanoseconds = endTime - startTime
        if (renderTimeNanoseconds > maxFrameTimeNanoseconds) {
            print("Long render: \(renderTimeNanoseconds / NSEC_PER_MSEC)ms")
        }
        
        //DispatchQueue.global(qos: .background).async {
            self.cru.vdpInterrupt()
        //}
        
        let currentSecond = startTime / NSEC_PER_SEC
        if (frameCurrentSecond == currentSecond) {
            frameCount += 1
        } else {
            if (frameCount > 0) {
                fps = frameCount
            }
            frameCurrentSecond = currentSecond
            frameCount = 1
        }
    }
}

func renderNewFrame() {
    DispatchQueue.main.async {
        TI994AViewRenderer.shared.renderNewFrame()
    }
}



#Preview {
    TI994AView(keyboard: KeyboardModel.shared)
}

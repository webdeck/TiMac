//
//  MBXKeypadView.swift
//  TiMac
//
//  The MBX's 64-key keypad, with a scanned game overlay over it if one is chosen, and the
//  controls of its joysticks that the keyboard doesn't have.
//

import SwiftUI
import UniformTypeIdentifiers

struct MBXKeypadView: View {
    private static let overlayBookmarkKey = "MBXOverlayBookmark"

    // Where the keys are on a scanned overlay, as fractions of its size
    private static let size = CGSize(width: 480, height: 513)
    private static let firstKey = CGPoint(x: 0.130, y: 0.169)
    private static let spacing = CGSize(width: 0.1062, height: 0.1002)
    private static let keySize: CGFloat = 45

    @AppStorage(MBX.defaultsKey) private var isPluggedIn = false
    @AppStorage(ConsoleModel.defaultsKey) private var consoleModel = ConsoleModel.defaultModel
    @AppStorage(MBX.microphoneKey) private var usesMicrophone = false
    @State private var overlay: NSImage?
    @State private var overlayName = ""

    private var isGeneve: Bool { consoleModel.isGeneve && consoleModel.isAvailable }

    var body: some View {
        VStack(spacing: 10) {
            keypad
            HStack {
                Text(overlay == nil ? "No overlay" : overlayName)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Choose Overlay…") { chooseOverlay() }
                Button("Remove Overlay") { setOverlay(nil) }
                    .disabled(overlay == nil)
            }
            Divider()
            MBXStickRow(title: "Left Joystick", index: 0)
            MBXStickRow(title: "Right Joystick", index: 1)
            Divider()
            HStack {
                Toggle("Use the Mac's microphone as the headset", isOn: $usesMicrophone)
                    .onChange(of: usesMicrophone) { MBXMicrophone.shared.settingChanged() }
                Spacer()
                Button("Power Cycle") { MBX.shared.powerCycle() }
                    .help("Turns the MBX off and on. It forgets the words it was trained with.")
            }
        }
        .padding()
        .frame(width: Self.size.width + 32)
        .disabled(!isPluggedIn || !MBX.hasROM || isGeneve)
        .overlay {
            if (!isPluggedIn || !MBX.hasROM || isGeneve) {
                Text(isGeneve ? "The Geneve 9640 doesn't use the MBX." : MBX.hasROM ? "Plug in the MBX in Settings > Joysticks." : "The MBX's ROM isn't in the ROMs folder.")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .onAppear { loadSavedOverlay() }
    }

    private var keypad: some View {
        ZStack(alignment: .topLeading) {
            if let overlay {
                Image(nsImage: overlay)
                    .resizable()
            }
            else {
                RoundedRectangle(cornerRadius: 10).fill(.black)
            }
            ForEach(0..<64, id: \.self) { code in
                MBXKey(code: code, title: code < 8 ? MBX.topRow[code] : nil, showsFace: overlay == nil)
                    .frame(width: Self.keySize, height: Self.keySize)
                    .position(x: Self.size.width * (Self.firstKey.x + Self.spacing.width * CGFloat(code % 8)),
                              y: Self.size.height * (Self.firstKey.y + Self.spacing.height * CGFloat(code / 8)))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func chooseOverlay() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a scan of a game's keypad overlay."
        Automation.run(panel).first.map { setOverlay($0) }
    }

    private func setOverlay(_ url: URL?) {
        guard let url else {
            UserDefaults.standard.removeObject(forKey: Self.overlayBookmarkKey)
            overlay = nil
            return
        }
        guard let image = NSImage(contentsOf: url) else {
            return
        }
        overlay = image
        overlayName = url.deletingPathExtension().lastPathComponent
        UserDefaults.standard.set(try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]),
                                  forKey: Self.overlayBookmarkKey)
    }

    private func loadSavedOverlay() {
        guard (overlay == nil), let bookmark = UserDefaults.standard.data(forKey: Self.overlayBookmarkKey) else {
            return
        }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale),
              url.startAccessingSecurityScopedResource() else {
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        overlay = NSImage(contentsOf: url)
        overlayName = url.deletingPathExtension().lastPathComponent
    }
}


/// One key, down for as long as the mouse is.
private struct MBXKey: View {
    let code: Int
    let title: String?
    let showsFace: Bool
    @State private var isPressed = false

    var body: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(isPressed ? Color.white.opacity(0.45) : (showsFace ? Color(white: code < 8 ? 0.4 : 0.22) : .clear))
            .overlay {
                if let title, showsFace {
                    Text(title)
                        .font(.system(size: 10, weight: .medium))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in press(true) }
                .onEnded { _ in press(false) })
            .onDisappear { press(false) }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(title ?? "Row \(code / 8 + 1), column \(code % 8 + 1)")
            .accessibilityAction { tap() }
    }

    private func press(_ pressed: Bool) {
        guard (pressed != isPressed) else {
            return
        }
        isPressed = pressed
        MBX.shared.pressKey(code, pressed)
    }

    private func tap() {
        press(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { press(false) }
    }
}


/// A joystick's knob and buttons; the keyboard's joystick keys move the stick itself.
private struct MBXStickRow: View {
    let title: String
    let index: Int
    @State private var knob: Float = 0.5

    var body: some View {
        HStack {
            Text(title)
                .frame(width: 92, alignment: .leading)
            Text("Knob")
                .foregroundStyle(.secondary)
            Slider(value: $knob, in: 0...1)
                .onChange(of: knob) { MBX.shared.setStick(index) { $0.knob = knob } }
                .accessibilityLabel("\(title) knob")
            ForEach(0..<4, id: \.self) { button in
                MBXStickButton(title: button == 0 ? "Trigger" : "\(button)", stick: index, button: button)
            }
        }
        .onAppear { knob = MBX.shared.stick(index).knob }
    }
}


private struct MBXStickButton: View {
    let title: String
    let stick: Int
    let button: Int
    @State private var isPressed = false

    var body: some View {
        Text(title)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(isPressed ? Color.accentColor : Color.secondary.opacity(0.25), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in press(true) }
                .onEnded { _ in press(false) })
            .onDisappear { press(false) }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(stick == 0 ? "Left" : "Right") joystick \(button == 0 ? "trigger" : "button \(button)")")
            .accessibilityAction {
                press(true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { press(false) }
            }
    }

    private func press(_ pressed: Bool) {
        guard (pressed != isPressed) else {
            return
        }
        isPressed = pressed
        MBX.shared.setStick(stick) { $0.buttons = pressed ? $0.buttons | (1 << button) : $0.buttons & ~(1 << button) }
    }
}

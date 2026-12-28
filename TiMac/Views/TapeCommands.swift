//
//  TapeCommands.swift
//  TiMac
//
//  The Tapes menu and the CS1/CS2 cassette lights in the emulator window's title bar.
//

import SwiftUI


struct TapeCommands: Commands {
    private let tapes = TapeDecksModel.shared
    @AppStorage(ConsoleModel.defaultsKey) private var consoleModel = ConsoleModel.defaultModel

    var body: some Commands {
        CommandMenu("Tapes") {
            Group {
            ForEach(0..<CassettePort.driveCount, id: \.self) { index in
                let deck = tapes.decks[index]
                let hasTape = deck.name != nil
                Menu(TapeDecksModel.deckNames[index] + (index == 1 ? " (record only)" : "")) {
                    Text(deck.name ?? "No tape")
                    if (hasTape) {
                        Text(deck.statusText)
                    }
                    Divider()
                    if (index == 0) {
                        Toggle("Play", isOn: transportBinding(index, .play))
                            .disabled(!hasTape)
                    }
                    Toggle("Record", isOn: transportBinding(index, .record))
                        .disabled(!hasTape || deck.isReadOnly)
                    Toggle("Stop", isOn: transportBinding(index, .stopped))
                        .disabled(!hasTape)
                    Divider()
                    Button("Rewind to Start") {
                        tapes.seek(index, to: 0)
                    }
                    .disabled(!hasTape)
                    Button("Rewind 30 Seconds") {
                        tapes.skip(index, by: -TapeDecksModel.skipSeconds)
                    }
                    .disabled(!hasTape)
                    Button("Fast Forward 30 Seconds") {
                        tapes.skip(index, by: TapeDecksModel.skipSeconds)
                    }
                    .disabled(!hasTape)
                    Divider()
                    Button("Insert Tape…") {
                        tapes.chooseTape(index)
                    }
                    RecentFilesMenu(title: "Insert Recent", kind: .tape, accepts: { TapeDecksModel.canInsert($0, in: index) }) { url in
                        tapes.insertTape(index, url: url, showErrors: true)
                    }
                    Button("Insert Blank Tape…") {
                        tapes.insertBlankTape(index)
                    }
                    Button("Eject") {
                        tapes.eject(index)
                    }
                    .disabled(!hasTape)
                    Button("Show in Finder") {
                        DiskDrivesModel.revealInFinder(tapes.url(index))
                    }
                    .disabled(!hasTape)
                }
            }
            }
            .disabled(consoleModel.isGeneve && consoleModel.isAvailable)   // no cassette port
        }
    }

    private func transportBinding(_ index: Int, _ transport: TapeTransport) -> Binding<Bool> {
        return Binding(get: { tapes.decks[index].transport == transport },
                       set: { _ in tapes.setTransport(index, transport) })
    }
}


/// Two cassettes in the emulator window's title bar, CS1 then CS2: dimmed with no tape, plain when
/// stopped, green in Play and red in Record; the reels turn while the tape moves (the TI has
/// the motor on). Its menu has each deck's controls and a position slider; dragging the slider
/// plays the tape under it.
///
/// `AppModel`'s display link calls `refresh()` every tick; the image is redrawn only when a
/// deck's state or a reel's angle step changes.
@MainActor
final class TapeMenuLights: NSObject, NSMenuDelegate {
    static let shared = TapeMenuLights()

    private struct DeckLight: Equatable {
        var isInserted = false
        var transport = TapeTransport.stopped
        /// The reels' angle, in steps of `reelStepDegrees`
        var reelStep = 0
    }

    // Layout, in points
    private static let iconSize = NSSize(width: 20, height: 12)
    private static let slotWidth: CGFloat = 23
    private static let height: CGFloat = 16
    private static let reelStepDegrees: CGFloat = 20
    private static let reelStepsPerSecond = 12.0

    private var lights: [DeckLight] = []
    private(set) lazy var light = TitlebarLight(toolTip: "Cassette decks CS1 and CS2", delegate: self)

    // The open menu's live parts
    private var statusItems: [NSMenuItem] = []
    private var sliders: [NSSlider] = []
    private var menuTimer: Timer? = nil
    private var lastSeekUptime: [UInt64] = Array(repeating: 0, count: CassettePort.driveCount)

    private override init() {}

    func refresh() {
        guard NSApp as NSApplication? != nil else { return }
        let tapes = TapeDecksModel.shared
        let step = Int(Double(DispatchTime.now().uptimeNanoseconds) / 1e9 * Self.reelStepsPerSecond)
        let newLights = tapes.decks.enumerated().map { (index, deck) in
            DeckLight(isInserted: deck.name != nil, transport: deck.transport,
                      reelStep: deck.isMoving ? step : (lights.count > index ? lights[index].reelStep : 0))
        }
        if (newLights != lights || light.button.image == nil) {
            lights = newLights
            light.show(makeImage())
        }
    }

    private func makeImage() -> NSImage {
        let lights = self.lights
        let width = Self.slotWidth * CGFloat(lights.count) - 3
        let image = NSImage(size: NSSize(width: width, height: Self.height), flipped: false) { _ in
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let ink: NSColor = isDark ? .white : .black
            for (i, deck) in lights.enumerated() {
                Self.drawCassette(deck, number: i + 1, at: Self.slotWidth * CGFloat(i), ink: ink)
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Cassette decks"
        return image
    }

    /// A cassette: shell, two reels with three spokes each, and the deck's number between them
    private static func drawCassette(_ deck: DeckLight, number: Int, at x: CGFloat, ink: NSColor) {
        let color: NSColor
        switch (deck.transport) {
        case .play:    color = .systemGreen
        case .record:  color = .systemRed
        case .stopped: color = deck.isInserted ? ink : ink.withAlphaComponent(0.35)
        }
        color.set()
        let shell = NSRect(x: x + 0.5, y: (height - iconSize.height) / 2 + 0.5,
                           width: iconSize.width - 1, height: iconSize.height - 1)
        let outline = NSBezierPath(roundedRect: shell, xRadius: 1.5, yRadius: 1.5)
        outline.lineWidth = 1
        outline.stroke()

        let radius: CGFloat = 2.75
        let angle = CGFloat(deck.reelStep) * reelStepDegrees * .pi / 180
        for centerX in [shell.minX + 4.5, shell.maxX - 4.5] {
            let center = NSPoint(x: centerX, y: shell.midY + 0.5)
            let reel = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                                   width: radius * 2, height: radius * 2))
            reel.lineWidth = 1
            reel.stroke()
            let spokes = NSBezierPath()
            spokes.lineWidth = 1
            for k in 0..<3 {
                let a = angle + CGFloat(k) * 2 * .pi / 3
                spokes.move(to: center)
                spokes.line(to: NSPoint(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius))
            }
            spokes.stroke()
        }

        let label = NSAttributedString(string: "\(number)", attributes: [
            .font: NSFont.systemFont(ofSize: 7, weight: .bold),
            .foregroundColor: color
        ])
        let size = label.size()
        label.draw(at: NSPoint(x: shell.midX - size.width / 2, y: shell.midY - size.height / 2 + 0.5))
    }


    // MARK: Menu

    /// Rebuilt each time it opens
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        statusItems = []
        sliders = []
        let tapes = TapeDecksModel.shared
        for index in 0..<CassettePort.driveCount {
            let deck = tapes.decks[index]
            let hasTape = deck.name != nil
            if (index > 0) {
                menu.addItem(.separator())
            }
            let title = NSMenuItem(title: "\(TapeDecksModel.deckNames[index]): \(deck.name ?? "Empty")", action: nil, keyEquivalent: "")
            title.isEnabled = false
            menu.addItem(title)

            let status = NSMenuItem(title: deck.statusText, action: nil, keyEquivalent: "")
            status.isEnabled = false
            if (hasTape) {
                menu.addItem(status)
                menu.addItem(sliderItem(index))
            }
            statusItems.append(status)

            func add(_ title: String, enabled: Bool = hasTape, checked: Bool = false, _ action: @escaping () -> Void) {
                let item = ClosureMenuItem(title, action)
                item.isEnabled = enabled
                item.state = checked ? .on : .off
                menu.addItem(item)
            }
            if (index == 0) {
                add("Play", checked: deck.transport == .play) { tapes.setTransport(index, .play) }
            }
            add("Record", enabled: hasTape && !deck.isReadOnly, checked: deck.transport == .record) { tapes.setTransport(index, .record) }
            add("Stop", checked: hasTape && deck.transport == .stopped) { tapes.setTransport(index, .stopped) }
            add("Rewind to Start") { tapes.seek(index, to: 0) }
            add("Rewind 30 Seconds") { tapes.skip(index, by: -TapeDecksModel.skipSeconds) }
            add("Fast Forward 30 Seconds") { tapes.skip(index, by: TapeDecksModel.skipSeconds) }
            add("Insert Tape…", enabled: true) {
                NSApp.activate(ignoringOtherApps: true)
                tapes.chooseTape(index)
            }
            menu.addItem(RecentFiles.shared.menuItem("Insert Recent", kind: .tape, accepts: { TapeDecksModel.canInsert($0, in: index) }) {
                tapes.insertTape(index, url: $0, showErrors: true)
            })
            add("Insert Blank Tape…", enabled: true) {
                NSApp.activate(ignoringOtherApps: true)
                tapes.insertBlankTape(index)
            }
            add("Eject") { tapes.eject(index) }
            add("Show in Finder") {
                NSApp.activate(ignoringOtherApps: true)
                DiskDrivesModel.revealInFinder(tapes.url(index))
            }
        }
    }

    private func sliderItem(_ index: Int) -> NSMenuItem {
        let (position, length) = TapeDecksModel.shared.position(index)
        let slider = NSSlider(value: position, minValue: 0, maxValue: max(length, 0.001),
                              target: self, action: #selector(sliderMoved(_:)))
        slider.tag = index
        slider.isContinuous = true
        slider.frame = NSRect(x: 20, y: 2, width: 200, height: 20)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 236, height: 24))
        container.addSubview(slider)
        let item = NSMenuItem()
        item.view = container
        sliders.append(slider)
        return item
    }

    @objc private func sliderMoved(_ slider: NSSlider) {
        lastSeekUptime[slider.tag] = DispatchTime.now().uptimeNanoseconds
        TapeDecksModel.shared.seek(slider.tag, to: slider.doubleValue, scrub: true)
        if (slider.tag < statusItems.count) {
            statusItems[slider.tag].title = TapeDecksModel.shared.decks[slider.tag].statusText
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        // The display link doesn't tick while a menu tracks, so the menu keeps itself current
        let timer = Timer(timeInterval: 0.2, repeats: true) { _ in
            MainActor.assumeIsolated {
                TapeMenuLights.shared.updateOpenMenu()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        menuTimer = timer
    }

    func menuDidClose(_ menu: NSMenu) {
        menuTimer?.invalidate()
        menuTimer = nil
    }

    private func updateOpenMenu() {
        let tapes = TapeDecksModel.shared
        tapes.refresh()
        let now = DispatchTime.now().uptimeNanoseconds
        var sliderIndex = 0
        for index in 0..<CassettePort.driveCount where tapes.decks[index].name != nil {
            if (index < statusItems.count) {
                statusItems[index].title = tapes.decks[index].statusText
            }
            // Leave a slider being dragged alone
            if (sliderIndex < sliders.count && now - lastSeekUptime[index] > 300_000_000) {
                let (position, length) = tapes.position(index)
                sliders[sliderIndex].maxValue = max(length, 0.001)
                sliders[sliderIndex].doubleValue = position
            }
            sliderIndex += 1
        }
    }
}

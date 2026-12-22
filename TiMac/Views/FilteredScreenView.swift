//
//  FilteredScreenView.swift
//  TiMac
//
//  The TI screen drawn with a display filter or scanlines (see DisplayFilter.swift).
//

import QuartzCore
import SwiftUI

struct FilteredScreenView: NSViewRepresentable {
    let frame: VDPFrame?
    let settings: DisplayFilterSettings
    /// Points per TI pixel
    let scale: CGFloat

    func makeNSView(context: Context) -> FilteredScreenNSView { FilteredScreenNSView() }

    func updateNSView(_ view: FilteredScreenNSView, context: Context) {
        view.show(frame, settings, scale: scale)
    }
}

final class FilteredScreenNSView: NSView {
    private let renderer = DisplayFilterRenderer()
    private let metalLayer = CAMetalLayer()
    private var vdpFrame: VDPFrame?
    private var settings = DisplayFilterSettings()
    private var scale: CGFloat = 1

    init() {
        super.init(frame: .zero)
        metalLayer.device = DisplayFilterRenderer.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        // Around the picture, in full screen, the border under this view shows through
        metalLayer.isOpaque = false
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func makeBackingLayer() -> CALayer { metalLayer }

    // Clicks go to the keyboard text input over the screen
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ frame: VDPFrame?, _ settings: DisplayFilterSettings, scale: CGFloat) {
        var changed = (settings != self.settings) || (scale != self.scale)
        self.settings = settings
        self.scale = scale
        if let frame, frame.counter != vdpFrame?.counter {
            vdpFrame = frame
            if let source = ScreenCapture.filterSource(frame), renderer?.setSource(source) == true {
                changed = true
            }
        }
        if (changed) { drawFrame() }
    }

    /// Only for the MCP server's offscreen window pictures, which can't see a Metal layer
    override func draw(_ dirtyRect: NSRect) {
        guard let vdpFrame, let source = ScreenCapture.filterSource(vdpFrame),
              let image = DisplayFilterRenderer.image(of: source, settings) else { return }
        let size = CGSize(width: EmulatorWindowScale.baseWidth * scale, height: EmulatorWindowScale.baseHeight * scale)
        NSGraphicsContext.current?.cgContext.draw(image, in: CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                                                                   width: size.width, height: size.height))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        drawFrame()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        drawFrame()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        drawFrame()
    }

    private func drawFrame() {
        guard let window, let renderer else { return }
        let backing = window.backingScaleFactor
        let size = CGSize(width: (bounds.width * backing).rounded(), height: (bounds.height * backing).rounded())
        guard size.width >= 1, size.height >= 1 else { return }
        metalLayer.contentsScale = backing
        if (metalLayer.drawableSize != size) { metalLayer.drawableSize = size }
        guard let drawable = metalLayer.nextDrawable(),
              let commands = renderer.draw(settings, scale: max(1, Int((scale * backing).rounded())), to: drawable.texture) else { return }
        commands.present(drawable)
        commands.commit()
    }
}

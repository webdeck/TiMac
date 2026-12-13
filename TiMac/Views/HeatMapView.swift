//
//  HeatMapView.swift
//  TiMac
//
//  The Heat Map window: controls, the minimap of the whole space (drag to choose rows), and
//  the detail of those rows, a cell per byte with a tooltip; a click opens the byte's explorer.
//

import SwiftUI

struct HeatMapView: View {
    @Bindable private var model = AppModel.shared.heatMapViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.heatMap, window.windowNumber)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HeatMapControls(model: model)
                HStack(alignment: .top, spacing: 16) {
                    HeatMinimap(model: model)
                    HeatDetailView(model: model)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear {
            HeatMap.shared.isWindowOpen = true
            model.refresh()
        }
        .onDisappear {
            HeatMap.shared.isWindowOpen = false
        }
    }
}

private struct HeatMapControls: View {
    @Bindable var model: HeatMapViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Picker("", selection: $model.selectedTab) {
                    ForEach(HeatTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
                if (model.selectedTab == .banked) {
                    if (model.bankedNames.isEmpty) {
                        Text("No banked memory used yet").foregroundStyle(.secondary)
                    } else {
                        Picker("Space", selection: $model.selectedBanked) {
                            ForEach(model.bankedNames, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                        .frame(width: 260)
                    }
                }
                Spacer()
                Text(model.isRecording ? String(format: "Recording · %.1f s", model.elapsed) : "Not recording")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button("Reset") { model.reset() }
            }
            HStack(spacing: 12) {
                Toggle(isOn: $model.showsRead) { Text("Read").foregroundStyle(.green) }
                Toggle(isOn: $model.showsWrite) { Text("Write").foregroundStyle(.red) }
                Toggle(isOn: $model.showsExecute) { Text("Execute").foregroundStyle(.blue) }
                Divider().frame(height: 16)
                Picker("", selection: $model.mode) {
                    Text("Count").tag(HeatMode.count)
                    Text("Recency").tag(HeatMode.recency)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 160)
                Toggle("Log scale", isOn: $model.isLogScale)
                    .disabled(model.mode != .count)
                Divider().frame(height: 16)
                Text("Range")
                Slider(value: $model.rangeSeconds, in: 1...60, step: 1)
                    .frame(width: 160)
                    .disabled(model.isSinceReset)
                Text(model.isSinceReset ? "—" : "\(Int(model.rangeSeconds)) s")
                    .monospacedDigit()
                    .frame(width: 36, alignment: .leading)
                Toggle("Since reset", isOn: $model.isSinceReset)
            }
        }
    }
}

private struct HeatMinimap: View {
    var model: HeatMapViewModel
    static let width: CGFloat = 384
    @State private var dragRows: (Int, Int)? = nil

    private var scale: CGFloat { Self.width / CGFloat(HeatMapViewModel.minimapWidth) }

    /// The detail's bytes on the minimap: whole rows, or the columns when it's within one row.
    private var selectionBox: CGRect {
        let columns = CGFloat(HeatMapViewModel.minimapWidth)
        if let (a, b) = dragRows {
            return CGRect(x: 0, y: CGFloat(min(a, b)) * scale, width: Self.width, height: CGFloat(abs(a - b) + 1) * scale)
        }
        guard let start = model.minimapPosition(model.detail.lowerBound) else { return .zero }
        let end = model.minimapPosition(model.detail.upperBound - 1) ?? min(start + model.detail.count, model.minimapSize) - 1
        let first = start / model.bytesPerPixel
        let last = max(end, start) / model.bytesPerPixel
        let firstRow = first / HeatMapViewModel.minimapWidth
        let lastRow = last / HeatMapViewModel.minimapWidth
        if (firstRow == lastRow) {
            let x0 = CGFloat(first % HeatMapViewModel.minimapWidth)
            let x1 = CGFloat(last % HeatMapViewModel.minimapWidth + 1)
            return CGRect(x: x0 * scale, y: CGFloat(firstRow) * scale, width: (x1 - x0) * scale, height: scale)
        }
        return CGRect(x: 0, y: CGFloat(firstRow) * scale, width: columns * scale, height: CGFloat(lastRow - firstRow + 1) * scale)
    }

    private func row(_ y: CGFloat) -> Int {
        min(max(Int(y / scale), 0), model.minimapRows - 1)
    }

    var body: some View {
        let height = CGFloat(model.minimapRows) * scale
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Color.black
                if let image = model.minimapImage {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: Self.width, height: height)
                }
                let box = selectionBox
                // Drawn around the selection, not over it: a big space's selection can be one pixel row
                Rectangle()
                    .stroke(Color.yellow, lineWidth: 1)
                    .frame(width: box.width + 2, height: box.height + 2)
                    .offset(x: box.minX - 1, y: box.minY - 1)
                // Gaps between the used chunks of a big space, over the box: a gap is often its edge
                Path { path in
                    for row in model.minimapBreaks {
                        path.move(to: CGPoint(x: 0, y: CGFloat(row) * scale))
                        path.addLine(to: CGPoint(x: Self.width, y: CGFloat(row) * scale))
                    }
                }
                .stroke(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            .frame(width: Self.width, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        dragRows = (row(value.startLocation.y), row(value.location.y))
                    }
                    .onEnded { value in
                        dragRows = nil
                        if (abs(value.translation.height) < 3) {
                            model.selectMinimapPoint(row: row(value.location.y),
                                                     column: min(max(Int(value.location.x / scale), 0), HeatMapViewModel.minimapWidth - 1))
                        } else {
                            model.selectMinimapRows(row(value.startLocation.y), row(value.location.y))
                        }
                    }
            )
            Text((model.usedChunks.isEmpty ? "\(model.label(0)) – \(model.label(max(model.spaceSize - 1, 0)))"
                  : "Used only: \(model.usedChunks.count) of \(model.spaceSize / HeatSpace.chunkSize) 4K blocks") +
                 (model.bytesPerPixel > 1 ? " · \(model.bytesPerPixel) bytes a pixel" : "") +
                 " · rows of \(model.minimapRowBytes) bytes")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Drag rows to show them in detail; click to center on a point.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(width: Self.width, alignment: .topLeading)
    }
}

private struct HeatDetailView: View {
    @Bindable var model: HeatMapViewModel
    /// The byte under the pointer, and the pointer in the scroll view (for the tooltip)
    @State private var hoverOffset: Int? = nil
    @State private var hoverPoint: CGPoint = .zero
    private static let labelWidth: CGFloat = 110
    private static let scrollerWidth: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let columns = model.bytesPerRow
            // Cells fill the width (no horizontal scrolling), in whole points so every row's grid line lands on a pixel
            let cell = max(4, ((geo.size.width - Self.labelWidth - Self.scrollerWidth) / CGFloat(columns)).rounded(.down))
            let rows = (model.detail.count + columns - 1) / columns
            VStack(alignment: .leading, spacing: 6) {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<rows, id: \.self) { r in
                            HeatDetailRow(model: model, row: r, columns: columns, cell: cell,
                                          labelWidth: Self.labelWidth, hoverOffset: $hoverOffset)
                        }
                    }
                }
                // Back to the top for another space or rows
                .id("\(model.spaceName ?? "") \(model.detail)")
                .background(Color.black)
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let point): hoverPoint = point
                    case .ended: hoverOffset = nil
                    }
                }
                // An offset in the last space would be shown with this one's label
                .onChange(of: model.spaceName) { hoverOffset = nil }
                .overlay(alignment: .topLeading) { tooltip }
                HStack {
                    Text("\(model.label(model.detail.lowerBound)) – \(model.label(model.detail.upperBound - 1))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(model.canReveal ? "Click a byte to show it in its explorer." : "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Over the scroll view, not in it, so it isn't clipped: right of and below the pointer
    /// when it fits, otherwise left of or above it, and never past an edge.
    private var tooltip: some View {
        GeometryReader { geo in
            if let offset = hoverOffset {
                let p = hoverPoint
                let size = geo.size
                Text(model.tooltip(offset))
                    .font(.system(size: 11, design: .monospaced))
                    .padding(6)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                    .fixedSize()
                    .alignmentGuide(.leading) { d in -Self.place(p.x, d.width, size.width) }
                    .alignmentGuide(.top) { d in -Self.place(p.y, d.height, size.height) }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Where a tooltip of `length` starts along one axis of `space`, near pointer `at`.
    private static func place(_ at: CGFloat, _ length: CGFloat, _ space: CGFloat) -> CGFloat {
        var start = at + 14
        if (start + length > space) {
            start = at - 14 - length
        }
        return max(0, min(start, space - length))
    }
}

/// One row of the detail: its address label and a cell per byte.
private struct HeatDetailRow: View {
    var model: HeatMapViewModel
    let row: Int
    let columns: Int
    let cell: CGFloat
    let labelWidth: CGFloat
    @Binding var hoverOffset: Int?

    private var start: Int { row * columns }

    private func offset(at point: CGPoint) -> Int? {
        guard point.x >= labelWidth else { return nil }
        let i = start + min(Int((point.x - labelWidth) / cell), columns - 1)
        return i < model.detail.count ? model.detail.lowerBound + i : nil
    }

    var body: some View {
        Canvas { context, size in
            let pixels = model.detailPixels
            for c in 0..<columns where start + c < pixels.count {
                let p = pixels[start + c]
                guard (p.r | p.g | p.b) != 0 else { continue }
                context.fill(Path(CGRect(x: labelWidth + CGFloat(c) * cell, y: 0, width: cell, height: cell)),
                             with: .color(Color(red: Double(p.r) / 255, green: Double(p.g) / 255, blue: Double(p.b) / 255)))
            }
            if (cell >= 8) {
                var grid = Path()
                let end = min(columns, model.detail.count - start)
                for c in 0...end {
                    grid.move(to: CGPoint(x: labelWidth + CGFloat(c) * cell, y: 0))
                    grid.addLine(to: CGPoint(x: labelWidth + CGFloat(c) * cell, y: cell))
                }
                grid.move(to: CGPoint(x: labelWidth, y: cell - 0.25))
                grid.addLine(to: CGPoint(x: labelWidth + CGFloat(end) * cell, y: cell - 0.25))
                context.stroke(grid, with: .color(white: 0.2), lineWidth: 0.5)
            }
            if (row % max(1, Int((12 / cell).rounded(.up))) == 0) {
                let text = Text(model.label(model.detail.lowerBound + start))
                    .font(.system(size: min(11, max(8, cell - 2)), design: .monospaced))
                    .foregroundColor(.white)
                context.draw(text, at: CGPoint(x: labelWidth - 6, y: cell / 2), anchor: .trailing)
            }
        }
        .frame(height: cell)
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let point): hoverOffset = offset(at: point)
            case .ended: hoverOffset = nil
            }
        }
        .onTapGesture(coordinateSpace: .local) { point in
            if let o = offset(at: point), model.canReveal {
                model.reveal(o)
            }
        }
    }
}

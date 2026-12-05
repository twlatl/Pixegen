import SwiftUI

/// The right sidebar's panels, each free to be moved on its own.
enum PaletteID: String, CaseIterable {
    case align, color, layers
}

/// Where a panel was left: its right edge's distance from the editor's right edge, so a resized window keeps it
/// against that side, and its top's distance from the editor's top.
struct PalettePlacement: Codable, Equatable {
    var trailing: Double
    var top: Double
}

/// What's remembered about the palettes across launches: where each was dropped, and the Layers panel's height once
/// its bottom edge has been dragged.
struct PaletteLayout: Codable, Equatable, RawRepresentable {
    /// By `PaletteID.rawValue`. A panel with no entry sits in the default stack at the editor's top right.
    var placements: [String: PalettePlacement] = [:]
    var layersHeight: Double?

    init() {}

    // Coded by hand: a RawRepresentable's own Codable would encode through `rawValue`, which encodes again, forever.
    private enum CodingKeys: String, CodingKey { case placements, layersHeight }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        placements = try container.decodeIfPresent([String: PalettePlacement].self, forKey: .placements) ?? [:]
        layersHeight = try container.decodeIfPresent(Double.self, forKey: .layersHeight)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(placements, forKey: .placements)
        try container.encodeIfPresent(layersHeight, forKey: .layersHeight)
    }

    init?(rawValue: String) {
        guard let data = rawValue.data(using: .utf8),
              let layout = try? JSONDecoder().decode(PaletteLayout.self, from: data) else { return nil }
        self = layout
    }

    var rawValue: String {
        guard let data = try? JSONEncoder().encode(self), let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }
}

/// The arithmetic of where palettes sit and how they snap to each other.
enum PaletteGeometry {
    /// How close an edge must come to another's to be pulled flush against it.
    static let snapDistance: CGFloat = 14
    /// The strip along the top of each card that moves it.
    static let gripHeight: CGFloat = 18
    static let cornerRadius: CGFloat = 10
    /// The Layers panel's shortest open height.
    static let minimumLayersHeight: CGFloat = 160

    /// `origin` moved back inside `bounds` so the whole palette stays reachable. A bounds or palette that hasn't been
    /// measured yet is left alone.
    static func clampedOrigin(_ origin: CGPoint, size: CGSize, bounds: CGSize) -> CGPoint {
        guard bounds.width > 1, bounds.height > 1, size.width > 1, size.height > 1 else { return origin }
        return CGPoint(x: min(max(0, bounds.width - size.width), max(0, origin.x)),
                       y: min(max(0, bounds.height - size.height), max(0, origin.y)))
    }

    /// `origin` pulled so the palette's edges lie flush against the editor's, or against another palette's it's beside
    /// or above, when they come within `snapDistance`. That is the magnetism: drop one near another and it joins.
    static func snappedOrigin(_ origin: CGPoint, size: CGSize, others: [CGRect], bounds: CGSize) -> CGPoint {
        let rect = CGRect(origin: origin, size: size)
        var xs: [CGFloat] = [0, bounds.width - size.width]
        var ys: [CGFloat] = [0, bounds.height - size.height]
        for other in others {
            // Only one it's level with can be a neighbor to the side; only one it's over, above or below.
            if rect.minY <= other.maxY + snapDistance, rect.maxY >= other.minY - snapDistance {
                xs += [other.maxX, other.minX - size.width, other.minX, other.maxX - size.width]
            }
            if rect.minX <= other.maxX + snapDistance, rect.maxX >= other.minX - snapDistance {
                ys += [other.maxY, other.minY - size.height, other.minY, other.maxY - size.height]
            }
        }
        return CGPoint(x: nearest(to: origin.x, in: xs), y: nearest(to: origin.y, in: ys))
    }

    private static func nearest(to value: CGFloat, in candidates: [CGFloat]) -> CGFloat {
        guard let best = candidates.min(by: { abs($0 - value) < abs($1 - value) }),
              abs(best - value) <= snapDistance else { return value }
        return best
    }
}

/// The Align, Color and Layers panels, free of the window's right edge. Until one is dragged it sits in a stack at
/// the top right, as the sidebar did; drag the grip along its top and it stays wherever it's left, and snaps flush
/// against the others when brought near them.
struct FloatingPalettes: View {
    @Bindable var session: EditorSession
    /// The canvas, in the editor's coordinates: the default stack starts at its top, and Layers ends at its bottom.
    var canvasFrame: CGRect
    var exportSlices: () -> Void
    @AppStorage("layersPanelWidth") private var storedWidth = 252.0
    @AppStorage("colorPalette.visible") private var showsColorPalette = true
    @AppStorage("alignPanel.visible") private var showsAlignPanel = true
    @AppStorage("layersPanel.visible") private var showsLayersPanel = true
    @AppStorage("layersPanel.collapsed") private var layersCollapsed = false
    @AppStorage("alignPanel.collapsed") private var alignCollapsed = false
    @AppStorage("colorPalette.collapsed") private var colorCollapsed = false
    @AppStorage("palettes.layout") private var layout = PaletteLayout()
    @State private var bounds: CGSize = .zero
    @State private var sizes: [PaletteID: CGSize] = [:]
    /// Back to front: the one touched last is on top.
    @State private var stacking: [PaletteID] = PaletteID.allCases
    @State private var dragging: PaletteID?
    @State private var dragStart: CGPoint = .zero
    @State private var dragTranslation: CGSize = .zero
    @State private var heightStart: Double?
    @State private var widthStart: CGFloat?

    private var width: CGFloat { min(LayersPanel.widths.upperBound, max(LayersPanel.widths.lowerBound, storedWidth)) }

    private var visible: [PaletteID] {
        PaletteID.allCases.filter(isShown)
    }

    /// Export for Web takes Layers' place and shows whether or not Layers is open.
    private func isShown(_ id: PaletteID) -> Bool {
        switch id {
        case .align: showsAlignPanel
        case .color: showsColorPalette
        case .layers: showsLayersPanel || session.exportPanelOpen
        }
    }

    private func close(_ id: PaletteID) {
        switch id {
        case .align: showsAlignPanel = false
        case .color: showsColorPalette = false
        case .layers:
            if session.exportPanelOpen { session.closeExportPanel() } else { showsLayersPanel = false }
        }
    }

    private func title(_ id: PaletteID) -> String {
        switch id {
        case .align: "Align"
        case .color: "Color and Swatches"
        case .layers: session.exportPanelOpen ? "Export for Web" : "Layers"
        }
    }

    private func isCollapsed(_ id: PaletteID) -> Bool {
        switch id {
        case .align: alignCollapsed
        case .color: colorCollapsed
        case .layers: layersCollapsed
        }
    }

    /// The bottom of the area the palettes may use: the canvas's, once it's been measured.
    private var bottomLimit: CGFloat { canvasFrame.maxY > 1 ? canvasFrame.maxY : bounds.height }

    /// Where it sits before it has been dragged: in the stack at the top right, under the unmoved panels above it.
    private func defaultOrigin(of id: PaletteID) -> CGPoint {
        var y = max(0, canvasFrame.minY)
        for other in visible {
            if other == id { break }
            if layout.placements[other.rawValue] == nil { y += sizes[other]?.height ?? 0 }
        }
        return CGPoint(x: bounds.width - width, y: y)
    }

    private func restingOrigin(of id: PaletteID) -> CGPoint {
        guard let placement = layout.placements[id.rawValue] else { return defaultOrigin(of: id) }
        return CGPoint(x: bounds.width - placement.trailing - width, y: placement.top)
    }

    private func origin(of id: PaletteID) -> CGPoint {
        let size = sizes[id] ?? .zero
        if dragging == id {
            let moved = CGPoint(x: dragStart.x + dragTranslation.width, y: dragStart.y + dragTranslation.height)
            let others = visible.filter { $0 != id }.compactMap { other in
                sizes[other].map { CGRect(origin: shownOrigin(of: other), size: $0) }
            }
            let clamped = PaletteGeometry.clampedOrigin(moved, size: size, bounds: bounds)
            return PaletteGeometry.clampedOrigin(
                PaletteGeometry.snappedOrigin(clamped, size: size, others: others, bounds: bounds), size: size, bounds: bounds)
        }
        return shownOrigin(of: id)
    }

    /// Where a panel not being dragged is drawn.
    private func shownOrigin(of id: PaletteID) -> CGPoint {
        PaletteGeometry.clampedOrigin(restingOrigin(of: id), size: sizes[id] ?? .zero, bounds: bounds)
    }

    /// Layers fills what's left under it, down to the canvas's bottom, until its bottom edge has been dragged.
    private func layersHeight(top: CGFloat) -> CGFloat {
        let room = max(PaletteGeometry.minimumLayersHeight, bounds.height - top)
        let wanted = layout.layersHeight.map { CGFloat($0) } ?? max(0, bottomLimit - top)
        return min(room, max(PaletteGeometry.minimumLayersHeight, wanted))
    }

    var body: some View {
        // Fills the editor so each palette's offset is from its top left, and takes no clicks of its own: those fall
        // through to the canvas everywhere a card isn't.
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { bounds = $0 }
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(stacking.filter(visible.contains), id: \.self) { id in
                        card(id).offset(x: origin(of: id).x, y: origin(of: id).y)
                    }
                }
            }
    }

    private func card(_ id: PaletteID) -> some View {
        let origin = origin(of: id)
        let flexible = id == .layers && !isCollapsed(id)
        return VStack(spacing: 0) {
            grip(id)
            Divider()
            content(id)
                .frame(height: flexible ? layersHeight(top: origin.y) - PaletteGeometry.gripHeight - 1 : nil)
        }
        .frame(width: width)
        .fixedSize(horizontal: true, vertical: true)
        .background(PixegenAppearance.editorBackground)
        .overlay(alignment: .leading) { widthEdge }
        .overlay(alignment: .bottom) { if flexible { heightEdge } }
        .overlay {
            RoundedRectangle(cornerRadius: PaletteGeometry.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: PaletteGeometry.cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 16, y: 8)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { sizes[id] = $0 }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func content(_ id: PaletteID) -> some View {
        switch id {
        case .align:
            ArrangePanel(session: session, width: width)
        case .color:
            ColorSwatchesPanel(session: session, width: width)
        case .layers:
            if session.exportPanelOpen {
                ExportPanel(session: session, width: width, export: exportSlices)
            } else {
                LayersPanel(session: session, width: width)
            }
        }
    }

    // MARK: Moving

    /// The strip along a card's top that moves it, wherever it is. The panels' own title rows hold buttons and menus.
    private func grip(_ id: PaletteID) -> some View {
        Capsule().fill(Color.primary.opacity(0.22)).frame(width: 36, height: 3)
            .frame(maxWidth: .infinity).frame(height: PaletteGeometry.gripHeight - 1)
            .contentShape(Rectangle())
            .pointerStyle(dragging == id ? .grabActive : .grabIdle)
            .gesture(move(id))
            .help("Drag to move the panel")
            .overlay(alignment: .leading) {
                Button { close(id) } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        .frame(width: PaletteGeometry.gripHeight, height: PaletteGeometry.gripHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).padding(.leading, 4)
                .help("Close \(title(id))").accessibilityLabel("Close \(title(id))")
            }
    }

    /// In the editor's coordinates, which don't move as the card does. A gesture on the card itself would measure
    /// the drag in a space that's sliding under the pointer, and the card would chase it.
    private func move(_ id: PaletteID) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("editor"))
            .onChanged { value in
                if dragging != id {
                    dragStart = shownOrigin(of: id)
                    dragging = id
                    stacking.removeAll { $0 == id }
                    stacking.append(id)
                }
                dragTranslation = value.translation
            }
            .onEnded { _ in
                let settled = origin(of: id)
                var updated = layout
                updated.placements[id.rawValue] = PalettePlacement(trailing: Double(bounds.width - settled.x - width), top: Double(settled.y))
                layout = updated
                dragTranslation = .zero
                dragging = nil
            }
    }

    // MARK: Resizing

    /// Dragging the left edge sets the width every panel shares, within `LayersPanel.widths`. The right edges stay put.
    private var widthEdge: some View {
        Color.clear.frame(width: 8).contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = widthStart ?? width
                    widthStart = start
                    storedWidth = min(LayersPanel.widths.upperBound, max(LayersPanel.widths.lowerBound, (Double(start) - value.translation.width).rounded()))
                }
                .onEnded { _ in widthStart = nil })
            .help("Drag to resize the panels")
    }

    /// Dragging the Layers panel's bottom edge sets its height.
    private var heightEdge: some View {
        Color.clear.frame(height: 8).contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = heightStart ?? Double(sizes[.layers]?.height ?? 0)
                    heightStart = start
                    layout.layersHeight = max(Double(PaletteGeometry.minimumLayersHeight), (start + value.translation.height).rounded())
                }
                .onEnded { _ in heightStart = nil })
            .help("Drag to resize the panel")
    }
}

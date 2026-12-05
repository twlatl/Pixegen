import SwiftUI

/// How the tool rail lays out its tools: one column as it always has, or two for a rail about half as tall when one
/// doesn't fit.
enum ToolRailLayout {
    static let buttonSize: CGFloat = 36
    static let columnSpacing: CGFloat = 8
    static let rowSpacing: CGFloat = 10

    /// 56 pt in one column; 92 in two (two buttons, the gap between them and 6 pt margins each side).
    static func width(columns: Int) -> CGFloat {
        columns >= 2 ? buttonSize * 2 + columnSpacing + 12 : 56
    }

    /// The tools in rows of `columns`, in the rail's order read left to right.
    static func rows(_ tools: [NavigationTool], columns: Int) -> [[NavigationTool]] {
        let count = min(2, max(1, columns))
        return stride(from: 0, to: tools.count, by: count).map { Array(tools[$0..<min($0 + count, tools.count)]) }
    }
}

/// The tools, with the color swatches under them: in one column while they fit the height they're given, otherwise
/// in two, which scroll if that's still too short.
struct ToolRail: View {
    @Bindable var session: EditorSession
    /// The most height the rail may take. Nil, and it fills whatever height it's offered, as the tests do.
    var maximumHeight: CGFloat?

    var body: some View {
        // The cap is only a limit on what is offered. The rail then keeps the chosen layout's own height, so a
        // shorter stack ends at the color swatches instead of stretching down to the limit.
        HeightCap(maxHeight: maximumHeight) {
            ViewThatFits(in: .vertical) {
                ToolRailStack(session: session, columns: 1)
                ToolRailStack(session: session, columns: 2)
                // Scrolls when even two columns are too tall, rather than pushing the bars above and below away.
                // An explicit height (only when one is given) so the scroller is that tall and actually scrolls; left
                // unset, it fills the height it's offered.
                IndicatorlessScrollView { ToolRailStack(session: session, columns: 2) }
                    .frame(width: ToolRailLayout.width(columns: 2))
                    .frame(height: maximumHeight)
            }
        }
    }
}

/// Offers its child at most `maxHeight`, then adopts the child's size. A plain `frame(maxHeight:)` would grow to
/// the limit and leave empty space under the tools.
private struct HeightCap: Layout {
    var maxHeight: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        return child.sizeThatFits(capped(proposal))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: capped(proposal))
    }

    private func capped(_ proposal: ProposedViewSize) -> ProposedViewSize {
        guard let maxHeight else { return proposal }
        let offered = proposal.height.map { min($0, maxHeight) } ?? maxHeight
        return ProposedViewSize(width: proposal.width, height: offered)
    }
}

/// Where the floating tool rail sits, and how it's kept on screen.
enum FloatingToolRailLayout {
    /// Inset from the canvas's top left before anyone has dragged the rail.
    static let inset: CGFloat = 8
    static let cornerRadius: CGFloat = 10
    /// Left free below a rail that has grown as tall as it may, so it can still be dragged off that spot.
    static let dragClearance: CGFloat = 160

    /// The most of `boundsHeight` the tools may take. `dragClearance` stays out of it, so the card never covers
    /// the whole editor.
    static func railHeightCap(boundsHeight: CGFloat) -> CGFloat {
        max(0, boundsHeight - dragClearance)
    }

    /// The canvas's top left, the rail's place until it's been dragged.
    static func defaultOrigin(canvasFrame: CGRect) -> CGPoint {
        CGPoint(x: canvasFrame.minX + inset, y: canvasFrame.minY + inset)
    }

    /// `origin` moved back inside `bounds` so the whole rail stays reachable. A bounds or rail that hasn't been
    /// measured yet is left alone, rather than pinning the rail to the corner for a frame.
    static func clampedOrigin(_ origin: CGPoint, rail: CGSize, bounds: CGSize) -> CGPoint {
        guard bounds.width > 1, bounds.height > 1, rail.width > 1, rail.height > 1 else { return origin }
        let maxX = max(0, bounds.width - rail.width)
        let maxY = max(0, bounds.height - rail.height)
        return CGPoint(x: min(maxX, max(0, origin.x)), y: min(maxY, max(0, origin.y)))
    }
}

/// The tool rail, free of the window's left edge. It starts over the canvas's top left; drag the padding around
/// the tools and it stays wherever it's left, including over the canvas or the other panels.
struct FloatingToolRail: View {
    var session: EditorSession
    /// The canvas, in the editor's coordinates, so a rail that hasn't been moved sits at its top left.
    var canvasFrame: CGRect
    @AppStorage("toolRail.placed") private var placed = false
    @AppStorage("toolRail.originX") private var storedX = 0.0
    @AppStorage("toolRail.originY") private var storedY = 0.0
    @State private var dragStart: CGPoint?
    @State private var dragTranslation: CGSize = .zero
    @State private var isDragging = false
    @State private var bounds: CGSize = .zero
    @State private var railSize: CGSize = .zero

    /// Where it would sit if the pointer weren't down: the last place it was dropped, or the canvas's top left.
    private var restingOrigin: CGPoint {
        placed ? CGPoint(x: storedX, y: storedY) : FloatingToolRailLayout.defaultOrigin(canvasFrame: canvasFrame)
    }

    /// The resting place, plus a drag in progress, pulled back inside the editor.
    private var shownOrigin: CGPoint {
        let base = dragStart.map { CGPoint(x: $0.x + dragTranslation.width, y: $0.y + dragTranslation.height) } ?? restingOrigin
        return FloatingToolRailLayout.clampedOrigin(base, rail: railSize, bounds: bounds)
    }

    /// Short of the editor's bottom, so a rail that can't shrink any further can still be dragged.
    private var railMaxHeight: CGFloat? {
        guard bounds.height > 1 else { return nil }
        return FloatingToolRailLayout.railHeightCap(boundsHeight: bounds.height)
    }

    var body: some View {
        // Fills the editor so the rail's offset is from its top left, and takes no clicks of its own: those fall
        // through to the canvas everywhere the card isn't.
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { bounds = $0 }
            .overlay(alignment: .topLeading) {
                card
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { railSize = $0 }
                    .offset(x: shownOrigin.x, y: shownOrigin.y)
            }
    }

    private var card: some View {
        ToolRail(session: session, maximumHeight: railMaxHeight)
            // As wide and as tall as the tools. Offered the whole editor, the card would otherwise grow past the
            // color swatches.
            .fixedSize()
            .background {
                RoundedRectangle(cornerRadius: FloatingToolRailLayout.cornerRadius, style: .continuous)
                    .fill(PixegenAppearance.editorBackground)
                    .contentShape(Rectangle())
                    .gesture(drag)
                    .pointerStyle(isDragging ? .grabActive : .grabIdle)
                    .help("Drag to move the tools")
            }
            .overlay {
                RoundedRectangle(cornerRadius: FloatingToolRailLayout.cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: FloatingToolRailLayout.cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(0.45), radius: 16, y: 8)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tools")
            .accessibilityIdentifier("toolRail")
    }

    /// In the editor's coordinates, which don't move as the card does. A gesture on the card itself would measure
    /// the drag in a space that's sliding under the pointer, and the rail would chase it.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("editor"))
            .onChanged { value in
                if dragStart == nil { dragStart = restingOrigin }
                dragTranslation = value.translation
                isDragging = true
            }
            .onEnded { _ in
                let settled = shownOrigin
                storedX = settled.x
                storedY = settled.y
                placed = true
                dragTranslation = .zero
                dragStart = nil
                isDragging = false
            }
    }
}

/// The rail's contents: the tools in rows, and the color swatches.
struct ToolRailStack: View {
    @Bindable var session: EditorSession
    let columns: Int

    private var tools: [NavigationTool] { NavigationTool.allCases.filter { $0 != .idle } }

    var body: some View {
        let width = ToolRailLayout.width(columns: columns)
        let twoColumns = columns >= 2
        VStack(spacing: ToolRailLayout.rowSpacing) {
            ForEach(Array(ToolRailLayout.rows(tools, columns: columns).enumerated()), id: \.offset) { _, row in
                HStack(spacing: ToolRailLayout.columnSpacing) {
                    ForEach(row, id: \.self) { toolButton($0) }
                }
                // A lone last tool stays in the left column.
                .frame(width: twoColumns ? ToolRailLayout.buttonSize * 2 + ToolRailLayout.columnSpacing : ToolRailLayout.buttonSize,
                       alignment: .leading)
            }
            ColorPaletteControls(session: session).padding(.top, 8)
        }
        .padding(.top, 16).padding(.bottom, 12)
        .frame(width: width)
    }

    // The rail's button in pieces: as one expression the type checker times out (Xcode 26.6).
    @ViewBuilder private func toolIcon(_ tool: NavigationTool) -> some View {
        if tool == .gradient, session.gradientToolMode == .paintBucket { Image("PaintBucketIcon").resizable().scaledToFit().frame(width: 18, height: 18) }
        else if tool == .gradient { GradientToolIcon().frame(width: 18, height: 18) }
        else if tool == .cloneStamp { CloneStampToolIcon().frame(width: 18, height: 18) }
        else if tool == .slice { SliceToolIcon().frame(width: 18, height: 18) }
        else if tool == .lasso, session.lassoKind == .polygonal { PolygonalLassoToolIcon().frame(width: 18, height: 18) }
        else if tool == .wand, session.wandMode == .object { ObjectSelectionToolIcon().frame(width: 18, height: 18) }
        // The Shape tool's icon is the shape it draws.
        else if tool == .shape { Image(systemName: session.shapeKind.symbol).font(.system(size: 17)) }
        else if tool == .pathSelection { PathSelectionToolIcon(direct: session.pathSelectionMode == .direct).frame(width: 18, height: 18) }
        else if tool == .pen { PenToolIcon(mode: session.penMode).frame(width: 18, height: 18) }
        // The Marquee's icon follows its shape: a dashed circle in Ellipse mode.
        else { Image(systemName: tool == .marquee && session.marqueeKind == .ellipse ? "circle.dashed" : session.symbol(for: tool)).font(.system(size: 17)) }
    }

    private func toolButton(_ tool: NavigationTool) -> some View {
        let selected = session.tool == tool
        let flyout = tool == .shape || tool == .pathSelection || tool == .pen || tool == .gradient
        return Button { session.selectTool(tool) } label: {
            toolIcon(tool)
                .frame(width: ToolRailLayout.buttonSize, height: ToolRailLayout.buttonSize)
                .overlay(alignment: .bottomTrailing) { if flyout { ToolFlyoutCorner().padding(4) } }
                .background(selected ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Color.white.opacity(0.14) : .clear) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(tool.label).accessibilityLabel(tool.label)
        .foregroundStyle(.primary)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .overlay { toolFlyout(tool) }
    }

    /// Holding the Shape tool, or right-clicking it, shows every shape it draws; the Path Selection tool, its two modes;
    /// the Pen tool, its five.
    @ViewBuilder private func toolFlyout(_ tool: NavigationTool) -> some View {
        if tool == .shape {
            PressAndHold(click: { session.selectTool(.shape) }, hold: { ShapeToolMenu.show(for: session) })
                .accessibilityHidden(true)
        } else if tool == .pathSelection {
            PressAndHold(click: { session.selectTool(.pathSelection) }, hold: { PathSelectionToolMenu.show(for: session) })
                .accessibilityHidden(true)
        } else if tool == .pen {
            PressAndHold(click: { session.selectTool(.pen) }, hold: { PenToolMenu.show(for: session) })
                .accessibilityHidden(true)
        } else if tool == .gradient {
            PressAndHold(click: { session.selectTool(.gradient) }, hold: { GradientToolMenu.show(for: session) })
                .accessibilityHidden(true)
        }
    }
}

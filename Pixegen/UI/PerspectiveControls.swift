import SwiftUI

/// The Move bar's Perspective button: vertical and horizontal keystoning, in a popover.
struct PerspectiveButton: View {
    @Bindable var session: EditorSession
    @State private var shown = false
    private var value: TransformPerspective { session.transformEdit?.perspective ?? TransformPerspective() }
    /// Not for a mask placed on its own, nor once the corners have been dragged by hand.
    private var available: Bool {
        guard let edit = session.transformEdit else { return session.canTransform && !session.transformTargetsMask }
        return !edit.mask && (edit.corners == nil || edit.perspective != nil)
    }
    var body: some View {
        Button("Perspective") { shown.toggle() }
            .disabled(!available)
            .help("Tilt the layer vertically or horizontally")
            .accessibilityIdentifier("transformPerspective")
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Perspective").font(.headline)
                    row("Vertical", \.vertical, low: TransformPerspective(vertical: -1), high: TransformPerspective(vertical: 1))
                    row("Horizontal", \.horizontal, low: TransformPerspective(horizontal: -1), high: TransformPerspective(horizontal: 1))
                }
                .padding(14).frame(width: 260).disabled(!available)
            }
    }

    private func row(_ title: String, _ axis: WritableKeyPath<TransformPerspective, CGFloat>,
                     low: TransformPerspective, high: TransformPerspective) -> some View {
        let percent = Binding<Double>(get: { (Double(value[keyPath: axis]) * 100).rounded() }, set: { number in
            var next = value
            next[keyPath: axis] = CGFloat(number.rounded()) / 100
            session.setPerspective(next)
        })
        return VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(percent.wrappedValue))%").monospacedDigit().foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                PerspectiveIcon(perspective: low)
                Slider(value: percent, in: -100...100) { Text(title) }
                    .labelsHidden()
                    .accessibilityIdentifier("perspective\(title)")
                PerspectiveIcon(perspective: high)
            }
        }
    }
}

/// A grid of nine tiles keystoned as the end of a slider would.
private struct PerspectiveIcon: View {
    let perspective: TransformPerspective
    var body: some View {
        Canvas { context, size in
            let map = DistortWarp.homography(perspective.unitCorners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
            let gap: CGFloat = 0.04
            for row in 0..<3 {
                for column in 0..<3 {
                    let x = CGFloat(column) / 3, y = CGFloat(row) / 3, side = 1.0 / 3 - gap
                    var tile = Path()
                    tile.addLines([CGPoint(x: x + gap / 2, y: y + gap / 2), CGPoint(x: x + gap / 2 + side, y: y + gap / 2),
                                   CGPoint(x: x + gap / 2 + side, y: y + gap / 2 + side), CGPoint(x: x + gap / 2, y: y + gap / 2 + side)].map(map))
                    tile.closeSubpath()
                    context.fill(tile, with: .style(.secondary))
                }
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

import SwiftUI

struct GradientControls: View {
    @Bindable var session: EditorSession

    var body: some View {
        HStack(spacing: 12) {
            Text("Gradient").font(ToolHeaderStyle.titleFont)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    GradientShapePicker(shape: $session.gradientSettings.shape)
                        .help("Linear runs along the line; Radial spreads out from the start point; Angle sweeps around it")
                    // The tool's gradient, stops that follow the palette in its colors; it opens the gradient editor.
                    GradientWell(title: "Gradient", gradient: session.gradientSettings.gradient.resolved(
                        foreground: session.paletteColor(background: false), background: session.paletteColor(background: true)),
                                 session: session) {
                        session.openGradientPicker(.tool)
                    }
                    // Turns the tool's gradient round, as the well shows it.
                    GradientReverseButton { session.gradientSettings.gradient = session.gradientSettings.gradient.reversed }
                    Text("Opacity").scrubbable(sensitivity: 0.01, value: $session.gradientSettings.opacity, range: 0.01...1)
                    Slider(value: $session.gradientSettings.opacity, in: 0.01...1).frame(width: 100)
                    TextField("Opacity", value: Binding<Double>(get: { Double(session.gradientSettings.opacity * 100) },
                                                                set: { session.gradientSettings.opacity = $0.isFinite ? CGFloat(min(100, max(1, $0)) / 100) : 1 }),
                              format: .number.precision(.fractionLength(0)))
                    .frame(width: 42).textFieldStyle(.roundedBorder)
                    .arrowSteps(value: { Double(session.gradientSettings.opacity * 100) },
                                change: { session.gradientSettings.opacity = CGFloat(min(100, max(1, $0)) / 100) })
                    .help("Press 1–9 for 10–90%, 0 for 100%")
                    .unitSuffix("%")
                }
            }
            .scrollIndicators(.never)
            Spacer(minLength: 0)
            if session.isMaskSelected { Text("Mask").foregroundStyle(.secondary) }
            if session.gradientEdit != nil {
                Button("Cancel") { session.cancelGradient() }
                Button("Apply") { Task { await session.commitGradient() } }
            }
        }
        .padding(.horizontal, 18).toolHeaderBar().releasesFocusOnCommit(session)
        .disabled(session.showsBusy || session.document == nil)
    }
}

/// One-color tool-rail icon: a Floyd–Steinberg dithered fade from empty to solid, so it
/// reads as a gradient in the same monochrome style as the SF Symbols beside it.
struct GradientToolIcon: View {
    /// 16×16 so each dot is exactly 1 pt inside the icon's 16 pt frame.
    private static let pattern: [[Bool]] = {
        let size = 16
        var ramp = (0..<size).map { _ in (0..<size).map { CGFloat($0) / CGFloat(size - 1) } }
        var result = Array(repeating: Array(repeating: false, count: size), count: size)
        for y in 0..<size {
            for x in 0..<size {
                let on = ramp[y][x] >= 0.5
                result[y][x] = on
                let error = ramp[y][x] - (on ? 1 : 0)
                if x + 1 < size { ramp[y][x + 1] += error * 7 / 16 }
                guard y + 1 < size else { continue }
                if x > 0 { ramp[y + 1][x - 1] += error * 3 / 16 }
                ramp[y + 1][x] += error * 5 / 16
                if x + 1 < size { ramp[y + 1][x + 1] += error / 16 }
            }
        }
        return result
    }()
    var body: some View {
        Canvas { context, size in
            let frame = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
            let shape = Path(roundedRect: frame, cornerRadius: 3.5)
            let cell = frame.width / CGFloat(Self.pattern.count)
            var dots = Path()
            for (row, line) in Self.pattern.enumerated() {
                for (column, on) in line.enumerated() where on {
                    dots.addRect(CGRect(x: frame.minX + CGFloat(column) * cell, y: frame.minY + CGFloat(row) * cell,
                                        width: cell, height: cell))
                }
            }
            context.clip(to: shape)
            context.fill(dots, with: .foreground)
            context.stroke(shape, with: .foreground, lineWidth: 1.4)
        }
        .accessibilityHidden(true)
    }
}

/// The options bar for the Paint Bucket.
struct PaintBucketControls: View {
    @Bindable var session: EditorSession

    var body: some View {
        HStack(spacing: 12) {
            Text("Paint Bucket").font(ToolHeaderStyle.titleFont)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Text("Tolerance").scrubbable(sensitivity: 1, value: $session.bucketSettings.tolerance, range: 0...255)
                        TextField("Tolerance", value: Binding(get: { session.bucketSettings.tolerance },
                                                              set: { session.bucketSettings.tolerance = min(255, max(0, $0)) }),
                                  format: .number)
                            .frame(width: 44).textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .arrowSteps(value: { Double(session.bucketSettings.tolerance) },
                                        change: { session.bucketSettings.tolerance = Int(min(255, max(0, $0.rounded()))) })
                    }
                    .help("How far each color channel (0–255) can differ from the clicked color and still be filled")
                    Picker("Sample", selection: $session.bucketSettings.sampleAllLayers) {
                        Text("This Layer").tag(false)
                        Text("All Layers").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help("Read colors from the active layer only, or from every visible layer as shown")
                    Toggle("Contiguous", isOn: $session.bucketSettings.contiguous)
                        .help("Fill only similar pixels connected to the one you click; off fills them everywhere")
                    Text("Opacity").scrubbable(sensitivity: 0.01, value: $session.bucketSettings.opacity, range: 0.01...1)
                    Slider(value: $session.bucketSettings.opacity, in: 0.01...1).frame(width: 100)
                    TextField("Opacity", value: Binding<Double>(get: { Double(session.bucketSettings.opacity * 100) },
                                                                set: { session.bucketSettings.opacity = $0.isFinite ? CGFloat(min(100, max(1, $0)) / 100) : 1 }),
                              format: .number.precision(.fractionLength(0)))
                    .frame(width: 42).textFieldStyle(.roundedBorder)
                    .arrowSteps(value: { Double(session.bucketSettings.opacity * 100) },
                                change: { session.bucketSettings.opacity = CGFloat(min(100, max(1, $0)) / 100) })
                    .help("Press 1–9 for 10–90%, 0 for 100%")
                    .unitSuffix("%")
                }
            }
            .scrollIndicators(.never)
            Spacer(minLength: 0)
            if session.isMaskSelected { Text("Mask").foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 18).toolHeaderBar().releasesFocusOnCommit(session)
        .disabled(session.showsBusy || session.document == nil)
    }
}

/// The Gradient tool's flyout: the Gradient and the Paint Bucket, the current one checked.
@MainActor
enum GradientToolMenu {
    static func show(for session: EditorSession) {
        guard let window = NSApp.keyWindow, let view = window.contentView else { return }
        let menu = NSMenu()
        for mode in GradientToolMode.allCases {
            let item = ActionMenuItem(title: mode.rawValue) {
                session.resolveGradient()
                session.gradientToolMode = mode
                session.selectTool(.gradient)
            }
            item.setIcon(mode == .gradient ? .toolMenuIcon(GradientToolIcon()) : NSImage(named: "PaintBucketIcon")?.sized(14))
            item.state = session.tool == .gradient && mode == session.gradientToolMode ? .on : .off
            // Shown, not bound: G picks the tool, Shift-G the other one.
            item.keyEquivalent = "g"
            item.keyEquivalentModifierMask = []
            menu.addItem(item)
        }
        let location = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        menu.popUp(positioning: nil, at: location, in: view)
    }
}

private extension NSImage {
    /// A copy at `side` points square, for a menu item's icon.
    func sized(_ side: CGFloat) -> NSImage? {
        guard let copy = self.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: side, height: side)
        return copy
    }
}

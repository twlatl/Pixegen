import SwiftUI

/// Shared metrics keep tool switching from changing typography or canvas layout.
enum ToolHeaderStyle {
    static let height: CGFloat = 42
    static let titleFont = Font.system(size: 13, weight: .semibold)
    static let controlFont = Font.system(size: 12)
}

extension View {
    /// Keeps a unit ("%", "px") tight against its field so the two read as one value,
    /// regardless of the wider spacing between controls in a bar.
    func unitSuffix(_ unit: String, spacing: CGFloat = 2) -> some View {
        HStack(spacing: spacing) {
            self
            Text(unit)
        }
    }

    /// Lets a field without a separate label use its unit as the drag target.
    func unitSuffix<Value: BinaryFloatingPoint>(_ unit: String, scrubValue: Binding<Value>,
                                                sensitivity: Value, range: ClosedRange<Value>, step: Value? = nil,
                                                spacing: CGFloat = 2) -> some View {
        HStack(spacing: spacing) {
            self
            Text(unit).scrubbable(sensitivity: sensitivity, value: scrubValue, range: range, step: step)
        }
    }

    func unitSuffix(_ unit: String, scrubValue: Binding<Int>, sensitivity: Double,
                    range: ClosedRange<Int>) -> some View {
        HStack(spacing: 2) {
            self
            Text(unit).scrubbable(sensitivity: sensitivity, value: scrubValue, range: range)
        }
    }

    /// A tool bar's number field with its unit and up and down arrows: a click on an arrow, or Up and Down in the
    /// field, steps the value by one, or ten with Shift. `change` keeps it in range. With a `scrubRange`, the unit is
    /// also a drag target.
    func toolbarSteps(unit: String? = nil, scrubRange: ClosedRange<Double>? = nil,
                      value: @escaping () -> Double, change: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 2) {
            arrowSteps(value: value, change: change)
            ToolbarStepArrows(unit: unit, scrubRange: scrubRange, value: value, change: change)
        }
    }

    func toolHeaderBar() -> some View {
        font(ToolHeaderStyle.controlFont)
            .controlSize(.regular)
            .frame(height: ToolHeaderStyle.height)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The unit and arrows after a tool bar's number field.
struct ToolbarStepArrows: View {
    var unit: String? = nil
    var scrubRange: ClosedRange<Double>? = nil
    let value: () -> Double
    let change: (Double) -> Void

    var body: some View {
        if let unit {
            if let scrubRange {
                Text(unit).scrubbable(sensitivity: 1, value: Binding(get: value, set: change), range: scrubRange)
            } else {
                Text(unit)
            }
        }
        Stepper("Value", onIncrement: { step(1) }, onDecrement: { step(-1) })
            .labelsHidden()
    }

    private func step(_ direction: Double) {
        change(value() + direction * (NSEvent.modifierFlags.contains(.shift) ? 10 : 1))
    }
}

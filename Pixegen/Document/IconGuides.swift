import SwiftUI

/// View › Show › Icon Guides: Icon Composer's guides over a square icon canvas of any size, for laying out an icon as
/// it will be shown. An 8 × 8 grid, both diagonals, three circles from the center, and the icon's own shape, all as
/// Icon Composer draws them on its 1,024-point canvas, scaled to the canvas's side.
nonisolated enum IconGuides {
    /// The circles' radii, largest first, as fractions of the side (411, 256 and 102 on Icon Composer's 1,024).
    static let radii: [CGFloat] = [411, 256, 102].map { $0 / 1024 }
    /// The corner radius of the icon's shape, a rounded square with continuous corners, as a fraction of the side.
    static let cornerRadius: CGFloat = 268 / 1024

    /// Any square canvas, as icons come in many sizes.
    static func fits(_ size: CGSize) -> Bool {
        size.width > 0 && size.width == size.height
    }

    /// The grid, diagonals and circles over a canvas `side` pixels square.
    static func lines(side: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let cell = side / 8
        for index in 1..<8 {
            let offset = CGFloat(index) * cell
            path.move(to: CGPoint(x: offset, y: 0))
            path.addLine(to: CGPoint(x: offset, y: side))
            path.move(to: CGPoint(x: 0, y: offset))
            path.addLine(to: CGPoint(x: side, y: offset))
        }
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: side, y: side))
        path.move(to: CGPoint(x: side, y: 0))
        path.addLine(to: CGPoint(x: 0, y: side))
        for fraction in radii {
            let radius = fraction * side
            path.addEllipse(in: CGRect(x: side / 2 - radius, y: side / 2 - radius, width: radius * 2, height: radius * 2))
        }
        return path
    }

    /// The outline of the icon's shape: what's outside it is cut away when the icon is shown.
    static func shape(side: CGFloat) -> CGPath {
        Path(roundedRect: CGRect(x: 0, y: 0, width: side, height: side), cornerRadius: cornerRadius * side, style: .continuous).cgPath
    }
}

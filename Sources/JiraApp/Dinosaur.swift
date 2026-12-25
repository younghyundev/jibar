import SwiftUI

/// The app icon's dinosaur as a silhouette of one color, eyes left open.
struct Dinosaur: Shape {
    /// Drawn on a grid 900 wide and 520 high.
    static let ratio = 900.0 / 520

    /// For the menu bar. A template: macOS makes it black on a light bar and white on a dark one.
    @MainActor static let menuImage: NSImage = {
        let width = 23.0
        let image = NSImage(size: NSSize(width: width, height: width / ratio), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(.black)
            context.addPath(Dinosaur().path(in: rect).cgPath)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }()

    /// For a screen with nothing else to show. Decoration only.
    static func picture(width: CGFloat) -> some View {
        Dinosaur().fill(.secondary).frame(width: width, height: width / ratio).accessibilityHidden(true)
    }

    func path(in rect: CGRect) -> Path {
        Path(body().subtracting(eyes()))
            .applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 900, y: rect.height / 520))
    }

    private func body() -> CGPath {
        let path = CGMutablePath()
        path.addRoundedRect(in: CGRect(x: 80, y: 115, width: 820, height: 320), cornerWidth: 160, cornerHeight: 160)
        for (x, y) in [(300.0, 130.0), (490.0, 110.0), (675.0, 130.0)] {
            path.addEllipse(in: CGRect(x: x - 105, y: y - 105, width: 210, height: 210))
        }
        for x in [205.0, 600.0] {
            path.addRoundedRect(in: CGRect(x: x, y: 380, width: 155, height: 140), cornerWidth: 50, cornerHeight: 50)
        }
        path.move(to: CGPoint(x: 150, y: 400))
        path.addCurve(to: CGPoint(x: 5, y: 165), control1: CGPoint(x: 60, y: 360), control2: CGPoint(x: 0, y: 270))
        path.addCurve(to: CGPoint(x: 85, y: 150), control1: CGPoint(x: 8, y: 120), control2: CGPoint(x: 55, y: 110))
        path.addCurve(to: CGPoint(x: 180, y: 230), control1: CGPoint(x: 105, y: 185), control2: CGPoint(x: 135, y: 215))
        path.closeSubpath()
        return path
    }

    private func eyes() -> CGPath {
        let path = CGMutablePath()
        for x in [660.0, 785.0] { path.addEllipse(in: CGRect(x: x - 34, y: 205, width: 68, height: 105)) }
        return path
    }
}

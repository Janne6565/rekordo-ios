import SwiftUI

/// A sleeve with the thing it holds leaning out behind it, in a 6:5 box.
struct SleeveMark: View {
    var format: Format
    var sources: [ArtSource] = []
    var title: String?
    /// A wish is not here yet, so its object is only an outline.
    var wished = false
    var anyFormat = false
    var large = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size, side = size.width * 5 / 6
            ZStack(alignment: .topLeading) {
                Group {
                    if wished { WishOutline(format: anyFormat ? nil : format) } else { FormatObject(format: format) }
                }
                .frame(width: size.width, height: size.height)
                Artwork(sources: sources, points: side) { SleeveGround(title: title, missing: $0, side: side) }
                    .frame(width: side, height: size.height)
                    .clipShape(.rect(cornerRadius: side * 0.022))
                    .overlay { RoundedRectangle(cornerRadius: side * 0.022).strokeBorder(Color(light: 0x191713, dark: 0xf4f1ec).opacity(0.13), lineWidth: 0.5) }
                    .compositingGroup()
                    .shadow(color: .black.opacity(large ? 0.32 : 0.2), radius: large ? 8 : 3.5, x: large ? 5 : 2, y: large ? 4 : 1)
                    .shadow(color: .black.opacity(large ? 0.3 : 0), radius: 24, y: 22)
            }
        }
        .aspectRatio(6 / 5, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Blank paper, with the title written on it when there is no picture to come.
struct SleeveGround: View {
    var title: String?
    var missing: Bool
    var side: CGFloat
    var body: some View {
        Rectangle().fill(Color(light: 0xe7e2d9, dark: 0x3a352e)).overlay {
            LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.03), .black.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .overlay(alignment: .topLeading) {
            if missing, let title, !title.isEmpty {
                Text(title).font(.custom("Newsreader-Regular", fixedSize: max(7, side * 0.132))).tracking(-side * 0.0026).lineLimit(5).minimumScaleFactor(0.6)
                    .foregroundStyle(Color(light: 0x2b2722, dark: 0xe9e4da)).padding(side * 0.07)
            }
        }
    }
}

struct FormatObject: View {
    var format: Format
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let night = scheme == .dark
            switch format {
            case .vinyl: record(context, size, night)
            case .cd: disc(context, size, night)
            case .cassette: cassette(context, size, night)
            case .digital: plug(context, size, night)
            case .other: break
            }
        }
        .shadow(color: .black.opacity(format == .other ? 0 : 0.26), radius: 3, y: 1.5)
    }

    private func circle(_ size: CGSize, inset: CGFloat = 0) -> CGRect {
        let d = size.width * 0.7
        return CGRect(x: size.width - d, y: (size.height - d) / 2, width: d, height: d).insetBy(dx: d * inset / 2, dy: d * inset / 2)
    }
    private func at(_ size: CGSize, right: CGFloat, top: CGFloat, w: CGFloat, h: CGFloat) -> CGRect {
        CGRect(x: size.width * (1 - right - w), y: size.height * top, width: size.width * w, height: size.height * h)
    }
    private func color(_ rgb: UInt32) -> GraphicsContext.Shading { .color(Color(uiColor: UIColor(rgb: rgb))) }
    private func round(_ rect: CGRect, _ radius: CGFloat) -> Path { Path(roundedRect: rect, cornerRadius: radius) }

    private func record(_ c: GraphicsContext, _ size: CGSize, _ night: Bool) {
        let outer = circle(size)
        c.fill(Path(ellipseIn: outer), with: color(night ? 0x37322b : 0x2a2620))
        for step in 1..<7 {
            c.stroke(Path(ellipseIn: circle(size, inset: 0.05 + Double(step) * 0.075)), with: .color(.white.opacity(step % 2 == 0 ? 0.05 : 0.09)), lineWidth: 0.5)
        }
        // Light across the grooves, as it falls on a record held at an angle.
        let centre = CGPoint(x: outer.midX, y: outer.midY)
        c.fill(Path(ellipseIn: outer), with: .conicGradient(Gradient(stops: [
            .init(color: .white.opacity(0), location: 0.02), .init(color: .white.opacity(0.2), location: 0.09), .init(color: .white.opacity(0), location: 0.17),
            .init(color: .white.opacity(0), location: 0.5), .init(color: .white.opacity(0.13), location: 0.59), .init(color: .white.opacity(0), location: 0.68),
        ]), center: centre))
        c.fill(Path(ellipseIn: circle(size, inset: 0.66)), with: color(0xa2573a))
        c.fill(Path(ellipseIn: circle(size, inset: 0.96)), with: color(0xefece6))
        c.stroke(Path(ellipseIn: outer), with: .color(night ? .white.opacity(0.22) : .black.opacity(0.4)), lineWidth: 0.5)
    }

    private func disc(_ c: GraphicsContext, _ size: CGSize, _ night: Bool) {
        let outer = circle(size), path = Path(ellipseIn: outer)
        c.fill(path, with: color(0xe9e6e0))
        let bands: [(UInt32, Double)] = [(0xf2f0ec, 0), (0x9fbed6, 0.1), (0xc7a4cc, 0.16), (0xd6aa9e, 0.22), (0xd6ce9e, 0.27), (0xf4f2ee, 0.36), (0xe2dfd9, 0.5),
                                         (0xaacebe, 0.6), (0x9fbed6, 0.67), (0xc7a4cc, 0.73), (0xf4f2ee, 0.84), (0xf2f0ec, 1)]
        c.fill(path, with: .conicGradient(Gradient(stops: bands.map { .init(color: Color(uiColor: UIColor(rgb: $0.0)).opacity(0.8), location: $0.1) }),
                                          center: CGPoint(x: outer.midX, y: outer.midY)))
        c.stroke(path, with: .color(Color(uiColor: UIColor(rgb: 0x191713)).opacity(0.3)), lineWidth: 0.7)
        c.fill(Path(ellipseIn: circle(size, inset: 0.68)), with: .color(.white.opacity(0.55)))
        c.fill(Path(ellipseIn: circle(size, inset: 0.86)), with: color(night ? 0x141311 : 0xfaf8f5))
    }

    private func cassette(_ c: GraphicsContext, _ size: CGSize, _ night: Bool) {
        let unit = size.width / 100
        let shell = at(size, right: 0, top: 0.13, w: 0.33, h: 0.74)
        c.fill(round(shell, 3 * unit), with: .linearGradient(Gradient(colors: night ? [.init(uiColor: UIColor(rgb: 0x2f2b25)), .init(uiColor: UIColor(rgb: 0x474139))]
                                                             : [.init(uiColor: UIColor(rgb: 0x211e18)), .init(uiColor: UIColor(rgb: 0x332e26))]),
                                                             startPoint: CGPoint(x: shell.minX, y: 0), endPoint: CGPoint(x: shell.maxX, y: 0)))
        c.fill(round(at(size, right: 0.03, top: 0.17, w: 0.27, h: 0.66), 1.6 * unit), with: color(0xddd6c8))
        c.fill(round(at(size, right: 0.03, top: 0.17, w: 0.026, h: 0.66), unit), with: color(0xa2573a))
        c.fill(round(at(size, right: 0.07, top: 0.29, w: 0.12, h: 0.42), 3 * unit), with: color(0x14120f))
        for (top, h, right, w) in [(0.334, 0.132, 0.075, 0.11), (0.549, 0.102, 0.0875, 0.085)] { c.fill(Path(ellipseIn: at(size, right: right, top: top, w: w, h: h)), with: color(0x352822)) }
        for top in [0.355, 0.555] {
            let hub = at(size, right: 0.0925, top: top, w: 0.075, h: 0.09)
            c.fill(Path(ellipseIn: hub), with: color(0xe8e3d8))
            c.fill(Path(ellipseIn: hub.insetBy(dx: hub.width * 0.34, dy: hub.height * 0.34)), with: color(0x14120f))
        }
        for top in [0.15, 0.826] { c.fill(Path(ellipseIn: at(size, right: 0.01, top: top, w: 0.018, h: 0.022)), with: color(0x0e0d0b)) }
        c.stroke(round(shell, 3 * unit), with: .color(night ? .white.opacity(0.2) : .black.opacity(0.42)), lineWidth: 0.5)
    }

    private func plug(_ c: GraphicsContext, _ size: CGSize, _ night: Bool) {
        let unit = size.width / 100
        let metal = at(size, right: 0, top: 0.405, w: 0.155, h: 0.19)
        c.fill(round(metal, unit), with: .linearGradient(Gradient(colors: [.init(uiColor: UIColor(rgb: 0xe4e0d8)), .init(uiColor: UIColor(rgb: 0xaaa59a))]),
                                                         startPoint: CGPoint(x: 0, y: metal.minY), endPoint: CGPoint(x: 0, y: metal.maxY)))
        c.stroke(round(metal, unit), with: .color(.black.opacity(0.4)), lineWidth: 0.5)
        for top in [0.44, 0.514] { c.fill(Path(at(size, right: 0.045, top: top, w: 0.038, h: 0.046)), with: color(0x6b665e)) }
        let grip = at(size, right: 0.145, top: 0.37, w: 0.3, h: 0.26)
        c.fill(round(grip, 2.4 * unit), with: color(night ? 0x423c35 : 0x2a2620))
        c.stroke(round(grip, 2.4 * unit), with: .color(night ? .white.opacity(0.2) : .black.opacity(0.45)), lineWidth: 0.5)
        c.fill(Path(ellipseIn: at(size, right: 0.165, top: 0.42, w: 0.02, h: 0.024)), with: color(0xd08a5f))
    }
}

struct WishOutline: View {
    var format: Format?
    var body: some View {
        Canvas { context, size in
            var path = Path()
            switch format {
            case .cassette:
                path.move(to: .init(x: 250, y: 34)); path.addLine(to: .init(x: 290, y: 34))
                path.addQuadCurve(to: .init(x: 298, y: 42), control: .init(x: 298, y: 34))
                path.addLine(to: .init(x: 298, y: 207))
                path.addQuadCurve(to: .init(x: 290, y: 215), control: .init(x: 298, y: 215))
                path.addLine(to: .init(x: 250, y: 215))
            case .digital:
                path.move(to: .init(x: 250, y: 92)); path.addLine(to: .init(x: 294, y: 92)); path.addLine(to: .init(x: 294, y: 158)); path.addLine(to: .init(x: 250, y: 158))
            default:
                path.addArc(center: .init(x: 195, y: 125), radius: 103, startAngle: .degrees(-57), endAngle: .degrees(57), clockwise: false)
            }
            let scale = CGAffineTransform(scaleX: size.width / 300, y: size.height / 250)
            context.stroke(path.applying(scale), with: .color(.inkSubtle), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [0.1, 4.2]))
        }
    }
}

import SwiftUI

/// The Bylta mark: a child's beanie, split between snow and rain, which is the 0 °C dilemma.
/// Pure SwiftUI so the same code renders the app icon (scripts/render-icon.swift) and in-app logos.
struct ByltaLogo: View {
    /// Draw the rounded-square background (app icon) or only the hat (inline mark).
    var withBackground = true

    private static let ice = Color(red: 0x9D / 255, green: 0xB4 / 255, blue: 0xE0 / 255)
    private static let iceDeep = Color(red: 0x6F / 255, green: 0x8A / 255, blue: 0xC4 / 255)
    private static let teal = Color(red: 0x88 / 255, green: 0xC4 / 255, blue: 0xBB / 255)
    private static let tealDeep = Color(red: 0x5A / 255, green: 0x9C / 255, blue: 0x93 / 255)
    private static let wool = Color(red: 0xF1 / 255, green: 0xEA / 255, blue: 0xDE / 255)
    private static let woolShade = Color(red: 0xD9 / 255, green: 0xCF / 255, blue: 0xBF / 255)

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                if withBackground {
                    LinearGradient(colors: [Color(red: 0.13, green: 0.17, blue: 0.27), Color(red: 0.06, green: 0.08, blue: 0.13)],
                                   startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [.white.opacity(0.10), .clear], center: UnitPoint(x: 0.5, y: 0.35),
                                   startRadius: 0, endRadius: s * 0.55)
                }
                hat(s: withBackground ? s : s * 1.25)
                    .offset(y: withBackground ? s * 0.03 : s * 0.06)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder private func hat(s: CGFloat) -> some View {
        let domeW = s * 0.58, domeH = s * 0.40
        let bandW = s * 0.64, bandH = s * 0.13
        ZStack {
            // Dome, split down the middle: snow on the left, rain on the right.
            Dome()
                .fill(LinearGradient(stops: [
                    .init(color: Self.ice, location: 0), .init(color: Self.iceDeep, location: 0.5),
                    .init(color: Self.tealDeep, location: 0.5), .init(color: Self.teal, location: 1),
                ], startPoint: .leading, endPoint: .trailing))
                .frame(width: domeW, height: domeH)
                .overlay(alignment: .leading) {
                    Image(systemName: "snowflake")
                        .font(.system(size: s * 0.09, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .offset(x: domeW * 0.20, y: domeH * 0.12)
                }
                .overlay(alignment: .trailing) {
                    Image(systemName: "drop.fill")
                        .font(.system(size: s * 0.085, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .offset(x: -domeW * 0.21, y: domeH * 0.12)
                }
                .offset(y: -bandH * 0.45)

            // Ribbed band.
            RoundedRectangle(cornerRadius: bandH * 0.45, style: .continuous)
                .fill(LinearGradient(colors: [Self.wool, Self.woolShade], startPoint: .top, endPoint: .bottom))
                .overlay {
                    HStack(spacing: bandW * 0.055) {
                        ForEach(0..<11, id: \.self) { _ in
                            Capsule().fill(Self.woolShade.opacity(0.9)).frame(width: bandW * 0.022, height: bandH * 0.62)
                        }
                    }
                }
                .frame(width: bandW, height: bandH)
                .shadow(color: .black.opacity(0.25), radius: s * 0.02, y: s * 0.01)
                .offset(y: domeH * 0.5)

            // Pom-pom.
            Circle()
                .fill(RadialGradient(colors: [Self.wool, Self.woolShade], center: UnitPoint(x: 0.4, y: 0.35),
                                     startRadius: 0, endRadius: s * 0.08))
                .frame(width: s * 0.17, height: s * 0.17)
                .shadow(color: .black.opacity(0.2), radius: s * 0.015, y: s * 0.008)
                .offset(y: -domeH * 0.5 - bandH * 0.45 - s * 0.045)
        }
    }
}

/// A half-ellipse dome with a flat bottom.
private struct Dome: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.midX, y: r.minY),
                   control1: CGPoint(x: r.minX, y: r.minY + r.height * 0.42),
                   control2: CGPoint(x: r.minX + r.width * 0.2, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.maxY),
                   control1: CGPoint(x: r.maxX - r.width * 0.2, y: r.minY),
                   control2: CGPoint(x: r.maxX, y: r.minY + r.height * 0.42))
        p.closeSubpath()
        return p
    }
}

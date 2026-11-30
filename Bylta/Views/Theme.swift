import SwiftUI
import ByltaEngine

// MARK: - Mood: the whole screen takes its colours from the day's decision

enum WeatherMood: Equatable {
    case winter, wet, between, unknown

    init(zone: DecisionZone?) {
        switch zone {
        case .winter: self = .winter
        case .wet: self = .wet
        case .inBetween: self = .between
        case nil: self = .unknown
        }
    }

    /// 3×3 mesh colours, top-left to bottom-right.
    var mesh: [Color] {
        switch self {
        case .winter:
            [.hex(0x0B1033), .hex(0x1E2A78), .hex(0x23125E),
             .hex(0x1D4ED8), .hex(0x3B5BDB), .hex(0x4338CA),
             .hex(0x0E7490), .hex(0x2563EB), .hex(0x6D28D9)]
        case .wet:
            [.hex(0x04202C), .hex(0x0B3B4F), .hex(0x102A54),
             .hex(0x0E6E80), .hex(0x0F5F7A), .hex(0x1E40AF),
             .hex(0x0F766E), .hex(0x155E75), .hex(0x1E3A8A)]
        case .between:
            [.hex(0x1E0B3B), .hex(0x3B1470), .hex(0x4A1250),
             .hex(0x5B21B6), .hex(0x86198F), .hex(0xBE185D),
             .hex(0x7C3AED), .hex(0xDB2777), .hex(0xEA580C)]
        case .unknown:
            [.hex(0x0F172A), .hex(0x1E293B), .hex(0x111827),
             .hex(0x334155), .hex(0x1F2937), .hex(0x374151),
             .hex(0x475569), .hex(0x334155), .hex(0x1E293B)]
        }
    }

    var accent: Color {
        switch self {
        case .winter: .hex(0x93C5FD)
        case .wet: .hex(0x5EEAD4)
        case .between: .hex(0xFDBA74)
        case .unknown: .white
        }
    }
}

extension Color {
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// A slowly drifting mesh gradient; a plain gradient before iOS 18.
struct MoodBackground: View {
    let mood: WeatherMood

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                TimelineView(.animation(minimumInterval: 1 / 20)) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    let dx = Float(sin(t * 0.25)) * 0.12, dy = Float(cos(t * 0.19)) * 0.10
                    MeshGradient(width: 3, height: 3, points: [
                        [0, 0], [0.5, 0], [1, 0],
                        [0, 0.5 + dy * 0.6], [0.5 + dx, 0.45 + dy], [1, 0.5 - dy * 0.6],
                        [0, 1], [0.5 - dx * 0.7, 1], [1, 1],
                    ], colors: mood.mesh)
                }
            } else {
                LinearGradient(colors: [mood.mesh[0], mood.mesh[4], mood.mesh[8]], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.9), value: mood)
    }
}

// MARK: - Glass

extension View {
    /// Liquid Glass on iOS 26+, frosted material before that.
    @ViewBuilder func glassCard(radius: CGFloat = 28, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            let base: Glass = tint.map { Glass.regular.tint($0.opacity(0.22)) } ?? .regular
            self.glassEffect(interactive ? base.interactive() : base, in: .rect(cornerRadius: radius))
        } else {
            self
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.14)))
        }
    }
}

// MARK: - Small formatting and icon helpers (UI only)

enum Look {
    static func shortTemp(_ t: Double) -> String {
        let v = Int(t.rounded())
        return (v < 0 ? "−" : "") + "\(abs(v))°"
    }

    static func pct(_ p: Double) -> String { "\(Int((p * 100).rounded())) %" }

    static func symbol(_ o: Outerwear) -> String {
        switch o {
        case .winterOverall: "snowflake"
        case .linedRainGear: "umbrella.fill"
        case .rainGear: "cloud.rain.fill"
        }
    }

    static func gradient(_ o: Outerwear) -> LinearGradient {
        let c: [Color] = switch o {
        case .winterOverall: [.hex(0x60A5FA), .hex(0x6366F1)]
        case .linedRainGear: [.hex(0x2DD4BF), .hex(0x0EA5E9)]
        case .rainGear: [.hex(0x38BDF8), .hex(0x22D3EE)]
        }
        return LinearGradient(colors: c, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func symbol(for w: WindowSignals) -> String {
        if w.probabilityWetFromAbove >= 0.3 {
            if w.probabilityLiquid > 0.6 { return "cloud.rain.fill" }
            if w.probabilityLiquid < 0.3 { return "cloud.snow.fill" }
            return "cloud.sleet.fill"
        }
        if w.expectedPrecipitationMM >= 0.1 { return "cloud.drizzle.fill" }
        if w.strongWind { return "wind" }
        return w.maxTemperature <= 0 ? "thermometer.snowflake" : "cloud.sun.fill"
    }

    static func emoji(_ b: BaseLayer) -> String { "🐑" }
    static func emoji(_ m: MidLayer) -> String { "🧶" }
    static func emoji(_ h: Hat) -> String { "🧢" }
    static func emoji(_ m: Mittens) -> String { "🧤" }
    static func emoji(_ b: Boots) -> String { b == .winterBoots ? "🥾" : "👢" }
    static func emoji(_ p: PackItem) -> String {
        switch p {
        case .spareMittens: "🧤"
        case .spareSocks, .spareWoolSocks: "🧦"
        case .dryLayer: "👕"
        case .spareHat: "🧢"
        case .otherOuterwear: "🧥"
        }
    }
}

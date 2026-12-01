import SwiftUI
import ByltaEngine

// MARK: - Mood: the whole screen takes its colours from the day's decision

enum WeatherMood: Equatable {
    case winter, wet, between, mild, unknown

    init(zone: DecisionZone?) {
        switch zone {
        case .winter: self = .winter
        case .wet: self = .wet
        case .inBetween: self = .between
        case .mild: self = .mild
        case nil: self = .unknown
        }
    }

    /// 3×3 mesh colours, top-left to bottom-right. Dark and muted, with just a tint of the day's mood.
    var meshHex: [UInt32] {
        switch self {
        case .winter:
            [0x0D121C, 0x111827, 0x10151F,
             0x172238, 0x141C2C, 0x1A2136,
             0x1C2A40, 0x18223A, 0x1E2540]
        case .wet:
            [0x0B1316, 0x0F1A1E, 0x0E161C,
             0x132A2E, 0x11222A, 0x14222E,
             0x173337, 0x152A31, 0x172836]
        case .between:
            [0x121016, 0x17141C, 0x16121A,
             0x221B29, 0x1E1822, 0x281D24,
             0x261F2E, 0x2E2228, 0x332522]
        case .mild:
            [0x0E1210, 0x121815, 0x101512,
             0x1A241C, 0x161E19, 0x1E251B,
             0x22301F, 0x1D2A20, 0x2A2E1E]
        case .unknown:
            [0x0F1115, 0x14171C, 0x111317,
             0x1A1E25, 0x16191F, 0x1B1F26,
             0x1F242C, 0x1A1E25, 0x1D2128]
        }
    }

    var mesh: [Color] { meshHex.map(Color.hex) }

    var accent: Color {
        switch self {
        case .winter: .hex(0x9DB4E0)
        case .wet: .hex(0x88C4BB)
        case .between: .hex(0xD9B08C)
        case .mild: .hex(0xA9C99A)
        case .unknown: .hex(0xC8CDD5)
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
                    let dx = Float(sin(t * 0.15)) * 0.08, dy = Float(cos(t * 0.11)) * 0.06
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
        case .overallRainPants: "cloud.snow.fill"
        case .midseasonOverall: "wind"
        case .linedRainGear: "umbrella.fill"
        case .rainGear: "cloud.rain.fill"
        case .softshell: "cloud.drizzle.fill"
        case .lightJacket: "leaf.fill"
        case .noJacket: "sun.max.fill"
        }
    }

    static func gradientHex(_ o: Outerwear) -> [UInt32] {
        switch o {
        case .winterOverall: [0x5873A8, 0x4E5791]
        case .overallRainPants: [0x4F7A9E, 0x4A6694]
        case .midseasonOverall: [0x7A7FA8, 0x666C95]
        case .linedRainGear: [0x3F8A84, 0x386F8F]
        case .rainGear: [0x4A86A3, 0x3F8C96]
        case .softshell: [0x6B7F95, 0x56708A]
        case .lightJacket: [0x6E8F6A, 0x5B7E63]
        case .noJacket: [0xB08A55, 0x9A7550]
        }
    }

    static func gradient(_ o: Outerwear) -> LinearGradient {
        LinearGradient(colors: gradientHex(o).map(Color.hex), startPoint: .topLeading, endPoint: .bottomTrailing)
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

    static func emoji(_ a: FeedbackAnswer) -> String {
        switch a { case .tooCold: "🥶"; case .justRight: "😊"; case .tooWarm: "🥵"; case .gotWet: "💧" }
    }
    static func emoji(_ b: BaseLayer) -> String { "🐑" }
    static func emoji(_ m: MidLayer) -> String { m == .insulated ? "🧥" : "🧶" }
    static func emoji(_ h: Hat) -> String { h == .sun ? "👒" : "🧢" }
    static func emoji(_ m: Mittens) -> String { "🧤" }
    static func emoji(_ b: Boots) -> String {
        switch b {
        case .winterBoots: "🥾"
        case .rubberBoots, .linedRubberBoots: "👢"
        case .sneakers: "👟"
        case .sandals: "🩴"
        }
    }
    static func emoji(_ p: PackItem) -> String {
        switch p {
        case .spareMittens: "🧤"
        case .spareSocks, .spareWoolSocks: "🧦"
        case .dryLayer: "👕"
        case .spareHat: "🧢"
        case .otherOuterwear: "🧥"
        case .sunscreen: "🧴"
        case .waterBottle: "🚰"
        }
    }
}

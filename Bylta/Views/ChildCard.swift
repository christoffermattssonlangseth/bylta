import SwiftUI
import ByltaEngine

struct ChildCard: View {
    let rec: ChildRecommendation
    let age: Int
    let formatter: ReasonFormatter
    let accent: Color
    let canGiveFeedback: Bool
    let onFeedback: () -> Void
    #if DEBUG
    @State private var showWhy = CommandLine.arguments.contains("-expandWhy")
    #else
    @State private var showWhy = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Who + the decision
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: Look.symbol(rec.outerwear))
                    .font(.system(size: 20, weight: .semibold))
                    .symbolEffect(.bounce, value: rec.outerwear)
                    .frame(width: 46, height: 46)
                    .background(Look.gradient(rec.outerwear), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(rec.childName).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
                        ZoneBadge(zone: rec.zone)
                    }
                    Text(formatter.name(rec.outerwear))
                        .font(.system(.headline, design: .rounded).weight(.bold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    HStack(spacing: 5) {
                        RiskChip(icon: "cloud.rain.fill", value: rec.probabilityWetFromAbove)
                        RiskChip(icon: "drop.triangle.fill", value: rec.probabilityWetGround)
                    }
                }
                Spacer(minLength: 0)
                ConfidenceRing(value: rec.confidence, accent: accent)
            }

            if let next = rec.changeAtLunchTo {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.footnote.weight(.semibold))
                    Text("Byt till \(formatter.name(next).lowercased()) efter lunch").font(.footnote.weight(.semibold))
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // What to wear
            FlowLayout(spacing: 6) {
                ForEach(clothes, id: \.label) { item in
                    HStack(spacing: 5) {
                        Text(item.emoji).font(.footnote)
                        Text(item.label).font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(.white.opacity(0.07), in: Capsule())
                }
            }

            // In the bag
            if !rec.pack.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("I väskan", systemImage: "backpack.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.55))
                    FlowLayout(spacing: 6) {
                        ForEach(rec.pack, id: \.self) { p in
                            HStack(spacing: 6) {
                                Text(Look.emoji(p)).font(.footnote)
                                Text(formatter.name(p, other: rec.alternative)).font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 9).padding(.vertical, 6)
                            .background(p == .otherOuterwear ? accent.opacity(0.18) : .white.opacity(0.07), in: Capsule())
                        }
                    }
                }
            }

            // Why + feedback
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showWhy.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text("Varför?")
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).rotationEffect(.degrees(showWhy ? 180 : 0))
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(.white.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
                Spacer()
                if canGiveFeedback {
                    Button(action: onFeedback) {
                        Label("Hur blev det?", systemImage: "hand.thumbsup.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                    }
                    .buttonStyle(.plain)
                    .glassCard(radius: 14, tint: accent, interactive: true)
                }
            }
            if showWhy {
                DecisionPosterior(shares: rec.scenarioShares, chosen: rec.outerwear, accent: accent, formatter: formatter)
                    .transition(.opacity)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(reasons.enumerated()), id: \.offset) { _, text in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(accent).frame(width: 5, height: 5)
                            Text(text).font(.footnote).foregroundStyle(.white.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .glassCard(radius: 24)
    }

    private var clothes: [(emoji: String, label: String)] {
        var out: [(String, String)] = []
        if let s = formatter.name(rec.base) { out.append((Look.emoji(rec.base), s)) }
        if let s = formatter.name(rec.mid) { out.append((Look.emoji(rec.mid), s)) }
        if let s = formatter.name(rec.hat) { out.append((Look.emoji(rec.hat), s)) }
        if let s = formatter.name(rec.mittens) { out.append((Look.emoji(rec.mittens), s)) }
        out.append((Look.emoji(rec.boots), formatter.name(rec.boots)))
        return out
    }

    private var reasons: [String] {
        var seen = Set<String>()
        return (rec.outerwearWhy + rec.layersWhy + rec.packWhy).map(formatter.text).filter { seen.insert($0).inserted }
    }
}

// MARK: - Components

/// The posterior over outfits: in what share of the scenarios each outerwear is the best choice.
private struct DecisionPosterior: View {
    let shares: [Outerwear: Double]
    let chosen: Outerwear
    let accent: Color
    let formatter: ReasonFormatter

    var body: some View {
        let rows = shares.filter { $0.value >= 0.01 }.sorted { $0.value > $1.value }
        VStack(alignment: .leading, spacing: 5) {
            Text("Sannolikhet att vara bästa valet").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.55))
            ForEach(rows, id: \.key) { o, p in
                HStack(spacing: 8) {
                    Text(formatter.name(o)).font(.caption2).frame(width: 118, alignment: .leading).lineLimit(1)
                    GeometryReader { g in
                        Capsule().fill(.white.opacity(0.08))
                            .overlay(alignment: .leading) {
                                Capsule().fill(o == chosen ? accent : .white.opacity(0.35)).frame(width: g.size.width * p)
                            }
                    }
                    .frame(height: 6)
                    Text(Look.pct(p)).font(.caption2.monospacedDigit()).frame(width: 36, alignment: .trailing)
                }
            }
        }
        .padding(10)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct ConfidenceRing: View {
    let value: Double
    let accent: Color
    @State private var shown = 0.0

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.1), lineWidth: 4)
            Circle()
                .trim(from: 0, to: shown)
                .stroke(AngularGradient(colors: [accent.opacity(0.6), accent], center: .center),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -2) {
                Text("\(Int((value * 100).rounded()))")
                    .font(.system(.footnote, design: .rounded).weight(.bold))
                    .contentTransition(.numericText(value: value))
                Text("%").font(.system(size: 7, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: 40, height: 40)
        .onAppear { withAnimation(.easeOut(duration: 0.9)) { shown = value } }
        .onChange(of: value) { _, v in withAnimation(.easeOut(duration: 0.6)) { shown = v } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(Int((value * 100).rounded())) % av scenarierna talar för detta"))
    }
}

private struct RiskChip: View {
    let icon: String
    let value: Double
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            Text(Look.pct(value)).font(.caption2.weight(.semibold)).monospacedDigit()
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(.white.opacity(value >= 0.5 ? 0.16 : 0.07), in: Capsule())
    }
}

private struct ZoneBadge: View {
    let zone: DecisionZone
    var body: some View {
        let (text, icon): (LocalizedStringKey, String) = switch zone {
        case .wet: ("Blött", "drop.fill")
        case .winter: ("Vinter", "snowflake")
        case .inBetween: ("Gränsfall", "circle.lefthalf.filled")
        case .mild: ("Milt", "leaf.fill")
        }
        Label(text, systemImage: icon)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.white.opacity(0.1), in: Capsule())
    }
}

/// Wraps chips onto several lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.indices {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let s = subviews[i].sizeThatFits(.unspecified)
            if rows[rows.count - 1].width + s.width > width, !rows[rows.count - 1].indices.isEmpty { rows.append(Row()) }
            rows[rows.count - 1].indices.append(i)
            rows[rows.count - 1].width += s.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, s.height)
        }
        return rows
    }
}

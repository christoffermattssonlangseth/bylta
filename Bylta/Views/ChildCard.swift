import SwiftUI
import ByltaEngine

struct ChildCard: View {
    let rec: ChildRecommendation
    let age: Int
    let formatter: ReasonFormatter
    let accent: Color
    let canGiveFeedback: Bool
    let onFeedback: () -> Void
    @State private var showWhy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Who
            HStack(spacing: 12) {
                Text(String(rec.childName.prefix(1)))
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .frame(width: 38, height: 38)
                    .background(Look.gradient(rec.outerwear), in: Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(rec.childName).font(.headline)
                    Text("\(age) år").font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                ZoneBadge(zone: rec.zone)
            }

            // The decision
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: Look.symbol(rec.outerwear))
                    .font(.system(size: 30, weight: .semibold))
                    .symbolEffect(.bounce, value: rec.outerwear)
                    .frame(width: 64, height: 64)
                    .background(Look.gradient(rec.outerwear), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
                VStack(alignment: .leading, spacing: 4) {
                    Text(formatter.name(rec.outerwear))
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        RiskChip(icon: "cloud.rain.fill", value: rec.probabilityWetFromAbove)
                        RiskChip(icon: "drop.triangle.fill", value: rec.probabilityWetGround)
                    }
                }
                Spacer(minLength: 0)
                ConfidenceRing(value: rec.confidence, accent: accent)
            }

            if let next = rec.changeAtLunchTo {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.headline)
                    Text("Byt till \(formatter.name(next).lowercased()) efter lunch").font(.subheadline.weight(.semibold))
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            // What to wear
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                ForEach(clothes, id: \.label) { item in
                    VStack(spacing: 6) {
                        Text(item.emoji).font(.system(size: 28))
                        Text(item.label)
                            .font(.caption.weight(.medium))
                            .multilineTextAlignment(.center)
                            .lineLimit(2, reservesSpace: true)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12).padding(.horizontal, 6)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }

            // In the bag
            if !rec.pack.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label("I väskan", systemImage: "backpack.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                    FlowLayout(spacing: 8) {
                        ForEach(rec.pack, id: \.self) { p in
                            HStack(spacing: 6) {
                                Text(Look.emoji(p))
                                Text(formatter.name(p, other: rec.alternative)).font(.footnote.weight(.medium))
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(p == .otherOuterwear ? accent.opacity(0.25) : .white.opacity(0.08), in: Capsule())
                        }
                    }
                }
            }

            // Why
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showWhy.toggle() }
                } label: {
                    HStack {
                        Label("Varför?", systemImage: "sparkles").font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.down").rotationEffect(.degrees(showWhy ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showWhy {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(reasons.enumerated()), id: \.offset) { _, text in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(accent).frame(width: 6, height: 6)
                                Text(text).font(.callout).foregroundStyle(.white.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

            if canGiveFeedback {
                Button(action: onFeedback) {
                    Label("Hur blev det?", systemImage: "hand.thumbsup.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.plain)
                .glassCard(radius: 20, tint: accent, interactive: true)
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .glassCard(radius: 32)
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

private struct ConfidenceRing: View {
    let value: Double
    let accent: Color
    @State private var shown = 0.0

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: 6)
            Circle()
                .trim(from: 0, to: shown)
                .stroke(AngularGradient(colors: [accent.opacity(0.6), accent], center: .center),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -2) {
                Text("\(Int((value * 100).rounded()))")
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .contentTransition(.numericText(value: value))
                Text("%").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: 54, height: 54)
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
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.white.opacity(value >= 0.5 ? 0.22 : 0.1), in: Capsule())
    }
}

private struct ZoneBadge: View {
    let zone: DecisionZone
    var body: some View {
        let (text, icon): (LocalizedStringKey, String) = switch zone {
        case .wet: ("Blött", "drop.fill")
        case .winter: ("Vinter", "snowflake")
        case .inBetween: ("Gränsfall", "circle.lefthalf.filled")
        }
        Label(text, systemImage: icon)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.white.opacity(0.14), in: Capsule())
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

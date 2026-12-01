import SwiftUI
import ByltaEngine

struct ChildCard: View {
    let rec: ChildRecommendation
    let age: Int
    let formatter: ReasonFormatter
    let accent: Color
    let canGiveFeedback: Bool
    /// Gradings already given for this day (shown on the card; tap one to remove it).
    var given: [FeedbackRecord] = []
    var onRemove: (FeedbackRecord) -> Void = { _ in }
    let onFeedback: () -> Void
    #if DEBUG
    @State private var showWhy = CommandLine.arguments.contains("-expandWhy")
    #else
    @State private var showWhy = false
    #endif
    @State private var showDetail = false

    private var explain: Explainer { Explainer(rec: rec, formatter: formatter) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Who + the decision. Tapping the header opens the full explanation.
            HStack(alignment: .center, spacing: 12) {
                Button { showDetail = true } label: {
                    HStack(spacing: 12) {
                        OutfitTile(outerwear: rec.outerwear, size: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rec.childName).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
                            Text(formatter.name(rec.outerwear))
                                .font(.system(.headline, design: .rounded).weight(.bold))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                Button { showDetail = true } label: {
                    ConfidenceRing(value: rec.confidence, accent: accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Visa varför"))
            }
            HStack(spacing: 5) {
                InfoChip(text: explain.zone) { ZoneBadge(zone: rec.zone) }
                InfoChip(text: explain.wetFromAbove) { RiskChip(icon: "cloud.rain.fill", value: rec.probabilityWetFromAbove) }
                InfoChip(text: explain.wetGround) { RiskChip(icon: "drop.triangle.fill", value: rec.probabilityWetGround) }
            }

            if let cold = coldLimit {
                Label(cold, systemImage: "thermometer.snowflake")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.22), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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

            // What to wear: every item explains itself on tap.
            FlowLayout(spacing: 6) {
                ForEach(clothes, id: \.label) { item in
                    InfoChip(text: item.why) {
                        HStack(spacing: 5) {
                            Text(item.emoji).font(.footnote)
                            Text(item.label).font(.caption.weight(.medium))
                        }
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(.white.opacity(0.07), in: Capsule())
                    }
                }
            }

            // The backup outfit is its own row, with the chance it's needed.
            if rec.packOther, rec.changeAtLunchTo == nil, let alt = rec.alternative {
                InfoChip(text: explain.backup(alt)) {
                    HStack(spacing: 10) {
                        OutfitTile(outerwear: alt, size: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Reserv i väskan")
                                .font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Text(formatter.name(alt))
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(Look.pct(rec.backupNeed))
                                .font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit()
                                .lineLimit(1)
                            Text("chans att den behövs")
                                .font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .fixedSize()
                        Image(systemName: "info.circle").font(.caption).foregroundStyle(.white.opacity(0.5))
                    }
                    .accessibilityElement(children: .combine)
                    .padding(10)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                }
            }

            // In the bag
            let bag = rec.pack.filter { $0 != .otherOuterwear }
            if !bag.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("I väskan", systemImage: "backpack.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.55))
                    FlowLayout(spacing: 6) {
                        ForEach(bag, id: \.self) { p in
                            InfoChip(text: explain.pack(p)) {
                                HStack(spacing: 6) {
                                    Text(Look.emoji(p)).font(.footnote)
                                    Text(formatter.name(p, other: rec.alternative)).font(.caption.weight(.medium))
                                }
                                .padding(.horizontal, 9).padding(.vertical, 6)
                                .background(.white.opacity(0.07), in: Capsule())
                            }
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
                        Label(given.isEmpty ? "Hur blev det?" : "Lägg till", systemImage: given.isEmpty ? "hand.thumbsup.fill" : "plus")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                    }
                    .buttonStyle(.plain)
                    .glassCard(radius: 14, tint: accent, interactive: true)
                }
            }
            if !given.isEmpty {
                GivenFeedbackRow(given: given, formatter: formatter, onRemove: onRemove)
            }
            if showWhy {
                Text(explain.decision).font(.footnote).foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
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
        .sheet(isPresented: $showDetail) {
            ChildDetailSheet(rec: rec, formatter: formatter, accent: accent, reasons: reasons)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(32)
        }
    }

    private var clothes: [(emoji: String, label: String, why: String)] {
        var out: [(String, String, String)] = []
        if let s = formatter.name(rec.base) { out.append((Look.emoji(rec.base), s, explain.base)) }
        if let s = formatter.name(rec.mid) { out.append((Look.emoji(rec.mid), s, explain.mid)) }
        if let s = formatter.name(rec.hat) { out.append((Look.emoji(rec.hat), s, explain.hat)) }
        if let s = formatter.name(rec.mittens) { out.append((Look.emoji(rec.mittens), s, explain.mittens)) }
        out.append((Look.emoji(rec.boots), formatter.name(rec.boots), explain.boots))
        return out
    }

    /// Norwegian outdoor-time guidance, shown up front when the wind chill is −10 °C or colder.
    private var coldLimit: String? {
        rec.outerwearWhy.first { if case .coldLimit = $0 { true } else { false } }.map(formatter.text)
    }

    private var reasons: [String] {
        var seen = Set<String>()
        return (rec.outerwearWhy + rec.layersWhy + rec.packWhy).map(formatter.text).filter { seen.insert($0).inserted }
    }
}

// MARK: - Tap-to-explain

/// Wraps any view so a tap shows a short explanation in a popover.
struct InfoChip<Content: View>: View {
    let text: String
    @ViewBuilder let content: () -> Content
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: { content().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .popover(isPresented: $shown, arrowEdge: .top) {
                // Fixed width + unconstrained height so the popover sizes to the whole text
                // instead of clipping the first and last lines.
                Text(text)
                    .font(.callout)
                    .multilineTextAlignment(.leading)
                    .frame(width: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .fixedSize(horizontal: false, vertical: true)
                    .presentationCompactAdaptation(.popover)
                    .fittedPresentation()
            }
            .sensoryFeedback(.selection, trigger: shown)
    }
}

private extension View {
    /// Lets the popover take its content's ideal height (iOS 18+).
    @ViewBuilder func fittedPresentation() -> some View {
        if #available(iOS 18.0, *) {
            presentationSizing(.fitted)
        } else {
            self
        }
    }
}

struct OutfitTile: View {
    let outerwear: Outerwear
    let size: CGFloat
    var body: some View {
        Image(systemName: Look.symbol(outerwear))
            .font(.system(size: size * 0.43, weight: .semibold))
            .symbolEffect(.bounce, value: outerwear)
            .frame(width: size, height: size)
            .background(Look.gradient(outerwear), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

/// Plain-language explanations built from the recommendation's own numbers.
struct Explainer {
    let rec: ChildRecommendation
    let formatter: ReasonFormatter

    /// Wind chill plus raw cold: how it feels for the kids.
    private var feels: String { formatter.temp(rec.feelsLikeForKids) }
    private func pct(_ p: Double) -> String { Look.pct(p) }

    var zone: String {
        switch rec.zone {
        case .wet: String(localized: "Blött: regn, snöblandat eller slask under utetiderna, så det blir galonkläder.")
        case .winter: String(localized: "Vinter: kallt och torrt hela dagen, så det blir vinteroverall.")
        case .inBetween: String(localized: "Gränsfall runt noll: Bylta väger plaggen mot varandra och packar alltid det andra setet.")
        case .mild: String(localized: "Milt: lättare kläder vägs mot varandra. Det andra setet packas bara om vädret kan slå om.")
        }
    }

    var wetFromAbove: String {
        rec.probabilityWetFromAbove < 0.01
            ? String(localized: "Ingen nederbörd som blöter väntas under utetiderna.")
            : String(localized: "\(pct(rec.probabilityWetFromAbove)) risk att bli blöt av regn, blötsnö eller snöblandat under utetiderna. SMHI, Yr och Open-Meteo vägda tillsammans.")
    }

    var wetGround: String {
        String(localized: "\(pct(rec.probabilityWetGround)) risk för blöt eller slaskig mark: från senaste dygnets regn, tö och smältande snö, justerat för hur ofta just \(rec.childName) brukar bli blöt.")
    }

    /// The ring shows P(the chosen outfit is good enough); the bars show P(strictly best).
    var decision: String {
        let chosen = formatter.name(rec.outerwear).lowercased()
        let enough = String(localized: "\(pct(rec.confidence)) chans att \(chosen) räcker bra idag.")
        let ownShare = rec.scenarioShares[rec.outerwear] ?? 0
        if let best = rec.scenarioShares.max(by: { $0.value < $1.value }), best.key != rec.outerwear, best.value > ownShare {
            return enough + " " + String(localized: "\(formatter.name(best.key)) är strikt bäst i \(pct(best.value)) av scenarierna, men \(chosen) är nästan lika bra då och mycket bättre annars.")
        }
        if rec.confidence >= 0.8 {
            return String(localized: "Ett klart val:") + " " + enough
        }
        return enough + " " + String(localized: "Osäkerheten kommer från prognosen och från hur varmt \(rec.childName) brukar gå.")
    }

    func backup(_ alt: Outerwear) -> String {
        String(localized: "\(formatter.name(alt)) är klart bättre i \(pct(rec.backupNeed)) av scenarierna idag. Packa den så att pedagogerna kan byta om vädret slår om.")
    }

    var base: String {
        rec.outerwear == .linedRainGear || rec.outerwear == .rainGear
            ? String(localized: "Galon andas inte. Ull närmast kroppen håller värmen även när den blir fuktig.")
            : String(localized: "Ull värmer även när den blir fuktig. Känns som \(feels) som kallast.")
    }
    var mid: String { String(localized: "Ett extra lager för värmen: känns som \(feels) som kallast under utetiderna.") }
    var hat: String {
        switch rec.hat {
        case .sun: String(localized: "Sol och UV-säsong: solhatt.")
        case .thick: String(localized: "Kallt eller blåsigt (känns som \(feels)): tjock mössa.")
        default: String(localized: "Känns som \(feels): en tunn mössa räcker.")
        }
    }
    var mittens: String {
        switch rec.mittens {
        case .woolPlusWaterproof: String(localized: "Kallt (känns som \(feels)): ullvantar under skalvantar.")
        case .thin: String(localized: "Svalt men torrt: tunna vantar räcker.")
        default: String(localized: "Vattentäta och fodrade: vantarna blir blöta först av allt.")
        }
    }
    var boots: String {
        switch rec.boots {
        case .winterBoots: String(localized: "Kallt och torrt eller snö på marken: vinterkängor.")
        case .linedRubberBoots: String(localized: "Fodrade stövlar: varma och vattentäta när det är runt noll.")
        case .rubberBoots: String(localized: "Gummistövlar för vattenpölar och blöt mark.")
        case .sneakers: String(localized: "Torrt och milt: gympaskor.")
        case .sandals: String(localized: "Varmt och torrt: sandaler.")
        }
    }

    func pack(_ p: PackItem) -> String {
        switch p {
        case .spareMittens: String(localized: "Vantar blir alltid blöta. Ett extra par gör eftermiddagen varm.")
        case .spareSocks, .spareWoolSocks: String(localized: "Blöta strumpor är det som fryser först.")
        case .dryLayer: String(localized: "\(pct(rec.probabilityWet)) risk att bli blöt idag: ett torrt ombyte.")
        case .spareHat: String(localized: "En blöt mössa ger ett kallt huvud.")
        case .sunscreen: String(localized: "Sol och UV-säsong.")
        case .waterBottle: String(localized: "Varmt idag: vatten.")
        case .otherOuterwear: rec.alternative.map(backup) ?? ""
        }
    }
}

/// Full explanation for one child, opened from the card header or the ring.
private struct ChildDetailSheet: View {
    let rec: ChildRecommendation
    let formatter: ReasonFormatter
    let accent: Color
    let reasons: [String]

    var body: some View {
        let explain = Explainer(rec: rec, formatter: formatter)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    OutfitTile(outerwear: rec.outerwear, size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rec.childName).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Text(formatter.name(rec.outerwear)).font(.system(.title2, design: .rounded).weight(.bold))
                    }
                    Spacer()
                    ConfidenceRing(value: rec.confidence, accent: accent)
                }
                Text(explain.decision).font(.callout)
                DecisionPosterior(shares: rec.scenarioShares, chosen: rec.outerwear, accent: accent, formatter: formatter)
                VStack(alignment: .leading, spacing: 10) {
                    Label(explain.wetFromAbove, systemImage: "cloud.rain.fill")
                    Label(explain.wetGround, systemImage: "drop.triangle.fill")
                    Label(explain.zone, systemImage: "circle.lefthalf.filled")
                }
                .font(.footnote)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Varför").font(.headline)
                    ForEach(Array(reasons.enumerated()), id: \.offset) { _, text in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(accent).frame(width: 5, height: 5)
                            Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(22)
        }
        .presentationBackground(.ultraThinMaterial)
        .environment(\.colorScheme, .dark)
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
        .accessibilityLabel(Text("\(Int((value * 100).rounded())) % chans att valet räcker bra"))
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

/// "Ni sa: 😊 Förälder · 🥶 Pedagog": the day's gradings, each removable from its menu.
private struct GivenFeedbackRow: View {
    let given: [FeedbackRecord]
    let formatter: ReasonFormatter
    let onRemove: (FeedbackRecord) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text("Ni sa").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(given.sorted { $0.createdAt < $1.createdAt }, id: \.id) { f in
                        if let o = f.peersWore {
                            Menu {
                                Text("De flesta andra barn: \(formatter.name(o).lowercased())")
                                Button(role: .destructive) { onRemove(f) } label: { Label("Ta bort", systemImage: "trash") }
                            } label: {
                                Label(formatter.name(o), systemImage: "person.3.fill")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 9).padding(.vertical, 6)
                                    .background(.white.opacity(0.1), in: Capsule())
                            }
                        } else if let r = f.report {
                            Menu {
                                if let n = f.note { Text("”\(n)”") }
                                Button(role: .destructive) { onRemove(f) } label: {
                                    Label("Ta bort", systemImage: "trash")
                                }
                            } label: {
                                Text("\(Look.emoji(r.answer)) \(formatter.name(r.source))")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 9).padding(.vertical, 6)
                                    .background(.white.opacity(0.1), in: Capsule())
                            }
                            .accessibilityLabel(Text("\(formatter.name(r.source)): \(formatter.name(r.answer))"))
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(.white)
    }
}

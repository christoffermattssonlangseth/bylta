import SwiftUI
import SwiftData
import ByltaEngine

struct TodayView: View {
    @Environment(WeatherStore.self) private var weather
    @Environment(FamilySync.self) private var family
    @Environment(\.modelContext) private var context
    @Query(sort: \ChildRecord.sortOrder) private var children: [ChildRecord]
    @Query private var feedback: [FeedbackRecord]   // observed so cards refresh after feedback
    @AppStorage(SettingsKey.snowOnGround) private var snowSetting = 0
    @State private var dayOffset = 0
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var feedbackFor: ChildRecord?

    private var engine: RecommendationEngine { LearningService.engine(in: context) }
    private var formatter: ReasonFormatter { ReasonFormatter(language: AppSettings.language) }
    private var date: Date { Calendar.current.date(byAdding: .day, value: dayOffset, to: .now)! }

    private struct Item: Identifiable {
        var child: ChildRecord
        var rec: ChildRecommendation?
        var id: UUID { child.id }
    }

    /// Live signals for the day; for today after the outdoor windows have passed, falls back to the weather
    /// snapshot saved with today's recommendation (what the kids actually wore it for).
    private var signals: DaySignals? {
        if let live = weather.dayInput(for: date).map(engine.signals(for:)), !live.windows.isEmpty { return live }
        guard dayOffset == 0 else { return nil }
        let start = Calendar.current.startOfDay(for: date)
        let records = (try? context.fetch(FetchDescriptor<DayRecord>(predicate: #Predicate { $0.day == start }))) ?? []
        return records.lazy.compactMap(\.signals).first { !$0.windows.isEmpty }
    }

    private var items: [Item] {
        _ = feedback.count; _ = snowSetting
        guard let s = signals else { return children.map { Item(child: $0, rec: nil) } }
        return children.map { c in
            let (profile, _) = LearningService.profile(for: c, in: context)
            return Item(child: c, rec: engine.recommend(signals: s, date: date, child: profile))
        }
    }

    var body: some View {
        let items = self.items
        let mood = WeatherMood(zone: items.first?.rec?.zone)
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Header(date: date, onSettings: { showSettings = true })
                    DayToggle(selection: $dayOffset)
                    if let s = signals { WindowStrip(signals: s, formatter: formatter, engine: engine) }

                    if children.isEmpty {
                        EmptyChildren { showSettings = true }
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        Group {
                            if let rec = item.rec {
                                ChildCard(rec: rec, age: item.child.ageYears, formatter: formatter, accent: mood.accent,
                                          canGiveFeedback: dayOffset == 0,
                                          given: dayOffset == 0 ? feedback.filter { $0.day == LearningService.dayStart(.now)
                                              && ($0.childID == item.child.id || $0.peersWore != nil) } : [],
                                          onRemove: { LearningService.removeFeedback($0, in: context) }) { feedbackFor = item.child }
                            } else {
                                Label("Ingen prognos för \(item.child.name)", systemImage: "cloud.slash")
                                    .frame(maxWidth: .infinity).padding(24).glassCard()
                            }
                        }
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                        .animation(.spring(response: 0.5, dampingFraction: 0.85).delay(Double(index) * 0.06), value: dayOffset)
                    }
                    StatusFooter()
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background { MoodBackground(mood: mood) }
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                async let w: Void = weather.refresh()
                async let f: Void = family.syncNow()
                _ = await (w, f)
            }
            .task { await weather.refreshIfStale() }
            .task(id: recordKey) { recordToday() }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .alert("Gå med i familjen?", isPresented: Binding(
                get: { family.pendingInvite != nil },
                set: { if !$0 { family.pendingInvite = nil } })
            ) {
                Button("Gå med") { Task { await family.acceptInvite() } }
                Button("Avbryt", role: .cancel) { family.pendingInvite = nil }
            } message: {
                Text("Barnen och inställningarna på den här telefonen ersätts av familjens. Allt synkas sedan mellan er.")
            }
            .sheet(item: $feedbackFor) { c in
                FeedbackSheet(child: c, day: .now)
                    .presentationDetents([.medium, .large])
                    .presentationCornerRadius(32)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var recordKey: String {
        "\(weather.fetchedAt?.timeIntervalSince1970 ?? 0)-\(children.map(\.name))-\(feedback.count)-\(snowSetting)-\(scenePhase == .active)"
    }

    /// Saves today's recommendation and weather snapshot so feedback can be read against them.
    private func recordToday() {
        guard let s = weather.dayInput(for: .now).map(engine.signals(for:)) else { return }
        for c in children {
            let (profile, _) = LearningService.profile(for: c, in: context)
            if let rec = engine.recommend(signals: s, date: .now, child: profile) {
                LearningService.record(rec, signals: s, day: .now, in: context)
            }
        }
        WidgetPublisher.publish(weather: weather, children: children, context: context)
    }
}

// MARK: - Pieces

private struct Header: View {
    let date: Date
    let onSettings: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                    .font(.caption.weight(.semibold)).tracking(1.2)
                    .foregroundStyle(.white.opacity(0.7))
                HStack(spacing: 8) {
                    ByltaLogo(withBackground: false).frame(width: 30, height: 30)
                    Text("Bylta")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
            Spacer()
            Button(action: onSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.body)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .glassCard(radius: 18, interactive: true)
            .accessibilityLabel("Inställningar")
        }
        .padding(.top, 8)
    }
}

private struct DayToggle: View {
    @Binding var selection: Int
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach([0, 1], id: \.self) { i in
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selection = i }
                } label: {
                    Text(i == 0 ? "Idag" : "Imorgon")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(selection == i ? .white : .white.opacity(0.6))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if selection == i {
                                Capsule().fill(.white.opacity(0.22)).matchedGeometryEffect(id: "pill", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .glassCard(radius: 20)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

private struct WindowStrip: View {
    let signals: DaySignals
    let formatter: ReasonFormatter
    let engine: RecommendationEngine

    var body: some View {
        HStack(spacing: 10) {
            ForEach(signals.windows, id: \.window) { w in
                InfoChip(text: breakdown(w)) { tile(w) }
            }
        }
        .animation(.spring, value: signals.windows.map(\.meanTemperature))
    }

    /// "Air +1.9 · wind −3.1 · raw −1.2 = feels −2.4 for the kids", with the reasons.
    private func breakdown(_ w: WindowSignals) -> String {
        let wind = w.feelsLike - w.minTemperature
        let raw = engine.rawColdEffect(w)
        var parts = [String(localized: "Luften: \(formatter.temp(w.minTemperature)) som kallast.")]
        parts.append(wind < -0.05
            ? String(localized: "Vinden i barnhöjd: \(formatter.temp(wind)).")
            : String(localized: "Nästan vindstilla i barnhöjd."))
        if raw > 0.05 {
            parts.append(String(localized: "Rå kyla: \(formatter.temp(-raw)) (\(Int((w.meanHumidity ?? 0).rounded())) % luftfuktighet, mulet). Fukten gör kläderna mindre varma och solen värmer inte."))
        } else {
            parts.append(String(localized: "Ingen rå kyla: torr luft eller sol."))
        }
        parts.append(String(localized: "Känns som \(formatter.temp(engine.feelsForKids(w))) för barnen, innan Bylta tar hänsyn till hur varmt varje barn går."))
        return parts.joined(separator: "\n")
    }

    @ViewBuilder private func tile(_ w: WindowSignals) -> some View {
                HStack(spacing: 10) {
                    Image(systemName: Look.symbol(for: w))
                        .symbolRenderingMode(.hierarchical)
                        .font(.title3)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Look.shortTemp(w.meanTemperature))
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                            .contentTransition(.numericText(value: w.meanTemperature))
                        Text("\(timeRange(w.window)) · känns \(Look.shortTemp(engine.feelsForKids(w)))\(engine.rawColdEffect(w) >= 0.5 ? " · rått" : "")")
                            .font(.caption2).foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(radius: 18)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text(groundText(w.ground)))
    }

    private func groundText(_ g: GroundState) -> String {
        let s = formatter.name(g)
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    private func timeRange(_ w: OutdoorWindow) -> String {
        String(format: "%02d–%02d", w.startMinute / 60, w.endMinute / 60)
    }
}

private struct EmptyChildren: View {
    let onAdd: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "figure.and.child.holdinghands")
                .font(.system(size: 44)).symbolEffect(.pulse, options: .repeating)
            Text("Inga barn ännu").font(.title3.bold())
            Text("Lägg till barnen i inställningarna.").foregroundStyle(.white.opacity(0.7))
            Button("Lägg till barn", action: onAdd)
                .font(.headline)
                .padding(.horizontal, 22).padding(.vertical, 12)
                .glassCard(radius: 22, tint: .white, interactive: true)
                .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(28)
        .glassCard()
    }
}

/// "Observations: Arlanda 15 km (temp 61 %) · model for your spot (precip 90 %)".
private struct ObservationLine: View {
    let recent: RecentWeather
    var body: some View {
        if let p = recent.provenance {
            let parts: [String] = [
                part(String(localized: "temp"), p.temperatureStation, p.temperatureStationWeight, p.hasPointModel),
                part(String(localized: "nederbörd"), p.precipitationStation, p.precipitationStationWeight, p.hasPointModel),
            ].compactMap { $0 }
            if !parts.isEmpty { Text("Senaste dygnet: \(parts.joined(separator: " · "))").multilineTextAlignment(.center) }
        } else if let name = recent.stationName {
            Text("Observationer: \(name)")
        }
    }

    private func part(_ what: String, _ station: RecentWeather.StationRef?, _ w: Double, _ model: Bool) -> String? {
        if let s = station, w >= 0.5 {
            return "\(what) \(shortName(s.name)) \(Int(s.distanceKm.rounded())) km (\(Int((w * 100).rounded())) %)"
        }
        if model { return "\(what) " + String(localized: "modell för er plats") + " (\(Int(((1 - w) * 100).rounded())) %)" }
        return station.map { "\(what) \(shortName($0.name))" }
    }

    /// "Stockholm-Arlanda Flygplats" → "Arlanda".
    private func shortName(_ n: String) -> String {
        var s = n.replacingOccurrences(of: "Stockholm-", with: "")
        for suffix in [" Flygplats", " A", " Aut"] where s.hasSuffix(suffix) { s = String(s.dropLast(suffix.count)) }
        return s
    }
}

private struct StatusFooter: View {
    @Environment(WeatherStore.self) private var weather
    var body: some View {
        VStack(spacing: 4) {
            if let e = weather.lastError { Label(e, systemImage: "wifi.slash").foregroundStyle(.orange) }
            if let t = weather.fetchedAt {
                let names = weather.sources.isEmpty ? "SMHI" : weather.sources.map(\.displayName).joined(separator: " + ")
                Text("\(names) · \(t.formatted(date: .abbreviated, time: .shortened)) · \(weather.placeName ?? (weather.usedDeviceLocation ? String(localized: "din plats") : String(localized: "förskolan")))")
            }
            ObservationLine(recent: weather.recent)
            if weather.isLoading { ProgressView().tint(.white) }
        }
        .font(.caption2)
        .foregroundStyle(.white.opacity(0.55))
        .padding(.top, 8)
    }
}

import SwiftUI
import SwiftData
import Charts
import ByltaEngine

/// Every posterior the app keeps, drawn. The point: nothing in Bylta's learning is hidden.
struct ModelView: View {
    @Environment(\.modelContext) private var context
    @Environment(WeatherStore.self) private var weather
    @Query(sort: \ChildRecord.sortOrder) private var children: [ChildRecord]
    @Query private var feedback: [FeedbackRecord]
    private var f: ReasonFormatter { ReasonFormatter(language: AppSettings.language) }

    var body: some View {
        let _ = feedback.count
        let fit = LearningService.fit(in: context)
        List {
            Section {
                Text("Bylta är en bayesiansk modell. Den börjar med rimliga antaganden (prior), uppdaterar dem med er feedback och SMHI:s mätningar (likelihood) och väljer kläder genom att väga in all osäkerhet som finns kvar (posterior).")
                    .font(.callout)
                LabeledContent("Feedbackdagar", value: "\(fit.days)")
            }

            Section {
                ForEach(children) { c in
                    if let p = fit.profiles[c.id] {
                        OffsetChart(title: c.name, belief: p.learned, base: c.baseOffset,
                                    prior: ComfortBelief(mean: 0, sd: 1.5), formatter: f)
                    }
                }
            } header: { Text("Hur varmt varje barn går") } footer: {
                Text("Fyllt område = vad appen tror nu. Streckad linje = startgissningen. Ju smalare kurva, desto säkrare. Pedagogers svar väger mest, barnens minst.")
            }

            Section {
                OffsetChart(title: String(localized: "Familjeeffekt"), belief: fit.family, base: 0,
                            prior: ComfortBelief(mean: 0, sd: 1.0), formatter: f)
            } header: { Text("Familjen") } footer: {
                Text("Det syskonen har gemensamt (er gård, era kläder, er bedömning). Ett nytt barn börjar här i stället för på noll.")
            }

            PriorSourcesSection(formatter: f, learned: fit.outfitShifts[.linedRainGear])

            Section {
                OffsetChart(title: String(localized: "Rå kyla"), belief: fit.rawness, base: 0,
                            prior: ComfortBelief(mean: RuleConfig.default.rawnessPriorMean, sd: RuleConfig.default.rawnessPriorSD), formatter: f,
                            showVerdict: false)
            } header: { Text("Rå kyla (rått, ruggigt)") } footer: {
                Text("Hur många grader kallare en fuktig, mulen dag runt noll känns för era barn. Börjar på 1,5 °C och lär sig av er feedback: fryser barnen på råa dagar men inte på torra vid samma temperatur, växer den.")
            }

            Section {
                OutfitShiftChart(shifts: fit.outfitShifts, formatter: f)
            } header: { Text("Ytterkläderna") } footer: {
                Text("Hur mycket varmare (+) eller kallare (−) varje plagg har visat sig vara än appens antagande, med 80 % osäkerhetsintervall. Lär sig från svar som gavs när plagget bars.")
            }

            Section {
                ForEach(children) { c in
                    if let p = fit.profiles[c.id] {
                        WetCalibrationChart(name: c.name, calibration: p.wetness)
                    }
                }
            } header: { Text("Att bli blöt") } footer: {
                Text("Vågrätt: väderrisken appen räknar fram. Lodrätt: hur ofta barnet faktiskt blir blött, med osäkerhetsband. Diagonalen betyder att appen litar på vädret rakt av.")
            }

            if let p = weather.recent.provenance {
                Section {
                    ObservationWeightsView(p: p)
                } header: { Text("Senaste dygnet på er plats") } footer: {
                    Text("Mätstationer är exakta men kan ligga långt bort; modellen räknar på er exakta plats men är en uppskattning. Varje källas osäkerhet växer med avståndet (temperatur långsamt, regnskurar snabbt), och värdena vägs med sin precision.")
                }
            }

            Section {
                SourceSkillChart(skill: weather.skill)
            } header: { Text("Väderkällorna") } footer: {
                Text("Varje källas fel mot SMHI:s mätningar, som en posterior (Normal–Invers-gamma). Vikten i sammanvägningen är den förväntade precisionen.")
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Varje morgon räknar Bylta igenom scenarier: hur varmt barnet går (posteriorn ovan) × prognosens osäkerhet × om dagen blir blöt. För varje scenario väljs plagget med minst förväntat obehag.")
                    Text("Ringen på kortet är posteriorsannolikheten att valet är bäst. Under Varför? syns hela fördelningen.")
                }
                .font(.callout)
            } header: { Text("Beslutet") }
        }
        .navigationTitle("Modellen")
    }
}

// MARK: - Charts

private struct DensityPoint: Identifiable {
    var x: Double
    var y: Double
    var series: String
    var id: String { "\(series)-\(x)" }
}

private struct OffsetChart: View {
    let title: String
    let belief: ComfortBelief
    let base: Double
    let prior: ComfortBelief
    let formatter: ReasonFormatter
    var showVerdict = true

    var body: some View {
        let shown = ComfortBelief.grid.indices.filter { abs(ComfortBelief.grid[$0]) <= 5 }
        let post = shown.map { DensityPoint(x: ComfortBelief.grid[$0] + base, y: belief.weights[$0] / 0.25, series: "post") }
        let pri = shown.map { DensityPoint(x: ComfortBelief.grid[$0] + base, y: prior.weights[$0] / 0.25, series: "prior") }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text("\(formatter.temp(belief.mean + base)) ± \(String(format: "%.1f", belief.sd))")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(post) { p in
                    AreaMark(x: .value("°C", p.x), y: .value("p", p.y))
                        .foregroundStyle(LinearGradient(colors: [.teal.opacity(0.55), .teal.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.catmullRom)
                }
                ForEach(pri) { p in
                    LineMark(x: .value("°C", p.x), y: .value("p", p.y), series: .value("s", "prior"))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .interpolationMethod(.catmullRom)
                }
                RuleMark(x: .value("°C", base)).foregroundStyle(.secondary.opacity(0.4))
            }
            .chartYAxis(.hidden)
            .chartXAxis { AxisMarks(values: [-4, -2, 0, 2, 4]) { AxisValueLabel() } }
            .frame(height: 90)
            if showVerdict {
                Text(belief.mean + base < -0.25 ? "Fryser lätt" : belief.mean + base > 0.25 ? "Går varmt" : "Som de flesta")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct OutfitShiftChart: View {
    let shifts: [Outerwear: ComfortBelief]
    let formatter: ReasonFormatter

    var body: some View {
        let rows = Outerwear.allCases.compactMap { o -> (String, Double, Double, Double)? in
            guard let b = shifts[o] else { return nil }
            return (formatter.name(o), b.mean, b.quantile(0.1), b.quantile(0.9))
        }
        Chart {
            ForEach(rows, id: \.0) { r in
                RuleMark(xStart: .value("lo", r.2), xEnd: .value("hi", r.3), y: .value("plagg", r.0))
                    .foregroundStyle(.teal.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 6, lineCap: .round))
                PointMark(x: .value("°C", r.1), y: .value("plagg", r.0))
                    .foregroundStyle(.teal)
            }
            RuleMark(x: .value("0", 0)).foregroundStyle(.secondary.opacity(0.4))
        }
        .chartXScale(domain: -3...3)
        .frame(height: 220)
        .padding(.vertical, 4)
    }
}

private struct WetCalibrationChart: View {
    let name: String
    let calibration: WetCalibration

    var body: some View {
        let xs = stride(from: 0.02, through: 0.98, by: 0.04).map { $0 }
        let bands = xs.map { (x: $0, b: calibration.band($0)) }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name).font(.headline)
                Spacer()
                Text("30 % → \(Int((calibration.calibrate(0.3) * 100).rounded())) %")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(bands, id: \.x) { p in
                    AreaMark(x: .value("modell", p.x), yStart: .value("lo", p.b.lo), yEnd: .value("hi", p.b.hi))
                        .foregroundStyle(.blue.opacity(0.18))
                }
                ForEach(bands, id: \.x) { p in
                    LineMark(x: .value("modell", p.x), y: .value("verklig", calibration.calibrate(p.x)), series: .value("s", "cal"))
                        .foregroundStyle(.blue)
                }
                ForEach([0.0, 1.0], id: \.self) { x in
                    LineMark(x: .value("modell", x), y: .value("verklig", x), series: .value("s", "id"))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartXScale(domain: 0...1)
            .chartYScale(domain: 0...1)
            .chartXAxis { AxisMarks(values: [0, 0.5, 1]) { AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent()) } }
            .chartYAxis { AxisMarks(values: [0, 0.5, 1]) { AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent()) } }
            .frame(height: 140)
            if calibration.wetInRainGear >= 2 {
                Label("Blöt i galonkläder flera gånger: kolla sömmarna.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ObservationWeightsView: View {
    let p: RecentWeather.Provenance

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(String(localized: "Temperatur"), p.temperatureStation, p.temperatureStationWeight)
            row(String(localized: "Nederbörd"), p.precipitationStation, p.precipitationStationWeight)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func row(_ title: String, _ station: RecentWeather.StationRef?, _ w: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            GeometryReader { g in
                HStack(spacing: 0) {
                    Rectangle().fill(.blue.gradient).frame(width: g.size.width * w)
                    Rectangle().fill(.teal.gradient)
                }
                .clipShape(Capsule())
            }
            .frame(height: 8)
            HStack {
                Text(station.map { "\($0.name), \(Int($0.distanceKm.rounded())) km · \(Int((w * 100).rounded())) %" } ?? String(localized: "Ingen station"))
                    .foregroundStyle(.blue)
                Spacer()
                Text("Modell · \(Int(((1 - w) * 100).rounded())) %").foregroundStyle(.teal)
            }
            .font(.caption)
        }
    }
}

private struct SourceSkillChart: View {
    let skill: SourceSkill

    var body: some View {
        let total = ForecastSource.allCases.reduce(0) { $0 + skill.weight($1) }
        let rows = ForecastSource.allCases.map { s in
            (name: s.displayName, share: skill.weight(s) / total, rmse: skill.posterior(s).expectedVariance.squareRoot(),
             ci: skill.rmseInterval(s), scored: skill.posterior(s).samples)
        }
        VStack(alignment: .leading, spacing: 10) {
            Chart {
                ForEach(rows, id: \.name) { r in
                    BarMark(x: .value("vikt", r.share), y: .value("källa", r.name))
                        .foregroundStyle(.teal.gradient)
                        .annotation(position: .trailing) {
                            Text(String(format: "%.0f %%", r.share * 100)).font(.caption2.monospacedDigit())
                        }
                }
            }
            .chartXAxis(.hidden)
            .chartXScale(domain: 0...1)
            .frame(height: 100)
            ForEach(rows, id: \.name) { r in
                HStack {
                    Text(r.name).font(.caption)
                    Spacer()
                    Text("fel ±\(String(format: "%.1f", r.rmse)) °C (\(String(format: "%.1f", r.ci.lo))–\(String(format: "%.1f", r.ci.hi))) · \(r.scored) h")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// How the prior knowledge about lined rain gear's limit is put together, before and after feedback.
private struct PriorSourcesSection: View {
    let formatter: ReasonFormatter
    let learned: ComfortBelief?

    var body: some View {
        let config = AppSettings.ruleConfig
        let o = Outerwear.linedRainGear
        let sources = config.priorSources.filter { $0.outerwear == o }
        Section {
            ForEach(Array(sources.enumerated()), id: \.offset) { _, s in
                LabeledContent {
                    Text("\(formatter.temp(s.lowerLimit)) ± \(String(format: "%.2g", s.sd))" + (s.weight < 1 ? " · ×\(String(format: "%.1f", s.weight))" : ""))
                        .monospacedDigit()
                } label: {
                    Label(name(s.kind), systemImage: icon(s.kind))
                }
            }
            if let c = config.combinedLowerLimit(o) {
                LabeledContent {
                    Text("\(formatter.temp(c.mean)) ± \(String(format: "%.1f", c.sd))").monospacedDigit().bold()
                } label: { Label("Sammanvägt före feedback", systemImage: "sum") }
            }
            if let b = learned {
                let (lo, _) = config.band(o)
                LabeledContent {
                    Text("\(formatter.temp(lo - b.mean)) ± \(String(format: "%.1f", b.sd))").monospacedDigit().bold()
                } label: { Label("Efter er feedback", systemImage: "person.2.fill") }
            }
        } header: { Text("Fodrat galon räcker från …") } footer: {
            Text("Varje källa är bevis med sin egen osäkerhet. De vägs ihop med precision (1/varians); källor som troligen bygger på samma information (×0,7) räknas lite lägre så att ingenting räknas dubbelt. Er feedback uppdaterar sedan resultatet.")
        }
    }

    private func name(_ k: PriorSource.Kind) -> String {
        switch k {
        case .guides: String(localized: "Svenska klädguider")
        case .preschool: String(localized: "Förskolans regel")
        case .parent: String(localized: "Förälders regel")
        case .other: String(localized: "Annan källa")
        }
    }
    private func icon(_ k: PriorSource.Kind) -> String {
        switch k { case .guides: "book.fill"; case .preschool: "building.2.fill"; case .parent: "person.fill"; case .other: "questionmark.circle" }
    }
}

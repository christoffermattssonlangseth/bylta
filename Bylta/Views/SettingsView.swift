import SwiftUI
import SwiftData
import CoreLocation
import ByltaEngine

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ChildRecord.sortOrder) private var children: [ChildRecord]
    @AppStorage(SettingsKey.morningStart) private var morningStart = 540
    @AppStorage(SettingsKey.morningEnd) private var morningEnd = 660
    @AppStorage(SettingsKey.afternoonStart) private var afternoonStart = 840
    @AppStorage(SettingsKey.afternoonEnd) private var afternoonEnd = 960
    @AppStorage(SettingsKey.snowOnGround) private var snowOnGround = 0
    @AppStorage(SettingsKey.preschoolLat) private var preschoolLat: Double?
    @AppStorage(SettingsKey.preschoolLon) private var preschoolLon: Double?
    @State private var savingLocation = false
    @AppStorage(WidgetPublisher.autoMorningKey) private var morningActivity = true
    @AppStorage(SettingsKey.locationMode) private var locationMode = 0
    @Environment(WeatherStore.self) private var weather

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        ModelView()
                    } label: {
                        Label("Modellen: så lär sig Bylta", systemImage: "chart.bar.xaxis")
                    }
                }

                FamilySection()

                Section("Barn") {
                    ForEach(children) { c in
                        NavigationLink(c.name) { ChildEditView(child: c) }
                    }
                    .onDelete { idx in
                        for c in idx.map({ children[$0] }) {
                            FamilySync.shared?.childDeleted(c.id)
                            context.delete(c)
                        }
                        try? context.save()
                    }
                    Button("Lägg till barn", systemImage: "plus") {
                        let c = ChildRecord(name: String(localized: "Nytt barn"), ageYears: 4, sortOrder: children.count)
                        context.insert(c)
                        try? context.save()
                        FamilySync.shared?.childChanged(c.id)
                    }
                }
                Section {
                    MinuteRow(title: "Förmiddag från", minutes: $morningStart)
                    MinuteRow(title: "Förmiddag till", minutes: $morningEnd)
                    MinuteRow(title: "Eftermiddag från", minutes: $afternoonStart)
                    MinuteRow(title: "Eftermiddag till", minutes: $afternoonEnd)
                } header: { Text("Utetider") } footer: { Text("Bara de här timmarna räknas.") }

                Section {
                    Picker("Snö på marken", selection: $snowOnGround) {
                        Text("Automatiskt").tag(0)
                        Text("Ja").tag(1)
                        Text("Nej").tag(2)
                    }
                } header: { Text("Gården") } footer: {
                    Text("SMHI:s data räcker bara ett dygn bakåt. Snö som legat en vecka måste du ange själv.")
                }

                Section {
                    Toggle(isOn: $morningActivity) {
                        Label("Morgonvy på låsskärmen", systemImage: "sun.horizon.fill")
                    }
                } header: { Text("Widgets") } footer: {
                    Text("Visar dagens kläder på låsskärmen och i Dynamic Island från när du öppnar appen på morgonen till lämning (09:30). Lägg till Bylta-widgeten på hem- eller låsskärmen för resten av dagen.")
                }
                .onChange(of: morningActivity) { _, on in if !on { WidgetPublisher.endMorningActivities() } }

                PreschoolRulesSection()

                WeatherSourcesSection()

                Section {
                    Picker("Prognos för", selection: $locationMode) {
                        Label("Min plats", systemImage: "location.fill").tag(0)
                        Label("Förskolan", systemImage: "building.2.fill").tag(1)
                    }
                    .onChange(of: locationMode) { Task { await weather.refresh() } }
                    if let c = weather.coordinate {
                        LabeledContent {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(weather.placeName ?? "–")
                                Text(String(format: "%.4f, %.4f", c.latitude, c.longitude)).font(.caption.monospacedDigit())
                            }
                        } label: {
                            Label(weather.usedDeviceLocation ? String(localized: "Används nu: din plats") : String(localized: "Används nu: förskolan"),
                                  systemImage: weather.usedDeviceLocation ? "location.fill" : "building.2.fill")
                        }
                    }
                    Button {
                        Task { await weather.refresh() }
                    } label: {
                        Label(weather.isLoading ? String(localized: "Hämtar…") : String(localized: "Hämta prognosen igen"), systemImage: "arrow.clockwise")
                    }
                    .disabled(weather.isLoading)
                } header: { Text("Plats") } footer: {
                    Text("Min plats: telefonens position när appen öppnas, annars förskolan. Förskolan: alltid den sparade platsen, bra om du kollar hemifrån men barnen är på förskolan.")
                }

                Section {
                    if let lat = preschoolLat, let lon = preschoolLon {
                        Text(String(format: "%.4f, %.4f", lat, lon)).monospacedDigit()
                    }
                    Button(savingLocation ? "Hämtar plats…" : "Spara nuvarande plats som förskola") {
                        Task { await savePreschool() }
                    }
                    .disabled(savingLocation)
                } header: { Text("Förskola") } footer: { Text("Används när telefonens plats inte är tillgänglig.") }
            }
            .navigationTitle("Inställningar")
            .onChange(of: [morningStart, morningEnd, afternoonStart, afternoonEnd, snowOnGround]) { FamilySync.shared?.settingsChanged() }
            .onChange(of: preschoolLat) {
                FamilySync.shared?.settingsChanged()
                if locationMode == 1 { Task { await weather.refresh() } }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Klar") { dismiss() } } }
        }
    }

    private func savePreschool() async {
        savingLocation = true
        defer { savingLocation = false }
        if let l = await LocationProvider().currentLocation() {
            preschoolLat = l.coordinate.latitude
            preschoolLon = l.coordinate.longitude
        }
    }
}

private struct MinuteRow: View {
    let title: LocalizedStringKey
    @Binding var minutes: Int
    var body: some View {
        DatePicker(title, selection: Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now)! },
            set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes = c.hour! * 60 + c.minute! }
        ), displayedComponents: .hourAndMinute)
    }
}

struct ChildEditView: View {
    @Bindable var child: ChildRecord

    /// nil means the default wardrobe (everything except shell clothing and a down vest).
    private func ownsBinding(_ g: Garment) -> Binding<Bool> {
        Binding(
            get: { (child.ownedItems ?? Garment.defaultOwned).contains(g) },
            set: { on in
                var set = child.ownedItems ?? Garment.defaultOwned
                if on { set.insert(g) } else { set.remove(g) }
                child.ownedItems = set == Garment.defaultOwned ? nil : set
            })
    }
    @Environment(\.modelContext) private var context
    @Query private var feedback: [FeedbackRecord]
    private var formatter: ReasonFormatter { ReasonFormatter(language: AppSettings.language) }

    var body: some View {
        let _ = feedback.count
        let (profile, history) = LearningService.history(for: child, in: context)
        Form {
            Section {
                TextField("Namn", text: $child.name)
                Stepper("Ålder: \(child.ageYears) år", value: $child.ageYears, in: 1...7)
            }
            Section {
                // Overall + rain trousers isn't a garment: it follows from owning both.
                ForEach(Outerwear.allCases.filter { $0 != .overallRainPants }, id: \.self) { o in
                    Toggle(isOn: ownsBinding(.outerwear(o))) {
                        Label(formatter.name(o), systemImage: Look.symbol(o))
                    }
                }
                Toggle(isOn: ownsBinding(.mid(.insulated))) {
                    Label(formatter.name(MidLayer.insulated) ?? "", systemImage: "square.stack.3d.up.fill")
                }
                if (child.ownedItems ?? Garment.defaultOwned).contains(.outerwear(.winterOverall)) {
                    Picker("Overallens vattenpelare", selection: $child.overallWaterColumn) {
                        Text("Vet inte").tag(Double?.none)
                        ForEach([3_000.0, 5_000, 8_000, 10_000, 15_000, 20_000], id: \.self) { mm in
                            Text("\(Int(mm).formatted()) mm").tag(Double?.some(mm))
                        }
                    }
                }
            } header: { Text("Ytterkläder som finns") } footer: {
                Text("Bylta föreslår bara det ni har. Skalkläder värms av lagret under: fleece från +5 °C, tjock ull från 0 °C, dunväst ner mot −10 °C. Vattenpelaren står på lappen i overallen; den avgör hur mycket duggregn Bylta tror att den klarar.")
            }
            Section {
                VStack(alignment: .leading) {
                    Text("Fryser lätt ← \(formatter.temp(child.baseOffset)) → Går varmt")
                    Slider(value: $child.baseOffset, in: -3...3, step: 0.5)
                }
            } header: { Text("Din bedömning") } footer: {
                Text("Flyttar alla temperaturgränser för det här barnet.")
            }
            Section {
                LabeledContent("Justering totalt", value: "\(formatter.temp(profile.offsetMean)) ± \(String(format: "%.1f", profile.offsetSD))")
                LabeledContent("Inlärt från feedback", value: formatter.temp(profile.learned.mean))
                LabeledContent("Blir blöt en dag med 30 % risk", value: "\(Int((profile.wetness.calibrate(0.3) * 100).rounded())) %")
            } header: { Text("Vad appen har lärt sig") } footer: {
                Text("Bayesiansk uppdatering: varje svar flyttar och smalnar av uppskattningen. Pedagogers svar väger tyngst, barnens lättast. Syskon lär av varandra via en gemensam familjeeffekt. Se Modellen för diagram.")
            }
            HistorySection(child: child, steps: history, formatter: formatter)
        }
        .navigationTitle(child.name)
        .onChange(of: child.ownedItemsData) { LearningService.invalidate() }
        .onDisappear {
            try? context.save()
            LearningService.invalidate()
            FamilySync.shared?.childChanged(child.id)
        }
    }
}

/// Share the family with another parent through iCloud.
private struct FamilySection: View {
    @Environment(FamilySync.self) private var family
    @State private var confirmLeave = false

    var body: some View {
        Section {
            if !family.iCloudAvailable {
                Label("Logga in på iCloud i Inställningar för att dela med en annan förälder.", systemImage: "icloud.slash")
                    .foregroundStyle(.secondary)
            } else {
                switch family.role {
                case .solo:
                    Button {
                        Task { await family.startSharing() }
                    } label: {
                        Label("Dela med en annan förälder", systemImage: "person.2.fill")
                    }
                case .owner:
                    LabeledContent("Delad med", value: family.participants.isEmpty
                                   ? String(localized: "Inbjudan skickad") : family.participants.formatted(.list(type: .and)))
                    Button {
                        Task { await family.startSharing() }
                    } label: {
                        Label("Hantera delning", systemImage: "person.2.badge.gearshape.fill")
                    }
                case .participant:
                    LabeledContent("Familj", value: family.ownerName.map { String(localized: "\($0)s familj") } ?? String(localized: "Delad familj"))
                    Button("Lämna familjen", role: .destructive) { confirmLeave = true }
                }
                if let t = family.lastSync {
                    LabeledContent("Synkad", value: t.formatted(.relative(presentation: .named)))
                }
                if let e = family.lastError {
                    Text(e).font(.caption).foregroundStyle(.orange)
                }
            }
        } header: {
            HStack { Text("Familj"); if family.isWorking { ProgressView().controlSize(.mini) } }
        } footer: {
            Text("Barn, inställningar och all feedback synkas via iCloud. Båda kan svara på ”Hur blev det?” och appen lär sig av er båda.")
        }
        .confirmationDialog("Lämna familjen?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Lämna", role: .destructive) { Task { await family.leaveFamily() } }
        } message: {
            Text("Du behåller en egen kopia, men den synkas inte längre.")
        }
        .disabled(family.isWorking)
    }
}

/// Which forecasts are blended and how well each has matched the observations near you.
private struct WeatherSourcesSection: View {
    @Environment(WeatherStore.self) private var weather

    var body: some View {
        Section {
            ForEach(ForecastSource.allCases, id: \.self) { s in
                LabeledContent {
                    if let r = weather.skill.rmse(s) {
                        Text("±\(String(format: "%.1f", r)) °C").monospacedDigit()
                    } else {
                        Text(weather.sources.contains(s) ? String(localized: "Lär sig…") : String(localized: "Ej tillgänglig"))
                    }
                } label: {
                    Label(s.displayName, systemImage: weather.sources.contains(s) ? "checkmark.circle.fill" : "circle")
                }
            }
        } header: { Text("Väderkällor") } footer: {
            Text("Prognoserna vägs ihop timme för timme. Källan som har stämt bäst mot SMHI:s mätningar nära er väger tyngst, och när källorna är oense blir appen mer försiktig.")
        }
    }
}

/// The preschool's own rules, entered from what the teachers say. Used as an expert prior (±0.75 °C)
/// on the garment's comfort limit, so the family's feedback can still adjust it.
private struct PreschoolRulesSection: View {
    @AppStorage(SettingsKey.preschoolLinedFrom) private var linedFrom: Double?
    private var formatter: ReasonFormatter { ReasonFormatter(language: AppSettings.language) }

    var body: some View {
        Section {
            Toggle("Förskolan har en egen regel", isOn: Binding(
                get: { linedFrom != nil },
                set: { linedFrom = $0 ? (linedFrom ?? 3) : nil }))
            if let value = linedFrom {
                Stepper(value: Binding(get: { value }, set: { linedFrom = $0 }), in: -3...10, step: 0.5) {
                    LabeledContent("Fodrat galon från", value: formatter.temp(value))
                }
            }
        } header: { Text("Förskolans regler") } footer: {
            Text("Skriv in vad pedagogerna säger. Regeln vägs ihop med svenska klädguider (+3 till +5 °C) och justeras sedan av er feedback. Den delas med den andra föräldern. Se Modellen för hur källorna vägs ihop.")
        }
        .onChange(of: linedFrom) {
            LearningService.invalidate()
            FamilySync.shared?.settingsChanged()
        }
    }
}

/// Every graded day, newest first: what the child wore, how it felt, what each of you said and how the model moved.
/// Swipe a grading to remove it (e.g. a mis-tap); the model refits without it.
private struct HistorySection: View {
    let child: ChildRecord
    let steps: [LearningStep]
    let formatter: ReasonFormatter
    @Environment(\.modelContext) private var context
    @Query(sort: \FeedbackRecord.createdAt) private var feedback: [FeedbackRecord]
    @Query private var dayRecords: [DayRecord]

    var body: some View {
        let mine = feedback.filter { $0.childID == child.id || $0.peersWore != nil }
        let days = Dictionary(grouping: mine, by: \.day).sorted { $0.key > $1.key }
        let rho = LearningService.fit(in: context).rawness.mean
        if days.isEmpty {
            Section("Historik") { Text("Ingen feedback ännu.").foregroundStyle(.secondary) }
        }
        ForEach(days, id: \.key) { day, reports in
            let exposure = dayRecords.first { $0.childID == child.id && $0.day == day }?.exposure
            let step = steps.last { Calendar.current.isDate($0.date, inSameDayAs: day) }
            Section {
                if let e = exposure {
                    LabeledContent {
                        Text("känns \(formatter.temp(e.coldestFeelsLike - rho * (e.rawness ?? 0)))")
                    } label: {
                        Label(formatter.name(e.outerwear), systemImage: Look.symbol(e.outerwear))
                    }
                }
                ForEach(reports, id: \.id) { f in
                    if let o = f.peersWore {
                        Label("De flesta andra: \(formatter.name(o).lowercased())", systemImage: "person.3.fill")
                            .foregroundStyle(.secondary)
                            .swipeActions {
                                Button(role: .destructive) { LearningService.removeFeedback(f, in: context) } label: {
                                    Label("Ta bort", systemImage: "trash")
                                }
                            }
                    } else if let r = f.report {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Look.emoji(r.answer))  \(formatter.name(r.answer)) · \(formatter.name(r.source))")
                            if let n = r.note { Text("”\(n)”").font(.caption).italic().foregroundStyle(.secondary) }
                        }
                        .swipeActions {
                            Button(role: .destructive) { LearningService.removeFeedback(f, in: context) } label: {
                                Label("Ta bort", systemImage: "trash")
                            }
                        }
                    }
                }
                if let step {
                    Text("Inlärt: \(formatter.temp(step.offsetBefore)) → \(formatter.temp(step.offsetAfter))  (± \(String(format: "%.1f", step.sdAfter)))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    if step.leakyRainGearSuspected {
                        Label("Blöt trots galonkläder flera gånger: kolla sömmar och att jackan går utanpå byxorna.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            } header: {
                Text(day.formatted(date: .complete, time: .omitted))
            } footer: {
                if day == days.first?.key { Text("Svep åt vänster på ett svar för att ta bort det.") }
            }
        }
    }
}

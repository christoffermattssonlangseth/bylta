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

    var body: some View {
        NavigationStack {
            Form {
                Section("Barn") {
                    ForEach(children) { c in
                        NavigationLink(c.name) { ChildEditView(child: c) }
                    }
                    .onDelete { idx in idx.map { children[$0] }.forEach(context.delete) }
                    Button("Lägg till barn", systemImage: "plus") {
                        context.insert(ChildRecord(name: String(localized: "Nytt barn"), ageYears: 4, sortOrder: children.count))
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
    @Environment(\.modelContext) private var context
    @Query private var feedback: [FeedbackRecord]
    private var formatter: ReasonFormatter { ReasonFormatter(language: AppSettings.language) }

    var body: some View {
        let _ = feedback.count
        let (profile, history) = LearningService.profile(for: child, in: context)
        Form {
            Section {
                TextField("Namn", text: $child.name)
                Stepper("Ålder: \(child.ageYears) år", value: $child.ageYears, in: 1...7)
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
                LabeledContent("Blir blöt i overall", value: "\(Int((profile.wetness.mean * 100).rounded())) % av dagarna")
            } header: { Text("Vad appen har lärt sig") } footer: {
                Text("Bayesiansk uppdatering: varje svar flyttar och smalnar av uppskattningen. Pedagogers svar väger tyngst, barnens lättast.")
            }
            Section("Historik") {
                if history.isEmpty { Text("Ingen feedback ännu.").foregroundStyle(.secondary) }
                ForEach(Array(history.reversed().enumerated()), id: \.offset) { _, step in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.date.formatted(date: .abbreviated, time: .omitted)).font(.subheadline.weight(.semibold))
                        Text(step.reports.map { "\(formatter.name($0.source)): \(formatter.name($0.answer))" }.joined(separator: " · "))
                            .font(.callout)
                        ForEach(step.reports.compactMap(\.note), id: \.self) { Text("”\($0)”").font(.caption).italic() }
                        Text("\(formatter.temp(step.offsetBefore)) → \(formatter.temp(step.offsetAfter))  (± \(String(format: "%.1f", step.sdAfter)))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        if step.leakyRainGearSuspected {
                            Label("Blöt trots galonkläder flera gånger: kolla sömmar och att jackan går utanpå byxorna.", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
            }
        }
        .navigationTitle(child.name)
    }
}

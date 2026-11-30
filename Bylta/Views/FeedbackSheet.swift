import SwiftUI
import SwiftData
import ByltaEngine

/// One-tap feedback from a parent, a teacher or the child. Every report is kept in a log,
/// and the child's learned offset is replayed from that log.
struct FeedbackSheet: View {
    let child: ChildRecord
    let day: Date
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var source: FeedbackSource = .parent
    @State private var note = ""
    @State private var saved: FeedbackAnswer?
    @Namespace private var ns

    private var formatter: ReasonFormatter { ReasonFormatter(language: AppSettings.language) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("Hur var dagen för \(child.name)?")
                        .font(.system(.title2, design: .rounded).weight(.bold))
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.headline).frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .glassCard(radius: 18, interactive: true)
                    .accessibilityLabel("Avbryt")
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Vem säger det?").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 0) {
                        ForEach(FeedbackSource.allCases, id: \.self) { s in
                            Button {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { source = s }
                            } label: {
                                Label(formatter.name(s), systemImage: icon(s))
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    .foregroundStyle(source == s ? .primary : .secondary)
                                    .background {
                                        if source == s { Capsule().fill(.white.opacity(0.18)).matchedGeometryEffect(id: "src", in: ns) }
                                    }
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(4)
                    .glassCard(radius: 26)
                    .sensoryFeedback(.selection, trigger: source)
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(FeedbackAnswer.allCases, id: \.self) { a in
                        Button { save(a) } label: {
                            VStack(spacing: 8) {
                                Text(emoji(a)).font(.system(size: 44))
                                    .scaleEffect(saved == a ? 1.3 : 1)
                                Text(formatter.name(a)).font(.callout.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 110)
                        }
                        .buttonStyle(.plain)
                        .glassCard(radius: 24, tint: tint(a), interactive: true)
                    }
                }
                .sensoryFeedback(.success, trigger: saved)

                TextField("Anteckning, t.ex. ”blöt om knäna efter sandlådan”", text: $note, axis: .vertical)
                    .lineLimit(1...3)
                    .padding(14)
                    .glassCard(radius: 18)
            }
            .padding(22)
        }
        .scrollIndicators(.hidden)
        .presentationBackground(.ultraThinMaterial)
    }

    private func icon(_ s: FeedbackSource) -> String {
        switch s { case .parent: "person.fill"; case .teacher: "graduationcap.fill"; case .child: "figure.child" }
    }

    private func emoji(_ a: FeedbackAnswer) -> String {
        switch a { case .tooCold: "🥶"; case .justRight: "😊"; case .tooWarm: "🥵"; case .gotWet: "💧" }
    }

    private func tint(_ a: FeedbackAnswer) -> Color {
        switch a { case .tooCold: .hex(0x60A5FA); case .justRight: .hex(0x34D399); case .tooWarm: .hex(0xFB923C); case .gotWet: .hex(0x22D3EE) }
    }

    private func save(_ a: FeedbackAnswer) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { saved = a }
        LearningService.addFeedback(child: child.id, day: day, source: source, answer: a,
                                    note: note.isEmpty ? nil : note, in: context)
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            dismiss()
        }
    }
}

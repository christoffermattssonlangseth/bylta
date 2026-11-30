import WidgetKit
import SwiftUI

struct SnapshotEntry: TimelineEntry {
    var date: Date
    var day: WidgetSnapshot.Day?
    var packLabel: String
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, day: WidgetSnapshot.placeholder.today, packLabel: "I väskan")
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let snap = WidgetSnapshot.load() ?? .placeholder
        completion(SnapshotEntry(date: .now, day: snap.day(at: .now) ?? WidgetSnapshot.placeholder.today, packLabel: snap.packLabel))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let snap = WidgetSnapshot.load()
        let now = Date.now
        // Flip to tomorrow at 16:00, and again at midnight.
        let cal = Calendar.current
        let flips = [cal.date(bySettingHour: 16, minute: 0, second: 0, of: now)!,
                     cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: now)!)].filter { $0 > now }
        let entries = ([now] + flips).map { SnapshotEntry(date: $0, day: snap?.day(at: $0), packLabel: snap?.packLabel ?? "I väskan") }
        completion(Timeline(entries: entries, policy: .after(cal.date(byAdding: .hour, value: 3, to: now)!)))
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ByltaToday", provider: SnapshotProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("Bylta")
        .description("Vad barnen ska ha på sig idag.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        Group {
            if let day = entry.day, !day.kids.isEmpty {
                switch family {
                case .systemSmall: SmallView(day: day)
                case .systemMedium: MediumView(day: day, packLabel: entry.packLabel)
                case .accessoryRectangular: RectangularView(day: day)
                case .accessoryCircular: CircularView(kid: day.kids[0])
                case .accessoryInline: Text(day.kids.map { "\($0.name): \($0.outerwear)" }.joined(separator: " · "))
                default: SmallView(day: day)
                }
            } else {
                VStack(spacing: 4) {
                    Image(systemName: "figure.and.child.holdinghands")
                    Text("Öppna Bylta").font(.caption)
                }
            }
        }
        .containerBackground(for: .widget) {
            if let mood = entry.day?.mood, mood.count >= 3 {
                LinearGradient(colors: mood.map(Color.widgetHex), startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                Color.widgetHex(0x111827)
            }
        }
    }
}

struct OuterwearTile: View {
    let kid: WidgetSnapshot.Kid
    var size: CGFloat = 30
    var body: some View {
        Image(systemName: kid.symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: kid.tint.map(Color.widgetHex), startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

private struct SmallView: View {
    let day: WidgetSnapshot.Day
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(day.title).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                Spacer()
                Image(systemName: day.symbol).font(.caption).foregroundStyle(.white.opacity(0.8))
            }
            ForEach(Array(day.kids.prefix(3).enumerated()), id: \.offset) { _, kid in
                HStack(spacing: 8) {
                    OuterwearTile(kid: kid, size: 28)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(kid.name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                        Text(kid.outerwear).font(.system(size: 12, weight: .bold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
            Spacer(minLength: 0)
            Text(day.summary).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
        }
        .foregroundStyle(.white)
    }
}

private struct MediumView: View {
    let day: WidgetSnapshot.Day
    let packLabel: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(day.title).font(.caption.weight(.semibold))
                Text(day.summary).font(.caption).foregroundStyle(.white.opacity(0.6))
                Spacer()
                Image(systemName: day.symbol).font(.caption)
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(day.kids.prefix(2).enumerated()), id: \.offset) { _, kid in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            OuterwearTile(kid: kid, size: 26)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(kid.name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                                Text(kid.outerwear).font(.system(size: 12, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                        Text(kid.items.prefix(3).joined(separator: " · ")).font(.system(size: 10)).lineLimit(2)
                            .foregroundStyle(.white.opacity(0.8))
                        if let change = kid.changeAtLunch {
                            Label(change, systemImage: "arrow.triangle.2.circlepath").font(.system(size: 9, weight: .semibold)).lineLimit(1)
                        } else if !kid.pack.isEmpty {
                            Text("\(packLabel): \(kid.pack.prefix(2).joined(separator: ", "))").font(.system(size: 9))
                                .foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .foregroundStyle(.white)
    }
}

private struct RectangularView: View {
    let day: WidgetSnapshot.Day
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(day.kids.prefix(3).enumerated()), id: \.offset) { _, kid in
                HStack(spacing: 4) {
                    Image(systemName: kid.symbol).font(.caption2).frame(width: 14)
                    Text(kid.name).font(.caption2.weight(.semibold))
                    Text(kid.outerwear).font(.caption2).lineLimit(1)
                }
            }
            if day.kids.count < 3 {
                Text(day.summary).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .widgetAccentable()
    }
}

private struct CircularView: View {
    let kid: WidgetSnapshot.Kid
    var body: some View {
        Gauge(value: kid.confidence) {
            Image(systemName: kid.symbol)
        } currentValueLabel: {
            Image(systemName: kid.symbol).font(.title3)
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetAccentable()
    }
}

#Preview(as: .systemMedium) {
    TodayWidget()
} timeline: {
    SnapshotEntry(date: .now, day: WidgetSnapshot.placeholder.today, packLabel: "I väskan")
}

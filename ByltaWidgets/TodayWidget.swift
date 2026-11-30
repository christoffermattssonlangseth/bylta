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

/// Big "feels" temperature with the day and weather symbol: the one number that matters at the door.
struct WeatherHeadline: View {
    let day: WidgetSnapshot.Day
    var size: CGFloat = 30
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: day.symbol).symbolRenderingMode(.hierarchical)
                Text(day.title)
            }
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
            Text(day.feels ?? "")
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .padding(.top, 2)
            Text(day.feelsLabel ?? "känns som").font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.5))
        }
    }
}

/// One child: outerwear tile, what to wear, and whose it is.
struct KidRow: View {
    let kid: WidgetSnapshot.Kid
    var tile: CGFloat = 26
    var showName = true
    var body: some View {
        HStack(spacing: 9) {
            OuterwearTile(kid: kid, size: tile)
            VStack(alignment: .leading, spacing: 0) {
                Text(kid.outerwear).font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.75)
                if showName {
                    Text(kid.name).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
            }
        }
    }
}

struct SmallView: View {
    let day: WidgetSnapshot.Day
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WeatherHeadline(day: day, size: 28)
            Spacer(minLength: 6)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(day.kids.prefix(2).enumerated()), id: \.offset) { _, kid in
                    KidRow(kid: kid, tile: 24, showName: day.kids.count > 1)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
    }
}

struct MediumView: View {
    let day: WidgetSnapshot.Day
    let packLabel: String
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                WeatherHeadline(day: day, size: 34)
                Spacer(minLength: 0)
                if let r = day.range {
                    Text(r).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(day.kids.prefix(2).enumerated()), id: \.offset) { _, kid in
                    VStack(alignment: .leading, spacing: 3) {
                        KidRow(kid: kid, tile: 30)
                        if let note = note(kid) {
                            Text(note).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1).padding(.leading, 39)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .foregroundStyle(.white)
    }

    /// At most one extra line per child: the lunch change, else what's in the bag.
    private func note(_ kid: WidgetSnapshot.Kid) -> String? {
        if let c = kid.changeAtLunch { return c }
        guard let first = kid.pack.first else { return nil }
        return "\(packLabel): \(first)"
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

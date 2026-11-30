import ActivityKit
import WidgetKit
import SwiftUI

/// Lock screen + Dynamic Island from wake-up until drop-off.
struct MorningLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MorningActivityAttributes.self) { context in
            LockScreenView(day: context.state.day, packLabel: context.attributes.packLabel)
                .activityBackgroundTint(Color.widgetHex(context.state.day.mood.first ?? 0x111827).opacity(0.9))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let kids = context.state.day.kids
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.day.title, systemImage: context.state.day.symbol).font(.caption.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.day.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(kids.prefix(2).enumerated()), id: \.offset) { _, kid in
                            HStack(alignment: .top, spacing: 8) {
                                OuterwearTile(kid: kid, size: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(kid.name).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(kid.outerwear).font(.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                                    Text(kid.items.prefix(2).joined(separator: " · ")).font(.caption2).lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } compactLeading: {
                HStack(spacing: 2) {
                    ForEach(Array(kids.prefix(2).enumerated()), id: \.offset) { Image(systemName: $0.element.symbol) }
                }
            } compactTrailing: {
                Text(kids.first.map { String($0.name.prefix(1)) + (kids.count > 1 ? "+" + String(kids[1].name.prefix(1)) : "") } ?? "")
                    .font(.caption2.weight(.semibold))
            } minimal: {
                Image(systemName: kids.first?.symbol ?? "tshirt.fill")
            }
        }
    }
}

private struct LockScreenView: View {
    let day: WidgetSnapshot.Day
    let packLabel: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(day.title, systemImage: day.symbol).font(.subheadline.weight(.semibold))
                Spacer()
                Text(day.summary).font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(day.kids.prefix(3).enumerated()), id: \.offset) { _, kid in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            OuterwearTile(kid: kid, size: 32)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(kid.name).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                                Text(kid.outerwear).font(.system(.footnote, design: .rounded).weight(.bold))
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                        Text(kid.items.prefix(3).joined(separator: " · ")).font(.caption2).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                        if let change = kid.changeAtLunch {
                            Label(change, systemImage: "arrow.triangle.2.circlepath").font(.caption2.weight(.semibold)).lineLimit(1)
                        } else if !kid.pack.isEmpty {
                            Text("\(packLabel): \(kid.pack.prefix(2).joined(separator: ", "))").font(.caption2)
                                .foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(16)
    }
}

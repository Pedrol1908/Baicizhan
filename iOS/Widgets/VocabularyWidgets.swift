import WidgetKit
import SwiftUI
import ActivityKit

@main
struct VocabularyWidgets: WidgetBundle {
    var body: some Widget {
        WordOfDayWidget()
        RoundProgressActivity()
    }
}

private struct DailyEntry: TimelineEntry {
    var date: Date
    var snapshot: StudySnapshot
}

private struct WordProvider: TimelineProvider {
    func placeholder(in context: Context) -> DailyEntry {
        DailyEntry(date: .now, snapshot: StudySnapshot.daily(at: .now))
    }
    func getSnapshot(in context: Context, completion: @escaping (DailyEntry) -> Void) {
        completion(DailyEntry(date: .now, snapshot: StudySnapshot.load(at: .now)))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DailyEntry>) -> Void) {
        let now = Date()
        let data = StudySnapshot.load(at: now)
        let today = DailyEntry(date: now, snapshot: data)
        let next = DailyEntry(date: data.expires, snapshot: StudySnapshot.daily(at: data.expires))
        completion(Timeline(entries: [today, next], policy: .after(data.expires)))
    }
}

private struct DailyWord: View {
    let data: StudySnapshot
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 7 : 0) {
            if family == .systemSmall {
                Label("每日单词", systemImage: "book").foregroundStyle(.secondary).font(.caption)
                Spacer()
            }
            Text(data.word).font(family == .systemSmall ? .title2.bold() : .headline)
                .lineLimit(1).minimumScaleFactor(0.65).widgetAccentable()
            Text(data.meaning).font(.caption).lineLimit(family == .systemSmall ? 2 : 1)
            if family == .systemSmall { Spacer() }
            if let new = data.learning, let review = data.review {
                Text("\(data.guest ? "本机" : "剩余") · 学 \(new) 组  复 \(review) 组")
                    .font(.caption2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
            } else {
                Text("打开应用查看计划").font(.caption2).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.fill.tertiary, for: .widget)
    }
}

private struct WordOfDayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StudySnapshot.kind, provider: WordProvider()) { entry in
            DailyWord(data: entry.snapshot)
        }
        .configurationDisplayName("每日单词与计划")
        .description("显示今日单词和应用上次更新时的剩余组数。")
        .supportedFamilies([.accessoryRectangular, .systemSmall])
    }
}

private struct RoundProgressActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PracticeAttributes.self) { context in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(context.attributes.title, systemImage: "book.fill").bold()
                    Spacer()
                    Text(context.isStale ? "打开应用继续" : "本组 \(context.state.done) / \(context.state.total)").monospacedDigit()
                }
                ProgressView(value: context.state.fraction).tint(.mint)
            }.padding(18)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.title, systemImage: "book.fill").foregroundStyle(.mint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.done) / \(context.state.total)").monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(context.isStale ? "打开应用继续" : "本组进度").font(.caption)
                        ProgressView(value: context.state.fraction).tint(.mint)
                    }
                }
            } compactLeading: {
                Image(systemName: "book.fill").foregroundStyle(.mint)
            } compactTrailing: {
                Text("\(context.state.done)/\(context.state.total)").font(.caption2.monospacedDigit())
            } minimal: {
                ProgressView(value: context.state.fraction).progressViewStyle(.circular).tint(.mint)
            }
        }
    }
}

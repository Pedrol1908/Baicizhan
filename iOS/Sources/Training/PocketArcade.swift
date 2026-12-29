import SwiftUI

/// Both presentations share the same article recommendations, current book and journal.
struct PocketArcade: View {
    let store: StudyStore
    let account: AccountSession

    var body: some View {
        TrainingHome(store: store, account: account, arcade: true)
    }
}

enum ArcadeActivity: Hashable {
    case weak, duel, history, article(String), allArticles
    case listening, exam, dictation, syntax, confusion, translation, writing, speaking
    case context, contexts, targeted, phrases, sounds, network, sprint, dailyTranslation
    case alternatives, localListening
}

private enum ArcadeShelf: String, Hashable {
    case reader = "外刊精读"
    case audio = "听力磁带"
    case exam = "真题与备考"
    case drill = "词汇与表达"
}

struct ArcadeDirectory<Destination: View>: View {
    let day: Int
    let stories: [StudyReading]
    let profile: ReadingProfile
    let records: TrainingRecords
    let loading: Bool
    let incomplete: Bool
    let destination: (ArcadeActivity) -> Destination
    @State private var shelf: ArcadeShelf?
    @State private var activity: ArcadeActivity?

    private var rows: [PocketRow] {
        [
            PocketRow("今日薄弱词挑战", "bolt.fill", id: "training.weeklyWeak") { activity = .weak },
            PocketRow("双人接力", "person.2.fill", detail: "同机轮流", id: "training.duel") { activity = .duel },
            PocketRow("外刊精读", "book.fill", detail: "今日 \(stories.count) 篇", id: "training.reader") { shelf = .reader },
            PocketRow("听力磁带", "headphones", detail: "A–B 循环", id: "training.audioShelf") { shelf = .audio },
            PocketRow("真题与备考", "timer", detail: "限时 35 分", id: "training.examShelf") { shelf = .exam },
            PocketRow("词汇与表达", "square.stack.3d.up.fill", id: "training.practiceShelf") { shelf = .drill },
            PocketRow("训练记录", "chart.bar.fill", detail: "近 7 天", id: "training.history") { activity = .history }
        ]
    }

    var body: some View {
        let today = records.days[day] ?? TrainingRecords.Daily()
        PocketMenu(title: "英语训练", subtitle: today.attempts > 0 ? "今日答对 \(today.correct)/\(today.attempts)" : "本机训练", rows: rows)
            .navigationDestination(item: $activity) { target in
                destination(target).arcadeSurface()
            }
            .navigationDestination(item: $shelf) { room in
                ArcadeShelfMenu(shelf: room, stories: stories, profile: profile, records: records,
                                loading: loading, incomplete: incomplete, destination: destination)
                    .navigationBarTitleDisplayMode(.inline)
            }
    }
}

private struct ArcadeShelfMenu<Destination: View>: View {
    let shelf: ArcadeShelf
    let stories: [StudyReading]
    let profile: ReadingProfile
    let records: TrainingRecords
    let loading: Bool
    let incomplete: Bool
    let destination: (ArcadeActivity) -> Destination
    @Environment(\.pocketInk) private var ink
    @Environment(\.colorScheme) private var scheme
    @State private var activity: ArcadeActivity?

    private func entry(_ id: String, _ title: String, _ image: String, _ detail: String,
                       _ target: ArcadeActivity) -> PocketRow {
        PocketRow(title, image, detail: detail, id: "training." + id) { activity = target }
    }

    private var rows: [PocketRow] {
        switch shelf {
        case .reader:
            let daily = stories.map { story -> PocketRow in
                let percent = profile.coverage(story).percent
                let label = profile.statuses.isEmpty ? "待核对" : "覆盖 \(percent)%"
                let image = records.finished[story.id] == nil ? "doc.text" : "checkmark.circle.fill"
                return entry("article." + story.id, story.name, image, label, .article(story.id))
            }
            return daily + [
                entry("allArticles", "精读文库", "books.vertical", "全部文章", .allArticles),
                entry("syntax", "长难句拆解", "text.alignleft", "每日三句", .syntax)
            ]
        case .audio:
            return [
                entry("listening", "四六级听力", "hifispeaker.fill", "真题音轨", .listening),
                entry("localListening", "本机逐句精听", "captions.bubble", "导入音频", .localListening),
                entry("dictation", "单词与整句听写", "ear", "听音输入", .dictation),
                entry("sounds", "近音词辨析", "waveform", "听音选词", .sounds),
                entry("speaking", "跟读评分", "mic.fill", "发音与重音", .speaking)
            ]
        case .exam:
            return [
                entry("exam", "真题阅读", "timer", "35 分钟 · 30 题", .exam),
                entry("sprint", "四六级冲刺", "flag.checkered", "30 天计划", .sprint),
                entry("translation", "四六级翻译", "character.book.closed", "汉译英", .translation),
                entry("dailyTranslation", "每日翻译", "text.bubble", "每日一句", .dailyTranslation),
                entry("writing", "作文素材库", "bookmark.fill", "按主题", .writing),
                entry("alternatives", "写作替换词", "pencil", "表达升级", .alternatives)
            ]
        case .drill:
            return [
                entry("confusion", "智能易混词本", "arrow.left.arrow.right", "\(records.pairs.count) 对", .confusion),
                entry("context", "熟词僻义", "text.magnifyingglass", "隐藏关", .context),
                entry("contexts", "多语境记忆", "rectangle.on.rectangle", "一词两用", .contexts),
                entry("targeted", "专项强化", "scope", "犹豫与听辨", .targeted),
                entry("phrases", "高频搭配", "text.word.spacing", "10 题", .phrases),
                entry("network", "词根技能树", "point.3.connected.trianglepath.dotted", "派生词", .network)
            ]
        }
    }

    private var caption: String {
        switch shelf {
        case .reader:
            if loading { return "正在核对词书覆盖率…" }
            if incomplete { return "仅按已核对词条估算覆盖率" }
            return profile.verified ? "按已匹配的账号已学词估算" : "按本机记录估算，未核对时不显示比例"
        case .audio: return "左右微调进度，上下设置 A、B 点"
        case .exam: return "选一套真题，进入限时模拟或单项练习"
        case .drill: return "独立训练不改变账号计划"
        }
    }

    var body: some View {
        PocketMenu(title: "", rows: rows) {
            HStack(spacing: 12) {
                ArcadeSprite(icon: shelf == .audio ? .tape : shelf == .reader ? .book : shelf == .exam ? .clock : .blocks)
                    .fill(ink, style: FillStyle(antialiased: false))
                    .frame(width: 48, height: 30).accessibilityHidden(true)
                Text(caption).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(8)
        }
        .navigationTitle(shelf.rawValue)
        .background(PocketLCD(palette: PocketPalette(dark: scheme == .dark)))
        .navigationDestination(item: $activity) { target in
            destination(target).arcadeSurface()
        }
    }
}

private extension View {
    func arcadeSurface() -> some View {
        modifier(ArcadeSurface())
    }
}

private struct ArcadeSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.pocketInk) private var ink

    func body(content: Content) -> some View {
        content.navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .tint(ink)
            .background(PocketLCD(palette: PocketPalette(dark: scheme == .dark)))
            .modifier(PocketNavigationFinish())
    }
}

/// 16 × 10 sprites with no image loads or animated effects.
struct ArcadeSprite: Shape {
    enum Icon { case tape, book, clock, blocks, trophy }
    let icon: Icon

    private var rows: [UInt16] {
        switch icon {
        case .tape: [0x7ffe,0x8001,0xbffd,0xa005,0xa425,0xa005,0xbffd,0x87e1,0x8c31,0x7ffe]
        case .book: [0x780e,0x87f1,0x8181,0xbdad,0x8181,0xbdad,0x8181,0x8181,0x7e7e,0x0180]
        case .clock: [0x03c0,0x0180,0x07e0,0x0990,0x1188,0x11c8,0x1068,0x0810,0x07e0,0x0000]
        case .blocks: [0x07e0,0x0420,0x05a0,0x0420,0x07e0,0x7e7e,0x4242,0x5a5a,0x4242,0x7e7e]
        case .trophy: [0x1ff8,0x7ffe,0x599a,0x5bda,0x399c,0x0ff0,0x07e0,0x0180,0x03c0,0x0ff0]
        }
    }

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width / 16, rect.height / 10)
        var path = Path()
        for (y, bits) in rows.enumerated() {
            for x in 0..<16 where bits & (1 << (15 - x)) != 0 {
                path.addRect(CGRect(x: rect.midX + CGFloat(x - 8) * unit,
                                    y: rect.midY + CGFloat(y - 5) * unit, width: unit, height: unit))
            }
        }
        return path
    }
}

/// Only install handheld inputs inside the full console. A user can independently
/// enable the existing answer pad while keeping standard iOS training screens.
extension View {
    func arcadeControls(expanded: Bool = false, _ action: @escaping (PocketKey) -> Void) -> some View {
        modifier(ArcadeControls(expanded: expanded, action: action))
    }
}

private struct ArcadeControls: ViewModifier {
    let expanded: Bool
    let action: (PocketKey) -> Void
    @Environment(\.pocketFull) private var enabled
    func body(content: Content) -> some View {
        if !enabled {
            content
        } else if expanded {
            content.arcadeSurface().pocketInput(action).pocketExpanded()
        } else {
            content.arcadeSurface().pocketInput(action)
        }
    }
}

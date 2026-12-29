import SwiftUI

/// Derive the next action from a confirmed plan. A local self-test never
/// offers account sync and a pending account group cannot start another one.
enum PocketResultStep: Equatable {
    case next(StudyMode), refresh, retry, home

    static func make(_ receipt: StudyReceipt, next: StudyMode?, signedIn: Bool, current: Bool) -> Self {
        if receipt.topics == nil { return next.map(Self.next) ?? .home }
        guard signedIn, receipt.nativeRound != nil else { return .home }
        guard receipt.synced == true else { return .retry }
        guard current else { return .refresh }
        return next.map(Self.next) ?? .home
    }

    func label(for mode: StudyMode) -> String {
        switch self {
        case .next(let target): target == mode ? "继续下一组" : "进入今日复习"
        case .refresh: "重新读取今日计划"
        case .retry: "重试同步"
        case .home: "返回今天"
        }
    }

    var identifier: String {
        switch self {
        case .next: "practice.result.next"
        case .refresh: "pocket.result.refresh"
        case .retry: "pocket.result.retry"
        case .home: "pocket.result.home"
        }
    }
}

private struct PocketStar: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let grid = [0x010, 0x010, 0x038, 0x1ff, 0x0fe, 0x07c, 0x07c, 0x06c, 0x0c6]
        let unit = min(rect.width, rect.height) / 9
        for (y, row) in grid.enumerated() {
            for x in 0..<9 where row & (1 << x) != 0 {
                path.addRect(CGRect(x: rect.minX + CGFloat(x) * unit,
                                    y: rect.minY + CGFloat(y) * unit, width: unit, height: unit))
            }
        }
        return path
    }
}

struct PocketSettlement: View {
    let receipt: StudyReceipt
    let store: StudyStore
    let book: AccountBook?
    let action: PocketResultStep
    let loading: Bool
    let submitting: Bool
    let accountBusy: Bool
    let failure: String?
    let animated: Bool
    let settings: () -> Void
    let run: (PocketResultStep) -> Void
    @Environment(\.studyFonts) private var fonts
    @State private var details = false
    @State private var selected = 0
    @State private var lit = false
    @State private var opened = ProcessInfo.processInfo.systemUptime

    private var primaryTitle: String {
        if loading { return "正在准备下一组" }
        if submitting { return "正在同步" }
        return action.label(for: receipt.mode)
    }

    private var primarySymbol: String {
        if loading { return "hourglass" }
        if submitting { return "icloud.and.arrow.up" }
        switch action {
        case .next: return "play.fill"
        case .refresh, .retry: return "arrow.clockwise"
        case .home: return "house"
        }
    }

    private var disabled: Bool {
        loading || submitting || (receipt.topics != nil && accountBusy && action != .home)
    }

    private var count: Int { action == .home ? 2 : 3 }
    private var index: Int { min(selected, count - 1) }
    private var selectedTitle: String { index == 0 ? primaryTitle : (index == 1 ? "本组详情" : "休息一下") }

    private func narrator(_ first: VocabularyWord?) -> (() -> Void)? {
        guard let first, store.state.allowsReplay else { return nil }
        return { WordSpeech.shared.sayWord(first) }
    }

    var body: some View {
        let cards = ReceiptCards(receipt: receipt, state: store.state)
        let first = cards.missed.first ?? cards.words.first
        let best = receipt.maxCombo ?? PocketRewards(receipts: [receipt], insights: store.training.insights).bestCombo
        PocketSessionFrame(enabled: !details && !loading, speechTitle: "朗读本组首个错词或单词",
                           speak: narrator(first), confirmTitle: selectedTitle, choose: move, confirm: {
            // The last confirm that settled this group must never start the next.
            guard ProcessInfo.processInfo.systemUptime - opened > 0.26 else { return }
            activate(index)
        }, settings: settings, back: close) { palette in
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Button(action: close) {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }.accessibilityLabel("返回今天").buttonStyle(.plain)
                    Text("\(receipt.mode.title)完成")
                        .font(fonts.chinese(18, .headline))
                    Spacer()
                    Text("+\(PocketRewards.xp(receipt)) XP").font(.subheadline.bold().monospacedDigit())
                        .padding(.trailing, 14).accessibilityIdentifier("pocket.result.xp")
                }
                Divider()
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 7) {
                            summary(best: best, palette: palette)
                            syncStatus
                            PocketSessionRow(palette: palette, active: index == 0, label: primaryTitle,
                                             symbol: primarySymbol, identifier: action.identifier) { activate(0) }
                                .disabled(disabled).opacity(disabled ? 0.6 : 1).id(0)
                            PocketSessionRow(palette: palette, active: index == 1, label: "本组详情",
                                             symbol: "list.bullet", identifier: "pocket.result.details") { activate(1) }
                                .accessibilityHint(cards.missed.isEmpty ? "查看表现与词表" : "查看表现与词表，回看错词")
                                .id(1)
                            if count == 3 {
                                PocketSessionRow(palette: palette, active: index == 2, label: "休息一下",
                                                 symbol: "house", identifier: "pocket.result.home") { activate(2) }.id(2)
                            }
                        }
                        .padding(11)
                    }
                    .defaultScrollAnchor(.center, for: .alignment)
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: index) { _, value in scroll.scrollTo(value) }
                }
            }
        }
        .onAppear {
            if animated { withAnimation(.easeOut(duration: 0.5)) { lit = true } }
            else { lit = true }
        }
        .sheet(isPresented: $details) {
            PocketPanel {
                ScrollView {
                    VStack(spacing: 14) {
                        if !cards.missed.isEmpty {
                            RecallButton(title: "回看错词", words: cards.missed, pronunciation: store.state.allowsReplay)
                        }
                        ReportCard(receipt: receipt, store: store, cards: cards)
                        ForEach(cards.words) { word in
                            LabeledContent {
                                Text(word.studyMeaning).font(fonts.chinese(17, .body, relativeTo: .body))
                            } label: {
                                HStack {
                                    if cards.missedIDs.contains(word.id) { Image(systemName: "arrow.counterclockwise.circle") }
                                    Text(word.text).font(fonts.english(17, .body, relativeTo: .body))
                                }.accessibilityLabel(cards.missedIDs.contains(word.id) ? "答错过，\(word.text)" : word.text)
                            }
                            Divider()
                        }
                    }.padding(14)
                }
                .navigationTitle("本组表现与词表")
                .pocketInput { if $0 == .back { details = false } }
            }
        }
    }

    private func summary(best: Int, palette: PocketPalette) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { number in
                    PocketStar().fill(palette.green)
                        .frame(width: number == 1 ? 36 : 27, height: number == 1 ? 36 : 27)
                        .scaleEffect(lit || !animated ? 1 : 0.5)
                        .offset(y: lit || !animated ? (number == 1 ? -4 : 3) : 12)
                }
            }.padding(.top, 6).accessibilityHidden(true)
            HStack(spacing: 2) {
                stat("单词", "\(receipt.wordCount)")
                stat("答对", "\(receipt.correctAnswers)/\(receipt.attempts)")
                stat("错词", "\(receipt.missedWords)")
                stat("最高连击", "×\(best)")
            }
            if let book {
                HStack {
                    if let learning = book.learning {
                        Text("新学 \(learning.done)/\(learning.total) 组")
                    }
                    if let review = book.review {
                        Text("复习 \(review.done)/\(review.total) 组")
                    }
                }.font(.caption.bold()).monospacedDigit()
            }
        }
        .padding(.bottom, 6)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.headline.monospacedDigit()).minimumScaleFactor(0.60).lineLimit(1)
            Text(title).font(fonts.chinese(12, .caption)).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity)
    }

    private var syncStatus: some View {
        Group {
            if receipt.topics == nil { Label("已存本机", systemImage: "iphone") }
            else if receipt.synced == true { Label("已同步至百词斩", systemImage: "checkmark.icloud") }
            else if receipt.nativeRound == nil { Text("旧版记录已存本机") }
            else if submitting { Label("已存本机", systemImage: "iphone") }
            else { Text(failure ?? "已存本机，等待同步") }
        }.font(fonts.chinese(13, .footnote)).fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 4)
    }

    private func move(_ direction: PocketDirection) {
        let delta = direction == .up || direction == .left ? -1 : 1
        selected = PocketSelection.step(index, by: delta, count: count)
        PocketFX.play(.move)
    }

    private func activate(_ option: Int) {
        guard !details, !loading, option != 0 || !disabled else { return }
        PocketFX.play(.confirm)
        if option == 0 { run(action) }
        else if option == 1 { WordSpeech.shared.stop(); details = true }
        else { close() }
    }

    private func close() {
        if !loading { run(.home) }
    }
}

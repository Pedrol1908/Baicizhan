import SwiftUI

struct PocketShelf: View {
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void
    private enum Destination: Hashable { case cartridges, local, catalog, focus }
    private enum Panel: Int, Identifiable {
        case search, quick
        var id: Int { rawValue }
    }
    @State private var destination: Destination?
    @State private var panel: Panel?
    @Environment(\.practicePresented) private var inPractice

    private var entries: [PocketRow] {
        let count = account.catalogRead && !account.catalogUnavailable ? "\(account.officialBooks.count) 本" : ""
        var list = [PocketRow(account.signedIn ? "词书卡带" : "本机词表", "books.vertical.fill",
                              detail: account.signedIn ? count : "搜索与导入",
                              id: "pocket.books") {
            destination = account.signedIn ? .cartridges : .local
        }]
        if account.signedIn {
            list.append(PocketRow("搜索与导入", "square.and.arrow.down", id: "pocket.library.more") {
                destination = .catalog
            })
        }
        list.append(PocketRow("快速查词", "magnifyingglass", id: "pocket.lookup") { panel = .search })
        list.append(PocketRow("重点词本与助记", "star.fill", id: "library.focus") { destination = .focus })
        list.append(PocketRow("刷词模式", "bolt.fill", id: "tools.quick") { panel = .quick })
        list.append(PocketRow("拼写练习", "keyboard", id: "practice.start.spelling") {
            guard !inPractice, panel == nil, destination == nil else { return }
            guard !store.state.words.isEmpty else {
                store.alert = "请先在「搜索与导入」中添加本机单词。"
                return
            }
            if let id = store.begin(.spelling) { openRound(id) }
        })
        return list
    }

    var body: some View {
        Group {
            if !inPractice {
                PocketMenu(title: "词库", subtitle: account.signedIn ? "账号书架" : "本机 \(store.state.words.count) 词",
                           rows: entries)
            }
        }
        .navigationDestination(item: $destination) { target in
            switch target {
            case .cartridges: PocketCartridges(account: account)
            case .local: LibraryView(store: store, account: account, pocketScope: .local)
            case .catalog: LibraryView(store: store, account: account, pocketScope: .catalog)
            case .focus: FocusLibrary(store: store).pocketExpanded()
            }
        }
        .sheet(item: $panel) { target in
            switch target {
            case .search: LookupSheet(store: store)
            case .quick: QuickStudySheet(store: store, account: account)
            }
        }
    }
}

struct PocketBookMeter: Equatable {
    let total: Int?
    let learned: Int?
    var percent: Int? {
        guard let total, let learned, total > 0, learned >= 0, learned <= total else { return nil }
        return Int((Double(learned) / Double(total) * 100).rounded(.down))
    }
    var complete: Bool { percent == 100 }
    var text: String {
        if let total, let learned, let percent { return "已学 \(learned) / \(total) 词 · \(percent)%" }
        if let total { return "共 \(total) 词 · 进度待更新" }
        if let learned { return "已学 \(learned) 词 · 总数待更新" }
        return "等待账号同步"
    }
}

private struct PocketCartridge: View {
    let book: OfficialBook
    let entry: AccountBookProgress?
    @Environment(\.pocketInk) private var ink
    @Environment(\.studyFonts) private var fonts

    private var category: (String, String) {
        let title = book.name.uppercased()
        if title.contains("四级") || title.contains("CET4") { return ("CET·4", "sailboat.fill") }
        if title.contains("六级") || title.contains("CET6") { return ("CET·6", "mountain.2.fill") }
        if title.contains("考研") { return ("POSTGRAD", "graduationcap.fill") }
        return ("BOOK \(book.id)", "books.vertical.fill")
    }

    var body: some View {
        let meter = PocketBookMeter(total: book.totalWords, learned: entry?.learned)
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: category.1).font(.title3)
                Text(category.0).font(.caption.monospaced().bold())
                Spacer()
                if meter.complete {
                    Image(systemName: "medal.fill").foregroundStyle(ink)
                        .accessibilityLabel("词书已完成")
                }
                ForEach(0..<4, id: \.self) { _ in
                    Rectangle().fill(ink.opacity(0.5)).frame(width: 3, height: 13)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(book.name)
                    .font(fonts.chinese(19, .headline, relativeTo: .headline)).lineLimit(2).minimumScaleFactor(0.72)
                Text(meter.text).font(.caption.monospacedDigit())
                if let percent = meter.percent {
                    ProgressView(value: Double(percent), total: 100).tint(ink)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
            HStack(spacing: 5) {
                ForEach(0..<13, id: \.self) { _ in
                    Rectangle().fill(ink.opacity(0.52)).frame(width: 4, height: 7)
                }
            }
        }
        .padding(.horizontal, 15).padding(.top, 10).padding(.bottom, 3)
        .foregroundStyle(ink)
        .background(ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(ink, lineWidth: 2))
    }
}

private struct PocketCartridges: View {
    let account: AccountSession
    @State private var selected: Int32?
    @State private var details: Int32?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.pocketInk) private var ink
    @Environment(\.pocketLCD) private var lcd

    private func move(_ step: Int, index: Int, list: [OfficialBook]) {
        guard list.count > 1 else { return }
        let next = PocketSelection.step(index, by: step, count: list.count)
        selected = list[next].id
        PocketFX.play(.move)
    }

    private func open(_ book: OfficialBook?) {
        guard details == nil else { return }
        PocketFX.play(.confirm)
        if let book { details = book.id }
        else { Task { await account.refreshBooks() } }
    }

    var body: some View {
        let list = OfficialBook.search(account.officialBooks, query: "", current: account.plan?.bookId,
                                       shelf: account.bookProgress)
        let index = list.firstIndex { $0.id == selected } ?? 0
        let card = list.indices.contains(index) ? list[index] : nil
        ScrollView {
            VStack(spacing: 12) {
                if let card {
                    HStack {
                        Button { move(-1, index: index, list: list) } label: {
                            Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(.rect)
                        }.accessibilityLabel("上一本")
                        Spacer()
                        Text("\(index + 1) / \(list.count)").font(.subheadline.monospacedDigit().bold())
                        Spacer()
                        Button { move(1, index: index, list: list) } label: {
                            Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(.rect)
                        }.accessibilityLabel("下一本")
                    }.disabled(list.count < 2)
                    PocketCartridge(book: card, entry: account.bookProgress?.first { $0.id == card.id })
                        .id(card.id)
                        .transition(.opacity)
                        .animation(reduce ? nil : .easeOut(duration: 0.12), value: card.id)
                    Button { open(card) } label: {
                        Label("查看词书详情", systemImage: "book")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(lcd)
                            .background(ink, in: RoundedRectangle(cornerRadius: 6))
                    }.accessibilityIdentifier("pocket.cartridge.0")
                    if list.count > 1 {
                        Text("左右浏览 · 确认查看详情").font(.footnote)
                    }
                } else if !account.catalogRead && !account.catalogUnavailable {
                    ProgressView("正在读取词书…")
                } else {
                    Text(account.catalogUnavailable ? "未能读取账号词书" : "书架暂无词书")
                }
                if card == nil || account.progressUnavailable {
                    Button("刷新词书与进度", systemImage: "arrow.clockwise") {
                        Task { await account.refreshBooks() }
                    }
                    .frame(minHeight: 44).accessibilityIdentifier("pocket.books.refresh")
                }
            }.padding(12).foregroundStyle(ink).buttonStyle(.plain)
        }
        .background(lcd)
        .navigationTitle("词书卡带").navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $details) { id in
            if let book = account.officialBooks.first(where: { $0.id == id }) {
                OfficialBookDetail(book: book, account: account)
                    .scrollContentBackground(.hidden).background(lcd).pocketExpanded()
            } else {
                ContentUnavailableView("词书已变更", systemImage: "books.vertical")
            }
        }
        .task { if !account.catalogRead && !account.catalogUnavailable { await account.refreshBooks() } }
        .refreshable { await account.refreshBooks() }
        .pocketInput { key in
            switch key {
            case .left, .up: move(-1, index: index, list: list)
            case .right, .down: move(1, index: index, list: list)
            case .confirm: open(card)
            case .speak: WordSpeech.shared.say(card?.name ?? "刷新词书与进度", language: "zh-CN")
            case .back: dismiss()
            case .settings: settings()
            }
        }
    }
}

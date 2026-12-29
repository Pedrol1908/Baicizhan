import SwiftUI

struct PocketShelf: View {
    let store: StudyStore
    let account: AccountSession
    private enum Destination: Hashable { case cartridges, focus, confusion }
    private enum Panel: Int, Identifiable {
        case library, search, login
        var id: Int { rawValue }
    }
    @State private var destination: Destination?
    @State private var panel: Panel?
    @Environment(\.practicePresented) private var inPractice

    private var entries: [PocketRow] {
        var list = [
            PocketRow("词书卡带", "rectangle.stack.fill", detail: account.signedIn ? "\(account.officialBooks.count) 本" : "本机",
                      id: "pocket.books") { destination = .cartridges },
            PocketRow("快速查词", "magnifyingglass", id: "pocket.lookup") { panel = .search },
            PocketRow("重点词本与助记", "star.fill", id: "library.focus") { destination = .focus },
            PocketRow("易混词本", "arrow.left.arrow.right", id: "pocket.confusions") { destination = .confusion },
            PocketRow("词书搜索与导入", "square.and.arrow.down", id: "pocket.library.more") { panel = .library }
        ]
        if account.signedIn {
            list.append(PocketRow("刷新词书与进度", "arrow.clockwise", id: "pocket.books.refresh") {
                Task { await account.refreshBooks() }
            })
        } else { list.append(PocketRow("登录获取官方词书", "person.crop.circle") { panel = .login }) }
        return list
    }

    var body: some View {
        Group {
            if !inPractice {
                PocketMenu(title: "词库", subtitle: account.signedIn ? "账号书架" : "本机词库", rows: entries) {
                    PocketCartridge(book: account.officialBooks.first { $0.id == account.plan?.bookId },
                                    entry: account.bookProgress?.first { $0.id == account.plan?.bookId },
                                    name: account.signedIn ? (account.plan?.book?.title ?? "在线词书") : "本机词库",
                                    fallback: account.signedIn ? nil : store.state.words.count)
                        .padding(.vertical, 4)
                }
            }
        }
        .navigationDestination(item: $destination) { target in
            switch target {
            case .cartridges: PocketCartridges(store: store, account: account)
            case .focus: FocusLibrary(store: store).pocketExpanded()
            case .confusion: ConfusionView(journal: store.training).pocketExpanded()
            }
        }
        .sheet(item: $panel) { target in
            switch target {
            case .library: LibraryView(store: store, account: account).presentationDragIndicator(.visible)
            case .search: LookupSheet(store: store)
            case .login: AccountLoginView(account: account)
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
    let book: OfficialBook?
    let entry: AccountBookProgress?
    let name: String
    var fallback: Int?
    @Environment(\.pocketInk) private var ink
    @Environment(\.studyFonts) private var fonts

    private var category: (String, String) {
        let title = (book?.name ?? name).uppercased()
        if title.contains("四级") || title.contains("CET4") { return ("CET·4", "sailboat.fill") }
        if title.contains("六级") || title.contains("CET6") { return ("CET·6", "mountain.2.fill") }
        if title.contains("考研") { return ("POSTGRAD", "graduationcap.fill") }
        return (book.map { "BOOK \($0.id)" } ?? "POCKET", "books.vertical.fill")
    }

    var body: some View {
        let meter = PocketBookMeter(total: book?.totalWords, learned: entry?.learned)
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: category.1).font(.title3)
                Text(category.0).font(.caption.monospaced().bold())
                Spacer()
                if meter.complete {
                    Image(systemName: "medal.fill").foregroundStyle(Color.orange)
                        .accessibilityLabel("词书已完成")
                }
                ForEach(0..<4, id: \.self) { _ in
                    Rectangle().fill(ink.opacity(0.5)).frame(width: 3, height: 13)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(book?.name ?? name)
                    .font(fonts.chinese(19, .headline, relativeTo: .headline)).lineLimit(2).minimumScaleFactor(0.72)
                Text(fallback.map { "共 \($0) 词 · 本机" } ?? meter.text).font(.caption.monospacedDigit())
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
    let store: StudyStore
    let account: AccountSession
    @State private var selected: Int32?
    @State private var actionIndex = 0
    @State private var details: Int32?
    @State private var library = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.pocketInk) private var ink

    private var books: [OfficialBook] {
        OfficialBook.search(account.officialBooks, query: "", current: account.plan?.bookId, shelf: account.bookProgress)
    }
    private func move(_ step: Int, index: Int, list: [OfficialBook]) {
        guard !list.isEmpty else { return }
        let next = PocketSelection.step(index, by: step, count: list.count)
        selected = list[next].id
        PocketFX.play(.move)
    }

    var body: some View {
        let list = books
        let index = list.firstIndex { $0.id == selected } ?? 0
        let card = list.indices.contains(index) ? list[index] : nil
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    Button { move(-1, index: index, list: list) } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(.rect)
                    }.accessibilityLabel("上一本")
                    Spacer()
                    Text(card == nil ? "本机" : "\(index + 1) / \(list.count)")
                        .font(.subheadline.monospacedDigit().bold())
                    Spacer()
                    Button { move(1, index: index, list: list) } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(.rect)
                    }.accessibilityLabel("下一本")
                }.disabled(list.count < 2)
                PocketCartridge(book: card, entry: account.bookProgress?.first { $0.id == card?.id },
                                name: "本机词库", fallback: card == nil ? store.state.words.count : nil)
                    .id(card?.id)
                    .transition(.asymmetric(insertion: .offset(y: -10).combined(with: .opacity), removal: .opacity))
                    .animation(reduce ? nil : .easeOut(duration: 0.14), value: card?.id)
                if account.signedIn && list.isEmpty {
                    Button(account.catalogUnavailable ? "重新加载账号词书" : "刷新账号书架") {
                        Task { await account.refreshBooks() }
                    }
                }
                ForEach(0..<2, id: \.self) { i in
                    Button {
                        actionIndex = i
                        open(card, row: i)
                    } label: {
                        Label(i == 0 ? "查看详情" : "搜索与导入", systemImage: i == 0 ? "book" : "magnifyingglass")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(actionIndex == i ? PocketPalette(dark: scheme == .dark).lcd : ink)
                            .background(actionIndex == i ? ink : ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                    }.accessibilityIdentifier("pocket.cartridge.\(i)")
                }
                Text("左右换书 · 上下选择 · 确认查看").font(.footnote)
            }.padding(12).foregroundStyle(ink).buttonStyle(.plain)
        }
        .background(PocketLCD(palette: PocketPalette(dark: scheme == .dark)))
        .navigationTitle("词书卡带").navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $details) { id in
            if let book = account.officialBooks.first(where: { $0.id == id }) {
                OfficialBookDetail(book: book, account: account).pocketExpanded()
            } else {
                ContentUnavailableView("词书已变更", systemImage: "books.vertical")
            }
        }
        .sheet(isPresented: $library) { LibraryView(store: store, account: account).presentationDragIndicator(.visible) }
        .pocketInput { key in
            switch key {
            case .left, .right: move(key == .left ? -1 : 1, index: index, list: list)
            case .up, .down: actionIndex = 1 - actionIndex; PocketFX.play(.move)
            case .confirm: open(card, row: actionIndex)
            case .speak: WordSpeech.shared.say(card?.name ?? "本机词库", language: "zh-CN")
            case .back: dismiss()
            case .settings: settings()
            }
        }
    }

    private func open(_ book: OfficialBook?, row: Int) {
        PocketFX.play(.confirm)
        if let book, row == 0 { details = book.id } else { library = true }
    }
}

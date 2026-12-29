import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(\.studyFonts) private var fonts
    let store: StudyStore
    let account: AccountSession
    enum PocketScope: Equatable { case local, catalog }
    var pocketScope: PocketScope? = nil

    @State private var query = ""
    @State private var showingImporter = false
    @State private var selectedWord: VocabularyWord?
    @State private var importReport: ImportReport?
    @State private var importing = false

    private var matches: [VocabularyWord] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return store.state.words }
        return store.state.words.filter {
            $0.text.localizedCaseInsensitiveContains(keyword) || $0.meaning.localizedStandardContains(keyword)
        }
    }

    var body: some View {
        if pocketScope == nil {
            NavigationStack { content }
        } else {
            // Pocket already owns its NavigationStack and native back button.
            content.navigationBarTitleDisplayMode(.inline)
        }
    }

    private var content: some View {
        Group {
            if let pocketScope {
                let online = pocketScope == .catalog && account.signedIn
                let books = online ? OfficialBook.search(account.officialBooks, query: query,
                                                         current: account.plan?.bookId, shelf: account.bookProgress) : []
                PocketLibraryResults(store: store, account: account, online: online, query: query,
                                     books: books, words: matches, selectedWord: $selectedWord)
            } else {
                standardList
            }
        }
        .navigationTitle(pocketScope == .local ? "本机词表" : (pocketScope == .catalog ? "搜索与导入" : "词库"))
        .searchable(text: $query, placement: pocketScope == nil ? .automatic : .navigationBarDrawer(displayMode: .always),
                    prompt: Text(account.signedIn && pocketScope != .local ? "搜索词书、单词或释义" : "搜索单词或释义"))
        .refreshable { await account.refreshBooks() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if importing {
                    ProgressView().accessibilityLabel("正在导入")
                } else {
                    Button("导入词表", systemImage: "square.and.arrow.down") { showingImporter = true }
                }
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]
        ) { result in
            switch result {
            case .success(let url):
                importing = true
                Task {
                    importReport = await store.importWords(from: url)
                    importing = false
                }
            case .failure(let error):
                store.alert = error.localizedDescription
            }
        }
        .alert("词表已读取", isPresented: Binding(
            get: { importReport != nil },
            set: { shown in if !shown { importReport = nil } }
        )) {
            Button("好", role: .cancel) { importReport = nil }
        } message: {
            if let report = importReport {
                Text("新增 \(report.added) 词，跳过 \(report.skipped) 个重复词。")
            }
        }
        .sheet(item: $selectedWord) { word in
            if let key = word.bookTopic, account.plan?.bookId == key.book,
               account.plan?.selection.records[key.topic] != nil {
                NavigationStack {
                    WordMemoryDetail(account: account, bookID: key.book, meta: nil, topic: key.topic)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { selectedWord = nil }
                            }
                        }
                }
            } else {
                WordCard(word: word, record: word.bookID == nil ? store.state.progress[word.id] : nil,
                         pronunciationEnabled: store.state.allowsReplay, store: store)
            }
        }
    }

    private var standardList: some View {
        List {
            Section {
                NavigationLink {
                    FocusLibrary(store: store)
                } label: {
                    Label("重点词本与个人助记", systemImage: "star.fill")
                }.accessibilityIdentifier("library.focus")
            }
            Section("在线词书") {
                if !account.signedIn {
                    Text("登录百词斩账号后可加载官方词书。")
                        .foregroundStyle(.secondary)
                } else if account.catalogUnavailable {
                    Button("重新加载官方词书") { Task { await account.refreshBooks() } }
                } else if !account.catalogRead {
                    ProgressView("正在加载官方词书…")
                } else if account.officialBooks.isEmpty {
                    Button("暂无官方词书，点此刷新") { Task { await account.refreshBooks() } }
                } else {
                    if account.progressUnavailable {
                        Button("账号进度读取失败，点此重试") { Task { await account.refreshBooks() } }
                    }
                    let books = OfficialBook.search(account.officialBooks, query: query,
                                                    current: account.plan?.bookId, shelf: account.bookProgress)
                    if books.isEmpty { Text("没有匹配的在线词书").foregroundStyle(.secondary) }
                    ForEach(books) { book in
                        NavigationLink {
                            OfficialBookDetail(book: book, account: account)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(book.name).font(.headline)
                                    BookProgressDetail(entry: account.bookProgress?.first { $0.id == book.id },
                                                       total: book.totalWords)
                                }
                                Spacer()
                                if account.plan?.bookId == book.id {
                                    Text("在学").font(.caption).foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .accessibilityIdentifier("library.book.\(book.id)")
                    }
                }
            }
            Section("本机词库") {
                ForEach(matches) { word in
                    Button {
                        selectedWord = word
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(word.text)
                                .font(fonts.english(17, .headline, weight: .semibold, relativeTo: .headline))
                                .foregroundStyle(.primary)
                            Text(word.studyMeaning)
                                .font(fonts.chinese(15, .subheadline, relativeTo: .subheadline))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(store.training.insights.cards[word.key]?.saved == true ? "移出重点词本" : "加入重点词本",
                               systemImage: "star") { store.training.toggleStar(word) }
                    }
                }
            }
        }
        .overlay {
            if !account.signedIn && matches.isEmpty {
                ContentUnavailableView(
                    query.isEmpty ? "词库为空" : "没有找到单词",
                    systemImage: "magnifyingglass",
                    description: Text(query.isEmpty ? "可从「导入词表」添加 CSV 或制表符分隔的 TXT。" : "试试英文单词或中文释义。")
                )
            }
        }
    }
}

/// Keep the search results outside the cursor's state so a D-pad move does not
/// refilter every word. The list constructs only the currently visible rows.
private struct PocketLibraryResults: View {
    let store: StudyStore
    let account: AccountSession
    let online: Bool
    let query: String
    let books: [OfficialBook]
    let words: [VocabularyWord]
    @Binding var selectedWord: VocabularyWord?
    @State private var cursor = 0
    @State private var details: Int32?
    @Environment(\.pocketInk) private var ink
    @Environment(\.pocketLCD) private var lcd
    @Environment(\.studyFonts) private var fonts
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.dismiss) private var dismiss

    private var count: Int { books.count + words.count }

    private func open(_ index: Int) {
        guard (0..<count).contains(index), selectedWord == nil, details == nil else { return }
        cursor = index
        PocketFX.play(.confirm)
        if books.indices.contains(index) {
            details = books[index].id
        } else {
            selectedWord = words[index - books.count]
        }
    }

    private func handle(_ key: PocketKey) {
        switch key {
        case .up, .down, .left, .right:
            guard count > 0 else { return }
            if key == .left || key == .right {
                cursor = max(0, min(count - 1, cursor + (key == .left ? -10 : 10)))
            } else {
                cursor = PocketSelection.step(cursor, by: key == .up ? -1 : 1, count: count)
            }
            PocketFX.play(.move)
        case .confirm: open(cursor)
        case .back: dismiss()
        case .settings: settings()
        case .speak:
            if books.indices.contains(cursor) {
                WordSpeech.shared.say(books[cursor].name, language: "zh-CN")
            } else if words.indices.contains(cursor - books.count), store.state.allowsReplay {
                WordSpeech.shared.sayWord(words[cursor - books.count])
            }
        }
    }

    private func row(_ index: Int, title: String, detail: String, isBook: Bool) -> some View {
        let selected = cursor == index
        return Button { open(index) } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 10)).opacity(selected ? 1 : 0).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(isBook ? fonts.chinese(16, .headline, relativeTo: .headline) :
                                fonts.english(17, .headline, weight: .semibold, relativeTo: .headline))
                    Text(detail).font(fonts.chinese(14, .subheadline, relativeTo: .subheadline))
                        .lineLimit(2).opacity(0.85)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(selected ? lcd : ink)
            .padding(.vertical, 6).padding(.horizontal, 9).frame(minHeight: 46)
            .background(selected ? ink : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var catalog: some View {
        Section("在线词书") {
            if account.catalogUnavailable || account.progressUnavailable {
                Button("读取失败，点此重试") { Task { await account.refreshBooks() } }
                    .listRowBackground(Color.clear)
            } else if !account.catalogRead {
                ProgressView("正在读取词书…").listRowBackground(Color.clear)
            } else if books.isEmpty {
                Text("没有匹配的词书").listRowBackground(Color.clear)
            }
            ForEach(books.indices, id: \.self) { index in
                let book = books[index]
                let entry = account.bookProgress?.first { $0.id == book.id }
                let meter = PocketBookMeter(total: book.totalWords, learned: entry?.learned)
                let prefix = account.plan?.bookId == book.id ? "在学 · " : ""
                row(index, title: book.name, detail: prefix + meter.text, isBook: true)
                    .accessibilityIdentifier("library.book.\(book.id)")
            }
        }
    }

    private var local: some View {
        Section {
            if words.isEmpty {
                Text(query.isEmpty ? "点右上角导入 CSV 或制表符分隔的 TXT。" : "没有匹配的单词")
                    .font(.subheadline).listRowBackground(Color.clear)
            }
            ForEach(books.count..<count, id: \.self) { index in
                let word = words[index - books.count]
                row(index, title: word.text, detail: word.studyMeaning, isBook: false)
                    .accessibilityIdentifier("pocket.word.\(word.id.uuidString)")
                    .contextMenu {
                        Button(store.training.insights.cards[word.key]?.saved == true ? "移出重点词本" : "加入重点词本",
                               systemImage: "star") { store.training.toggleStar(word) }
                    }
            }
        } header: {
            if online { Text("本机词表") }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if online { catalog }
                local
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(lcd)
            .foregroundStyle(ink)
            .tint(ink)
            .onChange(of: query) { _, _ in
                cursor = 0
                if count > 0 { proxy.scrollTo(0, anchor: .top) }
            }
            .onChange(of: count) { _, value in cursor = min(cursor, max(0, value - 1)) }
            .onChange(of: cursor) { _, index in if index < count { proxy.scrollTo(index) } }
        }
        .pocketInput(handle)
        .task { if online && !account.catalogRead && !account.catalogUnavailable { await account.refreshBooks() } }
        .navigationDestination(item: $details) { id in
            if let book = books.first(where: { $0.id == id }) {
                OfficialBookDetail(book: book, account: account)
                    .scrollContentBackground(.hidden).background(lcd).pocketExpanded()
            } else {
                ContentUnavailableView("词书已变更", systemImage: "books.vertical")
            }
        }
    }
}

struct OfficialBookDetail: View {
    let book: OfficialBook
    let account: AccountSession
    var allowsSwitch = true
    @State private var confirmSwitch = false
    @State private var switching = false
    @State private var switchError: String?
    @State private var sample: [VocabularyWord]?
    @State private var sampleError = false
    @State private var request = 0

    private var current: Bool { account.plan?.bookId == book.id }
    private var entry: AccountBookProgress? { account.bookProgress?.first { $0.id == book.id } }

    var body: some View {
        List {
            Section {
                Text(book.name).font(.title2.bold())
                BookProgressDetail(entry: entry, total: book.totalWords)
                if let remaining = entry?.remaining(total: book.totalWords) {
                    LabeledContent("剩余未学", value: "\(remaining) 词")
                }
                if let description = book.desc, !description.isEmpty {
                    Text(description).font(.subheadline).foregroundStyle(.secondary)
                }
            } footer: {
                if let read = account.booksReadAt {
                    Text("账号进度读取于 \(read.formatted(date: .abbreviated, time: .shortened))")
                }
            }
            if current {
                Section {
                    NavigationLink("查看逐词记录") {
                        MemoryWordsView(account: account, bookID: book.id)
                    }
                    .accessibilityIdentifier("library.records")
                }
            } else if allowsSwitch {
                Section {
                    if switching {
                        ProgressView("正在核对在学词书…")
                    } else if !account.planIsCurrent {
                        Button("刷新账号计划") { Task { await account.refresh() } }
                            .disabled(account.busy)
                    } else {
                        Button("切换为在学词书") { confirmSwitch = true }
                            .accessibilityIdentifier("library.switch")
                            .disabled(account.busy)
                    }
                    if let switchError { Text(switchError).font(.footnote).foregroundStyle(.secondary) }
                } footer: {
                    Text("查看词书和预览单词不会更改账号计划。")
                }
            }
            Section("词书预览") {
                if let sample {
                    if sample.isEmpty { Text("这本词书暂无可预览的词条。").foregroundStyle(.secondary) }
                    ForEach(sample) { word in
                        LabeledContent(word.text, value: word.studyMeaning)
                            .accessibilityIdentifier("library.sample.\(word.topicID ?? 0)")
                    }
                } else if request == 0 || sampleError {
                    Button(sampleError ? "读取失败，点此重试" : "预览前 10 个词") { request += 1 }
                        .accessibilityIdentifier("library.preview")
                } else {
                    ProgressView("读取官方词条…")
                }
            }
        }
        .navigationTitle("词书详情")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: request) {
            guard request > 0, sample == nil else { return }
            sampleError = false
            do {
                let result = try await account.previewWords(for: book)
                try Task.checkCancellation()
                sample = result
            } catch { if !Task.isCancelled { sampleError = true } }
        }
        .refreshable {
            async let books: Void = account.refreshBooks()
            await account.refresh()
            await books
        }
        .alert("切换到《\(book.name)》？", isPresented: $confirmSwitch) {
            Button("确认切换") {
                guard allowsSwitch, !switching, !current else { return }
                switching = true
                switchError = nil
                Task {
                    defer { switching = false }
                    if !(await account.selectOfficialBook(book)) {
                        switchError = account.message ?? "尚未确认切换结果，请下拉刷新。"
                    }
                }
            }
            Button("暂不切换", role: .cancel) {}
        } message: {
            Text("将更新百词斩账号的在学词书。切换请求包含每日新学 \(max(1, account.plan?.book?.dailyNew ?? 10)) 词、复习 30 词。")
        }
    }
}

struct WordCard: View {
    @Environment(\.studyFonts) private var fonts
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let word: VocabularyWord
    let record: WordProgress?
    let pronunciationEnabled: Bool
    let store: StudyStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(word.text)
                            .font(fonts.english(34, .largeTitle.weight(.semibold), weight: .semibold, relativeTo: .largeTitle))
                            .textSelection(.enabled)
                        if pronunciationEnabled {
                            Button("朗读单词", systemImage: "speaker.wave.2") {
                                WordSpeech.shared.sayWord(word)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.bordered)
                        }
                    }
                    Text(word.studyMeaning).font(fonts.chinese(20, .title3, relativeTo: .title3)).textSelection(.enabled)
                    MemoryTipView(word)
                    HStack {
                        WordInsightLink(word: word, store: store)
                        StarWord(word: word, journal: store.training)
                    }
                    if let topicID = word.topicID {
                        LabeledContent("百词斩 topic", value: "\(topicID)")
                            .font(.subheadline)
                    }
                    if let example = word.example {
                        Text(example)
                            .font(fonts.english(17, .body, relativeTo: .body))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        if pronunciationEnabled {
                            SentenceSpeechButton(sentence: example, audio: word.sentenceAudioURL)
                                .buttonStyle(.glass)
                        }
                    }
                    if let record {
                        VStack(spacing: 8) {
                            LabeledContent("上次学习", value: record.lastStudied.formatted(date: .abbreviated, time: .omitted))
                            LabeledContent("下次复习", value: record.due.formatted(date: .abbreviated, time: .omitted))
                        }
                        .font(.subheadline)
                        .padding(.top, 6)
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("词卡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .tint(StudyTheme.accent)
        .onDisappear { WordSpeech.shared.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { WordSpeech.shared.stop() }
        }
    }
}

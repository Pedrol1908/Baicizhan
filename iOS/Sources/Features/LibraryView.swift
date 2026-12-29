import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(\.studyFonts) private var fonts
    let store: StudyStore
    let account: AccountSession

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
        NavigationStack {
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
            .navigationTitle("词库")
            .searchable(text: $query, prompt: Text(account.signedIn ? "搜索词书、单词或释义" : "搜索单词或释义"))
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

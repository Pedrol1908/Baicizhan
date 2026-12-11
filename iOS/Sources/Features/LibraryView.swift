import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let store: StudyStore
    let account: AccountSession

    @State private var query = ""
    @State private var showingImporter = false
    @State private var selectedWord: VocabularyWord?
    @State private var importReport: ImportReport?
    @State private var importing = false
    @State private var officialBooks: [OfficialBook] = []
    @State private var loadingBooks = false
    @State private var loadingBookID: Int32?
    @State private var officialMessage: String?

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
                Section("在线词书") {
                    if !account.signedIn {
                        Text("登录百词斩账号后可加载官方词书。")
                            .foregroundStyle(.secondary)
                    } else if loadingBooks && officialBooks.isEmpty {
                        ProgressView("正在加载官方词书…")
                    } else if officialBooks.isEmpty {
                        Button("重新加载官方词书") {
                            Task { await loadOfficialBooks() }
                        }
                    } else {
                        ForEach(officialBooks) { book in
                            Button {
                                Task { await loadOfficialBook(book) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(book.name).font(.headline).foregroundStyle(.primary)
                                        Text("\(book.totalWords) 词 · 官方词书").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if loadingBookID == book.id {
                                        ProgressView()
                                    } else if account.plan?.bookId == book.id {
                                        Text("当前").font(.caption).foregroundStyle(StudyTheme.accent)
                                    }
                                }
                            }
                            .disabled(loadingBookID != nil)
                        }
                    }
                    if let officialMessage {
                        Text(officialMessage).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("本机词库") {
                    ForEach(matches) { word in
                        Button {
                            selectedWord = word
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(word.text)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(word.studyMeaning)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .overlay {
                if matches.isEmpty && officialBooks.isEmpty {
                    ContentUnavailableView(
                        query.isEmpty ? "词库为空" : "没有找到单词",
                        systemImage: "magnifyingglass",
                        description: Text(query.isEmpty ? "可从「导入词表」添加 CSV 或制表符分隔的 TXT。" : "试试英文单词或中文释义。")
                    )
                }
            }
            .navigationTitle("词库")
            .searchable(text: $query, prompt: "搜索单词或释义")
            .task { await loadOfficialBooks() }
            .onChange(of: account.signedIn) { _, _ in Task { await loadOfficialBooks() } }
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
                WordCard(word: word, record: store.state.progress[word.id], pronunciationEnabled: store.state.autoPronounce)
            }
        }
    }

    private func loadOfficialBooks() async {
        guard account.signedIn, !loadingBooks else { return }
        loadingBooks = true
        defer { loadingBooks = false }
        officialBooks = await account.refreshOfficialBooks()
        if officialBooks.isEmpty, account.signedIn, account.message == nil {
            officialMessage = "没有读取到官方词书，请稍后重试。"
        } else {
            officialMessage = nil
        }
    }

    private func loadOfficialBook(_ book: OfficialBook) async {
        guard loadingBookID == nil else { return }
        loadingBookID = book.id
        defer { loadingBookID = nil }
        if account.plan?.bookId != book.id {
            guard await account.selectOfficialBook(book) else {
                officialMessage = "切换词书失败，请稍后重试。"
                return
            }
        }
        officialMessage = "已切换到《\(book.name)》，回到「今天」即可按官方词书学习。"
    }
}

private struct WordCard: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let word: VocabularyWord
    let record: WordProgress?
    let pronunciationEnabled: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(word.text)
                            .font(.largeTitle.weight(.semibold))
                            .textSelection(.enabled)
                        if pronunciationEnabled {
                            Button("朗读单词", systemImage: "speaker.wave.2") {
                                WordSpeech.shared.say(word.text, audioURL: word.audioUS ?? word.audioUK)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.bordered)
                        }
                    }
                    Text(word.studyMeaning).font(.title3).textSelection(.enabled)
                    if let topicID = word.topicID {
                        LabeledContent("百词斩 topic", value: "\(topicID)")
                            .font(.subheadline)
                    }
                    if let example = word.example {
                        Text(example)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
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

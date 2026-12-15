import SwiftUI
import UIKit

struct StudyTools: View {
    let store: StudyStore
    let account: AccountSession
    @State private var lookingUp = false
    @State private var brushing = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Button { lookingUp = true } label: {
                Label("查单词", systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .accessibilityIdentifier("tools.lookup")
            Button { brushing = true } label: {
                Label("刷词模式", systemImage: "rectangle.stack")
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .accessibilityIdentifier("tools.quick")
        }
        .font(.headline)
        .buttonStyle(.glass)
        .sheet(isPresented: $lookingUp) { LookupSheet(store: store) }
        .sheet(isPresented: $brushing) { QuickStudySheet(store: store, account: account) }
    }
}

struct DictionaryPage: UIViewControllerRepresentable {
    let term: String
    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }
    func updateUIViewController(_ controller: UIReferenceLibraryViewController, context: Context) {}
}

private struct LookupSheet: View {
    let store: StudyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.studyAppearance) private var theme
    @State private var query = ""
    @State private var selected: VocabularyWord?
    @State private var dictionary = false
    @State private var limit = 30

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            let hits = WordLookup.find(query, in: store.state.words)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("英文单词或中文释义", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .accessibilityIdentifier("lookup.input")
                        if !query.isEmpty {
                            Button("清空", systemImage: "xmark.circle.fill") { query = "" }
                                .labelStyle(.iconOnly).foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                    .glassEffect(.regular, in: .capsule)
                    if term.isEmpty {
                        Text("我的词库与四六级真题释义").font(.headline).padding(.top, 14)
                        Text("中英文都能查。输入其他词，还可以打开 iOS 系统词典。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        HStack {
                            Text("找到 \(hits.count) 词").foregroundStyle(.secondary)
                            Spacer()
                            Button("系统词典", systemImage: "book") { dictionary = true }
                                .buttonStyle(.glass)
                                .accessibilityIdentifier("lookup.dictionary")
                        }.font(.subheadline)
                        ForEach(hits.prefix(limit)) { item in
                            Button { selected = item.word } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(item.word.text).font(.title3.bold())
                                        Spacer()
                                        Text(item.reference ? "真题样本" : "我的词库")
                                            .font(.caption).foregroundStyle(theme.accent)
                                    }
                                    Text(item.word.studyMeaning)
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("lookup.hit." + item.word.key)
                        }
                        if hits.count > limit {
                            Button("显示更多") { limit += 30 }.buttonStyle(.glass)
                        }
                        if hits.isEmpty {
                            Text("词库和真题样本暂无匹配。系统词典的内容取决于已下载的词典。")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(18).frame(maxWidth: 600)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("查单词")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: query) { _, _ in limit = 30 }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("lookup.close")
                }
            }
            .sheet(item: $selected) { word in
                WordCard(word: word, record: word.bookID == nil ? store.state.progress[word.id] : nil,
                         pronunciationEnabled: store.state.autoPronounce, store: store)
            }
            .sheet(isPresented: $dictionary) { DictionaryPage(term: term) }
        }
    }
}

private struct QuickStudySheet: View {
    let store: StudyStore
    let account: AccountSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.studyAppearance) private var theme
    @State private var range = QuickRange.book
    @State private var page = 0
    @State private var pass = QuickPass()
    @State private var words: [VocabularyWord] = []
    @State private var loading = false
    @State private var failed = false
    @State private var retry = 0

    private struct PageRequest: Equatable {
        let book: Int32?
        let topics: [Int32]
        let range: QuickRange
        let index: Int
        let retry: Int
    }

    private var pages: MemoryPage {
        if account.signedIn {
            return MemoryPage(topics: account.plan.map { range.topics($0.selection) } ?? [], page: page)
        }
        return MemoryPage(topics: store.state.words.indices.compactMap { Int32(exactly: $0) }, page: page)
    }

    var body: some View {
        let current = pages
        let request = PageRequest(book: account.plan?.bookId, topics: current.topics,
                                  range: range, index: current.index, retry: retry)
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    heading
                    if loading {
                        ProgressView("读取词条…").padding()
                    } else if failed {
                        Button("读取失败，点此重试") {
                            Task {
                                await account.refresh()
                                retry += 1
                            }
                        }.buttonStyle(.glass)
                    } else if words.isEmpty {
                        Text("当前范围暂无单词").foregroundStyle(.secondary).padding()
                    } else {
                        ForEach(words) { word in wordRow(word) }
                    }
                }
                .padding(16).frame(maxWidth: 600)
            }
            .id(request.index)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("刷词模式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("quick.close")
                }
            }
            .safeAreaInset(edge: .bottom) { controls(current) }
            .task(id: request) { await load(request) }
        }
        .onDisappear { WordSpeech.shared.stop() }
        .onChange(of: phase) { _, next in if next != .active { WordSpeech.shared.stop() } }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(account.plan?.book?.title ?? (account.signedIn ? "在学词书" : "我的词库")).font(.headline)
                Spacer()
                if account.signedIn {
                    Picker("范围", selection: $range) {
                        ForEach(QuickRange.allCases) { item in Text(item.rawValue).tag(item) }
                    }
                    .pickerStyle(.menu)
                    .onChange(of: range) { _, _ in page = 0 }
                }
            }
            HStack {
                Text("点单词看释义").foregroundStyle(.secondary)
                Spacer()
                Text("已看 \(pass.seen.count) / \(words.count)").monospacedDigit()
                    .accessibilityIdentifier("quick.progress")
            }.font(.subheadline)
            ProgressView(value: Double(pass.seen.count), total: Double(max(1, words.count)))
                .tint(theme.accent)
        }
        .padding(16)
        .background(theme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
    }

    private func wordRow(_ word: VocabularyWord) -> some View {
        let shown = pass.shown.contains(word.id)
        let marked = pass.marked.contains(word.id)
        return HStack(spacing: 10) {
            Button {
                pass.flip(word.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(word.text).font(.title3.bold())
                    if let phonetic = word.phoneticUS ?? word.phoneticUK {
                        Text(phonetic).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if shown {
                        Text(word.studyMeaning).font(.subheadline).foregroundStyle(theme.accent)
                            .accessibilityIdentifier("quick.meaning")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(shown ? "\(word.text)，\(word.studyMeaning)" : word.text)
            .accessibilityIdentifier("quick.word")
            if store.state.autoPronounce {
                Button("发音", systemImage: "speaker.wave.2") {
                    WordSpeech.shared.say(word.text, audioURL: word.audioUS ?? word.audioUK)
                }.labelStyle(.iconOnly).buttonStyle(.glass)
            }
            Button(marked ? "取消再练" : "标记再练", systemImage: marked ? "bookmark.fill" : "bookmark") {
                pass.mark(word.id)
            }
            .labelStyle(.iconOnly)
            .frame(minWidth: 40, minHeight: 44)
            .accessibilityIdentifier("quick.mark")
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17))
    }

    private func controls(_ group: MemoryPage) -> some View {
        VStack(spacing: 8) {
            if !pass.marked.isEmpty {
                RecallButton(title: "只练标记词", words: words.filter { pass.marked.contains($0.id) },
                             pronunciation: store.state.autoPronounce)
            }
            HStack {
                Button("上一页", systemImage: "chevron.left") { page = group.index - 1 }
                    .disabled(group.index == 0 || loading)
                Spacer()
                Text("\(group.index + 1) / \(group.count)").monospacedDigit()
                Spacer()
                Button("下一页", systemImage: "chevron.right") { page = group.index + 1 }
                    .disabled(group.index + 1 >= group.count || loading)
                    .accessibilityIdentifier("quick.next")
            }
            .buttonStyle(.glass).labelStyle(.iconOnly)
            Text("标记只在本页保留，刷词不计入学习进度。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(.bar)
    }

    private func load(_ request: PageRequest) async {
        WordSpeech.shared.stop()
        pass = QuickPass()
        words = []
        failed = false
        loading = true
        do {
            if account.signedIn {
                guard let book = request.book, book > 0, account.planIsCurrent else { throw PlanError.changed }
                if !request.topics.isEmpty {
                    let rows = try await account.memoryWords(book: book, topics: request.topics)
                    try Task.checkCancellation()
                    let rowsByID = Dictionary(rows.map { ($0.key.topicID, $0) }, uniquingKeysWith: { first, _ in first })
                    let cards = request.topics.compactMap { rowsByID[$0]?.wordCard() }
                    guard cards.count == request.topics.count else { throw PlanError.invalidData }
                    words = cards
                }
            } else {
                words = request.topics.compactMap { index -> VocabularyWord? in
                    let slot = Int(index)
                    guard store.state.words.indices.contains(slot) else { return nil }
                    return store.state.words[slot]
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }
}

import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let store: StudyStore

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
                ForEach(matches) { word in
                    Button {
                        selectedWord = word
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(word.text)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(word.meaning)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .overlay {
                if matches.isEmpty {
                    ContentUnavailableView(
                        query.isEmpty ? "词库为空" : "没有找到单词",
                        systemImage: "magnifyingglass",
                        description: Text(query.isEmpty ? "可从「导入词表」添加 CSV 或制表符分隔的 TXT。" : "试试英文单词或中文释义。")
                    )
                }
            }
            .navigationTitle("词库")
            .searchable(text: $query, prompt: "搜索单词或释义")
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
                WordCard(word: word, record: store.state.progress[word.id])
            }
        }
    }
}

private struct WordCard: View {
    @Environment(\.dismiss) private var dismiss
    let word: VocabularyWord
    let record: WordProgress?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(word.text)
                            .font(.largeTitle.weight(.semibold))
                            .textSelection(.enabled)
                        Button("朗读单词", systemImage: "speaker.wave.2") { WordSpeech.shared.say(word.text) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.bordered)
                    }
                    Text(word.meaning).font(.title3).textSelection(.enabled)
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
    }
}

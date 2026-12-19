import SwiftUI

struct WordNetworkIndex: Sendable {
    let parts: [String: [String]]
    let links: [[String: [String]]]

    init(_ entries: [String: [String]]) {
        var parts = [String: [String]]()
        var links = Array(repeating: [String: [String]](), count: 3)
        for key in entries.keys.sorted() {
            guard let tokens = entries[key], tokens.count == 3,
                  !tokens[1].isEmpty, tokens.joined() == key else { continue }
            parts[key] = tokens
            for index in tokens.indices where !tokens[index].isEmpty {
                links[index][tokens[index], default: []].append(key)
            }
        }
        self.parts = parts
        self.links = links
    }

    static let shared = WordNetworkIndex(WordSource.roots)

    func related(_ key: String, index: Int) -> [String] {
        guard links.indices.contains(index) else { return [] }
        let token = parts[key]?[index] ?? (index == 1 ? key : "")
        guard !token.isEmpty else { return [] }
        var matches = links[index][token] ?? []
        if index == 1 && token != key && !matches.contains(token) { matches.insert(token, at: 0) }
        return matches.filter { $0 != key }
    }
}

struct WordNetwork: View {
    let words: [VocabularyWord]
    let playable: Bool
    @State private var search = ""
    @State private var keys = [String]()
    @State private var ready = false

    var body: some View {
        List {
            if !ready { ProgressView() }
            else {
                Section {
                    let filtered = search.isEmpty ? Array(keys.prefix(60)) :
                        Array(keys.lazy.filter { $0.localizedCaseInsensitiveContains(search) }.prefix(100))
                    if filtered.isEmpty { Text("暂未收录相关构词关系") }
                    ForEach(filtered, id: \.self) { term in
                        NavigationLink { FamilyNode(term: term, playable: playable) } label: {
                            VStack(alignment: .leading) {
                                Text(term).font(.headline)
                                if let parts = WordNetworkIndex.shared.parts[term] {
                                    Text(parts.filter { !$0.isEmpty }.joined(separator: " + ")).foregroundStyle(.secondary)
                                }
                            }
                        }.accessibilityIdentifier("network.node")
                    }
                } header: { Text("优先显示当前词库中的词") }
                footer: { Text("MorphyNet · 只连接有记录且能还原原词的前缀、词基和后缀。每次搜索最多显示 100 项。") }
            }
        }
        .searchable(text: $search, prompt: "搜索词或构词成分")
        .navigationTitle("词根词缀网络")
        .task {
            let input = words
            let result = await Task.detached(priority: .userInitiated) {
                let preferred = Set(input.map(\.key))
                let graph = WordNetworkIndex.shared
                let all = Set(graph.parts.keys).union(graph.links[1].keys)
                return all.sorted {
                    if preferred.contains($0) != preferred.contains($1) { return preferred.contains($0) }
                    return $0 < $1
                }
            }.value
            if !Task.isCancelled { keys = result; ready = true }
        }
    }
}

struct FamilyNode: View {
    let term: String
    let playable: Bool
    @State private var expanded = Set<Int>()
    var body: some View {
        let graph = WordNetworkIndex.shared
        List {
            Section {
                if let meaning = WordSource.lookup(term)?.zh { Text(meaning) }
                if let parts = graph.parts[term] {
                    Text(parts.filter { !$0.isEmpty }.joined(separator: " + ")).font(.headline)
                }
                if playable {
                    Button("发音", systemImage: "speaker.wave.2.fill") { WordSpeech.shared.say(term) }
                }
            }
            ForEach(0..<3, id: \.self) { index in
                let connected = graph.related(term, index: index)
                if !connected.isEmpty {
                    let token = graph.parts[term]?[index] ?? term
                    Section(["相同前缀", "词基与派生", "相同后缀"][index] + " · " + token) {
                        ForEach(connected.prefix(expanded.contains(index) ? connected.count : 8), id: \.self) { key in
                            NavigationLink { FamilyNode(term: key, playable: playable) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(key).font(.headline)
                                    if let gloss = WordSource.lookup(key)?.zh {
                                        Text(gloss).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                        }
                        if connected.count > 8 && !expanded.contains(index) {
                            Button("查看全部 \(connected.count) 个词") { expanded.insert(index) }
                        }
                    }
                }
            }
        }.navigationTitle(term).onDisappear { WordSpeech.shared.stop() }
    }
}

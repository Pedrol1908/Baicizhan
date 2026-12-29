import SwiftUI

/// Each branch follows an actual MorphyNet edge. Keep large suffix lists lazy.
struct PocketBranchTree: View {
    let term: String
    let playable: Bool
    let branches: [[String]]
    let tokens: [String]
    @State private var branch: Int
    @State private var row = 0
    @State private var selected: String?
    @Environment(\.pocketInk) private var ink
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.studyFonts) private var fonts
    private let names = ["前缀", "词基", "后缀"]

    init(term: String, playable: Bool) {
        self.term = term
        self.playable = playable
        let graph = WordNetworkIndex.shared
        let items = (0..<3).map { graph.related(term, index: $0) }
        branches = items
        tokens = graph.parts[term] ?? ["", term, ""]
        _branch = State(initialValue: items[1].isEmpty ? items.firstIndex { !$0.isEmpty } ?? 1 : 1)
    }

    private func focus(_ position: Int) {
        branch = position
        row = 0
        PocketFX.play(.move)
    }

    private var tree: some View {
        VStack(spacing: 0) {
            HStack {
                Text(term).font(fonts.english(22, .title3.bold(), weight: .bold))
                if playable {
                    Button("发音", systemImage: "speaker.wave.2.fill") { WordSpeech.shared.say(term) }
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
            }
            if let meaning = WordSource.lookup(term)?.zh {
                Text(meaning).font(.subheadline).frame(maxWidth: .infinity)
            }
            Canvas { context, size in
                let center = size.width / 2
                var path = Path()
                path.move(to: CGPoint(x: center, y: 0))
                path.addLine(to: CGPoint(x: center, y: 9))
                path.move(to: CGPoint(x: center / 3, y: 9))
                path.addLine(to: CGPoint(x: size.width - center / 3, y: 9))
                for n in 0..<3 {
                    let x = CGFloat(2 * n + 1) * center / 3
                    path.move(to: CGPoint(x: x, y: 9))
                    path.addLine(to: CGPoint(x: x, y: 19))
                }
                context.stroke(path, with: .color(ink), lineWidth: 2)
            }.frame(height: 19)
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Button { focus(index) } label: {
                        VStack(spacing: 2) {
                            Text(tokens[index].isEmpty ? "—" : tokens[index]).font(.headline)
                                .lineLimit(1).minimumScaleFactor(0.55)
                            Text("\(names[index]) · \(branches[index].count)").font(.caption)
                        }
                        .frame(maxWidth: .infinity, minHeight: 53)
                        .background(ink.opacity(index == branch ? 0.2 : 0.04), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(ink, lineWidth: index == branch ? 2 : 0.5))
                    }.accessibilityAddTraits(index == branch ? .isSelected : [])
                }
            }
            Text("左右切分支 · 上下选词 · 确认展开").font(.caption).padding(.vertical, 8)
        }
    }

    var body: some View {
        let terms = branches[branch]
        ScrollViewReader { proxy in
            ScrollView {
                tree.id(-1)
                if terms.isEmpty { Text("这个分支暂无关联词").font(.subheadline) }
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(terms.indices, id: \.self) { index in
                        let word = terms[index]
                        Button { row = index; selected = word } label: {
                            HStack(alignment: .top) {
                                Text(index == row ? "▸" : "·")
                                VStack(alignment: .leading) {
                                    Text(word).font(fonts.english(17, .headline, weight: .semibold))
                                    if let gloss = WordSource.lookup(word)?.zh {
                                        Text(gloss).font(.subheadline).lineLimit(2)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }.padding(8).frame(minHeight: 44)
                            .background(ink.opacity(index == row ? 0.14 : 0.03), in: RoundedRectangle(cornerRadius: 6))
                        }.id(index)
                    }
                }
            }
            .onChange(of: row) { _, value in proxy.scrollTo(value == 0 ? -1 : value) }
            .onChange(of: branch) { _, _ in proxy.scrollTo(-1, anchor: .top) }
        }
        .buttonStyle(.plain).padding(.horizontal, 10).foregroundStyle(ink)
        .navigationTitle("词根技能树")
        .navigationDestination(item: $selected) { PocketBranchTree(term: $0, playable: playable) }
        .arcadeControls { key in
            switch key {
            case .left, .right: focus(PocketSelection.step(branch, by: key == .left ? -1 : 1, count: 3))
            case .up, .down: row = PocketSelection.step(row, by: key == .up ? -1 : 1, count: terms.count)
            case .confirm: if terms.indices.contains(row) { selected = terms[row] }
            case .speak: if playable { WordSpeech.shared.say(terms.indices.contains(row) ? terms[row] : term) }
            case .settings: settings()
            case .back: dismiss()
            }
        }
        .onDisappear { WordSpeech.shared.stop() }
    }
}

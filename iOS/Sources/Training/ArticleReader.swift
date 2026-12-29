import SwiftUI

private extension ReadingStatus {
    var color: Color {
        switch self {
        case .familiar: .green
        case .due: .orange
        case .new: .blue
        case .learning: .teal
        case .unknown: .primary
        }
    }
}

private struct ReadingLookup: Identifiable {
    let id = UUID()
    let word: String
    let line: StudyReading.Line
}

struct ArticleReader: View {
    @Environment(\.studyFonts) private var fonts
    let story: StudyReading
    let profile: ReadingProfile
    let journal: TrainingJournal
    @Environment(\.studyAppearance) private var theme
    @Environment(\.scenePhase) private var phase
    @State private var mode = 0
    @State private var index = 0
    @State private var playing = false
    @State private var speed: Float = 1
    @State private var loop = ReadingLoop()
    @State private var translated = Set<Int>()
    @State private var lookup: ReadingLookup?
    @Environment(\.pocketFull) private var handheld
    @Environment(\.pocketInk) private var ink
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if handheld {
                        HStack(spacing: 10) {
                            ArcadeSprite(icon: .book).fill(ink, style: FillStyle(antialiased: false))
                                .frame(width: 40, height: 25).accessibilityHidden(true)
                            Text("左右换句 · 上下翻页 · 蓝键连续朗读").font(.caption)
                        }.foregroundStyle(ink).id("reader.start")
                    }
                    Text(story.title).font(fonts.english(34, .system(.largeTitle, design: .serif, weight: .bold), weight: .bold, relativeTo: .largeTitle))
                    Text(story.name).font(fonts.chinese(17, .headline, relativeTo: .headline))
                    if let url = URL(string: story.url) {
                        Link("\(story.source) · \(story.type)  ↗", destination: url).font(.subheadline)
                    }
                    Picker("阅读方式", selection: $mode) {
                        Text("标注").tag(0)
                        Text("双语").tag(1)
                        Text("纯英文").tag(2)
                    }.pickerStyle(.segmented).accessibilityIdentifier("reader.mode")
                    if mode != 2 {
                        ViewThatFits {
                            HStack { legend }
                            VStack(alignment: .leading) { legend }
                        }.font(.caption)
                        Text("轻点英文查词，未核对的词保留原色。").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(story.sentences.indices, id: \.self) { i in
                        line(i).id(i)
                    }
                    NavigationLink {
                        ReadingQuiz(story: story, journal: journal)
                    } label: {
                        Label("开始阅读测试", systemImage: "checklist").frame(maxWidth: .infinity)
                    }.buttonStyle(.glassProminent).accessibilityIdentifier("reader.quiz").id("reader.end")
                }.frame(maxWidth: 650).padding(handheld ? 10 : 18).frame(maxWidth: .infinity)
            }
            .onChange(of: index) { _, i in
                if playing { withAnimation(reduced ? nil : .easeOut(duration: 0.16)) { proxy.scrollTo(i, anchor: .center) } }
            }
            .onChange(of: playing) { _, active in
                if active { withAnimation(reduced ? nil : .easeOut(duration: 0.16)) { proxy.scrollTo(index, anchor: .center) } }
            }
            .arcadeControls(expanded: true) { key in
                guard lookup == nil else { return }
                switch key {
                case .left: move(-1)
                case .right: move(1)
                case .up, .down:
                    pause()
                    let next = index + (key == .up ? -3 : 3)
                    if next < 0 {
                        index = 0
                        proxy.scrollTo("reader.start", anchor: .top)
                    } else if next >= story.sentences.count {
                        index = max(0, story.sentences.count - 1)
                        proxy.scrollTo("reader.end", anchor: .bottom)
                    } else {
                        index = next
                        proxy.scrollTo(next, anchor: .top)
                    }
                case .confirm: if playing { pause() } else { play(index, continuous: true) }
                case .speak: play(index, continuous: false)
                case .settings: pause(); settings()
                case .back: pause(); dismiss()
                }
            }
        }
        .navigationTitle("外刊精读").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { controls }
        .background {
            if handheld { PocketPalette(dark: scheme == .dark).lcd }
            else { theme.canvas.ignoresSafeArea() }
        }
        .sheet(item: $lookup) { item in
            ReadingWordSheet(item: item, story: story, profile: profile)
                .presentationDetents([.medium, .large])
        }
        .onDisappear { pause() }
        .onChange(of: phase) { _, next in if next != .active { pause() } }
    }

    @ViewBuilder private var legend: some View {
        ForEach([ReadingStatus.familiar, .due, .new, .learning], id: \.rawValue) { status in
            Label(status.title, systemImage: "circle.fill").foregroundStyle(status.color)
        }
    }

    private func annotated(_ text: String) -> AttributedString {
        var result = AttributedString()
        let raw = text as NSString
        var cursor = 0
        let matches = ReadingLibrary.pattern.matches(in: text, range: NSRange(location: 0, length: raw.length))
        for (number, match) in matches.enumerated() {
            result += AttributedString(raw.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            let value = raw.substring(with: match.range)
            var token = AttributedString(value)
            token.link = URL(string: "trainingword://term/\(number)")
            token.foregroundColor = mode == 2 ? .primary : profile.status(value).color
            result += token
            cursor = NSMaxRange(match.range)
        }
        result += AttributedString(raw.substring(from: cursor))
        return result
    }

    private func line(_ i: Int) -> some View {
        let sentence = story.sentences[i]
        return VStack(alignment: .leading, spacing: 8) {
            Text(annotated(sentence.en))
                .font(fonts.english(20, .system(.title3, design: .serif), relativeTo: .title3)).lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    let terms = ReadingLibrary.words(sentence.en)
                    guard url.scheme == "trainingword", let offset = Int(url.lastPathComponent),
                          terms.indices.contains(offset) else { return .discarded }
                    pause()
                    lookup = ReadingLookup(word: terms[offset], line: sentence)
                    return .handled
                })
            if mode == 1 || (mode == 0 && translated.contains(i)) {
                Text(sentence.zh).font(fonts.chinese(17, .body, relativeTo: .body)).foregroundStyle(.secondary).lineSpacing(4)
            }
            HStack {
                Button { play(i, continuous: false) } label: {
                    Label("第 \(i + 1) 句", systemImage: "speaker.wave.2")
                }.accessibilityIdentifier("reader.sentence.\(i)")
                if mode == 0 {
                    Button(translated.contains(i) ? "收起译文" : "译文") {
                        if !translated.insert(i).inserted { translated.remove(i) }
                    }
                }
                Spacer()
                if i == story.syntax.index {
                    NavigationLink("长难句解析") { List { SyntaxExplanation(story: story) }.navigationTitle("句子结构") }
                }
            }.font(.footnote.weight(.medium)).buttonStyle(.borderless)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(index == i ? theme.accent.opacity(playing ? 0.16 : 0.07) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 15))
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack {
                Button("上一句", systemImage: "backward.end.fill") { move(-1) }.disabled(index == 0)
                Spacer()
                Button(playing ? "暂停" : "连续朗读", systemImage: playing ? "pause.fill" : "play.fill") {
                    if playing { pause() } else { play(index, continuous: true) }
                }.accessibilityIdentifier("reader.play")
                Spacer()
                Button("下一句", systemImage: "forward.end.fill") { move(1) }
                    .disabled(index + 1 == story.sentences.count)
                Spacer()
                Menu {
                    ForEach([Float(0.75), 1, 1.25, 1.5], id: \.self) { rate in
                        Button("\(rate.formatted())×") {
                            speed = rate
                            if playing { play(index, continuous: true) }
                        }
                    }
                } label: { Text("\(speed.formatted())×") }
            }.labelStyle(.iconOnly).font(.headline)
            HStack {
                Text("\(index + 1) / \(story.sentences.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("A \(mark(loop.a))") { loop.start(index) }
                Button("B \(mark(loop.b))") { loop.finish(index); if let a = loop.a { play(a, continuous: true) } }
                    .disabled(loop.a == nil || index < (loop.a ?? 0))
                Button("清除循环") { loop = ReadingLoop() }.disabled(loop.a == nil)
            }.font(.subheadline).buttonStyle(.borderless)
        }.padding(.horizontal, handheld ? 10 : 22).padding(.vertical, handheld ? 8 : 12)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
            .padding(.horizontal, handheld ? 4 : 16).padding(.bottom, 4)
    }

    private func mark(_ i: Int?) -> String { i.map { String($0 + 1) } ?? "·" }
    private func move(_ step: Int) {
        let next = index + step
        guard story.sentences.indices.contains(next) else { return }
        play(next, continuous: playing)
    }
    private func play(_ i: Int, continuous: Bool) {
        guard story.sentences.indices.contains(i) else { return }
        index = i
        playing = true
        WordSpeech.shared.readLine(story.sentences[i].en, speed: speed) {
            guard playing else { return }
            if continuous, let next = loop.next(i, count: story.sentences.count) { play(next, continuous: true) }
            else { playing = false }
        }
    }
    private func pause() { playing = false; WordSpeech.shared.stop() }
}

private struct ReadingWordSheet: View {
    @Environment(\.studyFonts) private var fonts
    let item: ReadingLookup
    let story: StudyReading
    let profile: ReadingProfile
    @State private var dictionary = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let term = ReadingLibrary.lexicon[item.word]
        let status = profile.status(item.word)
        NavigationStack {
            List {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.word).font(fonts.english(28, .title.bold(), weight: .bold, relativeTo: .title))
                            Text(term?.ipa ?? "").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("发音", systemImage: "speaker.wave.2.fill") { WordSpeech.shared.say(item.word) }
                            .labelStyle(.iconOnly).buttonStyle(.glass)
                    }
                    LabeledContent("词书状态") { Text(status.title).foregroundStyle(status.color) }
                    LabeledContent("本句词义", value: story.glosses[item.word] ?? term?.zh ?? "查看系统词典")
                }
                Section("所在句") {
                    Text(item.line.en).font(fonts.english(17, .body, relativeTo: .body))
                    Text(item.line.zh).font(fonts.chinese(17, .body, relativeTo: .body)).foregroundStyle(.secondary)
                }
                MemoryTipView(VocabularyWord(text: item.word, meaning: story.glosses[item.word] ?? term?.zh ?? "",
                                             example: item.line.en))
                Button("系统词典") { dictionary = true }
            }
            .toolbar { Button("完成") { dismiss() } }
            .sheet(isPresented: $dictionary) { DictionaryPage(term: item.word) }
        }.onDisappear { WordSpeech.shared.stop() }
    }
}

struct SyntaxExplanation: View {
    @Environment(\.studyFonts) private var fonts
    let story: StudyReading
    var body: some View {
        let syntax = story.syntax
        let line = story.sentences[syntax.index]
        Section(story.name) {
            Text(line.en).font(fonts.english(20, .system(.title3, design: .serif), relativeTo: .title3)).lineSpacing(4)
            Text(line.zh).font(fonts.chinese(17, .body, relativeTo: .body)).foregroundStyle(.secondary)
            Button("朗读", systemImage: "speaker.wave.2") { WordSpeech.shared.say(line.en) }
        }
        Section("句子主干") {
            LabeledContent("主语", value: syntax.subject)
            LabeledContent("谓语", value: syntax.verb)
            LabeledContent("宾语或补足成分", value: syntax.object)
            Text(syntax.note).font(.callout)
        }
    }
}

struct SyntaxTraining: View {
    let stories: [StudyReading]
    let journal: TrainingJournal
    @State private var index = 0
    @State private var done = false
    @Environment(\.pocketFull) private var pocket
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketInk) private var ink
    @State private var selected = 0
    @State private var revealed = Set<Int>()

    var body: some View {
        if pocket {
            Group {
                if done {
                    PocketMenu(title: "拆解完成", rows: [PocketRow("返回训练", "arrow.uturn.backward") { dismiss() }]) {
                        Label("已完成 \(stories.count) 句", systemImage: "checkmark.seal.fill").padding()
                    }
                } else if stories.indices.contains(index), stories[index].sentences.indices.contains(stories[index].syntax.index) {
                    split(stories[index])
                } else {
                    ContentUnavailableView("暂无句子", systemImage: "text.alignleft")
                }
            }
            .navigationTitle("长难句 \(min(index + 1, stories.count))/\(stories.count)")
            .onDisappear { WordSpeech.shared.stop() }
        } else { classic }
    }

    private func split(_ story: StudyReading) -> some View {
        let syntax = story.syntax
        let line = story.sentences[syntax.index]
        let labels = ["主语", "谓语", "宾语或补足成分"]
        let parts = [syntax.subject, syntax.verb, syntax.object]
        let solved = revealed.count == parts.count
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(story.name).font(.headline)
                        Spacer()
                        Button("朗读", systemImage: "speaker.wave.2") { WordSpeech.shared.say(line.en) }
                            .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }.id(-1)
                    Text(line.en).font(.system(.title3, design: .serif)).lineSpacing(3)
                    Text("找出主干，再确认逐项揭晓 · \(revealed.count)/3").font(.caption)
                    ForEach(parts.indices, id: \.self) { i in
                        Button { reveal(i) } label: {
                            HStack {
                                Image(systemName: revealed.contains(i) ? "lock.open" : "lock")
                                VStack(alignment: .leading) {
                                    Text(labels[i]).font(.caption.weight(.medium))
                                    if revealed.contains(i) { Text(parts[i]).font(.body) }
                                }
                                Spacer()
                            }.padding(8).frame(minHeight: 44)
                            .background(ink.opacity(selected == i ? 0.17 : 0.04), in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(.rect)
                        }.buttonStyle(.plain).id(i)
                    }
                    if solved {
                        Text(line.zh).font(.headline).id(3)
                        Text(syntax.note).font(.callout)
                        Button(index + 1 < stories.count ? "下一句" : "完成分析") { finish(story.id) }
                            .buttonStyle(.glassProminent)
                    }
                }.padding(10).foregroundStyle(ink)
            }
            .onChange(of: selected) { _, i in proxy.scrollTo(i) }
            .onChange(of: solved) { _, complete in if complete { proxy.scrollTo(3, anchor: .top) } }
        }
        .id(story.id)
        .arcadeControls { key in
            switch key {
            case .left, .up, .down, .right:
                selected = PocketSelection.step(selected, by: key == .left || key == .up ? -1 : 1, count: 3)
            case .confirm: if solved { finish(story.id) } else { reveal(selected) }
            case .speak: WordSpeech.shared.say(line.en)
            case .settings: settings()
            case .back: dismiss()
            }
        }
    }

    private func reveal(_ i: Int) {
        revealed.insert(i)
        selected = (0..<3).first { !revealed.contains($0) } ?? i
        PocketFX.play(.confirm)
    }

    private func finish(_ id: String) {
        guard !done, stories.indices.contains(index), stories[index].id == id, revealed.count == 3 else { return }
        WordSpeech.shared.stop()
        journal.log("长难句")
        selected = 0
        revealed.removeAll()
        if index + 1 < stories.count { index += 1 } else { done = true }
    }

    private var classic: some View {
        List {
            if done { Label("今日三句已完成", systemImage: "checkmark.seal.fill") }
            else if stories.indices.contains(index) {
                SyntaxExplanation(story: stories[index])
                Button(index + 1 < stories.count ? "下一句" : "完成分析") {
                    WordSpeech.shared.stop()
                    journal.log("长难句")
                    if index + 1 < stories.count { index += 1 } else { done = true }
                }
            }
        }.navigationTitle("长难句 \(index + 1)/\(stories.count)").onDisappear { WordSpeech.shared.stop() }
    }
}

struct ReadingQuiz: View {
    let story: StudyReading
    let journal: TrainingJournal
    @State private var answers: [Int: Int] = [:]
    @State private var submitted = false
    private var correct: Int { story.quiz.indices.filter { answers[$0] == story.quiz[$0].answer }.count }
    var body: some View {
        List {
            if submitted { Text("答对 \(correct) / \(story.quiz.count) 题").font(.title2.bold()) }
            ForEach(story.quiz.indices, id: \.self) { i in
                let q = story.quiz[i]
                Section {
                    Text(q.stem).font(.headline)
                    ForEach(q.choices.indices, id: \.self) { n in
                        Button { answers[i] = n } label: {
                            Label(q.choices[n], systemImage: submitted && q.answer == n ? "checkmark.circle.fill" :
                                    (answers[i] == n ? "record.circle" : "circle"))
                                .foregroundStyle(submitted && q.answer == n ? Color.green : Color.primary)
                        }.disabled(submitted)
                    }
                    if submitted { Text(q.note).foregroundStyle(.secondary) }
                }
            }
            if !submitted {
                Button("交卷") {
                    submitted = true
                    journal.log("精读", correct: correct, count: story.quiz.count, article: story.id)
                }.disabled(answers.count != story.quiz.count)
            }
        }.navigationTitle("阅读测试").navigationBarTitleDisplayMode(.inline)
    }
}

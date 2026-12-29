import SwiftUI

struct TrainingHome: View {
    let store: StudyStore
    let account: AccountSession
    var arcade = false
    @Environment(\.studyAppearance) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @State private var metadata: [OfficialWordMeta] = []
    @State private var loadedBook: Int32?
    @State private var day = ReadingLibrary.day()
    @State private var loading = false
    @State private var incomplete = false

    private var journal: TrainingJournal { store.training }
    private var profile: ReadingProfile {
        ReadingProfile(state: store.state, plan: account.planIsCurrent ? account.plan : nil,
                       metadata: loadedBook == account.plan?.bookId ? metadata : [], guest: !account.signedIn)
    }

    var body: some View {
        let reader = profile
        let stories = reader.recommendations(day: day, finished: journal.records.finished)
        Group {
            if arcade {
                ArcadeDirectory(day: day, stories: stories, profile: reader, records: journal.records,
                                loading: loading, incomplete: incomplete) { target in
                    destination(target, reader: reader, stories: stories)
                }
            } else {
                standard(reader: reader, stories: stories)
            }
        }
        .refreshable { await account.refresh(); await updateWords() }
        .task(id: "\(account.plan?.bookId ?? 0)-\(account.plan?.recordVersion ?? 0)-\(day)") {
            if account.signedIn && !account.planIsCurrent { await account.refresh() }
            await updateWords()
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                day = ReadingLibrary.day()
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
            }
        }
        .alert("训练记录", isPresented: Binding(get: { journal.error != nil }, set: { if !$0 { journal.error = nil } })) {
            Button("好") { journal.error = nil }
        } message: { Text(journal.error ?? "") }
    }

    private func standard(reader: ReadingProfile, stories: [StudyReading]) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    HStack {
                        Text("每日外刊精读").font(.title2.bold())
                        if loading { ProgressView().controlSize(.small) }
                        Spacer()
                        NavigationLink("全部文章") { readingLibrary(reader) }.font(.subheadline)
                    }
                    VStack(spacing: 0) {
                        ForEach(stories) { article in
                            if article.id != stories.first?.id { Divider().padding(.leading, 14) }
                            NavigationLink {
                                ArticleReader(story: article, profile: reader, journal: journal)
                            } label: { storyRow(article, profile: reader) }
                                .buttonStyle(.plain).accessibilityIdentifier("training.article")
                        }
                    }.background(theme.homeSurface(in: scheme), in: RoundedRectangle(cornerRadius: 24))
                    Text(incomplete ? "部分词卡未能读取，覆盖率仅按已核对的词条估算。" :
                         (reader.verified ? "覆盖率按已匹配的账号已学词占全文不同词头的比例计算。未核对的词不会计为已学。" :
                          (account.signedIn ? "等待账号计划更新，暂时无法核对覆盖率。" : "覆盖率依据本机学习记录估算。登录后按当前词书核对。")))
                        .font(.caption).foregroundStyle(.secondary)
                    shelf("听力与阅读") {
                        entry("四六级听力", "headphones", "真题音轨 · A–B 循环", "listening") {
                            destination(.listening, reader: reader, stories: stories)
                        }
                        entry("真题阅读", "doc.text.magnifyingglass", "选词 · 匹配 · 仔细阅读", "exam") {
                            destination(.exam, reader: reader, stories: stories)
                        }
                        entry("单词与整句听写", "ear", "听音输入 · 逐词核对", "dictation") {
                            destination(.dictation, reader: reader, stories: stories)
                        }
                        entry("每日长难句", "text.alignleft", "每天 3 句 · 主干拆解", "syntax") {
                            destination(.syntax, reader: reader, stories: stories)
                        }
                    }
                    shelf("辨析与表达") {
                        entry("智能易混词本", "arrow.left.arrow.right", "\(journal.records.pairs.count) 对 · 强化辨析", "confusion") {
                            destination(.confusion, reader: reader, stories: stories)
                        }
                        entry("四六级翻译", "character.book.closed", "汉译英 · 语法检查", "translation") {
                            destination(.translation, reader: reader, stories: stories)
                        }
                        entry("作文素材库", "bookmark", "按主题收藏表达", "writing") {
                            destination(.writing, reader: reader, stories: stories)
                        }
                        entry("跟读评分", "waveform", "发音 · 流畅度 · 重音", "speaking") {
                            destination(.speaking, reader: reader, stories: stories)
                        }
                    }
                    shelf("词汇进阶") {
                        entry("熟词僻义", "text.magnifyingglass", "语境辨义 · 错题重练", "context") {
                            destination(.context, reader: reader, stories: stories)
                        }
                        entry("多语境记忆", "rectangle.on.rectangle", "同一个词 · 两种用法", "contexts") {
                            destination(.contexts, reader: reader, stories: stories)
                        }
                        entry("专项强化", "scope", "犹豫 · 听辨 · 回忆", "targeted") {
                            destination(.targeted, reader: reader, stories: stories)
                        }
                        entry("高频搭配", "text.word.spacing", "中文选搭配 · 10 题", "phrases") {
                            destination(.phrases, reader: reader, stories: stories)
                        }
                        entry("近音词辨析", "waveform", "听音选词 · 音标对照", "sounds") {
                            destination(.sounds, reader: reader, stories: stories)
                        }
                        entry("词根词缀网络", "point.3.connected.trianglepath.dotted", "沿词基探索派生词", "network") {
                            destination(.network, reader: reader, stories: stories)
                        }
                    }
                    shelf("备考与精听") {
                        entry("四六级冲刺", "calendar.badge.clock", "真题覆盖 · 30 天计划", "sprint") {
                            destination(.sprint, reader: reader, stories: stories)
                        }
                        entry("每日翻译", "text.bubble", "每日一句 · 对照译文", "dailyTranslation") {
                            destination(.dailyTranslation, reader: reader, stories: stories)
                        }
                        entry("写作替换词", "pencil.and.list.clipboard", "输入句子 · 选择表达", "alternatives") {
                            destination(.alternatives, reader: reader, stories: stories)
                        }
                        entry("本机逐句精听", "captions.bubble", "导入音频 · 逐词高亮", "localListening") {
                            destination(.localListening, reader: reader, stories: stories)
                        }
                    }
                    Text("英语训练记录只保存在当前账号的本机空间，不提交到官方学习计划。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: 640).padding(18).frame(maxWidth: .infinity)
            }
            .navigationTitle("英语训练")
            .background(theme.homeCanvas(in: scheme).ignoresSafeArea())
        }
    }

    @ViewBuilder private func destination(_ target: ArcadeActivity, reader: ReadingProfile,
                                          stories: [StudyReading]) -> some View {
        switch target {
        case .history: trainingRecords
        case .allArticles: readingLibrary(reader)
        case .article(let id):
            if let story = ReadingLibrary.all.first(where: { $0.id == id }) {
                ArticleReader(story: story, profile: reader, journal: journal)
            }
        case .weak, .duel:
            ArcadeChallenge(store: store, words: practiceWords, book: account.plan?.bookId, duel: target == .duel)
        case .listening:
            if account.signedIn { ListeningLibrary(account: account) }
            else { ContentUnavailableView("请先在「今天」登录", systemImage: "headphones",
                description: Text("登录后可读取百词斩官方四六级听力目录。")) }
        case .exam:
            ExamReadingList(journal: journal)
        case .dictation:
            DictationView(words: practiceWords, stories: stories, journal: journal)
        case .syntax:
            SyntaxTraining(stories: stories, journal: journal)
        case .confusion:
            ConfusionView(journal: journal)
        case .translation:
            TranslationDrill(journal: journal)
        case .writing:
            WritingLibrary(journal: journal)
        case .speaking:
            ShadowPractice(lines: stories.flatMap(\.sentences), journal: journal)
        case .context:
            ContextPractice(journal: journal)
        case .contexts:
            ContextPairs(journal: journal, preferred: Set(practiceWords.map(\.key)))
        case .targeted:
            TargetedPractice(words: practiceWords, journal: journal, audio: store.state.allowsReplay)
        case .phrases:
            SkillPractice(mode: .phrase, words: practiceWords, journal: journal, playable: store.state.allowsReplay)
        case .sounds:
            SkillPractice(mode: .sound, words: practiceWords, journal: journal, playable: store.state.allowsReplay)
        case .network:
            WordNetwork(words: practiceWords, playable: store.state.allowsReplay)
        case .sprint:
            ExamCoach(store: store, profile: reader, words: practiceWords)
        case .dailyTranslation:
            DailyTranslation(journal: journal, band: ExamGoal.read(UserDefaults.standard.string(forKey: "study.examGoal") ?? "")?.level == "六级" ? 6 : 4)
        case .alternatives:
            WritingAlternatives()
        case .localListening:
            LocalListening()
        }
    }

    private func readingLibrary(_ reader: ReadingProfile) -> some View {
        List {
            Section("精读与导读") {
                ForEach(ReadingLibrary.all) { article in
                    NavigationLink {
                        ArticleReader(story: article, profile: reader, journal: journal)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(article.name)
                            Text("\(article.source) · \(article.type)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("拓展阅读 · 在原站打开") {
                Link("BBC Learning English", destination: URL(string: "https://www.bbc.co.uk/learningenglish/")!)
                Link("VOA Learning English", destination: URL(string: "https://learningenglish.voanews.com/")!)
                Link("The Guardian", destination: URL(string: "https://www.theguardian.com/international")!)
                Link("The Conversation", destination: URL(string: "https://theconversation.com/")!)
            }
        }.navigationTitle("精读文库")
    }

    private var trainingRecords: some View {
        let stats = journal.records.days[day] ?? TrainingRecords.Daily()
        let done = journal.records.finished.values.filter { $0 == day }.count
        return List {
            Section("今天") {
                LabeledContent("精读测验完成", value: "\(done) 篇")
                LabeledContent("客观题答对", value: "\(stats.correct) / \(stats.attempts)")
                ForEach(stats.categories.keys.sorted(), id: \.self) { key in
                    LabeledContent(key, value: "\(stats.categories[key] ?? 0) 次")
                }
            }
            Section("近 7 天 · 答对 / 作答") {
                ForEach(0..<7, id: \.self) { offset in
                    let item = journal.records.days[day - offset] ?? TrainingRecords.Daily()
                    let date = Calendar.current.date(byAdding: .day, value: -offset, to: .now) ?? .now
                    LabeledContent(date.formatted(.dateTime.month().day()), value: "\(item.correct) / \(item.attempts)")
                }
            }
        }.navigationTitle("训练记录")
    }

    private func shelf<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold()).foregroundStyle(theme.ink)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 290 : 142), spacing: 12)],
                      spacing: 12, content: content)
        }
    }

    private var practiceWords: [VocabularyWord] {
        let current = store.state.words.filter { !account.signedIn || $0.bookID == account.plan?.bookId }
        let fetched = loadedBook == account.plan?.bookId ? metadata.map { $0.wordCard() } : []
        return current + fetched
    }

    private func updateWords() async {
        guard account.planIsCurrent, let plan = account.plan else { metadata = []; return }
        let learned = MemoryScope.studied.topics(in: plan.selection)
        let known = Set(store.state.words.filter { $0.bookID == plan.bookId }.compactMap(\.topicID))
        let missing = (learned + Array(plan.selection.due.prefix(20))).filter { !known.contains($0) }
        loading = true
        incomplete = false
        defer { loading = false }
        do {
            let ids = Array(missing.prefix(80))
            let fresh: [OfficialWordMeta]
            if ids.isEmpty { fresh = [] }
            else { fresh = try await account.memoryWords(book: plan.bookId, topics: ids) }
            try Task.checkCancellation()
            guard account.plan?.bookId == plan.bookId else { return }
            metadata = fresh
            loadedBook = plan.bookId
            incomplete = fresh.count < missing.count
        } catch { if !Task.isCancelled { incomplete = true } }
    }

    private var header: some View {
        let stats = journal.records.days[day] ?? TrainingRecords.Daily()
        let done = journal.records.finished.values.filter { $0 == day }.count
        return NavigationLink { trainingRecords } label: {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Text("今日训练").font(.headline)
                    Text("精读 \(done) 篇   ·   答对 \(stats.correct) / \(stats.attempts) 题")
                        .font(.subheadline).monospacedDigit()
                }
                Spacer()
                Image(systemName: "chart.bar").font(.title2)
                Image(systemName: "chevron.right").font(.caption.bold())
            }
            .padding(20)
            .foregroundStyle(.primary)
            .background(LinearGradient(colors: [theme.accent.opacity(0.23), theme.accent.opacity(0.06)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 24))
        }.buttonStyle(.plain)
    }

    private func storyRow(_ story: StudyReading, profile: ReadingProfile) -> some View {
        let cover = profile.coverage(story)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(story.band == 4 ? "四级" : "六级") · \(story.tag)").foregroundStyle(theme.accent)
                Spacer()
                Text("\(story.source) · \(story.type)").foregroundStyle(.secondary)
            }.font(.caption.weight(.medium))
            Text(story.title).font(.system(.title3, design: .serif, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text(story.name).font(.subheadline)
            HStack {
                Text(profile.statuses.isEmpty ? "覆盖率待核对" : "覆盖率 \(cover.percent)% · \(cover.known)/\(cover.total) 词")
                if cover.hits > 0 { Text("今日学过 \(cover.hits) 词").foregroundStyle(theme.accent) }
                Spacer()
                Image(systemName: journal.records.finished[story.id] == nil ? "chevron.right" : "checkmark.circle.fill")
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
    }

    private func entry<V: View>(_ name: String, _ icon: String, _ sub: String, _ code: String,
                                @ViewBuilder content: () -> V) -> some View {
        NavigationLink { content() } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).foregroundStyle(theme.accent).font(.title2.weight(.medium))
                Text(name).font(.headline).foregroundStyle(theme.ink)
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading).padding(13)
            .background(theme.homeSurface(in: scheme), in: RoundedRectangle(cornerRadius: 24))
        }.buttonStyle(.plain).accessibilityIdentifier("training." + code)
    }
}

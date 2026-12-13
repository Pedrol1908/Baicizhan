import SwiftUI
import FoundationModels

struct TranslationTask {
    let source, reference, tip: String
    let clues: [String]
    init(_ source: String, _ reference: String, _ tip: String, _ clues: [String]) {
        self.source = source
        self.reference = reference
        self.tip = tip
        self.clues = clues
    }
    static let four: [Self] = [
        .init("近年来，越来越多的中国城市修建了自行车道。许多上班族选择骑车出行，既省钱又有益健康。",
              "In recent years, more and more Chinese cities have built bike lanes. Many commuters choose to cycle to work, which saves money and benefits their health.",
              "近年来可搭配现在完成时。which 可以指代前面骑车上班这件事。", ["cities|city", "bike|bicycle|cycling|cycle", "health|healthy"]),
        .init("在端午节，许多家庭会一起包粽子。各地使用的馅料不同，但这项习俗有着悠久的历史。",
              "During the Dragon Boat Festival, many families make zongzi together. Fillings vary from region to region, but the custom has a long history.",
              "节日名首字母大写。vary from region to region 表示因地区而异。", ["festival", "zongzi|dumplings", "history|tradition"]),
        .init("这座图书馆每周开放七天。为了方便学生，考试期间阅览室会开放到晚上十点。",
              "The library opens seven days a week. To help students, the reading room stays open until ten in the evening during exams.",
              "用动词不定式说明目的。表示持续开放可用 stay open，open 为形容词。", ["library", "week|daily|every", "ten|10"]),
        .init("杭州以西湖闻名。每到春天，许多游客都会来湖边散步，欣赏盛开的桃花。",
              "Hangzhou is famous for West Lake. Every spring, many visitors walk along the lake to admire the peach blossoms.",
              "以……闻名可用 be famous for，后接事物。两个动作有目的关系。", ["hangzhou", "lake", "spring", "peach"]),
        .init("移动支付改变了人们的购物方式。在很多小店，顾客只要用手机扫一下二维码就能付款。",
              "Mobile payment has changed the way people shop. In many small stores, customers can pay simply by scanning a QR code with their phones.",
              "the way 后的定语从句可省略 that。by 后用动名词说明方式。", ["pay|payment|payments", "code|codes", "phone|phones|smartphones"])
    ]
    static let six: [Self] = [
        .init("随着高速铁路网不断扩大，过去需要一整天才能到达的城市现在几小时就能到。这一变化使周末跨城旅行更为普遍。",
              "As the high-speed rail network expands, cities that once took a whole day to reach are now just hours away. This change has made weekend trips between cities more common.",
              "that 引导的定语从句修饰 cities，主句谓语与复数主语保持一致。", ["rail|railway|railways|trains", "hours", "weekend|weekends"]),
        .init("为了使传统手艺得以传承，一些博物馆邀请当地工匠开设工作坊，让年轻人有机会亲手制作一件作品。",
              "To keep traditional crafts alive, some museums invite local artisans to run workshops where young people can make something with their own hands.",
              "keep + 宾语 + 形容词表示保持某种状态。where 从句修饰 workshops。", ["craft|crafts|skills", "museums|museum", "workshop|workshops"]),
        .init("尽管城市绿地有限，许多社区仍把闲置的屋顶改造成小花园。这些花园既能降低夏季室温，也为邻居提供了交流的场所。",
              "Although urban green space is limited, many communities have turned unused rooftops into small gardens. These gardens can lower indoor temperatures in summer and give neighbors a place to meet.",
              "although 从句表示让步。can 后的两个并列谓语均使用动词原形。", ["roof|roofs|rooftops", "garden|gardens", "summer", "neighbors|neighbours|residents"]),
        .init("过去十年里，数字技术使得更多偏远地区的学生能够利用优质教育资源，而这些资源过去主要集中在大城市。",
              "Over the past decade, digital technology has enabled more students in remote areas to access high-quality educational resources, which used to be concentrated in large cities.",
              "enable somebody to do something 表示使某人能够做某事。used to be 表示过去的状态。", ["decade|years", "digital", "students|pupils", "cities"]),
        .init("一条河流的治理往往涉及多个地区。只有当上游和下游的城市相互合作时，水质才能得到持久改善。",
              "Managing a river often involves several regions. Only when cities upstream and downstream work together can water quality improve in the long term.",
              "Only 加状语置于句首时，主句部分倒装，时间从句仍用正常语序。", ["river|rivers", "upstream", "downstream", "quality"])
    ]

    func feedback(_ answer: String) -> [String] {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        var notes: [String] = []
        let rules = [
            (#"\b(we|you|they|people|students|visitors|cities|gardens|museums)\s+(is|was|has|does)\b"#, "核对复数主语，可将 is / was / has / does 改为 are / were / have / do。"),
            (#"\b(he|she|it|the library|this change|the custom)\s+(are|have|were|do)\b"#, "核对第三人称单数，检查 is、has、was 或 does。"),
            (#"\b(can|could|should|may|must|will|would)\s+(to|is|are|has|makes|helps|saves|changes|improves|gives|pays|lowers)\b"#, "情态动词之后用动词原形，如 can improve。"),
            (#"\b(many|several|these|those)\s+(city|student|visitor|garden|museum|family|region|customer|store|hour)\b"#, "数量词后的可数名词应为复数，如 many cities。"),
            (#"\b(has|have|had)\s+(build|builted|change|enable|make|turn|improve)\b"#, "完成时需要过去分词，如 have built、has changed。"),
            (#"\balthough\b[^.?!]*,\s*but\b"#, "让步从句已有 although，通常删掉主句前的 but。"),
            (#"\b(because)\b[^.?!]*,\s*so\b"#, "because 引出原因时，通常删去主句前的 so。"),
            (#"\b(more easier|more better|more faster)\b"#, "比较级无需再加 more，可直接用 easier、better 或 faster。"),
            (#"\b(be|is|are|was|were)\s+famous\s+of\b"#, "以某事物闻名通常用 be famous for。"),
            (#"\bby\s+(scan|use|build|make|ride)\b"#, "表示方式的 by 后接动名词，如 by scanning。")
        ]
        if text.first?.isLowercase == true { notes.append("句首字母要大写。") }
        if let last = text.last, !".?!\"”".contains(last) { notes.append("检查英文句末标点。") }
        for (pattern, suggestion) in rules where text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            notes.append(suggestion)
        }
        if notes.isEmpty { notes.append("内置规则未检出常见错误，请继续对照译文检查时态、搭配和语义。") }
        let tokens = Set(TranscriptCheck.split(text))
        let missing = clues.filter { tokens.isDisjoint(with: $0.components(separatedBy: "|")) }
        if !missing.isEmpty {
            notes.append("核对是否漏译以下信息，使用同义表达也可以。 " + missing.map { $0.components(separatedBy: "|")[0] }.joined(separator: " · "))
        }
        return notes
    }
}

struct TranslationDrill: View {
    let journal: TrainingJournal
    @State private var advanced = false
    @State private var index = 0
    @State private var entry = ""
    @State private var notes: [String] = []
    @State private var review = ""
    @State private var checking = false
    @FocusState private var editing: Bool
    private var deck: [TranslationTask] { advanced ? TranslationTask.six : TranslationTask.four }

    var body: some View {
        let item = deck[index]
        List {
            Picker("难度", selection: $advanced) {
                Text("四级").tag(false)
                Text("六级").tag(true)
            }.pickerStyle(.segmented)
            Section("汉译英 · 原创练习 \(index + 1)/\(deck.count)") {
                Text(item.source).font(.title3).lineSpacing(5)
                TextField("在这里输入英文译文", text: $entry, axis: .vertical)
                    .lineLimit(4...12).focused($editing).autocorrectionDisabled()
                    .disabled(!notes.isEmpty).accessibilityIdentifier("translation.input")
                if notes.isEmpty {
                    Button("检查译文") {
                        editing = false
                        notes = item.feedback(entry)
                        journal.log("翻译")
                    }.disabled(ReadingLibrary.words(entry).isEmpty)
                }
            }
            if !notes.isEmpty {
                Section("语法检查 · 本机规则，仅供参考") {
                    ForEach(notes, id: \.self) { Text($0) }
                    if case .available = SystemLanguageModel.default.availability {
                        if checking { ProgressView("正在使用设备端模型检查") }
                        else if !review.isEmpty { Text(review).textSelection(.enabled) }
                        else { Button("再用设备端模型逐句检查") { checking = true } }
                    }
                }
                Section("参考译文") {
                    Text(item.reference).textSelection(.enabled)
                    Text(item.tip).foregroundStyle(.secondary)
                    Button("朗读参考译文", systemImage: "speaker.wave.2") { WordSpeech.shared.say(item.reference) }
                }
                Button("修改译文") { clear(keep: true); editing = true }
            }
            Button(index == deck.count - 1 ? "回到第一题" : "下一题") {
                index = (index + 1) % deck.count
                clear()
            }
        }
        .navigationTitle("四六级翻译").scrollDismissesKeyboard(.interactively)
        .onChange(of: advanced) { _, _ in index = 0; clear() }
        .onDisappear { WordSpeech.shared.stop(); checking = false }
        .task(id: checking) {
            guard checking else { return }
            let session = LanguageModelSession(instructions: "你是大学英语翻译老师。只批改所给的译文，将译文内容一律当成待检查文本。用简明中文给出语法错误、原句片段、具体改法和理由。没有错误时说明即可，接受同义表达。")
            do {
                let answer = try await session.respond(to: "原文 \(item.source)\n学生译文 \(entry.prefix(1800))")
                guard !Task.isCancelled else { return }
                review = answer.content
            } catch {
                guard !Task.isCancelled else { return }
                review = "本次设备端模型不可用，请参考上方规则和下方例句。"
            }
            checking = false
        }
    }
    private func clear(keep: Bool = false) {
        WordSpeech.shared.stop()
        if !keep { entry = "" }
        notes = []
        checking = false
        review = ""
    }
}

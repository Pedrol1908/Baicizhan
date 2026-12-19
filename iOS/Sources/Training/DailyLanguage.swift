import SwiftUI

struct DailyTranslation: View {
    let journal: TrainingJournal
    var band: Int
    @State private var answer = ""
    @State private var revealed = false
    @State private var marked = false
    @FocusState private var typing: Bool
    private var tasks: [TranslationTask] { band == 4 ? TranslationTask.four : TranslationTask.six }

    static func prompt(day: Int, source: [TranslationTask]) -> (String, String, String) {
        var lines = [(String, String, String)]()
        for item in source {
            let zh = item.source.split(separator: "。")
            let en = item.reference.components(separatedBy: ". ").filter { !$0.isEmpty }
            if !zh.isEmpty, zh.count == en.count {
                for (a,b) in zip(zh,en) { lines.append((String(a) + "。", b.hasSuffix(".") ? b : b + ".", item.tip)) }
            } else { lines.append((item.source, item.reference, item.tip)) }
        }
        guard !lines.isEmpty else { return ("","","") }
        return lines[((day % lines.count) + lines.count) % lines.count]
    }

    var body: some View {
        let item = Self.prompt(day: ReadingLibrary.day(), source: tasks)
        List {
            Section("今日一句 · \(band == 4 ? "四级" : "六级")") {
                Text(item.0).font(.title3.weight(.semibold))
                TextField("写下你的英译", text: $answer, axis: .vertical).lineLimit(3...8)
                    .focused($typing).keyboardType(.asciiCapable)
                Button("对照参考译文") { typing = false; revealed = true }.disabled(ReadingLibrary.words(answer).isEmpty)
            }
            if revealed {
                Section("参考表达 · 译法不唯一") {
                    Text(item.1).textSelection(.enabled)
                    Text(item.2).font(.subheadline).foregroundStyle(.secondary)
                    Button("朗读参考译文", systemImage: "speaker.wave.2") { WordSpeech.shared.say(item.1) }
                    Button(marked ? "已记录" : "完成今日翻译") {
                        if !marked { marked = true; journal.log("每日翻译") }
                    }.disabled(marked)
                }
            }
            NavigationLink("继续练习整段翻译") { TranslationDrill(journal: journal) }
        }.navigationTitle("每日翻译").toolbar(.hidden, for: .tabBar).onDisappear { WordSpeech.shared.stop() }
    }
}

struct WritingAlternatives: View {
    static let choices = [
        ["important","essential","强调不可或缺","Clean water is essential for public health."],
        ["important","significant","强调影响显著","The policy had a significant impact on housing."],
        ["good","beneficial","表示对某人或某事有益","Regular exercise is beneficial to mental health."],
        ["bad","harmful","明确指出损害","Long hours can be harmful to health."],
        ["many","numerous","接可数名词，较正式","Numerous studies have examined this effect."],
        ["very big","substantial","强调数量、程度可观","The project requires substantial investment."],
        ["show","indicate","数据或证据表明，保留推断空间","The results indicate a gradual recovery."],
        ["think","argue","明确提出并论证观点","Some researchers argue that access matters more than cost."],
        ["help","facilitate","使某个过程更容易，后接名词","Shared tools facilitate collaboration."],
        ["solve","address","着手处理，未必已经解决","The city must address the housing shortage."],
        ["get","obtain","经努力获得资料或许可","They obtained permission to interview students."],
        ["use","adopt","采用方法或政策","Schools can adopt a flexible approach."],
        ["more and more","a growing number of","接可数名词复数","A growing number of students work part time."],
        ["because of","owing to","强调原因，后接名词短语","The event was postponed owing to heavy rain."],
        ["make better","improve","直接接宾语","Better lighting can improve road safety."],
        ["change","transform","强调根本性变化","Digital tools have transformed the workplace."],
        ["so","therefore","引出逻辑结论，可置句首","The sample was small. Therefore, caution is needed."],
        ["in the end","ultimately","强调最终结果","The decision ultimately rests with local residents."],
        ["but","however","连接两个独立句时注意标点","The idea is appealing. However, it is expensive."],
        ["lead to","contribute to","仅为原因之一","Poor sleep can contribute to anxiety."]
    ]
    @State private var draft = ""
    var body: some View {
        List {
            Section {
                TextField("输入英文句子或单词", text: $draft, axis: .vertical)
                    .textInputAutocapitalization(.never).lineLimit(2...6)
            } footer: { Text("按完整单词和短语匹配。结合例句判断语气、词性和搭配。") }
            let normalized = " " + ReadingLibrary.words(draft).joined(separator: " ") + " "
            let hits = Self.choices.filter { draft.isEmpty || normalized.contains(" " + $0[0] + " ") }
            if hits.isEmpty { Text("暂时没有匹配，清空输入可查看全部表达。").foregroundStyle(.secondary) }
            ForEach(hits, id: \.self) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(row[0]) → \(row[1])").font(.headline).foregroundStyle(.tint)
                    Text(row[2]).font(.callout)
                    Text(row[3]).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                }.padding(.vertical, 4)
            }
        }.navigationTitle("写作替换词").toolbar(.hidden, for: .tabBar).scrollDismissesKeyboard(.interactively)
    }
}

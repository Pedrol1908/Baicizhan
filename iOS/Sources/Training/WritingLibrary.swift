import SwiftUI

struct WritingPhrase: Identifiable {
    let topic, phrase, gloss, example: String
    var id: String { phrase }
    init(_ topic: String, _ phrase: String, _ gloss: String, _ example: String) {
        self.topic = topic
        self.phrase = phrase
        self.gloss = gloss
        self.example = example
    }
    static let all: [Self] = [
        .init("开篇与论点", "Few would dispute that …", "很少有人会否认……", "Few would dispute that affordable housing matters to young families."),
        .init("开篇与论点", "What matters most is whether …", "最重要的是能否……", "What matters most is whether students can apply what they learn."),
        .init("开篇与论点", "The question of how to …", "如何……这一问题", "The question of how to protect personal data deserves more attention."),
        .init("开篇与论点", "There is a growing awareness of …", "人们越来越意识到……", "There is a growing awareness of the cost of food waste."),
        .init("论证与转折", "A case in point is …", "一个恰当的例子是……", "A case in point is the rapid growth of online libraries."),
        .init("论证与转折", "Much of … can be attributed to …", "……在很大程度上可归因于……", "Much of the progress can be attributed to better teacher training."),
        .init("论证与转折", "While it is true that …, …", "尽管……属实，……", "While it is true that online courses are convenient, they require self-discipline."),
        .init("论证与转折", "This is particularly true of …", "这对……尤其适用", "This is particularly true of students who work part-time."),
        .init("教育与成长", "bridge the gap between … and …", "缩小……与……之间的差距", "Internships can bridge the gap between theory and practice."),
        .init("教育与成长", "cultivate a habit of …", "培养……的习惯", "Students can cultivate a habit of checking sources."),
        .init("教育与成长", "learn at one's own pace", "按自己的节奏学习", "Recorded lectures allow students to learn at their own pace."),
        .init("教育与成长", "gain first-hand experience of …", "获得……的亲身经验", "Volunteers gain first-hand experience of community work."),
        .init("科技与社会", "make … accessible to …", "使……可以为……所用", "Digital archives make rare books accessible to a wider audience."),
        .init("科技与社会", "raise concerns about …", "引发对……的担忧", "Facial recognition raises concerns about privacy."),
        .init("科技与社会", "keep pace with …", "跟上……的发展", "Regulations must keep pace with technological change."),
        .init("科技与社会", "have far-reaching implications for …", "对……产生深远影响", "Remote work has far-reaching implications for urban planning."),
        .init("环境与生活", "reduce reliance on …", "减少对……的依赖", "Reliable buses can reduce reliance on private cars."),
        .init("环境与生活", "come at the expense of …", "以牺牲……为代价", "Economic growth should never come at the expense of clean air."),
        .init("环境与生活", "be vulnerable to …", "容易受到……的影响", "Coastal communities are vulnerable to rising sea levels."),
        .init("环境与生活", "take a toll on …", "对……造成损害", "Long hours at a desk can take a toll on our health."),
        .init("建议与收尾", "One practical step would be to …", "一个可行的做法是……", "One practical step would be to extend library hours."),
        .init("建议与收尾", "Only by … can we …", "只有通过……我们才能……", "Only by listening to residents can we design better public spaces."),
        .init("建议与收尾", "It is up to … to …", "应由……负责……", "It is up to schools to give every child a chance to read."),
        .init("建议与收尾", "In the long run, …", "从长远来看……", "In the long run, small daily changes can make a significant difference.")
    ]
}

struct WritingLibrary: View {
    let journal: TrainingJournal
    @State private var search = ""
    @State private var onlySaved = false
    @State private var category = "全部"
    @State private var copied: String?
    private var filtered: [WritingPhrase] {
        WritingPhrase.all.filter { item in
            (!onlySaved || journal.records.favorites.contains(item.id)) &&
            (category == "全部" || category == item.topic) &&
            (search.isEmpty || [item.topic, item.phrase, item.gloss, item.example].joined(separator: " ").localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        List {
            Picker("主题", selection: $category) {
                Text("全部").tag("全部")
                ForEach(Set(WritingPhrase.all.map(\.topic)).sorted(), id: \.self) { topic in Text(topic).tag(topic) }
            }
            Toggle("只看收藏", isOn: $onlySaved)
            if filtered.isEmpty { ContentUnavailableView("暂无相关素材", systemImage: "bookmark") }
            ForEach(filtered) { item in
                let saved = journal.records.favorites.contains(item.id)
                Section(item.topic) {
                    Text(item.phrase).font(.headline).textSelection(.enabled)
                    Text(item.gloss)
                    Text(item.example).foregroundStyle(.secondary).textSelection(.enabled)
                    HStack {
                        Button(saved ? "已收藏" : "收藏", systemImage: saved ? "bookmark.fill" : "bookmark") {
                            journal.update { data in
                                if saved { data.favorites.remove(item.id) } else { data.favorites.insert(item.id) }
                            }
                        }
                        Spacer()
                        Button("朗读", systemImage: "speaker.wave.2") { WordSpeech.shared.say(item.example) }
                        Spacer()
                        Button(copied == item.id ? "已复制" : "复制", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = item.example
                            copied = item.id
                        }
                    }.buttonStyle(.borderless).font(.subheadline)
                }
            }
        }
        .searchable(text: $search, prompt: "搜索句式、主题或中文释义")
        .navigationTitle("作文素材库").onDisappear { WordSpeech.shared.stop() }
    }
}

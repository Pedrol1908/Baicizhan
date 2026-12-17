import Foundation

/// Local learning cues. Letter groups below are visual anchors, not etymologies.
enum MemoryCue {
    struct Contrast {
        let a, b, line: String
        init(_ a: String, _ b: String, _ line: String) {
            self.a = a
            self.b = b
            self.line = line
        }
    }

    static let contrasts: [Contrast] = [
        .init("depiction", "description", "两个词都可指描写。depiction 常指画面或作品中的呈现，description 常指用语言描述。联想一幅画和一段解说。"),
        .init("affect", "effect", "affect 常作动词，指产生影响。effect 常作名词，指影响或结果。记 affect sleep 和 have an effect on sleep。"),
        .init("adapt", "adopt", "用 adapt to 表示适应新环境，用 adopt a plan 表示采纳计划。盯住中间的 a 和 o。"),
        .init("economic", "economical", "economic growth 说的是经济增长。economical 后面多了 al，想一辆省油的车。"),
        .init("accept", "except", "accept an offer 是接受提议，except me 是把我排除在外。看到 ex 想到出去。"),
        .init("advice", "advise", "advice 是一条建议里的名词，advise 是提出建议的动作。词尾分别读 /s/ 和 /z/。"),
        .init("access", "assess", "access 是进入或使用的机会，assess 是评估。把两个 c 想成两道打开的门。"),
        .init("adapt", "adept", "adapt to change 表示适应变化。be adept at 表示擅长做某事。"),
        .init("assure", "ensure", "assure someone 是向某人保证。ensure safety 是确保安全。先看后面接人还是结果。"),
        .init("ensure", "insure", "ensure success 是确保成功。insure a car 是给车投保，想到 insurance。"),
        .init("beside", "besides", "beside me 是在我身旁。besides me 是除我之外还有人，多一个 s 就再加一个。"),
        .init("borrow", "lend", "从自己的角度记方向。borrow from 是借进来，lend to 是借出去。"),
        .init("breath", "breathe", "take a breath 是吸一口气。末尾加 e 变成动作 breathe，试着慢慢呼吸。"),
        .init("complement", "compliment", "complement 让两样东西互补，想到 complete。compliment 是称赞，想象说出 I like it。"),
        .init("conscious", "conscience", "conscious 是有意识的。conscience 是良心，记 a clear conscience，问心无愧。"),
        .init("considerable", "considerate", "a considerable sum 是一大笔钱。a considerate friend 是体贴的朋友。"),
        .init("continual", "continuous", "continual 强调反复出现，像几次来电。continuous 强调连续不断，像一整段录音。"),
        .init("desert", "dessert", "沙漠 desert 只有一个 s。甜点 dessert 让人想吃两份，所以有两个 s。"),
        .init("efficient", "effective", "efficient 看用多少时间和资源，effective 看目标是否达成。省力和见效分开记。"),
        .init("emigrate", "immigrate", "emigrate from 从原居地迁出，immigrate to 迁入新国家。用 exit 和 in 记方向。"),
        .init("expand", "extend", "expand a business 是扩大规模，extend a deadline 是延长时间。"),
        .init("farther", "further", "farther 常指距离更远。further 还能指进一步，如 further research。"),
        .init("form", "from", "填表用 fill in a form，来自哪里用 come from。注意 o 和 r 的先后。"),
        .init("historic", "historical", "a historic event 是有历史意义的事件。historical records 是历史资料。"),
        .init("imply", "infer", "说话人 imply 暗示，听话人 infer 推断。想象信息从嘴巴传到耳朵。"),
        .init("later", "latter", "later 表示稍后。latter 有两个 t，想到两者中的后者。"),
        .init("lose", "loose", "lose 丢了一个 o，记作丢失。loose 有两个 o，留了更多空间，记作宽松。"),
        .init("personal", "personnel", "personal data 是个人资料。personnel 指全体人员，两个 n 像两个人并排站。"),
        .init("principal", "principle", "学校的 principal 是校长，也可表示主要的。principle 是做事遵循的原则。"),
        .init("quiet", "quite", "Be quiet 是请安静。quite good 是相当好，留意末尾 et 和 te 的顺序。"),
        .init("raise", "rise", "raise your hand 是举起手。the sun rises 是太阳自己升起。"),
        .init("respectful", "respective", "respectful 是表示尊敬的，respective 是各自的。记 their respective roles。"),
        .init("stationary", "stationery", "stationary 表示静止。stationery 是文具，e 让你想到 envelope 信封。"),
        .init("weather", "whether", "weather 问天气，whether 问是否。看到 whether … or … 就想两个选择。")
    ]

    private static let cues: [String: String] = [
        "fatal": "想象路口的警示牌。a fatal accident 是致命事故，a fatal mistake 是会毁掉整个计划的错误。",
        "forest": "把一棵树 tree 和整片森林 forest 放在一起。记 a forest of tall trees。",
        "metal": "敲一下金属杯，听到清脆的响声。a metal cup 里的 metal 表示金属。",
        "stale": "一片放久的 stale bread 已经不新鲜了。a stale joke 指老掉牙的笑话。",
        "fake": "想象真假两张票。a fake ticket 是假票，fake a signature 是伪造签名。",
        "affect": "想象噪声让人睡不好。Noise can affect sleep. 这里 affect 表示“影响”。",
        "effect": "先有 cause 原因，后有 effect 结果。把它们想成依次倒下的两张骨牌。",
        "adapt": "把中间的 a 想成 adjust 调整。记 adapt to a new school，调整自己适应新学校。",
        "adopt": "中间的 o 像张开的双臂。adopt a child 是收养孩子，adopt a method 是采用方法。",
        "economic": "把 economic 和 growth 连成一组，economic growth 就是经济增长。",
        "economical": "想象一辆很省油的车。an economical car 用更少的钱跑更远。",
        "notice": "想象公告栏上贴了一张 notice。你停下来看，便是 notice 到了它。",
        "gather": "想象散在桌上的纸被拢成一摞。gather information 也是把信息收集起来。",
        "steady": "想象手里端着满杯水，保持 steady pace，步子稳，水就不会洒。",
        "brief": "把一封长邮件缩成一句话，keep it brief 就是长话短说。",
        "settle": "想象杯底的沙子慢慢沉下来。争论也能平息，settle a dispute 就是解决争端。",
        "curious": "小猫探头看盒子里有什么。be curious about 表示对某事好奇。",
        "effort": "两个 f 像使劲向前的两条腿。make an effort 就是努力试一试。",
        "reduce": "想象音量条从十格降到三格。reduce noise 就是降低噪声。",
        "prepare": "出门前把书包收好。prepare for an exam 就是为考试做准备。",
        "borrow": "借进来用 borrow。记 borrow a book from a friend，从朋友那里借一本书。",
        "gentle": "微风只让树叶轻轻摇动。a gentle breeze 就是一阵和风。",
        "repeat": "想象点一下播放器的循环键。repeat after me 就是跟我再说一遍。",
        "compare": "把两张照片并排放，compare A with B，找一找差别。",
        "attempt": "登山前先迈出第一步。make an attempt 表示作一次尝试，不一定已经成功。",
        "patient": "在候诊室等候的病人是 a patient。耐心地等，用 be patient。",
        "focus": "调相机镜头直到主体清晰。focus on 就是把注意力对准它。",
        "improve": "把两次成绩放在一起看，分数提高了，就可以说 My score improved.",
        "respond": "看到一条消息，回一条消息。respond to a message 就是回复消息。",
        "stumble": "脚尖碰上台阶，身体一晃。stumble over a stone 就是被石头绊一下。",
        "voyage": "想象远洋轮船离开港口。a sea voyage 让你把这个词和长途航行连起来。",
        "achieve": "想象冲过终点线。achieve a goal 表示目标已经实现。",
        "approach": "想象火车正在靠站，the train is approaching。作名词还可以指解决问题的方法。",
        "avoid": "想象绕开一摊水。avoid doing something 表示避免做某事。",
        "benefit": "把 benefit from 连起来记。谁站在 from 前面，谁就是受益者。",
        "consider": "做决定前先停一下。consider doing something，考虑做某事。",
        "evidence": "想象侦探把线索摆上桌。a piece of evidence 就是一条证据。",
        "environment": "把自己画在纸中央，周围的空气、水、树木合在一起就是 environment。",
        "opportunity": "把两个 p 想成一扇正在打开的双开门。抓住机会用 seize an opportunity。",
        "prevent": "想象一道护栏挡住危险。prevent A from doing B，阻止 A 去做 B。",
        "provide": "想象递给同学一本书。provide someone with something，给某人提供某物。",
        "receive": "想象收件箱弹出新邮件。记住 c 后是 ei，拼成 receive。",
        "recommend": "推荐好东西时竖起两根大拇指。拼写只有一个 c，后面有两个 m。",
        "reliable": "约好时间总能到场的人值得依靠。把 rely on 和 reliable 连起来记。",
        "separate": "把单词看成 sep · a · rate，中间是 a。想象把两张粘住的纸分开。",
        "necessary": "想象一件必须带上的衬衫，一个衣领 c，两只袖子 ss。",
        "accommodate": "住宿需要两张床。这个词也有两组双写字母，cc 和 mm。",
        "schedule": "想象日历上的时间格。on schedule 表示按计划准时完成。",
        "significant": "看到开头的 sign，想象醒目的标志，提醒你这里有重要变化。",
        "sustainable": "从 sustain 维持想到 sustainable，能长久维持的，例如 sustainable development。",
        "available": "看到空位旁的 available，想到还有空位可以用。",
        "consequence": "先做决定，后看结果。face the consequences 就是面对后果。",
        "maintain": "给自行车定期打气，让它保持良好状态。maintain 既能指维护，也能指保持。",
        "opinion": "表达个人看法时先说 in my opinion，留意中间的 i。",
        "particular": "从一排书里指出特定的一本。in particular 可以用来强调其中一个。"
    ]

    static func tip(for word: VocabularyWord, against other: String? = nil) -> String {
        let key = word.key
        if let other {
            let second = VocabularyWord.normalized(other)
            if let contrast = contrasts.first(where: {
                ($0.a == key && $0.b == second) || ($0.b == key && $0.a == second)
            }) { return contrast.line }
            if let clue = difference(key, second) { return clue }
        }
        if let cue = cues[key] { return cue }
        if other == nil, let contrast = contrasts.first(where: { $0.a == key || $0.b == key }) { return contrast.line }
        if let example = word.example, let cue = context(word, sentence: example) { return cue }
        if let sense = ContextSense.byWord[key] { return sense.clue }
        let info = WordInsight.lookup(key)
        if let phrase = info.p?.first, phrase.count <= 64 {
            return "把「\(phrase)」作为一组来读。遮住 \(word.text)，根据搭配补出这个词。"
        }
        if let parts = info.m, !parts.isEmpty {
            return "按构词线索回想 \(word.text)，再默拼一遍。\(parts.joined(separator: " · "))"
        }
        if let base = info.f?["0"], base != key {
            return "先写出原形 \(base)，再看 \(word.text) 中发生变化的字母。"
        }
        let spelling = String(key.prefix(40))
        if let repeated = zip(spelling, spelling.dropFirst()).first(where: { $0.0.isLetter && $0.0 == $0.1 }) {
            return "留意双写的 \(repeated.0)\(repeated.0)。先读一遍 \(spelling)，再遮住单词，默写这两个相邻字母。"
        }
        if spelling.count >= 6, spelling.count <= 16, spelling.allSatisfy({ $0.isLetter }) {
            let cut = (spelling.count + 1) / 2
            return "分两段记拼写，\(spelling.prefix(cut)) · \(spelling.dropFirst(cut))。遮住后一段，回忆完整单词和词义。"
        }
        let gloss = word.studyMeaning.split(separator: "；").first.map { String($0.prefix(20)) }
        guard !spelling.isEmpty, let gloss, !gloss.isEmpty else { return "看一遍词形，合上词卡，再凭记忆写出单词并说出它的意思。" }
        return "想一个能体现「\(gloss)」的场景。遮住英文，先想起场景，再说出 \(spelling)。"
    }

    /// Only display evidence available for this card. Aggregate exam observations
    /// and original teaching examples are displayed separately.
    static func more(for word: VocabularyWord, primary: String, pastError: String?) -> [String] {
        let info = WordInsight.lookup(word.key)
        var rows: [String] = []
        if let other = pastError, other != word.key {
            let clue = tip(for: word, against: other)
            let detail = clue == primary ? "先分别说出两个词的意思，再回忆上次选错的原因。" : clue
            rows.append("上次误选 \(other) · \(detail)")
        }
        if let parts = info.m, !parts.isEmpty {
            let hint = parts.joined(separator: " · ")
            if !primary.contains(hint) { rows.append("构词提示 · " + hint) }
        }
        if let phrase = info.p?.first(where: { !primary.contains($0) && $0.count <= 64 }) {
            rows.append("常用搭配 · " + phrase)
        }
        if let item = ContextSense.byWord[word.key] {
            rows.append("换个语境 · \(item.en)\n\(item.zh)")
        }
        if let sample = info.g?.first { rows.append("义项样本 · " + sample) }
        if let family = info.d?.filter({ $0 != word.key }).prefix(2), !family.isEmpty {
            rows.append("关联词形 · " + family.joined(separator: "  /  "))
        }
        return rows
    }

    static func difference(_ first: String, _ second: String) -> String? {
        guard first != second, !first.isEmpty, !second.isEmpty, max(first.count, second.count) <= 24,
              first.allSatisfy(\.isLetter), second.allSatisfy(\.isLetter) else { return nil }
        let head = first.commonPrefix(with: second).count
        let limit = min(first.count, second.count) - head
        let tail = zip(first.reversed(), second.reversed()).prefix(limit).prefix(while: { $0.0 == $0.1 }).count
        guard head + tail >= 2, (head + tail) * 2 >= max(first.count, second.count) else { return nil }
        let a = first.dropFirst(head).dropLast(tail)
        let b = second.dropFirst(head).dropLast(tail)
        if a.isEmpty || b.isEmpty {
            return "\(a.isEmpty ? second : first) 比 \(a.isEmpty ? first : second) 多了「\(a.isEmpty ? b : a)」。遮住它再拼一次。"
        }
        return "从第 \(head + 1) 个字母看起。\(first) 这里是「\(a)」，\(second) 这里是「\(b)」。"
    }

    private static func context(_ word: VocabularyWord, sentence: String) -> String? {
        let words = sentence.split { !$0.isLetter && $0 != "'" && $0 != "’" && $0 != "-" }
        guard let i = words.firstIndex(where: { VocabularyWord.normalized(String($0)) == word.key }) else { return nil }
        let window = words[max(0, i - 1)..<min(i + 2, words.count)]
        let phrase = window.joined(separator: " ")
        guard window.count > 1, phrase.count <= 48 else { return nil }
        return "把例句里的「\(phrase)」连起来读。遮住 \(word.text)，用前后搭配回想它在句中的意思。"
    }
}

extension StudyRound {
    /// A feedback-only aid. Never expose the answer on a fresh prompt or its correction.
    var showMistakeTip: Bool {
        guard feedback?.correct == false, let question = current else { return false }
        return mode == .review || (mode == .learning && question.stage == 0)
    }

    var mistakenChoice: StudyChoice? {
        guard let feedback, !feedback.correct, let current, current.kind != .spelling else { return nil }
        return current.distractors.first { $0.value == feedback.response }
    }
}

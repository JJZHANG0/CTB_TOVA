import Foundation

enum Command: Equatable {
    case start, pause, resume, stop, exit, help, privacySummary, depth(Bool), readDepth, unlockTouch, replayBoard
    case cloudVision(Bool), narration(Bool), level(String), ask(String), find(String)

    // The phone can transcribe “嘿，偷王” as “嘿头王”. Share both
    // spellings across the local phrase model, recognition hints and routing.
    private static let wangNames = ["偷王", "头王"]
    static let wangAddresses = wangNames.flatMap { [$0, "嘿" + $0] }
    private static let names = wangNames + ["偷法", "托法", "他法", "脱法", "拖法", "头法", "托发", "tova", "托瓦", "头瓦", "托娃", "偷娃", "偷瓦", "头娃", "妥瓦", "托哇", "头哇", "陀瓦", "拖瓦", "拓瓦", "陶瓦"]
    // 头发 is a common noun. Only its addressed form is a wake phrase.
    private static let greetings = ["嘿", "嗨", "hey"]
    static let wakeWords = names + greetings.flatMap { greeting in
        (names + ["头发", "头花"]).map { greeting + $0 }
    }

    static let recognitionHints = wangAddresses + ["托瓦，重读路牌", "托瓦，重读标牌", "TOVA", "托瓦", "头瓦", "偷娃", "偷瓦", "嘿，偷娃", "托哇", "头哇", "嘿，托瓦", "嘿，头瓦", "嘿，头发", "Hey TOVA", "托瓦，开启空间感知", "TOVA 我前面有什么", "我的前面有什么", "我想找一下我的钥匙",
                                   "恢复感知", "开启感知", "开启空间理解", "恢复空间感知", "前面有什么", "给我播放周围环境",
                                   "托瓦，解锁", "托瓦，解除防误触", "托瓦，解锁屏幕", "关闭防误触", "解除锁定", "解除锁屏",
                                   "打开深度相机", "关闭深度相机", "读出中心距离",
                                   "托瓦，隐私政策", "朗读隐私摘要", "隐私协议", "安全与隐私",
                                   "帮我看看前面", "查看前面的东西", "从这里到那个门口要走多少步", "到门口还有几步", "门口离我有多远",
                                   "嘿，头发，暂停感知", "托瓦，帮我找手机", "你给我开启空间感知吧", "我该往左走还是往右走", "卫生间在哪里", "我想去吸烟区", "盲道", "斑马线", "路沿"]

    private var isDeviceControl: Bool {
        switch self {
        case .start, .pause, .resume, .stop, .level, .exit, .narration: return true
        // Don't recover touch unlocking from a guessed name or a lower-ranked ASR alternative.
        case .ask, .find, .cloudVision, .help, .privacySummary, .depth, .readDepth, .unlockTouch, .replayBoard: return false
        }
    }
    private static let noisyAddress = "嘿哈哈"
    // Observed Mandarin transcriptions of spoken English “Tova”. These common
    // words never open the mic window or authorize online services by themselves.
    // Voice requires independent audio evidence for these standalone forms.
    static let softWakeWords: Set<String> = ["抽啊", "托啊", "偷啊"]
    private static let misheardAddresses = ["抽啊", "托啊", "丑吧", "偷吧", "偷啊", "抽吧", "头发", "秋吧", "臭吧", "臭宝", "错啊", "头脑"]
    private static let wakeInitials = Set((wakeWords + misheardAddresses).compactMap(\.first))
    private static let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
    static func normalize(_ transcription: String) -> String {
        transcription.folding(options: .widthInsensitive, locale: nil).lowercased()
            .components(separatedBy: separators).joined()
    }

    // Standalone English calls must pass the acoustic check. A transcript
    // alone cannot distinguish /v/ from /w/ or a letter-by-letter spelling.
    static func needsWakeAudio(_ text: String) -> Bool {
        var words = normalize(text)
        if let greeting = greetings.first(where: words.hasPrefix) { words.removeFirst(greeting.count) }
        return words.hasPrefix("towa") || words.hasPrefix("tova") ||
            softWakeWords.contains(words) || ["托法", "偷法", "他法", "脱法", "拖法", "头法", "托发"].contains(words)
    }

    static func containsWakeExample(_ text: String) -> Bool {
        soundAlike(text).contains("托瓦") || normalize(text).contains("towa")
    }

    private static let sceneRequestPrefixes = ["麻烦你帮我", "麻烦你给我", "请你帮我", "请你给我", "麻烦帮我", "麻烦给我", "请帮我", "请给我", "麻烦你", "帮我", "给我", "请你", "麻烦", "请"]
    private static let sceneRequestVerbs = ["播放", "播报", "描述", "介绍", "看看", "说说", "讲讲", "说", "讲"]
    private static let sceneRequestTargets: Set<String> = ["周围", "周围环境", "周围的环境", "周围的情况", "周围有什么", "我周围的环境", "附近的环境", "当前环境", "当前的环境"]

    /// Match a whole request, so “播放周围环境的录音” remains a different question.
    private static func requestsSurroundings(_ words: String) -> Bool {
        var phrase = words[...]
        if let prefix = sceneRequestPrefixes.first(where: phrase.hasPrefix) { phrase = phrase.dropFirst(prefix.count) }
        if phrase.hasSuffix("吧") { phrase = phrase.dropLast() }
        if phrase == "周围有什么" || phrase == "我周围有什么" { return true }
        guard let verb = sceneRequestVerbs.first(where: phrase.hasPrefix) else { return false }
        var target = phrase.dropFirst(verb.count)
        if let modifier = ["一下", "下"].first(where: target.hasPrefix) { target = target.dropFirst(modifier.count) }
        return sceneRequestTargets.contains(String(target))
    }

    // Only a complete title or playback request selects the local recording.
    // Keep questions about a policy and searches for documents intact.
    private static func requestsPrivacySummary(_ words: String) -> Bool {
        guard words.contains("隐私") else { return false }
        var phrase = withoutFinalParticle(words)
        if let prefix = sceneRequestPrefixes.first(where: phrase.hasPrefix) { phrase = phrase.dropFirst(prefix.count) }
        let verbs = ["朗读", "阅读", "读一读", "读读", "读", "念一念", "念念", "念", "播放", "播报", "介绍",
                     "我想听一听", "我想听听", "我想听", "听一听", "听听", "听"]
        if let verb = verbs.first(where: phrase.hasPrefix) {
            phrase = phrase.dropFirst(verb.count)
            if let modifier = ["一下", "下"].first(where: phrase.hasPrefix) { phrase = phrase.dropFirst(modifier.count) }
        }
        switch phrase {
        case "隐私政策", "隐私协议", "隐私说明", "隐私摘要", "隐私政策摘要", "安全与隐私", "安全和隐私", "隐私与安全": return true
        default: return false
        }
    }

    private static func closedPhrase(_ transcript: String) -> String {
        let ending = CharacterSet(charactersIn: "?？!！.。").union(.whitespacesAndNewlines)
        let pauses = CharacterSet(charactersIn: ",，、").union(.whitespacesAndNewlines)
        return transcript.trimmingCharacters(in: ending).components(separatedBy: pauses).joined()
    }

    /// Used only in the brief foreground welcome window, never as a generic wake word.
    static func launchRequest(_ transcript: String) -> Command? {
        let phrase = closedPhrase(transcript)
        switch phrase {
        case "你给我开启空间感知吧", "你给我开启空间感知", "你给我打开空间感知吧", "你给我打开空间感知",
             "开启空间感知", "打开空间感知", "开启空间感知吧", "打开空间感知吧": return .start
        default: return nil
        }
    }

    static let routeChoiceQuestion = "我该往左走还是往右走"
    private static func withoutFinalParticle(_ phrase: String) -> Substring {
        if let last = phrase.last, "呢啊呀吧".contains(last) { return phrase.dropLast() }
        return phrase[...]
    }

    private static func directionQuestion(_ phrase: String) -> String? {
        var words = withoutFinalParticle(phrase)
        if words.hasPrefix("请问") { words = words.dropFirst(2) }
        if words.hasPrefix("那") { words = words.dropFirst() }
        let introductions = ["我接下来", "接下来我", "我现在", "现在我", "接下来", "现在", "我"]
        if let start = introductions.first(where: words.hasPrefix) { words = words.dropFirst(start.count) }
        let plain = words.replacingOccurrences(of: "应该", with: "该")
            .replacingOccurrences(of: "向左", with: "往左").replacingOccurrences(of: "向右", with: "往右")
        switch plain {
        case "该往左走还是往右走", "往左走还是往右走", "该往左还是往右", "往左还是往右", "该左转还是右转", "左转还是右转":
            return routeChoiceQuestion
        case "该往哪里走", "要往哪里走", "往哪里走", "该往哪走", "该往哪边走", "该怎么走", "往哪边走", "该往哪个方向走":
            return "我该往哪里走"
        default: return nil
        }
    }

    static func asksForDirections(_ text: String) -> Bool { directionQuestion(closedPhrase(text)) != nil }

    // The mesh identifies a visible door, never a named destination. In
    // particular, “从门口到厨房” cannot use the camera-to-door measurement.
    static func asksDoorDistance(_ text: String) -> Bool {
        let words = closedPhrase(text)
        guard words.contains("门"), words.count <= 64, !quotedOrIndirectSpeech(text) else { return false }
        let reversed = #"^(?:我|从这里|从这儿)?(?:大概|大约)?(?:还)?(?:要|需要|得)?走(?:几步|多少步)(?:才能|能|可以)?(?:走到|到达|到)(?:左边|右边|前面|前方|中间)?的?(?:这|那)?(?:一扇|扇|个)?(?:门口|门)(?:呢|呀|啊)?$"#
        if words.range(of: reversed, options: .regularExpression) != nil { return true }
        let pattern = #"^(?:那|现在)?(?:请问|请|能不能|能|可以|麻烦你)?(?:你)?(?:帮我|给我|我想知道)?(?:看看|看一下|估算一下|算一下|估计一下|测一下)?(?:我)?(?:从这里|从这儿|从这|从我这里|从现在的位置|从我现在的位置)?(?:走到|到|离|距离|去|走去)?(?:我)?(?:左前方|右前方|左边|右边|左侧|右侧|正前方|前面|前方|中间)?的?(?:这|那)?(?:一个|一扇|扇|个)?(?:大门|门口|门)(?:距离我|离我|离这里|离这儿|离这|到我这里|到这里)?(?:大概|大约|差不多)?(?:还)?(?:需要|要|有|得|是)?(?:再)?(?:走|迈)?(?:大概|大约)?(?:多少步|几步|多远|几米|多少米)(?:路)?(?:吗|呢|呀|啊)?$"#
        return words.range(of: pattern, options: .regularExpression) != nil
    }

    static func doorReply(_ text: String) -> Command? {
        let words = String(withoutFinalParticle(closedPhrase(text)))
        for side in ["左边", "左侧", "左前方", "右边", "右侧", "右前方", "中间", "正前方"] where words.hasPrefix(side) {
            if ["", "的", "那扇", "的那扇", "的那扇门", "的门", "那扇门", "那个", "那一个"].contains(String(words.dropFirst(side.count))) {
                return .ask("到" + side + "的门口还有几步")
            }
        }
        return nil
    }

    private static let facilities = ["卫生间": "卫生间", "厕所": "卫生间", "洗手间": "卫生间", "公厕": "卫生间",
                                     "无障碍卫生间": "无障碍卫生间", "无障碍厕所": "无障碍卫生间", "电梯": "电梯",
                                     "扶梯": "扶梯", "楼梯": "楼梯", "出口": "出口", "安全出口": "安全出口", "服务台": "服务台",
                                     "男厕": "男卫生间", "男厕所": "男卫生间", "男卫生间": "男卫生间",
                                     "女厕": "女卫生间", "女厕所": "女卫生间", "女卫生间": "女卫生间", "无障碍洗手间": "无障碍卫生间",
                                     "吸烟区": "吸烟区", "抽烟区": "吸烟区", "吸烟室": "吸烟区", "抽烟室": "吸烟区"]

    private static func placeForActivity(_ activity: Substring) -> String? {
        switch activity {
        case "上厕所", "上个厕所", "上洗手间", "上个洗手间", "上卫生间", "上个卫生间": return "卫生间"
        case "抽烟", "吸烟", "抽支烟", "抽根烟", "抽一支烟", "抽一根烟", "抽个烟": return "吸烟区"
        default: return nil
        }
    }

    private static func destinationRequest(_ phrase: String) -> (name: String, find: Bool)? {
        var words = withoutFinalParticle(phrase)
        if words.hasPrefix("请问") { words = words.dropFirst(2) }
        let wish = ["我现在想去", "我现在想", "我想要去", "我想去", "我想", "我要去", "我要", "我需要", "我得"]
        if let lead = wish.first(where: words.hasPrefix) {
            let goal = words.dropFirst(lead.count)
            if let place = placeForActivity(goal) { return (place, true) }
            let questions = ["我该往左走还是往右走", "我应该往哪走", "我该往哪里走", "我该怎么走", "该怎么走", "怎么过去", "你知道在哪吗"]
            if let suffix = questions.first(where: goal.hasSuffix) {
                let target = goal.dropLast(suffix.count)
                if let place = placeForActivity(target) ?? facilities[String(target)] { return (place, false) }
            }
        }
        let locations = ["附近哪里可以", "附近哪儿可以", "哪里可以", "哪儿可以", "在哪里可以", "有什么地方可以", "附近哪里能", "哪里能", "哪儿能"]
        if let lead = locations.first(where: words.hasPrefix), let place = placeForActivity(words.dropFirst(lead.count)) { return (place, false) }
        let goals = ["请帮我找一下", "请帮我找", "帮我找一下", "帮我找", "我想找", "找一下", "寻找", "找", "我想去趟", "我要去趟", "我想去", "我要去", "带我去", "去趟", "去"]
        if let lead = goals.first(where: words.hasPrefix), let name = facilities[String(words.dropFirst(lead.count))] {
            return (name, true)
        }
        for lead in ["怎么去", "怎么到", "怎么走到"] where words.hasPrefix(lead) {
            if let name = facilities[String(words.dropFirst(lead.count))] { return (name, false) }
        }
        if words.hasPrefix("去") || words.hasPrefix("到") { words = words.dropFirst() }
        let endings = ["的标志在哪边", "在哪里", "在哪儿", "在哪边", "在哪个方向", "在哪", "怎么走", "该往哪边走", "往哪边走"]
        if let suffix = endings.first(where: words.hasSuffix), let name = facilities[String(words.dropLast(suffix.count))] {
            return (name, false)
        }
        return nil
    }

    static func wayfindingDestination(in text: String) -> String? { destinationRequest(closedPhrase(text))?.name }

    /// A bare facility name only acquires a goal when TOVA just asked for one.
    static func destinationReply(_ text: String) -> Command? {
        let phrase = closedPhrase(text)
        if let name = facilities[String(withoutFinalParticle(phrase))] { return .find(name) }
        if let name = placeForActivity(withoutFinalParticle(phrase)) { return .find(name) }
        if let request = destinationRequest(phrase) { return .find(request.name) }
        return nil
    }

    static let unspecifiedItemQuestion = "我想找东西"
    private static let unspecifiedItems: Set<String> = ["东西", "点东西", "个东西", "物品", "一样东西", "一个东西", "一件东西", "一个物品", "某个东西", "某样东西", "什么", "什么东西", "一个什么东西", "某个物品", "样东西"]

    /// “我想找一下我的钥匙，你能帮我找到吗？” supplies one target, not a
    /// sentence to search for. Preserve identifying adjectives on that target.
    private static func itemRequest(_ words: String) -> Command? {
        var phrase = words[...]
        let leads = ["你能不能帮我找", "你可以帮我找", "你能帮我找", "能不能帮我找", "能帮我找", "可以帮我找", "请你帮我找", "麻烦你帮我找", "请帮我找", "帮我找", "我想找到", "我想要找", "我想找", "我要找", "我在找", "寻找", "找"]
        guard let lead = leads.first(where: phrase.hasPrefix) else { return nil }
        phrase = phrase.dropFirst(lead.count)
        if let modifier = ["一下", "一找", "找", "下"].first(where: phrase.hasPrefix) { phrase = phrase.dropFirst(modifier.count) }
        let endings = ["你能帮我带我找吗", "你可以帮我找到它吗", "你能帮我找到它吗", "你能帮我找到吗", "你可以帮我找吗", "你能帮我找吗", "能帮我找到吗", "能帮我找找吗", "能帮我找吗", "你能带我去找吗", "你能带我找吗", "你能帮我吗", "可以吗", "好吗"]
        if let ending = endings.first(where: phrase.hasSuffix) { phrase = phrase.dropLast(ending.count) }
        else if ["能", "可以", "你能", "你可以"].contains(where: lead.hasPrefix), phrase.hasSuffix("吗") { phrase = phrase.dropLast() }
        return targetItem(String(withoutFinalParticle(String(phrase))))
    }

    private static func targetItem(_ phrase: String) -> Command? {
        var item = phrase[...]
        if item.hasPrefix("我的") { item = item.dropFirst(2) }
        guard !item.isEmpty, item.count <= 40 else { return nil }
        if unspecifiedItems.contains(String(item)) { return .ask(unspecifiedItemQuestion) }
        if let classifier = ["一把", "一部", "一只", "一张", "一本", "一个", "一支", "一台", "一串"].first(where: item.hasPrefix), item.count > classifier.count {
            item = item.dropFirst(classifier.count)
        }
        return .find(facilities[String(item)] ?? String(item))
    }

    /// Bare item answers are accepted only while waiting for a search target.
    static func itemReply(_ text: String) -> Command? {
        let phrase = closedPhrase(text)
        guard !phrase.isEmpty, phrase.count <= 60, !quotedOrIndirectSpeech(text), !quotedOrNegated(phrase),
              !["云端", "在线", "权限", "授权", "录音", "摄像头权限", "上传", "开启", "关闭", "暂停", "恢复", "不想", "不用", "不要", "取消", "讲个", "哪里", "怎么", "为什么"].contains(where: phrase.contains) else { return nil }
        if let request = itemRequest(phrase) { return request }
        // An explicit local command must not become a search term during item clarification.
        switch Command("托瓦，" + phrase) {
        case .ask, .none: break
        default: return nil
        }
        if looksLikeItemName(phrase) {
            let lead = ["就是", "是"].first(where: phrase.hasPrefix) ?? ""
            return targetItem(String(phrase.dropFirst(lead.count)))
        }
        return nil
    }

    private static func looksLikeItemName(_ phrase: String) -> Bool {
        phrase.count <= 20 && !(phrase.hasPrefix("我") && !phrase.hasPrefix("我的"))
            && !["你", "刚才", "已经", "找不到", "前面有", "不知道", "什么", "不是", "等一下"].contains(where: phrase.contains)
            && !["了", "吗", "呢", "吧"].contains(where: phrase.hasSuffix)
    }

    /// The caller opens a short follow-up window after an explicit address.
    static func followUp(_ transcript: String) -> Command? {
        let phrase = closedPhrase(transcript)
        if asksDoorDistance(transcript) { return .ask(phrase) }
        if let question = directionQuestion(phrase) { return .ask(question) }
        if let request = destinationRequest(phrase), !request.find { return .ask(request.name + "在哪里") }
        return observationFollowUp(phrase)
    }

    /// Only after a user-initiated exchange. Raw question wording is important for
    /// references such as “你刚才说的第二个”; privacy controls require explicit addressing.
    static func conversationalFollowUp(_ transcript: String, chatting: Bool = false) -> Command? {
        let original = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = closedPhrase(original)
        let negations = words.replacingOccurrences(of: "能不能", with: "能")
        guard !words.isEmpty, original.count <= 200, !quotedOrIndirectSpeech(original),
              !["在线空间理解", "在线识别", "云端", "在线朗读", "上传", "授权", "设备令牌", "联网", "录音", "权限", "发给服务器", "传到网上", "分享画面"].contains(where: words.contains),
              !["不要", "别帮我", "不需要", "不想", "不用", "不能", "不许", "禁止", "我不知道", "我也不知道", "我没问"].contains(where: negations.contains),
              let parsed = Command("托瓦，" + original) else { return nil }

        switch parsed {
        case .cloudVision, .unlockTouch, .privacySummary: return nil
        case .find(let item):
            // “找到手机的人回来了” describes somebody else. The short form “找…”
            // only gets an implicit search when its object is a simple noun phrase.
            if words.hasPrefix("找") && (item.count > 8 || ["到", "不到", "过", "了", "的人", "以后", "的时候"].contains(where: item.contains)) { return nil }
            return parsed
        case .narration where words == "我在工作" || words == "我在办公": return nil
        case .ask(let question):
            if ["重复上一条描述", "描述一下周围", "前面有什么", "前方有什么", unspecifiedItemQuestion].contains(question) { return parsed }
            if followUp(original) != nil || isDirectQuestionOrRequest(words) { return .ask(original) }
            if chatting, words.count >= 3,
               ["我叫", "我今天", "我有点", "我喜欢", "我想聊", "我最喜欢", "其实我", "最近我", "我最近",
                "我刚刚", "我觉得", "对呀", "我选", "那就聊", "能陪我", "我给它", "我给他"].contains(where: words.hasPrefix) {
                return .ask(original)
            }
            return nil
        default: return parsed
        }
    }

    private static func quotedOrIndirectSpeech(_ text: String) -> Bool {
        if text.contains(where: { "“”「」『』\"".contains($0) }) { return true }
        let words = normalize(text)
        return ["他说", "她说", "他们说", "她们说", "刚才说要", "他刚才说", "她刚才说", "听说", "转述", "引用", "举个例子", "说了一句", "他问", "她问", "别人问", "有人问", "问我说", "朋友说", "朋友问", "妈妈说", "老师说", "你们", "你俩"].contains(where: words.contains)
            || ["妈妈", "爸爸", "老公", "老婆", "老师", "小王", "小李", "大家"].contains(where: words.hasPrefix)
    }

    // Check the original spelling before ASR cue cleanup strips punctuation.
    static func allowsTouchUnlock(in text: String) -> Bool {
        !quotedOrIndirectSpeech(text) && !text.contains(where: { "‘’'《》〈〉＂＇".contains($0) })
            && !quotedOrNegated(normalize(text))
    }

    private static func isDirectQuestionOrRequest(_ words: String) -> Bool {
        if ["谢谢", "谢谢你", "多谢", "你在吗", "在吗", "听到了吗", "听得见吗", "我想和你说说话"].contains(words) { return true }
        var request = words[...]
        let continuations = ["那你再", "那再", "你再", "请再", "那你", "那"]
        if let prefix = continuations.first(where: request.hasPrefix) { request = request.dropFirst(prefix.count) }
        let requests = ["帮我看看", "帮我看一下", "帮我解释", "帮我读", "帮我念", "告诉我", "请介绍", "介绍一下", "请解释", "解释一下", "展开讲", "比较一下", "给我讲", "给我推荐", "讲个", "讲讲", "说个", "我想知道", "我想问", "我想听", "我想聊", "我想和你聊", "陪我聊", "跟我聊", "聊聊", "我们聊聊", "咱们聊聊", "请问"]
        if requests.contains(where: request.hasPrefix) { return true }
        if ["什么都", "什么也", "哪里都", "哪儿都", "谁都", "不知道", "我在想", "我知道", "我明白", "我打算", "随便哪", "都可以"].contains(where: words.contains) { return false }
        let prompts = ["什么", "怎么", "怎样", "为何", "哪", "谁", "啥", "多少", "多久", "几米", "多远", "多高", "多大", "多宽", "有没有", "能否", "能不能", "可不可以", "是不是", "是否", "还是", "对不对"]
        let question = ["吗", "呢", "么"].contains(where: words.hasSuffix) || prompts.contains(where: words.contains)
        guard question else { return false }
        let context = ["我", "你能", "你会", "你觉得", "你喜欢", "你知道", "你叫", "你是", "你刚", "你说的", "你怎么样", "请你", "能不能", "能帮", "能给", "可以", "能聊", "可不可以", "刚才", "刚刚", "那", "这", "它", "然后", "接下来", "还有", "下一个", "离我", "距离", "多远", "前", "左", "右", "后面", "旁边", "对面", "附近", "路口", "路上", "为什么", "怎么", "怎样", "哪"]
        return context.contains(where: words.hasPrefix)
    }

    private static func observationFollowUp(_ phrase: String) -> Command? {
        if requestsSurroundings(phrase) { return .ask("描述一下周围") }
        if let question = forwardQuestion(phrase) { return .ask(question) }
        if asksForDetail(phrase) { return .ask("再详细说一下") }
        switch phrase {
        case "前面有什么", "前方有什么", "左边有什么", "右边有什么", "左前方有什么", "右前方有什么", "再详细说一下",
             "行人灯是什么颜色", "行人灯上显示什么", "看得清倒计时吗":
            return .ask(phrase)
        case "再说一遍", "再说一次", "重复一下", "重复上一条描述":
            return .ask("重复上一条描述")
        default:
            return nil
        }
    }

    private static func asksForDetail(_ phrase: String) -> Bool {
        // Streaming Mandarin ASR often rewrites 再 as 在 after the wake word.
        let words = String(withoutFinalParticle(phrase))
        return ["再详细说一下", "在详细说一下", "再详细说说", "在详细说说", "再说详细一点", "说详细一点", "再详细一点", "再具体一点"].contains(words)
    }

    private static let forwardPlaces = ["我的正前方", "我的前面", "我的前方", "我正前方", "我前面", "我前方", "我面前", "我眼前", "正前方", "前面", "前方", "面前", "眼前"]
    private static let forwardDetails: Set<String> = ["有什么", "都有什么", "有什么东西", "有啥", "有啥东西", "有什么物体", "是什么", "是什么东西", "能看到什么"]

    private static func forwardQuestion(_ phrase: String) -> String? {
        var words = withoutFinalParticle(phrase)
        if let prefix = sceneRequestPrefixes.first(where: words.hasPrefix) { words = words.dropFirst(prefix.count) }
        let action = ["查看一下", "查看下", "查看", "看一看", "看一下", "看下", "看看", "描述一下", "描述"].first(where: words.hasPrefix)
        if let action { words = words.dropFirst(action.count) }
        guard let place = forwardPlaces.first(where: words.hasPrefix) else { return nil }
        let detail = String(words.dropFirst(place.count))
        guard forwardDetails.contains(detail) || (action != nil && ["", "的东西", "的一些东西", "的物体", "的情况", "的环境"].contains(detail)) else { return nil }
        return phrase == "前方有什么" ? phrase : "前面有什么"
    }

    static func quickOverview(_ text: String) -> Bool {
        let phrase = closedPhrase(text)
        return forwardQuestion(phrase) != nil || requestsSurroundings(phrase)
    }

    // Shorten endpointing only for well-formed, low ambiguity questions.
    // Let open-ended dictation and sensitive settings settle for longer.
    var recognitionDelay: TimeInterval {
        switch self {
        case .ask(let question) where Self.quickOverview(question) || Self.asksDoorDistance(question): return 0.32
        case .start, .pause, .resume, .stop, .help: return 0.40
        case .ask(let question) where Self.followUp(question) != nil: return 0.43
        case .ask(let question) where ["吗", "呢", "么", "？", "?"].contains(where: question.hasSuffix): return 0.54
        case .cloudVision, .exit, .unlockTouch: return 0.95
        default: return 0.78
        }
    }

    /// The recognizer can revise a clear “TOVA” into another spelling as
    /// the sentence grows. Only recover such a turn inside the same request.
    static func revisedAddress(_ text: String) -> String? {
        let words = normalize(text)
        guard let first = words.first, "头投偷托拖陀脱".contains(first),
              let second = words.dropFirst().first, "啊哇吧娃瓦哒".contains(second),
              !quotedOrIndirectSpeech(text), !quotedOrNegated(words) else { return nil }
        let phrase = tail(text, afterNormalizedPrefix: 2)
        if phrase.isEmpty { return "托瓦" }
        guard !["在线", "授权", "权限", "云端", "上传", "录音"].contains(where: phrase.contains),
              !["别", "不", "禁止"].contains(where: phrase.hasPrefix),
              conversationalFollowUp(phrase) != nil else { return nil }
        return "托瓦，" + phrase
    }

    private static func correctedAddress(_ words: String) -> (phrase: String, command: Command)? {
        guard let name = misheardAddresses.first(where: words.hasPrefix) else { return nil }
        let phrase = String(words.dropFirst(name.count))
        // “错啊” is a common conversational correction. Only the recorded
        // forward question is distinctive enough to recover after that prefix.
        if name == "错啊" { return phrase == "前面有什么" ? (phrase, .ask(phrase)) : nil }
        if name == "头脑" || softWakeWords.contains(name) {
            if softWakeWords.contains(name) {
                if asksForDetail(phrase) { return (phrase, .ask("再详细说一下")) }
                if let item = itemRequest(phrase) { return (phrase, item) }
                if ["开始感知", "开启感知", "开始空间感知", "开启空间理解"].contains(phrase) { return (phrase, .start) }
                if ["继续感知", "恢复感知", "恢复空间感知"].contains(phrase) { return (phrase, .resume) }
                if ["暂停感知", "暂停空间感知"].contains(phrase) { return (phrase, .pause) }
                if ["停止感知", "关闭空间感知"].contains(phrase) { return (phrase, .stop) }
                if !forwardPlaces.contains(where: phrase.hasPrefix), let request = conversationalFollowUp(phrase),
                   case .ask = request { return (phrase, request) }
            }
            if let question = forwardQuestion(phrase) { return (phrase, .ask(question)) }
            var request = withoutFinalParticle(phrase)
            if let prefix = ["你给我", "请帮我", "帮我", "给我", "请"].first(where: request.hasPrefix) { request = request.dropFirst(prefix.count) }
            return request == "开启空间感知" || request == "打开空间感知" ? (phrase, .start) : nil
        }
        if let question = observationFollowUp(phrase) { return (phrase, question) }
        // Casual statements such as “臭宝我在工作” can also resemble narration controls.
        guard !phrase.isEmpty, !phrase.hasPrefix("我"),
              let control = Command("托瓦" + phrase), control.isDeviceControl else { return nil }
        return (phrase, control)
    }

    /// A standby transcript may contain several utterances. Only accept the last
    /// one, keeping a wake word embedded in uninterrupted conversation inert.
    static func latestUtterance(_ transcript: String, segments: [(start: TimeInterval, duration: TimeInterval, range: NSRange)]) -> String {
        var start = transcript.startIndex
        for (earlier, later) in zip(segments, segments.dropFirst()) {
            let gap = later.start - (earlier.start + earlier.duration)
            guard gap >= 0.70, let range = Range(later.range, in: transcript),
                  range.lowerBound > start else { continue }
            // An address often forms a separate acoustic phrase: “托瓦 … 恢复感知”.
            let preceding = normalize(String(transcript[start..<range.lowerBound]))
            if gap <= 2 && wakeWords.contains(preceding) { continue }
            let reported = ["他说", "她说", "刚才说", "不要喊", "别喊", "不要叫", "别叫", "不要说", "别说", "比如", "举个例子", "引用"]
            if reported.contains(where: preceding.hasSuffix),
               wakeWords.contains(where: normalize(String(transcript[range.lowerBound...])).hasPrefix) { continue }
            // Don't turn “不要 … 解锁” into a standalone instruction after a pause.
            let last = String(transcript[range.lowerBound...])
            if (last.contains("解锁") || last.contains("解除") || last.contains("防误触")),
               (Command(last) ?? Command("托瓦" + last)) == .unlockTouch,
               !allowsTouchUnlock(in: transcript) || quotedOrNegated(preceding)
                || ["别", "不", "不要", "不用", "不必", "请勿", "比如", "可以说", "说出"].contains(where: preceding.hasSuffix) { continue }
            start = range.lowerBound
        }
        return String(transcript[start...])
    }

    /// Locate a normalized prefix in the original text without losing the wording of a question.
    private static func remainder(_ original: String, afterNormalizedPrefix count: Int) -> Substring {
        var consumed = 0
        for index in original.indices {
            consumed += normalize(String(original[index])).count
            if consumed >= count { return original[original.index(after: index)...] }
        }
        return original[original.endIndex...]
    }

    private static func tail(_ original: String, afterNormalizedPrefix count: Int) -> String {
        remainder(original, afterNormalizedPrefix: count).trimmingCharacters(in: separators)
    }

    /// Apple sometimes keeps two calls in one transcription. Count only adjacent
    /// addresses, optionally separated by the assistant's own acknowledgement.
    static func repeatedAddress(_ text: String, acknowledgements: [String]) -> (count: Int, latest: String)? {
        let boundaries = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",，、:：。.!！?？"))
        guard text.count <= 240 else { return nil }
        var current = text.trimmingCharacters(in: boundaries)
        var latest = current
        var count = 0
        let cues = acknowledgements.map(normalize).filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        while let first = current.first, !"“「『\"".contains(first), let name = wakeWords.first(where: normalize(current).hasPrefix) {
            let remainder = remainder(current, afterNormalizedPrefix: name.count)
            if name.hasSuffix("tova") && continuesEnglishName(remainder) { break }
            count += 1
            latest = current
            current = remainder.trimmingCharacters(in: boundaries)
            if let cue = cues.first(where: normalize(current).hasPrefix) {
                current = Self.remainder(current, afterNormalizedPrefix: cue.count).trimmingCharacters(in: boundaries)
            }
        }
        return count >= 2 ? (count, latest) : nil
    }

    private static func continuesEnglishName(_ remainder: Substring) -> Bool {
        guard let next = remainder.first else { return false }
        let letter = String(next).folding(options: .widthInsensitive, locale: nil)
        guard let first = letter.first else { return false }
        return (first.isASCII && (first.isLetter || first.isNumber)) || first == "'" || first == "’"
    }

    private static func soundAlike(_ text: String) -> String {
        var words = normalize(text)
        if let corrected = correctedAddress(words) { words = "托瓦" + corrected.phrase }
        if words.hasPrefix(noisyAddress), Command(words)?.isDeviceControl == true {
            words = "嘿托瓦" + words.dropFirst(noisyAddress.count)
        }
        // The recognizer may transcribe the same name
        // as “托瓦”, “偷法” or “TOVA” even when it only hears our own speaker.
        for name in names where name != "托瓦" { words = words.replacingOccurrences(of: name, with: "托瓦") }
        for greeting in greetings {
            for noun in ["头发", "头花"] {
                words = words.replacingOccurrences(of: greeting + noun, with: "嘿托瓦")
            }
            words = words.replacingOccurrences(of: greeting + "托瓦", with: "嘿托瓦")
        }
        return words
    }

    private static func isAddressedForwardQuestion(_ text: String) -> Bool {
        let words = normalize(text)
        if let address = wakeWords.first(where: words.hasPrefix) { return forwardQuestion(String(words.dropFirst(address.count))) != nil }
        if let correction = correctedAddress(words) { return forwardQuestion(correction.phrase) != nil }
        return false
    }

    private static func strongControl(_ text: String) -> String? {
        let words = normalize(text)
        if wakeWords.contains(where: words.hasPrefix), isAddressedForwardQuestion(text) { return "前面有什么" }
        if words.hasPrefix("头脑"), correctedAddress(words)?.command == .start {
            return words.contains("打开空间感知") ? "打开空间感知" : "开启空间感知"
        }
        guard greetings.contains(where: words.hasPrefix), Command(words)?.isDeviceControl == true else { return nil }
        let address = wakeWords.first(where: words.hasPrefix) ?? noisyAddress
        return String(words.dropFirst(address.count))
    }

    // Minimum edits between the heard prefix and a contiguous part of a prompt.
    // Mandarin homophones often receive different characters in streaming ASR.
    private static func resemblesPlayback(_ prefix: String, in text: String) -> Bool {
        let fragment = Array(prefix.suffix(12))
        guard fragment.count >= 2 else { return false }
        let spoken = Array(text)
        var prior = Array(repeating: 0, count: spoken.count + 1)
        for (i, letter) in fragment.enumerated() {
            var row = [i + 1]
            for (j, candidate) in spoken.enumerated() {
                row.append(min(prior[j] + (letter == candidate ? 0 : 1), prior[j + 1] + 1, row[j] + 1))
            }
            prior = row
        }
        return (prior.min() ?? fragment.count) <= max(1, fragment.count / 3)
    }

    private static func quotedOrNegated(_ prefix: String) -> Bool {
        ["不要", "不能", "不许", "禁止", "别说", "别喊", "别问", "不问", "没问", "不是让", "他说", "她说", "你说", "我说", "听说", "举例", "例如", "引用", "重复说"].contains(where: prefix.suffix(8).contains)
    }

    /// If TTS surrounds a short, identifiable user phrase, preserve the phrase
    /// instead of asking the model about the rest of the app's own sentence.
    private static func removingPlaybackTail(_ candidate: String, prefix: String, playback: [String]) -> String {
        let words = normalize(candidate)
        guard words.count >= 4, candidate.count <= 100, playback.contains(where: { $0.contains(String(words.suffix(2))) }),
              !isAddressedForwardQuestion(candidate) else { return candidate }
        for split in candidate.indices.dropFirst() {
            let suffix = normalize(String(candidate[split...]))
            guard suffix.count >= 2, playback.contains(where: { $0.contains(suffix) }) else { continue }
            let head = String(candidate[..<split]).trimmingCharacters(in: separators)
            guard wakeWords.contains(normalize(head)) || isAddressedForwardQuestion(head) else { continue }
            let continuous = !prefix.isEmpty && playback.contains { $0.contains(String(prefix.suffix(3)) + suffix) }
            if continuous || (suffix.count >= 3 && playback.contains(suffix)) { return head }
        }
        return candidate
    }

    private static func followsStart(_ prefix: String, playback: [String]) -> Bool {
        func isStart(_ text: String) -> Bool { let command = Command(text); return command == .start || command == .resume }
        if isStart(prefix) { return true }
        // Apple occasionally keeps the previous command and its spoken reply in
        // one request. Only discard a complete known reply after a real start.
        return playback.contains { !$0.isEmpty && prefix.hasSuffix($0) && isStart(String(prefix.dropLast($0.count))) }
    }

    /// Apple may concatenate a fragment of app playback and an overlapping
    /// user address in one partial result. Remove only a known playback prefix.
    static func userUtterance(_ transcript: String, playback: [String]) -> String? {
        let original = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = original.first, !"“「『\"".contains(first), !normalize(original).isEmpty else { return nil }
        guard !playback.isEmpty || wakeWords.contains(where: normalize(original).hasPrefix) else { return original }
        let texts = playback.map(soundAlike).filter { !$0.isEmpty }
        let heard = soundAlike(original)
        if texts.contains(where: { $0.contains(heard) }) { return nil }
        // Check later addresses first in case the app itself was explaining the wake word.
        for index in original.indices.reversed() {
            guard let initial = original[index].lowercased().first, wakeInitials.contains(initial) else { continue }
            let raw = String(original[index...])
            let possible = normalize(raw)
            let addressed = wakeWords.contains(where: possible.hasPrefix)
                || (possible.hasPrefix(noisyAddress) && Command(possible)?.isDeviceControl == true)
                || correctedAddress(possible) != nil
            guard addressed else { continue }
            let prefix = soundAlike(String(original[..<index]))
            let candidate = removingPlaybackTail(raw, prefix: prefix, playback: texts)
            let normalized = normalize(candidate)
            let cue = soundAlike(candidate)
            // A reply may mention the name elsewhere. When a user's isolated
            // name splits two consecutive pieces of actual output, keep that
            // insertion without accepting an example spoken by the assistant.
            if wakeWords.contains(normalized), !quotedOrNegated(prefix), !quotedOrIndirectSpeech(String(original[..<index])), prefix.count >= 2,
               let split = raw.range(of: candidate, options: .anchored) {
                let suffix = soundAlike(String(raw[split.upperBound...]))
                if suffix.count >= 2,
                   texts.contains(where: { $0.contains(String(prefix.suffix(5)) + suffix) && !$0.contains(String(prefix.suffix(5)) + cue + suffix) }) {
                    return candidate
                }
            }
            guard !texts.contains(where: { $0.contains(cue) }) else { continue }
            if Command(candidate) == .unlockTouch, !prefix.isEmpty || !allowsTouchUnlock(in: original) { continue }
            if prefix.isEmpty { return candidate }
            guard !quotedOrNegated(prefix), !quotedOrIndirectSpeech(String(original[..<index])) else { continue }
            if case .cloudVision? = Command(candidate) { continue }
            if isAddressedForwardQuestion(candidate), followsStart(prefix, playback: texts) { return candidate }
            if texts.contains(where: { $0.contains(prefix) }) { return candidate }
            if let control = strongControl(candidate), !texts.contains(where: { $0.contains(control) }),
               texts.contains(where: { resemblesPlayback(prefix, in: $0) }) {
                return candidate
            }
            // ASR can blend a misheard portion of a known welcome into a distinct
            // user address. Preserve the user's greeting when it precedes the name.
            let greeted = greetings.contains(where: normalized.hasPrefix)
            let named = (wangNames + ["托瓦", "头瓦", "偷娃", "偷瓦", "头娃", "托哇", "头哇", "tova"]).contains(where: normalized.hasPrefix)
            if prefix.count >= 4, greeted || (named && !greetings.contains(where: prefix.hasSuffix)),
               wakeWords.contains(normalized) || Command(candidate) != nil,
               texts.contains(where: { resemblesPlayback(prefix, in: $0) }) { return candidate }
        }
        // The acknowledgement and a user's direct command may also arrive as
        // “我在请说，开启空间感知” without a second wake word.
        for text in playback {
            let prefix = normalize(text)
            if prefix.count >= 3, normalize(original).hasPrefix(prefix) {
                let remainder = tail(original, afterNormalizedPrefix: prefix.count)
                if case .cloudVision? = Command(remainder) { return nil }
                if case .cloudVision? = Command("托瓦" + remainder) { return nil }
                if (Command(remainder) ?? Command("托瓦" + remainder)) == .unlockTouch,
                   !allowsTouchUnlock(in: original) { return nil }
                return remainder
            }
        }
        return original
    }

    /// During playback a two-syllable call may be spelled phonetically or
    /// ranked second or third. This can request a local cue only.
    static func localPlaybackWake(_ candidates: [String], playback: [String]) -> Bool {
        guard !playback.isEmpty, let first = candidates.first,
              !quotedOrNegated(first), !quotedOrIndirectSpeech(first) else { return false }
        let top = normalize(first)
        guard !top.isEmpty, !wakeWords.contains(top), Command(first) == nil,
              !playback.contains(where: { soundAlike($0).contains("托瓦") }) else { return false }
        let fragment = userUtterance(first, playback: playback).map(normalize)
        if let fragment {
            let count = fragment.count
            guard count == 2 || (count == 3 && ["嘿", "嗨"].contains(String(fragment.prefix(1)))),
                  !["别", "不", "没", "停", "关", "取消"].contains(where: fragment.hasPrefix) else { return false }
            // Restrict sound-alikes to a complete call. Never interpret
            // nearby nouns or a longer phrase as a control or a cloud opt-in.
            let name = fragment.suffix(2)
            if let first = name.first, let last = name.last,
               "偷头投透".contains(first), "王汪旺网往望".contains(last),
               !playback.contains(where: { normalize($0).contains(name) }) { return true }
        }
        return candidates.dropFirst().prefix(2).contains { alternative in
            guard !quotedOrNegated(alternative), !quotedOrIndirectSpeech(alternative),
                  let call = userUtterance(alternative, playback: playback) else { return false }
            return wangAddresses.contains(normalize(call))
        }
    }

    /// Only use a lower-ranked transcript when its addressed, closed-list
    /// control phrase also ends the primary transcript. Never promote an
    /// alternative wake alone, arbitrary question or cloud permission.
    static func preferredTranscript(_ candidates: [String], playback: [String]) -> String? {
        guard let first = candidates.first else { return nil }
        let primary = userUtterance(first, playback: playback)
        // A speaker-dominated top hypothesis can hide an overlapping second
        // voice. Only recover a strongly addressed fixed control with an action
        // absent from every current prompt. Preserve negations in the top result.
        if !playback.isEmpty, primary.flatMap(Command.init) == nil, !quotedOrNegated(first), !quotedOrIndirectSpeech(first) {
            for alternative in candidates.dropFirst().prefix(4) {
                guard let heard = userUtterance(alternative, playback: playback), let control = strongControl(heard) else { continue }
                let inPrompt = playback.contains { text in
                    let spoken = normalize(text)
                    if control == "前面有什么" {
                        return forwardPlaces.contains { place in forwardDetails.contains { spoken.contains(place + $0) } }
                    }
                    return spoken.contains(control)
                }
                guard !inPrompt else { continue }
                let top = normalize(first)
                let topIsPlayback = primary == nil || playback.contains {
                    resemblesPlayback(soundAlike(first), in: soundAlike($0))
                }
                let explicitlyDenied = ["不", "别", "不要", "不能"].contains { top.contains($0 + control) }
                if topIsPlayback && !explicitlyDenied { return heard }
            }
        }
        guard let primary else { return nil }
        let words = normalize(primary)
        if let corrected = correctedAddress(words) {
            for alternative in candidates.dropFirst().prefix(4) {
                guard let heard = userUtterance(alternative, playback: playback) else { continue }
                let candidate = normalize(heard)
                if let address = wakeWords.first(where: candidate.hasPrefix),
                   candidate.dropFirst(address.count) == corrected.phrase,
                   Command(heard) == corrected.command { return heard }
            }
            return primary
        }
        if Command(primary)?.isDeviceControl == true && !words.hasPrefix(noisyAddress) { return primary }
        let plausibleAddress = greetings.contains(where: words.hasPrefix)
            || wakeWords.contains(where: words.hasPrefix)
        guard plausibleAddress else { return primary }
        for alternative in candidates.dropFirst().prefix(4) {
            guard let heard = userUtterance(alternative, playback: playback),
                  Command(heard)?.isDeviceControl == true else { continue }
            let normalized = normalize(heard)
            guard let address = wakeWords.first(where: normalized.hasPrefix) else { continue }
            let control = normalized.dropFirst(address.count)
            guard words.hasSuffix(control) else { continue }
            let estimatedAddress = String(words.dropLast(control.count))
            if estimatedAddress == noisyAddress || wakeWords.contains(estimatedAddress) { return heard }
            // Permit one poorly decoded syllable of the name, without deleting
            // negatives or extra conversational words preceding the control.
            for greeting in greetings where estimatedAddress.hasPrefix(greeting) {
                let name = estimatedAddress.dropFirst(greeting.count)
                if name.count == 2, let initial = name.first, "头托拖陀陶拓偷".contains(initial) { return heard }
            }
        }
        return primary
    }

    init?(_ transcription: String) {
        if let first = transcription.trimmingCharacters(in: .whitespacesAndNewlines).first, "“「『\"".contains(first) { return nil }
        let words = Self.normalize(transcription)
        if let corrected = Self.correctedAddress(words) {
            self = corrected.command
            return
        }
        if words.hasPrefix(Self.noisyAddress) {
            let phrase = words.dropFirst(Self.noisyAddress.count)
            guard !phrase.isEmpty, let control = Command("托瓦" + phrase), control.isDeviceControl else { return nil }
            self = control
            return
        }
        guard let wake = Self.wakeWords.first(where: { words.hasPrefix($0) }) else { return nil }
        let original = Self.remainder(transcription, afterNormalizedPrefix: wake.count)
        if wake.hasSuffix("tova") && Self.continuesEnglishName(original) { return nil }
        let addressBoundary = CharacterSet(charactersIn: ",，、:：").union(.whitespacesAndNewlines)
        if let initial = original.trimmingCharacters(in: addressBoundary).first, "“「『\"".contains(initial) { return nil }
        let fullPhrase = String(words.dropFirst(wake.count))
        guard !fullPhrase.isEmpty, fullPhrase.count <= 200 else { return nil }
        if Self.requestsPrivacySummary(fullPhrase) {
            guard !Self.quotedOrIndirectSpeech(transcription) else { return nil }
            self = .privacySummary
            return
        }
        if let command = Self.launchRequest(fullPhrase) { self = command; return }
        if let question = Self.directionQuestion(fullPhrase) { self = .ask(question); return }
        if let question = Self.forwardQuestion(fullPhrase) { self = .ask(question); return }
        if Self.asksForDetail(fullPhrase) { self = .ask("再详细说一下"); return }
        if let request = Self.destinationRequest(fullPhrase) {
            self = request.find ? .find(request.name) : .ask(request.name + "在哪里")
            return
        }
        if Self.requestsSurroundings(fullPhrase) {
            self = .ask("描述一下周围")
            return
        }
        // Courtesy words only affect matching known intents; keep free-form questions intact.
        var phrase = fullPhrase
        if let prefix = ["请你帮我", "麻烦你帮我", "请帮我", "麻烦你", "请你", "帮我", "请"].first(where: phrase.hasPrefix) {
            phrase = String(phrase.dropFirst(prefix.count))
        }
        // A discussion about a control phrase must never execute that control.
        guard !phrase.hasSuffix("是什么意思") else { return nil }
        if let request = Self.itemRequest(phrase) { self = request; return }
        if ["找", "找一下", "我想找", "寻找"].contains(phrase) { return nil }
        if let suffix = ["一下吧", "一下", "吧"].first(where: phrase.hasSuffix) {
            phrase = String(phrase.dropLast(suffix.count))
        }
        switch phrase {
        case "开启感知", "打开感知", "启动感知", "开始空间理解", "开启空间理解", "打开空间理解", "启动空间理解",
             "执行空间描述", "请你执行空间描述", "开启空间描述", "开始空间描述", "开启开始空间描述", "开始开启空间描述", "打开空间描述", "开启空间感知", "开始空间感知", "打开空间感知", "启动空间感知", "打开摄像头", "开启摄像头", "开始感知": self = .start
        case "打开深度相机", "开启深度相机", "打开深度摄像头", "查看深度图": self = .depth(true)
        case "关闭深度相机", "关闭深度摄像头", "关闭深度图": self = .depth(false)
        case "读出中心距离", "读取中心距离", "中心距离是多少", "镜头中心测距": self = .readDepth
        case "解除防误触", "关闭防误触", "退出防误触", "解除防误触模式", "关闭防误触模式", "退出防误触模式",
             "解锁", "解锁屏幕", "屏幕解锁", "解除锁屏", "解除锁定", "解除屏幕锁定":
            guard Self.allowsTouchUnlock(in: transcription) else { return nil }
            self = .unlockTouch
        case "重读路牌", "重读标牌", "重读指示牌", "重读告示牌", "刚才的路牌", "刚才的标牌", "重读地标": self = .replayBoard
        case "暂停空间理解", "暂停感知", "暂停空间感知", "暂停空间描述", "暂停摄像头": self = .pause
        case "继续空间理解", "恢复空间理解", "恢复一下空间感知", "恢复一下感知", "恢复感知", "恢复空间感知", "恢复空间描述", "继续空间感知", "继续感知": self = .resume
        case "关闭空间理解", "结束感知", "停止空间理解", "关闭空间描述", "停止感知", "关闭感知", "关闭空间感知", "停止空间感知", "结束空间感知", "关闭摄像头": self = .stop
        case "我在办公", "我在工作", "先安静一会", "少说一点", "安静一点", "安静点", "关闭自动描述", "关闭播报", "关闭空间播报", "停止自动播报": self = .narration(false)
        case "开启自动描述", "开启播报", "恢复自动播报": self = .narration(true)
        case "开启在线空间理解", "打开在线空间理解", "开启在线识别", "开启云端视觉": self = .cloudVision(true)
        case "关闭在线空间理解", "关闭在线识别", "关闭云端视觉": self = .cloudVision(false)
        case "看看前面", "看看前面有什么", "看一下前面有什么", "前面有什么东西", "正前方有什么", "前面是什么":
            self = .ask("前面有什么")
        case "帮助", "怎么用", "使用说明", "语音帮助", "你能做什么", "有什么指令": self = .help
        case "再说一遍", "再说一次", "重复": self = .ask("重复上一条描述")
        case "退出语音待命": self = .exit
        case "切换简洁描述": self = .level("简洁")
        case "切换标准描述": self = .level("标准")
        case "切换详细描述": self = .level("详细")
        default:
            // Without a speech boundary, “偷娃的新闻” and “偷娃娃的人”
            // are ordinary noun phrases, even though their first syllables match.
            if (Self.wangNames + ["偷娃", "偷瓦"]).contains(wake), let next = original.first,
               !next.isWhitespace, !next.isPunctuation, Self.conversationalFollowUp(fullPhrase) == nil { return nil }
            self = .ask(original.trimmingCharacters(in: Self.separators))
        }
    }
}

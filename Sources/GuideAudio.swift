import AVFoundation

enum PromptCatalog {
    struct Entry: Decodable {
        let text: String
    }

    private static func resource(_ name: String, _ type: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: type)
            ?? Bundle.main.url(forResource: name, withExtension: type, subdirectory: "Prompts")
    }

    static let entries: [String: Entry] = {
        guard let url = resource("PromptCatalog", "json"), let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return values
    }()
    private static let ids = Dictionary(entries.map { (key($0.value.text), $0.key) },
                                        uniquingKeysWith: { first, _ in first })
    private static func key(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
    }
    static func guide(_ index: Int) -> Entry? { entries["guide" + String(index)] }
    static func recording(for text: String) -> URL? { ids[key(text)].flatMap { resource($0, "mp3") } }

    private static let sceneIDs: Set<String> = ["inferredInside", "inferredOutside", "selectedInside", "selectedOutside",
                                                 "noObjects", "objectsUnknown", "sideUnknown", "noSideObjects",
                                                 "approachingPerson", "approachingVehicle", "uncertainDirection", "uncertainPassage"]
    private static let directions = ["atLeft", "atFront", "atRight"].compactMap { entries[$0]?.text }

    // Require the complete measurement template, including its basis. Omitting
    // or stripping part of a sentence could turn a disclaimer into a step count.
    private static func doorPhrases(_ text: String) -> [String]? {
        let sections = text.components(separatedBy: "。")
        guard sections.count == 3, sections[2].isEmpty,
              let direction = ["doorFront", "doorLeft", "doorRight"].compactMap({ entries[$0]?.text }).first(where: sections[0].hasPrefix) else { return nil }
        let meters = String(sections[0].dropFirst(direction.count))
        let estimate = sections[1].components(separatedBy: "，")
        guard ids[meters]?.hasPrefix("meters_") == true, estimate.count == 2,
              ids[estimate[1]]?.hasPrefix("steps_") == true else { return nil }
        let basis: String
        if estimate[0] == entries["stepAssumed"]?.text {
            basis = estimate[0]
        } else {
            let words = estimate[0].components(separatedBy: " ")
            guard words.count == 3, words[0] == "按你设置的每步", words[2] == "厘米估算",
                  let cm = Int(words[1]), (25...130).contains(cm), let label = entries["stepPersonal"]?.text else { return nil }
            basis = label
        }
        return [direction, meters, basis, estimate[1]]
    }

    /// Accept only the sentence forms produced by the local detector. Never extract
    /// tokens from unconstrained prose where a negation could change their meaning.
    static func observationPhrases(for text: String) -> [String]? {
        if text.contains("水平直线距离") { return doorPhrases(text) }
        if let prefix = entries["centerMeasured"]?.text, text.hasPrefix(prefix + "，") {
            let distance = String(text.dropFirst(prefix.count + 1))
            guard ids[distance]?.hasPrefix("meters_") == true else { return nil }
            return [prefix, distance]
        }
        let sentences = text.split(separator: "。", omittingEmptySubsequences: true)
        guard !sentences.isEmpty else { return nil }
        var phrases: [String] = []
        for sentence in sentences {
            let finding = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = ids[key(finding)] ?? ""
            if sceneIDs.contains(id) { phrases.append(finding); continue }
            if let prefix = entries["targetMissing"]?.text, finding.hasPrefix(prefix) {
                let name = String(finding.dropFirst(prefix.count))
                guard !name.isEmpty, name.count <= 40, name.allSatisfy({ $0.isLetter || $0.isNumber || $0.isWhitespace }) else { return nil }
                if ids[name]?.hasPrefix("object_") == true { phrases.append(contentsOf: [prefix, name]) }
                else if let generic = entries["targetMissingGeneric"]?.text { phrases.append(generic) }
                else { return nil }
                continue
            }
            guard let direction = directions.first(where: finding.hasPrefix) else { return nil }
            let details = finding.dropFirst(direction.count).components(separatedBy: "，")
            guard let name = details.first, ids[name]?.hasPrefix("object_") == true, details.count <= 2 else { return nil }
            let short = direction.replacingOccurrences(of: "镜头左侧", with: "左边")
                .replacingOccurrences(of: "镜头右侧", with: "右边")
                .replacingOccurrences(of: "镜头前方", with: "前方") + name
            if ids[short]?.hasPrefix("quick") == true { phrases.append(short) }
            else { phrases.append(contentsOf: [direction, name]) }
            if details.count == 2 {
                guard ids[details[1]]?.hasPrefix("meters_") == true else { return nil }
                phrases.append(details[1])
            }
        }
        return phrases
    }
    static var rate: Float { Float(UserDefaults.standard.object(forKey: "rate") as? Double ?? 0.5) * 2 }
    static var volume: Float { Float(UserDefaults.standard.object(forKey: "volume") as? Double ?? 1) }

    static func preparePlayback() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord && session.category != .playback {
            try session.setCategory(.playback, options: [.duckOthers])
        }
        try session.setActive(true)
    }
}

enum SpeechPrompt {
    static var acknowledgement: String { PromptCatalog.guide(7)?.text ?? "诶，我在。" }
    static var signalExpired: String { PromptCatalog.entries["signalExpired"]?.text ?? "行人信号可能已经变化，当前灯色和读数需要重新确认。" }
    static var welcome: String { PromptCatalog.entries["welcome"]?.text ?? "欢迎使用托瓦。" }
    static var pairedWelcome: String { PromptCatalog.entries["pairedWelcome"]?.text ?? welcome }
    static var voicePermissions: String { PromptCatalog.entries["voicePermissions"]?.text ?? "请允许麦克风和语音识别。" }
    static var help: String { PromptCatalog.entries["help"]?.text ?? welcome }
    static var privacySummary: String { PromptCatalog.entries["privacySummary"]?.text ?? "请在设置中查看隐私政策。" }
    static var cloudOn: String { PromptCatalog.entries["cloudOn"]?.text ?? "在线空间理解已开启。" }
    static var cloudOff: String { PromptCatalog.entries["cloudOff"]?.text ?? "已关闭在线空间理解。" }
    static var setup: String { PromptCatalog.entries["setup"]?.text ?? "空间服务暂时不可用。" }
    static var unsupported: String { PromptCatalog.entries["unsupported"]?.text ?? "目前只能描述本机识别到的物体。" }
    static var ready: String { PromptCatalog.entries["ready"]?.text ?? "语音待命已开启。" }
    static var permissionDenied: String { PromptCatalog.entries["permissionDenied"]?.text ?? voicePermissions }
    static var listeningUnavailable: String { PromptCatalog.entries["listeningUnavailable"]?.text ?? permissionDenied }
    static var visualWelcome: String { PromptCatalog.entries["visualWelcome"]?.text ?? welcome }
    static var standbyDisabled: String { PromptCatalog.entries["standbyDisabled"]?.text ?? "语音待命已关闭。" }
    static var touchLocked: String { PromptCatalog.entries["touchLocked"]?.text ?? "已开启锁屏防误触。" }
    static var touchUnlocked: String { PromptCatalog.entries["touchUnlocked"]?.text ?? "已解除防误触。" }
}

final class GuideAudio: NSObject, ObservableObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var completion: (() -> Void)?
    private(set) var spokenText = ""

    func stop() {
        completion = nil
        player?.stop()
        player = nil
    }

    func play(_ index: Int, finished: (() -> Void)? = nil) {
        stop()
        guard PromptCatalog.volume > 0, let prompt = PromptCatalog.guide(index) else { finished?(); return }
        spokenText = prompt.text
        guard let url = PromptCatalog.recording(for: prompt.text), let audio = try? AVAudioPlayer(contentsOf: url),
              (try? PromptCatalog.preparePlayback()) != nil else { finished?(); return }
        player = audio
        completion = finished
        audio.delegate = self
        audio.enableRate = true
        audio.rate = PromptCatalog.rate
        audio.volume = PromptCatalog.volume
        if !audio.play() { stop(); finished?() }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard player === self.player else { return }
        let callback = completion
        stop()
        callback?()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(player, successfully: false)
    }
}

import AVFoundation

final class SpeechOutput: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    enum Priority: Int { case background, routine, change, requested, urgent }
    @Published private(set) var speaking = false
    private var player: AVAudioPlayer?
    private var generation = UUID()
    private var synthesis: Task<Void,Never>?
    private var cloud: CloudVoice?
    private let clips = ["空间描述已开启。你想找什么？可以说，托瓦，找椅子，也可以直接听周围的情况。":8, "空间描述已关闭":9, "暂时没有可用的实时画面":10, "当前无法可靠判断附近是否有台阶":11]
    private let synth = AVSpeechSynthesizer()
    private var active: AVSpeechUtterance?
    private var priority = Priority.background
    private var pending: (String, Priority)?

    override init() {
        super.init()
        synth.delegate = self
    }

    func stop() {
        generation = UUID()
        synthesis?.cancel()
        cloud?.stop(); cloud = nil
        player?.stop(); player = nil
        active = nil
        pending = nil
        speaking = false
        synth.stopSpeaking(at: .immediate)
    }

    func offer(_ text: String, priority next: Priority) {
        guard UserDefaults.standard.object(forKey: "speech") as? Bool != false, next != .background else { return }
        if speaking {
            if next.rawValue <= priority.rawValue {
                if next.rawValue >= (pending?.1.rawValue ?? 0) { pending = (text, next) }
                return
            }
            stop()
        }
        priority = next
        speaking = true
        let token = UUID()
        generation = token
        synthesis = Task { @MainActor in
            do {
                let audio: Data
                if let index = clips[text], let url = Bundle.main.url(forResource: "guide" + String(index), withExtension: "mp3") {
                    audio = try Data(contentsOf: url)
                } else if next == .urgent {
                    fallback(text)
                    return
                } else {
                    let stream = CloudVoice()
                    cloud = stream
                    try await stream.speak(text)
                    guard generation == token else { return }
                    cloud = nil
                    finish()
                    return
                }
                guard generation == token else { return }
                let output = try AVAudioPlayer(data: audio)
                player = output
                output.delegate = self
                output.enableRate = true
                output.rate = Float(UserDefaults.standard.object(forKey: "rate") as? Double ?? 0.5) * 2
                output.volume = Float(UserDefaults.standard.object(forKey: "volume") as? Double ?? 1)
                if !output.play() { throw URLError(.cannotDecodeContentData) }
            } catch {
                guard generation == token else { return }
                cloud?.stop(); cloud = nil
                fallback(text)
            }
        }
    }

    private func fallback(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = Float(UserDefaults.standard.object(forKey: "rate") as? Double ?? 0.5)
        utterance.volume = Float(UserDefaults.standard.object(forKey: "volume") as? Double ?? 1)
        active = utterance
        speaking = true
        synth.speak(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard active === utterance else { return }
        active = nil
        finish()
    }

    func audioPlayerDidFinishPlaying(_ output: AVAudioPlayer, successfully flag: Bool) {
        guard player === output else { return }; player = nil; finish()
    }

    private func finish() {
        speaking = false
        if let item = pending {
            pending = nil
            offer(item.0, priority: item.1)
        }
    }
}

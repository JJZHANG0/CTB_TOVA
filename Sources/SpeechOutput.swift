import AVFoundation
import UIKit

final class SpeechOutput: NSObject, ObservableObject, AVAudioPlayerDelegate {
    enum Priority: Int { case background, routine, change, attention, requested, urgent }
    @Published private(set) var speaking = false
    private(set) var spokenText = ""
    private var player: AVAudioPlayer?
    private var generation = UUID()
    private var synthesis: Task<Void, Never>?
    private var cloud: CloudVoice?
    private var priority = Priority.background
    var playingUrgent: Bool { speaking && priority == .urgent }
    var playingAttention: Bool { speaking && priority == .attention }
    var playingReply: Bool { speaking && priority == .requested }
    var hasQueuedReply: Bool { pending?.priority == .requested }
    private var pending: (text: String, priority: Priority, offlineText: String?, expires: Date?)?
    private var remainingAudio: ArraySlice<URL> = []
    private var lastUnavailable = Date.distantPast

    static var isEnabled: Bool {
        let settings = UserDefaults.standard
        return settings.object(forKey: "speech") == nil || settings.bool(forKey: "speech")
    }

    static func shouldUseVoiceOver(for text: String) -> Bool {
        guard UIAccessibility.isVoiceOverRunning else { return false }
        let settings = UserDefaults.standard
        if !isEnabled || PromptCatalog.volume == 0 { return true }
        return !settings.bool(forKey: "cloudTTS") && PromptCatalog.recording(for: text) == nil
            && PromptCatalog.observationPhrases(for: text) == nil
    }

    func stop() {
        generation = UUID()
        synthesis?.cancel()
        synthesis = nil
        pending = nil
        remainingAudio = []
        player?.stop()
        player = nil
        cloud?.stop()
        cloud = nil
        speaking = false
    }

    func stopRoutine() {
        if let next = pending, next.priority.rawValue < Priority.requested.rawValue { pending = nil }
        if speaking && priority.rawValue < Priority.requested.rawValue { stop() }
    }

    func stopNonUrgent() {
        pending = nil
        if speaking && priority != .urgent { stop() }
    }

    func stopAttention() {
        if pending?.priority == .attention { pending = nil }
        if playingAttention { stop() }
    }

    func playPrivacySummary() {
        let text = SpeechPrompt.privacySummary
        guard Self.isEnabled, PromptCatalog.volume > 0, !playingUrgent,
              PromptCatalog.recording(for: text) != nil else { return }
        stopNonUrgent()
        priority = .requested
        spokenText = text
        speaking = true
        if !playLocally(text) { finish() }
    }

    func offer(_ text: String, priority next: Priority, offlineText: String? = nil, expires: Date? = nil) {
        guard Self.isEnabled, PromptCatalog.volume > 0, next != .background,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let expires, expires <= Date() {
            if next == .requested { offer(BackendAccess.expiredSignal, priority: next) }
            return
        }
        if speaking {
            // Attention reports are tied to the current view. Never queue a
            // traffic reading behind a long answer or a proximity warning.
            if next == .attention && priority.rawValue >= Priority.requested.rawValue { return }
            if next.rawValue <= priority.rawValue {
                if next.rawValue >= (pending?.priority.rawValue ?? 0) { pending = (text, next, offlineText, expires) }
                return
            }
            stop()
        }
        priority = next
        spokenText = text
        speaking = true
        if (offlineText == nil || offlineText == text || PromptCatalog.recording(for: text) != nil), playLocally(text) { return }
        // A missing recording must never send a personalized door answer to online TTS.
        guard !text.contains("按你设置的每步"), UserDefaults.standard.bool(forKey: "cloudTTS") else {
            useOfflineAlternative(offlineText, unavailableID: "voiceDisabled")
            return
        }
        #if DEBUG
        if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("cloud-audio-requested") }
        #endif
        let token = UUID()
        generation = token
        synthesis = Task { @MainActor in
            guard generation == token, !Task.isCancelled else { return }
            let stream = CloudVoice()
            cloud = stream
            do {
                try await stream.speak(text, startBefore: expires)
                guard generation == token else { return }
                cloud = nil
                finish()
            } catch {
                guard generation == token, !Task.isCancelled else { return }
                cloud = nil
                #if DEBUG
                if DevelopmentPairing.checksSceneFixture {
                    let diagnostic = error as NSError
                    DevelopmentPairing.recordVoiceEvent("audio-error-\(diagnostic.domain)-\(diagnostic.code)")
                }
                #endif
                if let expires, expires <= Date() {
                    if next != .requested || !playLocally(BackendAccess.expiredSignal) { finish() }
                } else {
                    useOfflineAlternative(offlineText, unavailableID: "voiceUnavailable")
                }
            }
        }
    }

    private func playLocally(_ text: String, introduceObservation: Bool = false) -> Bool {
        guard let phrases = PromptCatalog.recording(for: text) != nil ? [text] : PromptCatalog.observationPhrases(for: text) else { return false }
        let all = introduceObservation ? [SpeechPrompt.unsupported] + phrases : phrases
        let urls = all.compactMap(PromptCatalog.recording(for:))
        guard urls.count == all.count, let first = urls.first else { return false }
        spokenText = all.joined(separator: "，")
        remainingAudio = urls.dropFirst()
        if play(first) {
            #if DEBUG
            if DevelopmentPairing.checksSceneFixture {
                let isObservation = text.hasPrefix("镜头") && text.contains("可能有")
                DevelopmentPairing.recordVoiceEvent(isObservation ? "object-audio-started" : "local-audio-started")
            }
            #endif
            return true
        }
        remainingAudio = []
        return false
    }

    private func useOfflineAlternative(_ offlineText: String?, unavailableID: String) {
        #if DEBUG
        if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("audio-alternative-" + unavailableID) }
        #endif
        if priority == .attention {
            if let offlineText, playLocally(offlineText) { return }
            finish()
            return
        }
        if let offlineText, playLocally(offlineText, introduceObservation: true) { return }
        unavailable(unavailableID)
    }

    private func play(_ url: URL) -> Bool {
        do {
            try PromptCatalog.preparePlayback()
            let output = try AVAudioPlayer(contentsOf: url)
            output.delegate = self
            output.enableRate = true
            output.rate = PromptCatalog.rate
            output.volume = PromptCatalog.volume
            player = output
            return output.play()
        } catch { return false }
    }

    private func unavailable(_ id: String) {
        if priority.rawValue < Priority.requested.rawValue && Date().timeIntervalSince(lastUnavailable) < 60 {
            finish()
            return
        }
        lastUnavailable = Date()
        guard let prompt = PromptCatalog.entries[id], let url = PromptCatalog.recording(for: prompt.text) else {
            finish()
            return
        }
        spokenText = prompt.text
        if !play(url) { finish() }
    }

    func audioPlayerDidFinishPlaying(_ output: AVAudioPlayer, successfully flag: Bool) {
        guard player === output else { return }
        if flag, let next = remainingAudio.popFirst(), play(next) { return }
        finish()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(player, successfully: false)
    }

    private func finish() {
        player = nil
        remainingAudio = []
        synthesis = nil
        speaking = false
        if let item = pending {
            pending = nil
            offer(item.text, priority: item.priority, offlineText: item.offlineText, expires: item.expires)
        }
    }
}

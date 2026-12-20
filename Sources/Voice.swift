import Speech
import AVFoundation
import Combine
import UIKit

/// The microphone stays active across short-lived recognizer requests. The tap
/// only forwards audio to the currently authorized local / command listeners.
private final class VoiceInput {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var cloud: CloudListening?
    // Keep enough conditioned audio to bridge a two-syllable call spanning
    // a recognizer rotation. Never replay it to an online stream or a new tap.
    private var recent: [AVAudioPCMBuffer] = []
    private var duration: Double = 0
    private var bridging = false
    private var pause = SpeechPause()
    private var shortCall = EnglishWake.Endpoint()
    private let matchQueue = DispatchQueue(label: "tova.wake.english", qos: .userInitiated)
    private var matching = false
    var onEnglishWake: ((SFSpeechAudioBufferRecognitionRequest) -> Void)?
    private var ending = false

    func beginBridge(last seconds: TimeInterval = 1.15) {
        lock.lock()
        while duration > seconds && recent.count > 1 {
            let block = recent.removeFirst()
            duration -= Double(block.frameLength) / block.format.sampleRate
        }
        bridging = true
        lock.unlock()
    }

    func route(to request: SFSpeechAudioBufferRecognitionRequest?, cloud: CloudListening?, stop: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        if self.request !== request {
            pause = SpeechPause()
            shortCall = EnglishWake.Endpoint()
            ending = false
        }
        self.request = request
        self.cloud = cloud
        if stop || !bridging {
            recent.removeAll(keepingCapacity: true)
            duration = 0
            bridging = false
        } else if let request {
            for block in recent { request.append(block) }
            bridging = false
        }
    }
    func finishIfCurrent(_ expected: SFSpeechAudioBufferRecognitionRequest) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        // Audio can resume while the endpoint waits on the main queue.
        guard request === expected, pause.stillQuiet, !ending else { return false }
        ending = true
        return true
    }

    func append(_ buffer: AVAudioPCMBuffer, active: Bool) -> SFSpeechAudioBufferRecognitionRequest? {
        lock.lock()
        let local = ending ? nil : request
        let online = cloud
        let elapsed = Double(buffer.frameLength) / buffer.format.sampleRate
        let ended = pause.update(active: active, duration: elapsed)
        if request != nil || bridging {
            recent.append(buffer)
            duration += elapsed
            while duration > 1.15 && recent.count > 1 {
                let block = recent.removeFirst()
                duration -= Double(block.frameLength) / block.format.sampleRate
            }
        }
        // Reuse the microphone bridge. FFT and template comparison stay off
        // the audio thread and at most one short clip can be in flight.
        if let local, online == nil,
           let window = shortCall.update(active: active, duration: elapsed), !matching {
            var remaining = window
            var start = recent.endIndex
            while start > 0 && remaining > 0 {
                start -= 1
                remaining -= Double(recent[start].frameLength) / recent[start].format.sampleRate
            }
            let clip = Array(recent[start...])
            matching = true
            matchQueue.async { [weak self, weak local] in
                guard let self else { return }
                let accepted = EnglishWake.match(clip)?.accepted == true
                self.lock.lock()
                self.matching = false
                let current = local != nil && local === self.request
                self.lock.unlock()
                if accepted, current, let local {
                    DispatchQueue.main.async { [weak self] in self?.onEnglishWake?(local) }
                }
            }
        }
        local?.append(buffer)
        lock.unlock()
        online?.append(buffer)
        return ended ? local : nil
    }
}

final class Voice: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var oneShot = false
    @Published private(set) var standbyEnabled = false
    @Published private(set) var status = "已关闭"
    // The standby switch can already be on while permissions or the microphone
    // are still pending. Only offer a voice-only UI once input is actually live.
    var readyForTouchGuard: Bool {
        guard standbyEnabled, enabled, authorized, !interrupted, !oneShot else { return false }
        #if TOVA_VOICE_TEST
        return simulatedInput != nil
        #else
        return tapped && audio.isRunning && localRequest != nil && recognizer?.isAvailable == true
        #endif
    }
    private lazy var recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let guide = GuideAudio()
    #if TOVA_VOICE_TEST
    // The simulator regression runner replaces only permission dialogs and
    // microphone input. Playback, recognition routing and timers stay real.
    private(set) var simulatedInput: ((String, Bool) -> Void)?
    private(set) var simulatedTimedInput: ((String, Bool, Range<TimeInterval>) -> Void)?
    var acknowledgementPlaying: Bool { guidePlaying }
    func simulateEnglishCall(_ audio: [AVAudioPCMBuffer]) {
        if EnglishWake.match(audio)?.accepted == true { acceptEnglishWake() }
    }
    #endif
    @Published private(set) var commandWindow = false
    var onWake: (() -> Void)?
    private var windowDeadline: Date?
    private var acknowledgedPartial: String?
    private var addressCountInRequest = 0
    private var lastAddressAudio: Range<TimeInterval>?
    private var heardExplicitWake = false
    private var localWakeWindow = false
    private var interruptedOutputForRequest = false
    private var interruptedPlayback = [String]()
    private var guidePlaying = false
    private var guideEchoUntil = Date.distantPast
    private var speechEchoUntil = Date.distantPast
    @Published private(set) var canContinue = false
    private var followUpUntil = Date.distantPast {
        didSet {
            let deadline = followUpUntil
            canContinue = deadline > Date()
            guard canContinue else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow)) { [weak self] in
                guard let self, followUpUntil == deadline, !answerPlaybackPending else { return }
                canContinue = false
            }
        }
    }
    private var launchUntil: Date?
    private var answerPlaybackPending = false
    var waitingForDestination: (() -> Bool)?
    var waitingForItem: (() -> Bool)?
    var waitingForDoor: (() -> Bool)?
    private(set) var acknowledgeThisTurn = false
    var guiding: (() -> Bool)?
    var chatting: (() -> Bool)?
    private let followUpDuration: TimeInterval

    func answerReady() {
        guard standbyEnabled else { return }
        launchUntil = .distantPast
        followUpUntil = Date().addingTimeInterval(followUpDuration)
        answerPlaybackPending = speaking || Date() < accessibilityEchoUntil
    }

    func endPerception() {
        endConversation()
        playbackInRequest.removeAll()
    }

    func endConversation() {
        launchUntil = .distantPast
        followUpUntil = .distantPast
        answerPlaybackPending = false
    }

    private func completeAnswerPlayback() {
        guard answerPlaybackPending else { return }
        answerPlaybackPending = false
        followUpUntil = Date().addingTimeInterval(followUpDuration)
    }
    private var accessibilitySpeech = ""
    private var accessibilityEchoUntil = Date.distantPast
    private var cloudInput: CloudListening?
    private var cloudFailedThisWindow = false
    private let audio = AVAudioEngine()
    private let inputRoute = VoiceInput()
    private var task: SFSpeechRecognitionTask?
    private var localRequest: SFSpeechAudioBufferRecognitionRequest?
    private var skipCustomizedModel = false
    private var token = UUID()
    private var pending: DispatchWorkItem?
    private var pendingWords: String?
    private var pendingFrontQuery = false
    private var playbackInRequest = [String]()
    private var lastHearing = UUID()
    private var tapped = false
    var execute: ((Command) -> Void)?
    private var speaking = false
    private var authorized = false
    private var interrupted = false
    private var retries = 0
    private var playbackSubscription: AnyCancellable?
    private weak var speechOutput: SpeechOutput?
    #if DEBUG
    private var lastASREvent = ""
    private var measuredSegments = Set<String>()
    private var clipIndex = 0
    var readyForNextFixture: (() -> Bool)?
    private var clipJob: Task<Void, Never>?
    #endif
    private var audioObservers: [NSObjectProtocol] = []

    init(followUpDuration: TimeInterval = 25) {
        self.followUpDuration = followUpDuration
        inputRoute.onEnglishWake = { [weak self] request in
            guard let self, self.localRequest === request else { return }
            self.acceptEnglishWake()
        }
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        audioObservers.append(center.addObserver(forName: UIAccessibility.announcementDidFinishNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let spoken = note.userInfo?[UIAccessibility.announcementStringValueUserInfoKey] as? String,
                  spoken == self.accessibilitySpeech else { return }
            self.accessibilityEchoUntil = Date().addingTimeInterval(1.5)
            self.completeAnswerPlayback()
        })
        audioObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            self.interrupted = type == .began
            if self.interrupted {
                self.suspendCapture("音频被系统占用，正在等待")
            } else {
                self.resumeCapture()
            }
        })
        audioObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  reason == .oldDeviceUnavailable || reason == .newDeviceAvailable else { return }
            self.suspendCapture("正在切换音频设备")
            self.resumeCapture()
        })
        audioObservers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: audio, queue: .main) { [weak self] _ in
            guard let self, self.enabled, self.authorized, self.tapped,
                  !self.interrupted, !self.audio.isRunning else { return }
            self.suspendCapture("正在重新连接麦克风")
            self.resumeCapture()
        })
    }

    deinit { for observer in audioObservers { NotificationCenter.default.removeObserver(observer) } }

    func bind(to output: SpeechOutput) {
        speechOutput = output
        playbackSubscription = output.$speaking.removeDuplicates().sink { [weak self] active in
            guard let self, self.speaking != active else { return }
            self.speaking = active
            if !active {
                self.speechEchoUntil = Date().addingTimeInterval(1.5)
                if let phrase = self.speechOutput?.spokenText, !phrase.isEmpty {
                    self.playbackInRequest = Array((self.playbackInRequest + [phrase]).suffix(2))
                }
                if self.speechOutput?.hasQueuedReply != true { self.completeAnswerPlayback() }
                // The recognizer can still be resolving a name spoken over
                // the final syllables. New hypotheses cancel this rotation.
                self.scheduleCleanStandby(after: 0.55)
            }
        }
    }

    /// A long-running speech request can keep transcribing the last spoken
    /// answer as a prefix of the next question. Renew it between utterances
    /// without tearing down the audio engine or losing the start of a name.
    private func scheduleCleanStandby(after delay: TimeInterval) {
        guard tapped, !commandWindow, !oneShot, standbyEnabled else { return }
        let current = token
        let hearing = lastHearing
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.token == current, self.lastHearing == hearing, self.tapped,
                  self.standbyEnabled, !self.interrupted, !self.commandWindow, !self.oneShot,
                  !self.speaking, !self.guidePlaying, self.pending == nil, self.cloudInput == nil else { return }
            self.inputRoute.beginBridge()
            self.restartRecognition()
            #if DEBUG
            DevelopmentPairing.recordVoiceEvent("standby-rearmed")
            #endif
        }
    }

    private func stopGuide() {
        if guidePlaying { guideEchoUntil = Date().addingTimeInterval(1.5) }
        guidePlaying = false
        guide.stop()
    }

    /// VoiceOver can read a requested answer while the app's own voice is muted.
    /// Supply that text to the same echo filter that protects spoken prompts.
    func expectAccessibilitySpeech(_ text: String) {
        accessibilitySpeech = text
        accessibilityEchoUntil = Date().addingTimeInterval(min(120, max(5, Double(text.count) / 3 + 3)))
    }

    private func playbackEvidence() -> [String] {
        var texts = interruptedPlayback
        // A streaming request can contain the tail of an answer long after
        // the speaker falls silent. Keep that evidence until the next request.
        if !commandWindow { texts.append(contentsOf: playbackInRequest) }
        if Date() < accessibilityEchoUntil { texts.append(accessibilitySpeech) }
        if speaking || Date() < speechEchoUntil, let text = speechOutput?.spokenText { texts.append(text) }
        if guidePlaying || Date() < guideEchoUntil { texts.append(guide.spokenText) }
        return texts
    }

    private func interruptOutputOnce() {
        guard !interruptedOutputForRequest else { return }
        interruptedOutputForRequest = true
        // Cumulative ASR may still contain the prompt after playback has
        // stopped. Keep its text until this recognition request is replaced.
        interruptedPlayback = playbackEvidence()
        onWake?()
        speechOutput?.stop()
        stopGuide()
    }

    private func suspendCapture(_ message: String) {
        guard enabled, authorized else { return }
        token = UUID()
        stopGuide()
        releaseInput()
        status = message
    }

    private func resumeCapture() {
        guard enabled, authorized, !tapped, !interrupted else { return }
        let current = token
        // Give the audio route a moment to settle after an interruption.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if self.enabled, !self.tapped, self.token == current { self.listen() }
        }
    }

    func stop(_ message: String = "已关闭") {
        token = UUID()
        stopGuide()
        enabled = false
        authorized = false
        interrupted = false
        retries = 0
        endConversation()
        standbyEnabled = false
        oneShot = false
        windowDeadline = nil
        commandWindow = false
        localWakeWindow = false
        releaseInput()
        status = message
    }

    func cancelCloudInput() {
        if cloudInput != nil { finish(nil) }
    }

    func disableStandby() {
        if oneShot { standbyEnabled = false } else { stop() }
    }

    private func releaseInput(keepMicrophone: Bool = false) {
        #if DEBUG
        clipJob?.cancel()
        clipJob = nil
        #endif
        resetUtterance()
        inputRoute.route(to: nil, cloud: nil, stop: !keepMicrophone)
        localRequest = nil
        if !keepMicrophone {
            audio.stop()
            if tapped {
                audio.inputNode.removeTap(onBus: 0)
                tapped = false
            }
        }
        cloudInput?.stop()
        cloudInput = nil
        task?.cancel()
        task = nil
    }

    private func cancelPendingCommand() {
        pending?.cancel()
        pending = nil
        pendingWords = nil
        pendingFrontQuery = false
    }

    private func resetUtterance() {
        interruptedOutputForRequest = false
        interruptedPlayback.removeAll()
        cancelPendingCommand()
        playbackInRequest.removeAll()
        #if TOVA_VOICE_TEST
        simulatedInput = nil
        simulatedTimedInput = nil
        #endif
        acknowledgedPartial = nil
        addressCountInRequest = 0
        lastAddressAudio = nil
        heardExplicitWake = false
    }

    func start() {
        guard !standbyEnabled else { return }
        standbyEnabled = true
        launchUntil = nil
        guard !oneShot else { return }
        requestInput()
    }

    func listenOnce() {
        if oneShot {
            finish(nil)
            return
        }
        token = UUID()
        stopGuide()
        releaseInput()
        oneShot = true
        localWakeWindow = false
        cloudFailedThisWindow = false
        interruptedOutputForRequest = false
        interruptOutputOnce()
        // The new recognizer has no buffered welcome audio. A user may repeat
        // the exact example from that welcome as their command.
        speechEchoUntil = .distantPast
        windowDeadline = nil
        commandWindow = true
        requestInput()
    }

    private func requestInput() {
        authorized = false
        retries = 0
        enabled = true
        status = "正在请求权限"
        #if TOVA_VOICE_TEST
        authorized = true
        listen()
        #else
        let current = token
        SFSpeechRecognizer.requestAuthorization { auth in
            AVAudioApplication.requestRecordPermission { allowed in
                DispatchQueue.main.async {
                    guard self.token == current else { return }
                    guard allowed else { self.stop("请在系统设置中允许麦克风访问"); return }
                    let cloudOneShot = self.oneShot && UserDefaults.standard.bool(forKey: "cloudSpeech")
                    guard auth == .authorized || cloudOneShot else {
                        self.stop("请在系统设置中允许普通话语音识别")
                        return
                    }
                    self.authorized = true
                    self.listen()
                }
            }
        }
        #endif
    }

    private func acceptEnglishWake() {
        guard enabled, authorized, standbyEnabled, !commandWindow, !oneShot,
              !interrupted, !guidePlaying, pending == nil,
              !playbackEvidence().contains(where: Command.containsWakeExample) else { return }
        #if DEBUG
        DevelopmentPairing.recordVoiceEvent("english-wake-verified")
        #endif
        // A wake-only clip never contains or authorizes a command. Start a
        // fresh request so its late Mandarin hypothesis cannot wake twice.
        acknowledgeWake(final: true)
    }

    private func acknowledgeWake(final: Bool, localOnly: Bool = false) {
        interruptOutputOnce()
        localWakeWindow = localOnly
        if localOnly, let old = cloudInput {
            cloudInput = nil
            inputRoute.route(to: localRequest, cloud: nil)
            old.stop()
        }
        cloudFailedThisWindow = false
        commandWindow = true
        windowDeadline = nil
        if final {
            // A fresh request has no samples from the previous spoken example.
            speechEchoUntil = .distantPast
            restartRecognition()
        } else {
            // A partial wake often precedes the rest of a one-breath command.
            // Keep Apple's existing buffers until its final result arrives.
            armWindowTimeout(token)
            status = "请说问题或指令"
            if !localWakeWindow && tapped && cloudInput == nil && UserDefaults.standard.bool(forKey: "cloudSpeech"),
               let online = CloudListening(input: audio.inputNode.outputFormat(forBus: 0)) {
                startCloud(online, generation: token)
                inputRoute.route(to: localRequest, cloud: online)
            }
        }
        guard enabled, authorized else { return }
        // If VoiceOver was reading the answer, replace its announcement
        // through the same channel instead of speaking over it with a clip.
        if UIAccessibility.isVoiceOverRunning,
           Date() < accessibilityEchoUntil || !SpeechOutput.isEnabled || PromptCatalog.volume == 0 {
            let cue = SpeechPrompt.acknowledgement
            expectAccessibilitySpeech(cue)
            UIAccessibility.post(notification: .announcement, argument: cue)
            return
        }
        guard SpeechOutput.isEnabled, PromptCatalog.volume > 0 else { return }
        #if DEBUG
        DevelopmentPairing.recordVoiceEvent("wake-acknowledged")
        #endif
        guidePlaying = true
        guide.play(7) { [weak self] in
            guard let self else { return }
            self.guidePlaying = false
            #if DEBUG
            DevelopmentPairing.recordVoiceEvent("wake-cue-ended")
            #endif
            self.guideEchoUntil = Date().addingTimeInterval(1.5)
            self.refreshAfterWakeCue()
        }
    }

    // A live utterance often has no final result until several seconds after
    // the name. Once the cue finishes, stop decoding the old speaker audio as
    // part of the next question. Keep the mic, online stream and deadline.
    private func refreshAfterWakeCue() {
        guard commandWindow, acknowledgedPartial != nil, pending == nil, !interrupted else { return }
        #if TOVA_VOICE_TEST
        speechEchoUntil = .distantPast
        restartRecognition()
        #else
        guard tapped, let recognizer, localRequest != nil, recognizer.isAvailable else { return }
        let next = makeLocalRequest()
        speechEchoUntil = .distantPast
        resetUtterance()
        localRequest = next
        inputRoute.beginBridge(last: 0.42)
        inputRoute.route(to: next, cloud: cloudInput)
        task?.cancel()
        startLocalTask(next, recognizer: recognizer, generation: token)
        #if DEBUG
        DevelopmentPairing.recordVoiceEvent("command-listener-refreshed")
        #endif
        #endif
    }

    private func finish(_ command: Command?, status idleStatus: String = "已关闭", addressed: Bool = false) {
        let needsAcknowledgement = addressed && !commandWindow && !oneShot
        token = UUID()
        let current = token
        stopGuide()
        releaseInput(keepMicrophone: standbyEnabled)
        windowDeadline = nil
        commandWindow = false
        localWakeWindow = false
        oneShot = false
        enabled = standbyEnabled
        status = standbyEnabled ? "语音待命中" : idleStatus
        if let command {
            endConversation()
            switch command {
            case .start, .resume, .ask, .find:
                followUpUntil = Date().addingTimeInterval(followUpDuration)
            default: break
            }
            acknowledgeThisTurn = needsAcknowledgement
            execute?(command)
            acknowledgeThisTurn = false
        }
        else if standbyEnabled, idleStatus != "已关闭" {
            speechOutput?.offer(idleStatus, priority: .requested)
        }
        if standbyEnabled, token == current { listen() }
    }

    private func contextualCommand(_ text: String) -> Command? {
        guard standbyEnabled, !commandWindow, !guidePlaying,
              speechOutput?.playingUrgent != true, speechOutput?.playingAttention != true else { return nil }
        if let launchUntil, Date() < launchUntil, let request = Command.launchRequest(text) { return request }
        let inConversation = Date() < followUpUntil || (answerPlaybackPending && speaking)
        if inConversation, waitingForDoor?() == true, let door = Command.doorReply(text) { return door }
        if inConversation, waitingForItem?() == true, !Command.asksDoorDistance(text), !Command.quickOverview(text),
           let item = Command.itemReply(text) { return item }
        if inConversation, waitingForDestination?() == true || Command.wayfindingDestination(in: text) != nil,
           let destination = Command.destinationReply(text) {
            return destination
        }
        if guiding?() == true, Command.asksForDirections(text) || Command.quickOverview(text) || Command.asksDoorDistance(text) {
            return Command.followUp(text)
        }
        guard inConversation else { return nil }
        if let follow = Command.followUp(text) { return follow }
        // Keep the wake word available for barge-in. Free-form recognition
        // should not promote our own audio or an echoed partial to a new turn.
        guard !speaking, Date() >= accessibilityEchoUntil, Command.launchRequest(text) == nil else { return nil }
        return Command.conversationalFollowUp(text, chatting: chatting?() == true)
    }

    private func handle(_ result: SFSpeechRecognitionResult) {
        let playback = playbackEvidence()
        let transcriptions = result.transcriptions.isEmpty ? [result.bestTranscription] : result.transcriptions
        let candidates = transcriptions.prefix(5).map { transcription -> String in
            let text = transcription.formattedString
            if Command(text) != nil || contextualCommand(text) != nil { return text }
            // Preserve a user's address across an acoustic pause after the wake
            // word, even if Apple merged it with the device's opening speech.
            if !playback.isEmpty, let addressed = Command.userUtterance(text, playback: playback),
               Command(addressed) != nil || Command.wakeWords.contains(Command.normalize(addressed)) { return text }
            return Command.latestUtterance(text, segments: transcription.segments.map {
                ($0.timestamp, $0.duration, $0.substringRange)
            })
        }
        let best = transcriptions[0]
        var addressAudio: Range<TimeInterval>?
        // Some recognizers replace the old text with just the second name.
        // Only compare acoustic times from a primary, explicitly addressed result.
        if Command.wakeWords.contains(where: Command.normalize(best.formattedString).hasPrefix),
           let first = best.segments.first, let last = best.segments.last {
            let end = last.timestamp + last.duration
            if first.timestamp.isFinite, end.isFinite, end > first.timestamp {
                addressAudio = first.timestamp..<end
            }
        }
        handle(candidates, final: result.isFinal, addressAudio: addressAudio)
    }

    private func handle(_ transcript: String, final: Bool) {
        handle([transcript], final: final)
    }

    private static let acknowledgementPhrases = [PromptCatalog.guide(7)?.text ?? "", "诶我在", "哎我在", "欸我在",
                                                  "诶我再", "哎我再", "我在请说", "我在"]
        .map(Command.normalize).filter { !$0.isEmpty }.sorted { $0.count > $1.count }

    private func handle(_ candidates: [String], final: Bool, addressAudio: Range<TimeInterval>? = nil) {
        lastHearing = UUID()
        let playback = playbackEvidence()
        let cueTexts = Self.acknowledgementPhrases
        // A partial, its final and alternate spellings of the same address are
        // one call. A second explicit address in the same request is another.
        // Only the primary transcript can establish that a new call occurred.
        var candidates = candidates
        var repeatedCalls = 0
        if let first = candidates.first, let run = Command.repeatedAddress(first, acknowledgements: commandWindow ? cueTexts : []),
           Command.userUtterance(first, playback: playback) != nil,
           Command.userUtterance(run.latest, playback: playback) != nil {
            if case .cloudVision? = Command(run.latest) { candidates[0] = "" }
            else { candidates[0] = run.latest; repeatedCalls = run.count }
        }
        let cleaned = candidates.map { text -> String in
            guard commandWindow, guidePlaying || Date() < guideEchoUntil || acknowledgedPartial != nil else { return text }
            let normalized = Command.normalize(text)
            // A recognizer can revise the spelling of the same name as the
            // assistant's cue and the next instruction arrive in one result.
            let prefix = acknowledgedPartial == nil ? "" : (Command.wakeWords.first(where: normalized.hasPrefix) ?? "")
            let rest = String(normalized.dropFirst(prefix.count))
            guard !rest.isEmpty else { return text }
            // The acknowledgement can be spliced into the same transcript as
            // the next question. Never remove the initial 我 from 我前面有什么.
            if cueTexts.contains(rest) || ["哎", "诶", "欸"].contains(rest) { return "" }
            if let cue = cueTexts.first(where: { $0 != "我在" && rest.hasPrefix($0) }) {
                let afterCue = String(rest.dropFirst(cue.count))
                let action = Command(afterCue) ?? Command("托瓦" + afterCue)
                if case .cloudVision? = action { return "" }
                if action == .unlockTouch && !Command.allowsTouchUnlock(in: text) { return "" }
                return afterCue
            }
            if rest.hasPrefix("我在") {
                let suffix = String(rest.dropFirst(2))
                // A clipped cue can be just “我在”. Only strip it before a
                // recognized instruction. Keep “我在哪里” and “我在家” intact.
                let action = Command(suffix) ?? Command("托瓦" + suffix)
                if case .cloudVision? = action { return "" }
                if action == .privacySummary { return suffix }
                if Command.followUp(suffix) != nil { return suffix }
                switch Command.conversationalFollowUp(suffix) {
                case .find, .start, .resume, .pause, .stop, .narration, .help, .level, .replayBoard, .depth, .readDepth: return suffix
                default: break
                }
            }
            return text
        }
        var heard = Command.preferredTranscript(cleaned, playback: playback)
        if !oneShot, !commandWindow,
           Command.needsWakeAudio(cleaned.first ?? "") || Command.needsWakeAudio(heard ?? "") {
            // The new hypothesis supersedes a pending Mandarin command. Do
            // not let its timer fire while waiting for an acoustic decision.
            cancelPendingCommand()
            if final { scheduleCleanStandby(after: 0.35) }
            return
        }
        var laterCall = false
        if let addressAudio, let heard, Command.wakeWords.contains(Command.normalize(heard)) || Command(heard) != nil {
            if let lastAddressAudio {
                if addressAudio.upperBound < lastAddressAudio.lowerBound {
                    if final { restartRecognition() }
                    return
                }
                laterCall = acknowledgedPartial != nil && addressAudio.lowerBound >= lastAddressAudio.upperBound + 0.45
            }
            lastAddressAudio = addressAudio
        }
        if laterCall || (repeatedCalls > max(1, addressCountInRequest) && heard != nil) {
            acknowledgedPartial = nil
            interruptedOutputForRequest = false
            cancelPendingCommand()
            addressCountInRequest = repeatedCalls
        }
        if let text = heard {
            if Command.wakeWords.contains(Command.normalize(text)) {
                heardExplicitWake = true
                addressCountInRequest = max(addressCountInRequest, 1)
            } else if heardExplicitWake, Command(text) == nil, let corrected = Command.revisedAddress(text) {
                heard = corrected
            }
        }
        #if DEBUG
        if DevelopmentPairing.isolatesVoiceInput || DevelopmentPairing.checksLiveRoute || ProcessInfo.processInfo.arguments.contains("--check-barge-in") {
            // Only a developer-provided clip may produce written transcriptions.
            if DevelopmentPairing.usesCommandClip, let first = candidates.first {
                DevelopmentPairing.recordVoiceEvent("clip-text " + String(first.prefix(55)))
            }
            if DevelopmentPairing.checksLiveRoute {
                if DevelopmentPairing.checksLiveWake {
                    DevelopmentPairing.markWakeProbe(candidates)
                }
                // Count only the predefined parts of the acoustic test. Never
                // log unrelated microphone transcripts or audio.
                for part in ["头脑", "开启", "开始", "空间", "感知", "前面", "有什么"] where heard?.contains(part) == true {
                    if measuredSegments.insert(part).inserted {
                        DevelopmentPairing.recordVoiceEvent("matched-phrase-part-" + part)
                    }
                }
            }
            let event: String
            if heard == nil { event = "echo-or-empty" }
            else if let heard, Command(heard) != nil || Command.wakeWords.contains(Command.normalize(heard)) { event = "addressed" }
            else { event = "unaddressed" }
            let marker = (final ? "asr-final-" : "asr-partial-") + event
            if lastASREvent != marker {
                lastASREvent = marker
                DevelopmentPairing.recordVoiceEvent(marker)
            }
        }
        #endif
        let words = heard.map(Command.normalize) ?? ""
        if final, speaking, standbyEnabled, !commandWindow, !heardExplicitWake,
           !pendingFrontQuery, heard.flatMap(Command.init) == nil,
           Command.localPlaybackWake(cleaned, playback: playback) {
            #if DEBUG
            if DevelopmentPairing.checksLiveWake { DevelopmentPairing.recordVoiceEvent("local-alternate-wake") }
            #endif
            acknowledgeWake(final: true, localOnly: true)
            return
        }
        if !final, pending != nil, pendingWords == words { return }
        let pendingSoftWake = pendingWords.map(Command.softWakeWords.contains) == true
        let pendingWake = pendingSoftWake || pendingWords.map(Command.wakeWords.contains) == true
        // An echo-only revision must not discard a well-formed wake or view
        // question after the old answer has already been interrupted.
        if pending != nil, heard == nil, pendingWake || pendingFrontQuery {
            if !final { return }
            pending?.cancel()
            pending = nil
            if pendingWake { acknowledgeWake(final: true, localOnly: pendingSoftWake) }
            else { finish(.ask("前面有什么"), addressed: true) }
            return
        }
        if !final, pendingFrontQuery, !words.isEmpty, Command(heard ?? "") == nil,
           !["不要", "不是", "别", "不问", "取消", "算了", "不需要", "没说", "停止"].contains(where: words.contains),
           Command.followUp(heard ?? "") == nil { return }
        cancelPendingCommand()
        guard let heard else {
            if final { restartRecognition() }
            else if !speaking { scheduleCleanStandby(after: 1.4) }
            return
        }
        retries = 0
        let softWake = Command.softWakeWords.contains(words)
        let wakeOnly = softWake || Command.wakeWords.contains(words)
        if wakeOnly && acknowledgedPartial != nil {
            if final { restartRecognition() }
            return
        }
        let addressed = Command(heard)
        let allowDirect = commandWindow && !speaking && (!guidePlaying || words.count >= 2)
        let followUp = contextualCommand(heard)
        let item = allowDirect && waitingForItem?() == true && !Command.quickOverview(heard) && !Command.asksDoorDistance(heard) ? Command.itemReply(heard) : nil
        let door = allowDirect && waitingForDoor?() == true ? Command.doorReply(heard) : nil
        let command = addressed ?? door ?? item ?? (allowDirect && !wakeOnly ? Command("托瓦" + heard) : nil) ?? followUp
        switch command {
        case .cloudVision where localWakeWindow,
             .unlockTouch where localWakeWindow && addressed == nil:
            if final { finish(nil, status: "未听清，请再试一次") }
            return
        default: break
        }
        guard wakeOnly || command != nil else {
            if final && heardExplicitWake && !commandWindow && !oneShot {
                // Never invent a command from an uncertain final transcription.
                // Give the user a fresh local question window instead of silence.
                acknowledgeWake(final: true, localOnly: true)
            } else if final { restartRecognition() }
            else if !speaking { scheduleCleanStandby(after: 1.4) }
            return
        }
        // Stop audible output on the first addressed partial. Keep the same
        // recognition request running so the following words aren't clipped.
        let continuesListening = commandWindow && !wakeOnly && addressed == nil
        if !softWake && !continuesListening && (wakeOnly || addressed != nil || followUp != nil || speaking || guidePlaying) {
            interruptOutputOnce()
        }
        if command != nil && guidePlaying { stopGuide() }
        let current = token
        let action = DispatchWorkItem { [weak self] in
            guard let self, self.token == current else { return }
            self.pending = nil
            self.pendingWords = nil
            self.pendingFrontQuery = false
            if wakeOnly {
                if !final { self.acknowledgedPartial = words }
                self.acknowledgeWake(final: final, localOnly: softWake)
            } else {
                if !continuesListening { self.interruptOutputOnce() }
                self.finish(command, addressed: addressed != nil)
            }
        }
        if final {
            action.perform()
        } else {
            pending = action
            pendingWords = words
            pendingFrontQuery = addressed == .ask("前面有什么")
            let delay = wakeOnly ? (softWake ? 0.52 : 0.19) : (command?.recognitionDelay ?? 0.95)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
        }
    }

    private func restartRecognition() {
        token = UUID()
        releaseInput(keepMicrophone: true)
        listen()
    }

    /// A continuous microphone lacks the EOF supplied by a voice clip.
    /// Finalize only the current local utterance, keeping capture alive.
    private func finishPause(_ request: SFSpeechAudioBufferRecognitionRequest) {
        guard localRequest === request, enabled, tapped, !guidePlaying,
              pending == nil, cloudInput == nil,
              speaking || commandWindow || Date() < speechEchoUntil,
              inputRoute.finishIfCurrent(request) else { return }
        #if DEBUG
        if DevelopmentPairing.checksLiveWake { DevelopmentPairing.recordVoiceEvent("speech-pause") }
        #endif
        request.endAudio()
        // Most finals arrive immediately. Never leave a dead request in
        // charge of the microphone if the recognizer fails to finish.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: { [weak self, weak request] in
            guard let self, let request, self.localRequest === request, self.tapped else { return }
            self.inputRoute.beginBridge()
            self.restartRecognition()
        })
    }

    private func startCloud(_ online: CloudListening, generation: UUID) {
        cloudInput = online
        online.start { [weak self, weak online] words in
            guard let self, let online, self.token == generation, self.cloudInput === online else { return }
            self.cloudInput = nil
            self.inputRoute.route(to: self.localRequest, cloud: nil)
            if let words, !words.isEmpty {
                self.handle(words, final: true)
            } else {
                self.cloudFailedThisWindow = true
                // The local recognizer may have ended in silence first. Never
                // wait out the command window with neither listener active.
                if self.localRequest == nil { self.resumeCommandAfterSilence() }
            }
        }
    }

    private func resumeCommandAfterSilence() {
        guard commandWindow else { return }
        if standbyEnabled, let deadline = windowDeadline, deadline.timeIntervalSinceNow > 0.3 {
            recoverStandby("正在恢复聆听", silence: true, resetAudio: !audio.isRunning)
        } else {
            finish(nil, status: "未听清，请再试一次")
        }
    }

    private func recoverStandby(_ message: String, silence: Bool = false, resetAudio: Bool = false) {
        guard standbyEnabled, authorized, !interrupted else { stop(message); return }
        token = UUID()
        let retry = token
        releaseInput(keepMicrophone: !resetAudio)
        if !silence {
            retries = min(retries + 1, 4)
            status = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (silence ? 0.08 : Double(retries))) {
            if self.token == retry && self.standbyEnabled && !self.interrupted { self.listen() }
        }
    }

    private func rotateStandby(_ current: UUID, after interval: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            guard self.token == current, self.enabled, !self.commandWindow else { return }
            if self.pending != nil {
                self.rotateStandby(current, after: 2)
            } else {
                if self.tapped { self.inputRoute.beginBridge() }
                self.restartRecognition()
            }
        }
    }

    private func armWindowTimeout(_ current: UUID) {
        guard commandWindow else { return }
        let deadline = windowDeadline ?? Date().addingTimeInterval(12)
        windowDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow)) {
            if self.token == current, self.windowDeadline == deadline {
                self.finish(nil, status: "未听清，请再试一次")
            }
        }
    }

    #if DEBUG
    private func streamTestClip(into request: SFSpeechAudioBufferRecognitionRequest, generation: UUID) {
        guard clipIndex < (DevelopmentPairing.checksConversation ? 3 : 1) else { return }
        let turn = clipIndex
        clipIndex += 1
        clipJob = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                if turn > 0 {
                    let interrupt = turn == 1 && ProcessInfo.processInfo.arguments.contains("--check-interrupt-turn")
                    @MainActor func ready() -> Bool {
                        if interrupt && ProcessInfo.processInfo.arguments.contains("--check-interrupt-attention") {
                            guard speaking else { return false }
                            return speechOutput?.playingAttention == true
                        }
                        if commandWindow { return !guidePlaying }
                        return speaking == interrupt && readyForNextFixture?() == true
                    }
                    for _ in 0..<300 {
                        if ready() { break }
                        try await Task.sleep(nanoseconds: 100_000_000)
                    }
                    guard ready() else {
                        DevelopmentPairing.recordVoiceEvent("fixture-previous-turn-timeout")
                        return
                    }
                    try await Task.sleep(nanoseconds: interrupt ? 1_400_000_000 : 600_000_000)
                    if interrupt && speaking { DevelopmentPairing.recordVoiceEvent("fixture-during-playback") }
                } else if DevelopmentPairing.usesCommandClip {
                    try await Task.sleep(nanoseconds: 350_000_000)
                } else {
                    for _ in 0..<100 {
                        if speaking && speechOutput?.spokenText == SpeechPrompt.welcome { break }
                        try await Task.sleep(nanoseconds: 50_000_000)
                    }
                    try await Task.sleep(nanoseconds: 250_000_000)
                    guard token == generation, speaking, speechOutput?.spokenText == SpeechPrompt.welcome else {
                        DevelopmentPairing.recordVoiceEvent("clip-no-welcome")
                        return
                    }
                }
                let file = try AVAudioFile(forReading: DevelopmentPairing.conversationClip(turn),
                                           commonFormat: .pcmFormatFloat32, interleaved: false)
                let format = file.processingFormat
                let duration = Double(file.length) / format.sampleRate
                guard duration > 0, duration <= 10, (1...2).contains(format.channelCount) else {
                    DevelopmentPairing.recordVoiceEvent("clip-invalid-format")
                    return
                }
                let conditioner = SpeechConditioner(format: format)
                let chunk = AVAudioFrameCount(format.sampleRate / 20)
                guard chunk > 0 else { return }
                inputRoute.route(to: request, cloud: nil)
                DevelopmentPairing.recordVoiceEvent("fixture-stream-start")
                while file.framePosition < file.length {
                    try Task.checkCancellation()
                    guard token == generation,
                          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
                    try file.read(into: buffer, frameCount: chunk)
                    guard buffer.frameLength > 0 else { break }
                    let conditioned = conditioner.process(buffer)
                    _ = inputRoute.append(conditioned, active: conditioner.voiceActivity)
                    try await Task.sleep(nanoseconds: UInt64(1_000_000_000 * Double(buffer.frameLength) / format.sampleRate))
                }
                guard token == generation, !Task.isCancelled else { return }
                request.endAudio()
                DevelopmentPairing.recordVoiceEvent("fixture-stream-end")
            } catch is CancellationError {
                // A normal wake or command can supersede this request before EOF.
            } catch {
                DevelopmentPairing.recordVoiceEvent("clip-read-failed")
                request.endAudio()
            }
        }
    }
    #endif

    private func beginWelcomeWindow() {
        if standbyEnabled && launchUntil == nil {
            launchUntil = Date().addingTimeInterval(15)
        }
    }

    #if !TOVA_VOICE_TEST
    private func makeLocalRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = Command.recognitionHints
        return request
    }

    private func startLocalTask(_ request: SFSpeechAudioBufferRecognitionRequest,
                                recognizer: SFSpeechRecognizer, generation current: UUID) {
        task = recognizer.recognitionTask(with: request) { result, error in
            DispatchQueue.main.async {
                guard self.token == current, self.localRequest === request else { return }
                if let result { self.handle(result) }
                guard self.token == current, self.localRequest === request, let error = error as NSError? else { return }
                let silence = error.code == 1110 || error.code == 203
                if self.commandWindow {
                    // A recognizer can end in silence while the user waits
                    // for the local wake cue. Keep the original deadline.
                    self.localRequest = nil
                    self.inputRoute.route(to: nil, cloud: self.cloudInput)
                    if self.cloudInput == nil, silence {
                        self.resumeCommandAfterSilence()
                    } else if self.cloudInput == nil {
                        self.finish(nil, status: "未听清，请再试一次")
                    }
                    return
                }
                if !silence, request.customizedLanguageModel != nil, self.retries > 0 {
                    self.skipCustomizedModel = true
                }
                self.recoverStandby("正在恢复语音待命", silence: silence, resetAudio: !self.audio.isRunning)
            }
        }
    }
    #endif

    private func listen() {
        guard enabled, authorized else { return }
        guard !interrupted else { status = "音频被系统占用，正在等待"; return }
        token = UUID()
        let current = token
        interruptedOutputForRequest = false
        interruptedPlayback.removeAll()
        #if TOVA_VOICE_TEST
        beginWelcomeWindow()
        simulatedInput = { [weak self] text, final in
            guard let self, self.token == current else { return }
            self.handle(text, final: final)
        }
        simulatedTimedInput = { [weak self] text, final, range in
            guard let self, self.token == current else { return }
            self.handle([text], final: final, addressAudio: range)
        }
        armWindowTimeout(current)
        status = commandWindow ? "请说问题或指令" : "语音待命中"
        #else
        let localAvailable = SFSpeechRecognizer.authorizationStatus() == .authorized &&
            recognizer?.isAvailable == true && recognizer?.supportsOnDeviceRecognition == true
        #if DEBUG
        let fixtureMode = DevelopmentPairing.isolatesVoiceInput
        #else
        let fixtureMode = false
        #endif
        let cloudAllowed = !fixtureMode && !localWakeWindow && !cloudFailedThisWindow
            && commandWindow && UserDefaults.standard.bool(forKey: "cloudSpeech")
        guard localAvailable || cloudAllowed else {
            if commandWindow { finish(nil, status: "未听清，请再试一次") }
            else { recoverStandby("正在恢复语音待命") }
            return
        }
        let request = makeLocalRequest()
        if localAvailable && !commandWindow && !skipCustomizedModel {
            WakeLanguageModel.shared.prepareIfNeeded()
            request.customizedLanguageModel = WakeLanguageModel.shared.configurationIfReady
        }
        localRequest = localAvailable ? request : nil
        #if DEBUG
        if DevelopmentPairing.usesCommandClip {
            DevelopmentPairing.recordVoiceEvent("wake-language-model-" + WakeLanguageModel.shared.status)
        }
        #endif
        do {
            if !fixtureMode {
                if !tapped {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
                    // iOS otherwise suppresses the three lock pulses while the mic is active.
                    try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
                    try session.setActive(true)
                }
                let input = audio.inputNode
                if !tapped {
                    if !input.isVoiceProcessingEnabled { try? input.setVoiceProcessingEnabled(true) }
                    if input.isVoiceProcessingEnabled {
                        input.isVoiceProcessingBypassed = false
                        input.isVoiceProcessingAGCEnabled = true
                        input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
                    }
                }
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else { throw URLError(.resourceUnavailable) }
                let cloud = cloudAllowed ? CloudListening(input: format) : nil
                guard localAvailable || cloud != nil else { stop("当前音频设备无法用于语音识别"); return }
                if let cloud { startCloud(cloud, generation: current) }
                inputRoute.route(to: localAvailable ? request : nil, cloud: cloud)
                if !tapped {
                    let conditioner = SpeechConditioner(format: format)
                    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, inputRoute] buffer, _ in
                        let filtered = conditioner.process(buffer)
                        if let ended = inputRoute.append(filtered, active: conditioner.voiceActivity) {
                            DispatchQueue.main.async { [weak self] in self?.finishPause(ended) }
                        }
                    }
                    tapped = true
                }
                if !audio.isRunning { try audio.start() }
                #if DEBUG
                if DevelopmentPairing.checksLiveRoute {
                    let route = AVAudioSession.sharedInstance().currentRoute.inputs.first?.portType
                    DevelopmentPairing.recordVoiceEvent(route == .builtInMic ? "built-in-mic" : "external-input")
                    if input.isVoiceProcessingEnabled && !input.isVoiceProcessingBypassed && input.isVoiceProcessingAGCEnabled {
                        DevelopmentPairing.recordVoiceEvent("voice-processing-and-agc")
                    }
                }
                DevelopmentPairing.recordVoiceEvent("capture-started")
                #endif
            }
            beginWelcomeWindow()
            armWindowTimeout(current)
            status = commandWindow ? "请说问题或指令" : "语音待命中"
            guard localAvailable, let recognizer else { return }
            if !commandWindow { rotateStandby(current, after: 48) }
            startLocalTask(request, recognizer: recognizer, generation: current)
            #if DEBUG
            if fixtureMode {
                DevelopmentPairing.recordVoiceEvent("fixture-input-isolated")
                streamTestClip(into: request, generation: current)
            }
            #endif
        } catch {
            if commandWindow { finish(nil, status: "未听清，请再试一次") }
            else { recoverStandby("正在重新连接麦克风", resetAudio: true) }
        }
        #endif
    }
}

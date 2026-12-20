import SwiftUI
import AVFoundation
import Speech
import UniformTypeIdentifiers

private enum Page: Hashable { case space, depth, records, settings }

@main struct TOVAApp: App {
    init() {
        #if DEBUG
        DevelopmentPairing.recordVoiceEvent("launch")
        DevelopmentPairing.importIfPresent()
        DevelopmentPairing.checkWakeFixture()
        #endif
        if BackendAccess.isConfigured { BackendAccess.initializeOnlinePreferences() }
    }

    var body: some Scene { WindowGroup { LaunchView().tint(navy).preferredColorScheme(.light) } }
}

// Ask for preferences before activating the microphone or requesting permissions.
private struct LaunchView: View {
    @AppStorage("finishedTrailWelcome") private var finishedWelcome = false
    @AppStorage("touchLockSeconds") private var lockSeconds = 60
    @AppStorage("automaticVoice") private var automaticVoice = true
    @AppStorage("defaultLevel") private var defaultLevel = "标准"
    @AppStorage(StepLength.completedKey) private var finished = false
    @State private var returning = StepLength.hasPriorSetup(.standard)
        || AVAudioApplication.shared.recordPermission != .undetermined
        || SFSpeechRecognizer.authorizationStatus() != .notDetermined

    // A one-launch preview for testing upgrades without erasing any existing preferences.
    #if DEBUG
    @State private var previewSetup = ProcessInfo.processInfo.arguments.contains("--show-walking-setup")
    #else
    private let previewSetup = false
    #endif

    private var runningDiagnostic: Bool {
        #if DEBUG
        return DevelopmentPairing.isolatesVoiceInput || DevelopmentPairing.checksLiveRoute
            || ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--check-") }
        #else
        return false
        #endif
    }

    var body: some View {
        if !previewSetup && !runningDiagnostic && !finishedWelcome {
            WelcomeQuestions {
                automaticVoice = $0
                defaultLevel = $1
                lockSeconds = $2
                finishedWelcome = true
            }
        } else if !previewSetup && (finished || returning || runningDiagnostic) {
            Workspace().onAppear {
                if returning && !finished && !runningDiagnostic { finished = true }
            }
        } else {
            WalkingSetupView {
                finished = true
                #if DEBUG
                previewSetup = false
                #endif
            }.preferredColorScheme(.light)
        }
    }
}

struct Workspace: View {
    @StateObject private var engine = Perception()
    @StateObject private var voice = Voice()
    @StateObject private var touchGuard = TouchGuard()
    @AppStorage("touchLockSeconds") private var lockSeconds = 60
    @State private var spaceVisible = false
    @State private var enteredForeground = false
    @State private var requestingVoiceAfterPrompt = false
    @State private var welcomeWhenListening = false
    @State private var showingWearGuide = false
    @AppStorage("record") private var record = true
    @AppStorage("entries") private var entries = Data()
    @AppStorage("automaticVoice") private var automaticVoice = true
    @AppStorage("speech") private var speech = true
    @AppStorage("volume") private var volume = 1.0
    @AppStorage("defaultLevel") private var defaultLevel = "标准"
    @Environment(\.scenePhase) private var phase
    @State private var tab = Page.space
    @AppStorage("cloudSpeech") private var cloudSpeech = false
    @AppStorage("cloudChat") private var cloudChat = false
    @AppStorage("cloudVision") private var cloudVision = false
    @AppStorage("cloudTTS") private var cloudTTS = false
    @AppStorage("heardLocalWelcome") private var heardLocalWelcome = false
    @AppStorage("welcomedServiceAddress") private var welcomedServiceAddress = ""
    @AccessibilityFocusState private var homeTitleFocused: Bool
    @State private var showingConnection = false
    @State private var unavailableVoicePermission: String?
    // Decode the archive only when it changes, not on every live camera or voice update.
    @State private var history: [Entry] = []
    func save(_ list: [Entry]) { if let data = try? JSONEncoder().encode(list) { entries = data } }
    func answer(_ question: String) {
        engine.ask(question)
    }
    private var keepDisplayAwake: Bool {
        phase == .active && (voice.standbyEnabled || engine.running || engine.depthActive)
    }

    private var tabs: some View {
        TabView(selection: Binding(get: { tab }, set: { if !touchGuard.locked { tab = $0 } })) {
            NavigationStack { spatial }
                .tabItem { Label("空间", systemImage: "viewfinder") }.tag(Page.space)
            NavigationStack { DepthView(engine: engine) }
                .tabItem { Label("深度", systemImage: "square.3.layers.3d") }.tag(Page.depth)
            NavigationStack {
                RecordsView(entries: history, recording: record) { removed in
                    save(history.filter { !removed.contains($0.id) })
                }
            }.tabItem { Label("记录", systemImage: "clock") }.tag(Page.records)
            NavigationStack {
                SettingsView(engine: engine, voice: voice, setStandby: setStandby,
                             showWearGuide: { showingWearGuide = true },
                             showConnection: { showingConnection = true }, replayHelp: { run(.help) })
            }.tabItem { Label("设置", systemImage: "gearshape") }.tag(Page.settings)
        }
        .tint(TovaStyle.accent)
    }

    private struct LockTimer: Equatable {
        let session: UUID
        let seconds: Int
    }

    // Navigation, a modal sheet or a manual lock cancels the previous countdown.
    private var lockTimer: LockTimer? {
        guard phase == .active, tab == .space, spaceVisible, engine.running,
              !showingConnection, !showingWearGuide, !touchGuard.locked,
              let session = engine.trail?.id, [60, 120].contains(lockSeconds) else { return nil }
        return LockTimer(session: session, seconds: lockSeconds)
    }

    private var guardedTabs: some View {
        tabs
            .allowsHitTesting(!touchGuard.locked)
            .accessibilityHidden(touchGuard.locked)
            .background(TouchGuardShield(locked: touchGuard.manual, risk: engine.riskText))
            .overlay {
                if case .timed = touchGuard.mode {
                    TouchShield(voiceActive: voice.standbyEnabled, risk: engine.riskText, unlock: releaseTouchGuard)
                }
            }
            .task(id: lockTimer) {
                guard let timer = lockTimer else { return }
                do { try await Task.sleep(for: .seconds(timer.seconds)) } catch { return }
                guard !Task.isCancelled, timer == lockTimer else { return }
                touchGuard.lockForSession(timer.session)
                if !UIAccessibility.isVoiceOverRunning {
                    engine.speaker.readLocal("已开启防误触，长按解锁按钮两秒可解除。", requested: false)
                }
            }
            .onChange(of: engine.trail?.id) { _, session in
                if case let .timed(previous) = touchGuard.mode, previous != session { touchGuard.unlock() }
            }
    }

    var body: some View {
        guardedTabs
        .preferredColorScheme(.light)
        .onChange(of: voice.standbyEnabled) { _, enabled in
            if !enabled && touchGuard.manual { releaseTouchGuard() }
        }
        .task(id: touchGuard.manual) { await monitorLockedVoice() }
        #if DEBUG
        .onChange(of: guardReadiness, initial: true) { _, readiness in
            if let readiness { DevelopmentPairing.recordGuardReadiness(readiness) }
        }
        .task {
            if DepthDiagnostic.requested {
                await DepthDiagnostic.run(engine) { tab = $0 ? .depth : .space }
            }
        }
        #endif
        .onChange(of: entries, initial: true) { _, data in
            history = (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
        }
        .onChange(of: tab) { _, current in
            if current != .space, case .timed = touchGuard.mode { touchGuard.unlock() }
            if current != .depth { engine.closeDepth() }
            else if engine.running { engine.openDepth() }
        }
        .onAppear {
            engine.level = defaultLevel
            voice.bind(to: engine.speaker)
            voice.guiding = { [weak engine = self.engine] in engine?.narrating == true && engine?.running == true }
            voice.chatting = { [weak engine = self.engine] in engine?.chatting == true }
            voice.waitingForItem = { [weak engine = self.engine] in engine?.waitingForItem == true }
            voice.waitingForDestination = { [weak engine = self.engine] in engine?.waitingForDestination == true }
            voice.waitingForDoor = { [weak engine = self.engine] in engine?.waitingForDoor == true }
            engine.onAnswer = { [weak voice = self.voice, weak engine = self.engine] in
                voice?.answerReady()
                #if DEBUG
                if DevelopmentPairing.checksConversation {
                    DevelopmentPairing.recordVoiceEvent("answer-ready")
                    if let engine, engine.waitingForItem {
                        DevelopmentPairing.recordVoiceEvent("item-requested")
                    } else if let engine, engine.waitingForDestination {
                        DevelopmentPairing.recordVoiceEvent("destination-requested")
                    } else if let engine, engine.target == "卫生间" {
                        let answer = engine.answerText
                        let direction = answer.contains("指向右") ? "right" : answer.contains("指向左") ? "left" : "unknown"
                        DevelopmentPairing.recordVoiceEvent("destination-sign-" + direction)
                    }
                }
                #endif
            }
            #if DEBUG
            if DevelopmentPairing.checksConversation {
                voice.readyForNextFixture = { [weak engine = self.engine] in
                    guard let engine else { return false }
                    return !engine.answering && !engine.answerText.isEmpty
                }
            }
            #endif
            engine.onSessionEnd = { [weak voice = self.voice] in voice?.endPerception() }
            engine.presentAccessibleAnswer = { [weak voice = self.voice] text in
                guard SpeechOutput.shouldUseVoiceOver(for: text) else { return false }
                voice?.expectAccessibilitySpeech(text)
                UIAccessibility.post(notification: .announcement, argument: text)
                return true
            }
            voice.execute = { command in
                #if DEBUG
                if DevelopmentPairing.usesCommandClip || DevelopmentPairing.checksLiveRoute {
                    switch command {
                    case .start: DevelopmentPairing.recordVoiceEvent("routed-start")
                    case .resume: DevelopmentPairing.recordVoiceEvent("routed-resume")
                    case .find(let item):
                        DevelopmentPairing.recordVoiceEvent(item == "卫生间" ? "routed-restroom" : "routed-find")
                    case .ask(let text) where Command.asksForDirections(text):
                        DevelopmentPairing.recordVoiceEvent("routed-direction")
                    case .ask(let text):
                        let forward = Command.followUp(text) == .ask("前面有什么") || Command.normalize(text) == "前方有什么"
                        let action = text == "描述一下周围" ? "routed-surroundings" : "routed-other-question"
                        DevelopmentPairing.recordVoiceEvent(forward ? "routed-front" : action)
                    default: DevelopmentPairing.recordVoiceEvent("routed-other")
                    }
                    let defaults = UserDefaults.standard
                    let simulatedScene = DevelopmentPairing.checksSceneFixture && !record && !defaults.bool(forKey: "cloudSpeech")
                    let localCamera = DevelopmentPairing.checksLocalPerception &&
                          AVCaptureDevice.authorizationStatus(for: .video) == .authorized &&
                          !defaults.bool(forKey: "cloudVision") && !defaults.bool(forKey: "cloudSpeech") &&
                          !defaults.bool(forKey: "speech") && !record
                    guard simulatedScene || localCamera else {
                        if DevelopmentPairing.checksLiveRoute, command == .start,
                           ProcessInfo.processInfo.arguments.contains("--check-rearm") {
                            engine.say("好，主人，我来看看。")
                        }
                        return
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + (simulatedScene ? 55 : 12)) { engine.stop() }
                }
                if command == .pause { DevelopmentPairing.recordVoiceEvent("recognized-pause") }
                #endif
                engine.acknowledgeAddress = voice.acknowledgeThisTurn
                run(command)
                engine.acknowledgeAddress = false
                #if DEBUG
                if DevelopmentPairing.checksSceneFixture, command == .start,
                   ProcessInfo.processInfo.arguments.contains("--check-fixture-screen") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        if engine.running, tab == .space, !showingConnection, !showingWearGuide,
                           let view = engine.display.view, view.image != nil,
                           let window = view.window, let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
                            let format = UIGraphicsImageRendererFormat()
                            format.scale = 1
                            let shot = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                            }
                            try? shot.pngData()?.write(to: url.appendingPathComponent("TOVAFixtureScreen.png"), options: .atomic)
                            DevelopmentPairing.recordVoiceEvent("fixture-screen-ready")
                        }
                    }
                }
                #endif
            }
            voice.onWake = {
                #if DEBUG
                DevelopmentPairing.recordVoiceEvent(engine.speaker.speaking ? "interrupted-playback" : "wake")
                #endif
                engine.interruptForVoice()
            }
            enterHome()
            #if DEBUG
            DevelopmentPairing.recordVoiceStatus(voice.status)
            #endif
        }
        .onReceive(engine.speaker.$speaking) { speaking in
            #if DEBUG
            DevelopmentPairing.recordVoiceEvent(speaking ? "playback-start" : "playback-stopped")
            #endif
            if !speaking && requestingVoiceAfterPrompt { requestVoiceAfterPrompt() }
        }
        .onChange(of: voice.commandWindow) { _, listening in engine.listeningForCommand = listening }
        .onChange(of: keepDisplayAwake, initial: true) { _, awake in UIApplication.shared.isIdleTimerDisabled = awake }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: voice.status) { _, status in
            refreshVoicePermissions()
            handleVoiceStatus(status)
            #if DEBUG
            DevelopmentPairing.recordVoiceStatus(status)
            #endif
        }.onChange(of: engine.observation) { _, value in
            if record && engine.running && engine.updated != nil {
                save(Array(([Entry(id: UUID(), time: Date(), scene: engine.scene, message: value, isSearch: !engine.target.isEmpty)] + history).prefix(300)))
            }
        }.onChange(of: speech) { _, enabled in if !enabled { engine.speaker.stop() } }
        .onChange(of: cloudVision) { _, enabled in
            if !enabled {
                engine.resetCloud()
            }
        }
        .onChange(of: cloudTTS) { _, on in if !on { engine.speaker.stop() } }
        .onChange(of: cloudChat) { _, on in if !on { engine.clearConversation() } }
        .onChange(of: cloudSpeech) { _, on in if !on { voice.cancelCloudInput() } }
        .onChange(of: phase) { _, value in
            if value != .active { touchGuard.haptics.cancelAll() }
            if value == .background {
                touchGuard.unlock()
                enteredForeground = false
                requestingVoiceAfterPrompt = false
                welcomeWhenListening = false
                voice.stop()
                engine.stop()
            } else if value == .active { enterHome() }
        }
        .sheet(isPresented: $showingWearGuide) {
            NavigationStack {
                Onboarding { engine.say(Onboarding.instructions) }
            }
        }
        .sheet(isPresented: $showingConnection) {
            NavigationStack {
                ConnectionSettings(speaker: engine.speaker, prepareAnnouncement: voice.expectAccessibilitySpeech) {
                    engine.speaker.stop()
                    engine.resetCloud()
                    engine.clearConversation()
                    voice.cancelCloudInput()
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showingConnection = false } } }
            }
        }
    }

    #if DEBUG
    private var guardReadiness: String? {
        guard ProcessInfo.processInfo.arguments.contains("--check-touch-guard") else { return nil }
        let permissions = AVAudioApplication.shared.recordPermission == .granted
            && SFSpeechRecognizer.authorizationStatus() == .authorized
        return "foreground=\(phase == .active) automaticVoice=\(automaticVoice) permissions=\(permissions) "
            + "ready=\(voice.readyForTouchGuard) hapticsAllowed=\(AVAudioSession.sharedInstance().allowHapticsAndSystemSoundsDuringRecording)"
    }
    #endif

    private func lockTouches() {
        guard phase == .active, tab == .space, !showingWearGuide, !showingConnection,
              voice.readyForTouchGuard, !touchGuard.locked else { return }
        touchGuard.lock()
        // VoiceOver announces the shield when its focus moves.
        if !UIAccessibility.isVoiceOverRunning { engine.say(SpeechPrompt.touchLocked) }
    }

    private func monitorLockedVoice() async {
        // Not all hardware route or recognizer changes publish UI updates.
        // Allow brief microphone restarts without exposing the controls.
        var missingSince: ContinuousClock.Instant?
        while touchGuard.manual {
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            if voice.readyForTouchGuard {
                missingSince = nil
            } else if let missingSince {
                if missingSince.duration(to: .now) >= .seconds(5) { releaseTouchGuard() }
            } else { missingSince = .now }
        }
    }

    private func releaseTouchGuard() {
        guard touchGuard.locked else { return }
        touchGuard.unlock()
        guard phase == .active else { return }
        let text = SpeechPrompt.touchUnlocked
        if SpeechOutput.shouldUseVoiceOver(for: text) {
            voice.expectAccessibilitySpeech(text)
            UIAccessibility.post(notification: .announcement, argument: text)
        } else { engine.say(text) }
    }

    private func run(_ command: Command) {
        switch command {
        case .unlockTouch: releaseTouchGuard()
        case .replayBoard: engine.readPin(engine.trail?.pins.last)
        case .help: engine.say(SpeechPrompt.help)
        case .privacySummary:
            let summary = SpeechPrompt.privacySummary
            if SpeechOutput.shouldUseVoiceOver(for: summary) {
                voice.expectAccessibilitySpeech(summary)
                UIAccessibility.post(notification: .announcement, argument: summary)
            } else { engine.speaker.playPrivacySummary() }
        case .depth(false):
            engine.closeDepth()
            engine.say("深度画面已关闭。")
        case .depth(true), .readDepth:
            tab = .depth
            engine.openDepth(readAloud: true)
        case .start: beginGuidedPerception()
        case .resume: beginGuidedPerception(resuming: true)
        case .cloudVision(let enabled): setCloudVision(enabled)
        case .pause:
            if engine.running { engine.pause() }
            else if engine.depthActive { engine.closeDepth(); engine.say("深度画面已关闭。"); return }
            engine.say(engine.paused ? "空间感知已暂停" : "空间描述已关闭")
        case .stop: engine.stop(); engine.say("空间描述已关闭")
        case .narration(let enabled):
            engine.setNarration(enabled)
            engine.say(enabled ? "已开启自动描述" : "已关闭自动描述，仍可提问")
        case .level(let level):
            engine.level = level
            defaultLevel = level
            engine.say("已切换为" + level + "描述")
        case .exit:
            touchGuard.unlock()
            automaticVoice = false
            voice.stop()
            engine.clearConversation()
            engine.say(SpeechPrompt.standbyDisabled)
        case .find(let item): engine.find(item)
        case .ask(let text): answer(text)
        }
    }

    private var spatial: some View {
        SpaceView(engine: engine, voice: voice, touchGuard: touchGuard, permissionIssue: unavailableVoicePermission,
                  sendsKeyframes: cloudVision, homeFocus: $homeTitleFocused,
                  settings: { tab = .settings }, wearGuide: { showingWearGuide = true },
                  enableStandby: { setStandby(true) }, lockTouches: lockTouches, run: run)
        .onAppear { spaceVisible = true }
        .onDisappear { spaceVisible = false }
        .accessibilityAction(.magicTap) {
            guard !touchGuard.locked, phase == .active, tab == .space, !showingConnection, !showingWearGuide else { return }
            voice.listenOnce()
        }
    }

    private func refreshVoicePermissions() {
        let micDenied = AVAudioApplication.shared.recordPermission == .denied
        let speech = SFSpeechRecognizer.authorizationStatus()
        if speech == .restricted {
            unavailableVoicePermission = "系统已限制语音识别，暂时无法使用语音唤醒。"
        } else {
            let missing = [(micDenied, "麦克风"), (speech == .denied, "语音识别")]
                .compactMap { denied, name in denied ? name : nil }
            unavailableVoicePermission = missing.isEmpty ? nil : "使用语音唤醒需要在系统设置中允许" + missing.joined(separator: "和") + "。"
        }
    }

    private var configuredService: Bool {
        BackendAccess.isConfigured
    }

    private func handleVoiceStatus(_ status: String) {
        guard phase == .active else { return }
        if welcomeWhenListening && voice.standbyEnabled && status == "语音待命中" {
            welcomeWhenListening = false
            playWelcome()
        } else if !voice.enabled && status != "已关闭" {
            welcomeWhenListening = false
            if UIAccessibility.isVoiceOverRunning && (!speech || volume == 0) {
                voice.expectAccessibilitySpeech(status)
                UIAccessibility.post(notification: .announcement, argument: status)
            } else if unavailableVoicePermission != nil {
                engine.say(SpeechPrompt.permissionDenied)
            } else {
                engine.say(status == "未听清，请再试一次" ? status : SpeechPrompt.listeningUnavailable)
            }
        }
    }

    private func playWelcome() {
        if !speech || volume == 0 {
            if UIAccessibility.isVoiceOverRunning { homeTitleFocused = true }
            return
        }
        guard automaticVoice else { engine.say(SpeechPrompt.standbyDisabled); return }
        #if DEBUG
        if DevelopmentPairing.checksConversation { engine.say(SpeechPrompt.ready); return }
        if DevelopmentPairing.checksLiveWake { engine.say(SpeechPrompt.help); return }
        if DevelopmentPairing.usesCommandClip || DevelopmentPairing.checksLiveRoute { return }
        if DevelopmentPairing.usesBargeInClip {
            engine.say(SpeechPrompt.welcome)
            return
        }
        #endif
        let address = UserDefaults.standard.string(forKey: "backendURL") ?? ""
        if cloudVision && configuredService && welcomedServiceAddress != address {
            welcomedServiceAddress = address
            heardLocalWelcome = true
            engine.say(cloudTTS ? SpeechPrompt.pairedWelcome : SpeechPrompt.visualWelcome)
        } else if !heardLocalWelcome {
            heardLocalWelcome = true
            engine.say(SpeechPrompt.welcome)
        } else { engine.say(SpeechPrompt.ready) }
    }

    private func enterHome() {
        #if DEBUG
        if DepthDiagnostic.requested { return }
        #endif
        guard phase == .active else { return }
        refreshVoicePermissions()
        if requestingVoiceAfterPrompt && !engine.speaker.speaking {
            requestVoiceAfterPrompt()
            return
        }
        if enteredForeground {
            if welcomeWhenListening { handleVoiceStatus(voice.status) }
            return
        }
        enteredForeground = true
        guard automaticVoice else { playWelcome(); return }
        if unavailableVoicePermission != nil {
            if speech && volume > 0 { engine.say(SpeechPrompt.permissionDenied) }
            else if UIAccessibility.isVoiceOverRunning { homeTitleFocused = true }
            return
        }
        let needsPermission = SFSpeechRecognizer.authorizationStatus() == .notDetermined
            || AVAudioApplication.shared.recordPermission == .undetermined
        if needsPermission {
            requestingVoiceAfterPrompt = true
            if speech && volume > 0 { engine.say(SpeechPrompt.voicePermissions) }
            if !engine.speaker.speaking { requestVoiceAfterPrompt() }
        } else {
            welcomeWhenListening = true
            voice.start()
        }
    }

    private func requestVoiceAfterPrompt() {
        guard phase == .active, requestingVoiceAfterPrompt else { return }
        requestingVoiceAfterPrompt = false
        guard automaticVoice else { return }
        welcomeWhenListening = true
        voice.start()
    }

    private func beginGuidedPerception(resuming: Bool = false) {
        if resuming { engine.resumeGuidedPerception() }
        else { engine.startGuidedPerception() }
    }

    private func setCloudVision(_ enabled: Bool) {
        guard !enabled || configuredService else {
            engine.say(SpeechPrompt.setup)
            return
        }
        cloudVision = enabled
        // Assigning false to an already-off switch must still persist the spoken opt-out.
        UserDefaults.standard.set(enabled, forKey: "cloudVision")
        engine.say(enabled ? SpeechPrompt.cloudOn : SpeechPrompt.cloudOff)
    }

    private func setStandby(_ enabled: Bool) {
        automaticVoice = enabled
        if !enabled { welcomeWhenListening = false; requestingVoiceAfterPrompt = false }
        if enabled { voice.start() }
        else { voice.disableStandby(); engine.clearConversation() }
    }
}

private struct ConnectionSettings: View {
    let speaker: SpeechOutput
    let prepareAnnouncement: (String) -> Void
    let resetConnection: () -> Void
    // Preview the initial choices before pairing. Only a verified connection
    // persists defaults for the services that actually process requests.
    @AppStorage("cloudVision") private var cloudVision = true
    @AppStorage("cloudSpeech") private var cloudSpeech = true
    @AppStorage("cloudChat") private var cloudChat = true
    @AppStorage("cloudTTS") private var cloudTTS = true
    @State private var configured = false
    @State private var selectingFile = false
    @State private var connecting = false
    @State private var status = ""
    @State private var connectionTask: Task<Void, Never>?
    private let connectionNotice = "首次连接默认开启在线服务。TOVA 与火山引擎会按需处理画面、指令语音和文字。"

    var body: some View {
        Form {
            Section {
                LabeledContent("服务连接", value: configured ? "已设置" : "尚未设置")
                if configured {
                    Button("检查连接", systemImage: "network", action: checkConnection)
                        .disabled(connecting)
                        .accessibilityHint("仅检查服务状态，不发送画面或语音。")
                }
                Button(connecting ? "正在连接…" : configured ? "更换服务连接" : "连接并启用在线服务") {
                    selectingFile = true
                }.disabled(connecting)
                    .accessibilityHint(Text(connectionNotice))
                if !status.isEmpty { Text(status).font(.subheadline) }
            } footer: {
                Text(connectionNotice).font(.subheadline).foregroundStyle(TovaStyle.muted)
            }
            Section("在线服务") {
                Toggle("在线空间理解", isOn: $cloudVision)
                Toggle("在线聊天", isOn: $cloudChat)
                Toggle("在线识别语音指令", isOn: $cloudSpeech)
                Toggle("在线朗读", isOn: $cloudTTS)
            }
            .disabled(!configured || connecting)
            Section {
                NavigationLink {
                    PrivacyPolicyView(speaker: speaker)
                } label: {
                    Label("隐私政策", systemImage: "hand.raised")
                }
            }
        }
        .navigationTitle("空间服务与隐私")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(TovaStyle.canvas)
        .tint(TovaStyle.teal)
        .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let file): connect(file)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { report("无法选择连接文件，请再试一次。") }
            }
        }
        .onAppear { configured = BackendAccess.isConfigured }
        .onDisappear { connectionTask?.cancel() }
    }

    private func report(_ message: String) {
        status = message
        if UIAccessibility.isVoiceOverRunning {
            prepareAnnouncement(message)
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    }

    private func checkConnection() {
        connecting = true
        status = "正在检查空间服务…"
        connectionTask = Task { @MainActor in
            defer { connecting = false }
            do {
                try await BackendAccess.checkVision()
                guard !Task.isCancelled else { return }
                report("空间服务已连接，视觉模型已配置。")
            } catch {
                guard !Task.isCancelled else { return }
                report(error.localizedDescription + " 请检查本地网络权限和 Wi-Fi。")
            }
        }
    }

    private func connect(_ file: URL) {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            data = try handle.read(upToCount: 32_769) ?? Data()
            guard !data.isEmpty, data.count <= 32_768 else {
                report("连接文件无效，请重新选择。")
                return
            }
        } catch {
            report("无法读取连接文件，请重新选择。")
            return
        }
        connecting = true
        status = ""
        connectionTask = Task { @MainActor in
            defer { connecting = false }
            do {
                try await BackendAccess.connect(using: data)
                resetConnection()
                guard !Task.isCancelled else { return }
                configured = true
                report("空间服务已连接。")
            } catch {
                guard !Task.isCancelled else { return }
                if error is URLError { report("暂时无法连接空间服务，请检查网络后重试。") }
                else { report(error.localizedDescription) }
            }
        }
    }
}

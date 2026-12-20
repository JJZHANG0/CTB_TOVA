import SwiftUI
import AVFoundation
import Speech
import UniformTypeIdentifiers

let navy = Color(red: 23/255, green: 39/255, blue: 68/255)
struct PrimaryAction: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(.white).background(navy, in: RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

struct Entry: Codable, Identifiable {
    let id: UUID
    let time: Date
    let scene: String
    let message: String

    // Preserve saved records, including the spatial part of an older mixed description.
    var displayMessage: String {
        let diagnostics = ["设备令牌", "后端", "视觉配置", "正在查看提问时的画面", "已启用视觉服务", "镜头中央表面", "镜头中央可能有近距离表面"]
        func isDiagnostic(_ text: String) -> Bool {
            text.hasSuffix("已回答") || diagnostics.contains(where: text.contains)
        }
        guard !isDiagnostic(scene) else { return "" }
        return message.components(separatedBy: "。")
            .filter { !$0.isEmpty && !isDiagnostic($0) }
            .joined(separator: "。")
    }
}

@main struct TOVAApp: App {
    init() {
        #if DEBUG
        DevelopmentPairing.recordVoiceEvent("launch")
        DevelopmentPairing.importIfPresent()
        DevelopmentPairing.checkWakeFixture()
        #endif
    }

    var body: some Scene { WindowGroup { LaunchView().tint(navy).preferredColorScheme(.light) } }
}

private struct LaunchView: View {
    @AppStorage("finishedTrailWelcome") private var finishedWelcome = false
    @AppStorage("touchLockSeconds") private var lockSeconds = 60
    @AppStorage("automaticVoice") private var automaticVoice = true
    @AppStorage("defaultLevel") private var defaultLevel = "标准"
    private var needsWelcome: Bool {
        #if DEBUG
        if DevelopmentPairing.isolatesVoiceInput || DevelopmentPairing.checksLiveRoute { return false }
        #endif
        return !finishedWelcome
    }

    var body: some View {
        if needsWelcome {
            WelcomeQuestions { useVoice, detail, seconds in
                automaticVoice = useVoice
                defaultLevel = detail
                lockSeconds = seconds
                finishedWelcome = true
            }
        } else {
            Workspace()
        }
    }
}

struct Workspace: View {
    @StateObject private var engine = Perception()
    @StateObject private var voice = Voice()
    @AppStorage("touchLockSeconds") private var lockSeconds = 60
    @State private var locked = false
    @State private var lockCycle = UUID()
    @State private var enteredForeground = false
    @State private var requestingVoiceAfterPrompt = false
    @State private var welcomeWhenListening = false
    @State private var showingWearGuide = false
    @AppStorage("record") private var record = true
    @AppStorage("previewCorrection") private var previewCorrection: CameraPreviewCorrection = .automatic
    @AppStorage("entries") private var entries = Data()
    @AppStorage("automaticVoice") private var automaticVoice = true
    @AppStorage("speech") private var speech = true
    @AppStorage("rate") private var rate = 0.5
    @AppStorage("volume") private var volume = 1.0
    @AppStorage("defaultLevel") private var defaultLevel = "标准"
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var tab = 0
    @AppStorage("cloudSpeech") private var cloudSpeech = false
    @AppStorage("cloudChat") private var cloudChat = false
    @AppStorage("cloudVision") private var cloudVision = false
    @AppStorage("cloudTTS") private var cloudTTS = false
    @AppStorage("heardLocalWelcome") private var heardLocalWelcome = false
    @AppStorage("welcomedServiceAddress") private var welcomedServiceAddress = ""
    @AccessibilityFocusState private var homeTitleFocused: Bool
    @AppStorage("riskAlerts") private var riskAlerts = true
    @AppStorage("riskSensitivity") private var riskSensitivity = "标准"
    @AppStorage("riskHaptics") private var riskHaptics = false
    @AppStorage("stepLengthMeters") private var stepLengthMeters: Double?
    @State private var showingConnection = false
    @State private var unavailableVoicePermission: String?
    @Environment(\.openURL) private var openURL
    let levels = ["简洁","标准","详细"]
    var history: [Entry] { (try? JSONDecoder().decode([Entry].self, from: entries)) ?? [] }
    func save(_ list: [Entry]) { if let data = try? JSONEncoder().encode(list) { entries = data } }
    func answer(_ question: String) {
        engine.ask(question)
    }
    private var keepDisplayAwake: Bool {
        phase == .active && (voice.standbyEnabled || engine.running)
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { spatial }.tabItem { Label("空间", systemImage: "viewfinder") }.tag(0)
            NavigationStack { records }.tabItem { Label("记录", systemImage: "clock") }.tag(1)
            NavigationStack { settings }.tabItem { Label("设置", systemImage: "gearshape") }.tag(2)
        }
        .allowsHitTesting(!locked)
        .accessibilityHidden(locked)
        .overlay {
            if locked {
                TouchShield(voiceActive: voice.standbyEnabled) { unlock() }
            }
        }
        .task(id: ShieldTimer(session: engine.trail?.id, delay: lockSeconds, cycle: lockCycle)) {
            locked = false
            guard let id = engine.trail?.id, [60, 120].contains(lockSeconds) else { return }
            do { try await Task.sleep(for: .seconds(lockSeconds)) } catch { return }
            guard !Task.isCancelled, engine.trail?.id == id else { return }
            showingWearGuide = false
            showingConnection = false
            locked = true
            engine.speaker.readLocal("已开启防误触，长按解锁按钮两秒可解除。", requested: false)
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
                        if engine.running, tab == 0, !showingConnection, !showingWearGuide,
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
                save(Array(([Entry(id: UUID(), time: Date(), scene: engine.scene, message: value)] + history).prefix(300)))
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
            if value == .background {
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
                ConnectionSettings(prepareAnnouncement: voice.expectAccessibilitySpeech) {
                    engine.speaker.stop()
                    engine.resetCloud()
                    engine.clearConversation()
                    voice.cancelCloudInput()
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showingConnection = false } } }
            }
        }
    }

    private struct ShieldTimer: Equatable {
        let session: UUID?
        let delay: Int
        let cycle: UUID
    }

    private func unlock() {
        locked = false
        lockCycle = UUID()
    }

    private func run(_ command: Command) {
        switch command {
        case .unlockScreen:
            unlock()
            engine.speaker.readLocal("防误触已解除。")
        case .replayBoard: engine.readPin(engine.trail?.pins.last)
        case .help: engine.say(SpeechPrompt.help)
        case .start: beginGuidedPerception()
        case .resume: beginGuidedPerception(resuming: true)
        case .cloudVision(let enabled): setCloudVision(enabled)
        case .pause:
            if engine.running { engine.pause() }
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
            automaticVoice = false
            voice.stop()
            engine.clearConversation()
            engine.say(SpeechPrompt.standbyDisabled)
        case .find(let item): engine.find(item)
        case .ask(let text): answer(text)
        }
    }

    var spatial: some View {
        GeometryReader { geometry in
            let portrait = geometry.size.height >= geometry.size.width
            let wide = !portrait && geometry.size.width >= 640 && !dynamicType.isAccessibilitySize
            spatialContent(wide: wide, viewport: geometry.size)
        }
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityAction(.magicTap) {
            guard phase == .active, tab == 0, !showingConnection, !showingWearGuide else { return }
            voice.listenOnce()
        }
    }

    private func spatialContent(wide: Bool, viewport: CGSize) -> some View {
        let portrait = viewport.height >= viewport.width
        let compactLive = portrait && engine.running && !dynamicType.isAccessibilitySize
        let pauseInHeader = engine.running && (wide || compactLive)
        let columns = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
        return ScrollView {
            VStack(alignment: .leading, spacing: wide || compactLive ? 12 : 20) {
                HStack(spacing: 16) {
                    if !dynamicType.isAccessibilitySize && !compactLive {
                        Image("Wordmark").resizable().scaledToFit().frame(width: 85).accessibilityHidden(true)
                    }
                    Text("空间助手").font(.title.bold()).accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($homeTitleFocused)
                    Spacer(minLength: 0)
                    if pauseInHeader {
                        Button { engine.pause() } label: {
                            Label("暂停感知", systemImage: "pause.fill").font(.headline).frame(minHeight: 44)
                        }.padding(.horizontal, 14)
                            .background(navy.opacity(0.07), in: Capsule())
                    }
                    Button { tab = 2 } label: {
                        Image(systemName: "gearshape").font(.title3).frame(width: 48, height: 48)
                    }.accessibilityLabel("打开设置")
                }
                if !engine.riskText.isEmpty {
                    Label(engine.riskText, systemImage: "exclamationmark.triangle.fill")
                        .font(.headline).accessibilityLabel("风险提醒，" + engine.riskText)
                }
                if let map = engine.trail {
                    TrailView(map: map) { engine.readPin($0) }.id(map.id)
                }
                if wide && engine.running {
                    Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 14) {
                        GridRow {
                            voiceControls
                            preview.gridCellUnsizedAxes(.vertical)
                        }
                        GridRow {
                            answerPanel
                            cameraPanel(videoAbove: true, viewport: viewport)
                        }
                    }
                } else if compactLive {
                    liveVoiceStrip
                    fittedPreview(viewport)
                    answerPanel
                    if unavailableVoicePermission != nil { voiceGuidance }
                    cameraPanel(videoAbove: true, viewport: viewport)
                } else {
                    columns {
                        VStack(alignment: .leading, spacing: 16) {
                            voiceControls
                            answerPanel
                        }.frame(maxWidth: .infinity, alignment: .topLeading).accessibilityElement(children: .contain)
                        cameraPanel(videoAbove: false, viewport: viewport)
                    }
                }
            }.foregroundStyle(navy).padding(.horizontal, 20).padding(.vertical, wide ? 8 : 16)
        }
    }

    private var preview: some View {
        Color.black.overlay {
            CameraPreview(display: engine.display, correction: previewCorrection)
        }.clipShape(RoundedRectangle(cornerRadius: 20))
            .accessibilityHidden(true)
    }

    private func fittedPreview(_ viewport: CGSize) -> some View {
        FittedCameraPreview(display: engine.display, correction: previewCorrection, viewport: viewport)
    }

    private var answerPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !engine.proactiveText.isEmpty {
                Label("出行提醒", systemImage: "signpost.right.fill")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Text(engine.proactiveText)
            }
            if !engine.answerText.isEmpty {
                Text(engine.answering ? (engine.handlingChat ? "正在回应" : "正在查看") : "最近答复")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Text(engine.answerText)
                if !engine.answering && (UIAccessibility.isVoiceOverRunning || (speech && volume > 0)) {
                    Button("重听答复") { engine.ask("重复上一条描述") }.frame(minHeight: 44)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func cameraPanel(videoAbove: Bool, viewport: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            cameraControls(videoAbove: videoAbove, viewport: viewport)
            Button("听取使用方法") { run(.help) }
                .frame(minHeight: 44).disabled(!speech || volume == 0)
        }.frame(maxWidth: .infinity, alignment: .topLeading).accessibilityElement(children: .contain)
    }

    private var voiceStatus: some View {
        Label(voice.status == "已关闭" ? "语音待命已关闭" : voice.status,
              systemImage: voice.commandWindow ? "waveform" : "ear")
            .font(.headline)
    }

    @ViewBuilder private var voiceGuidance: some View {
        if let unavailableVoicePermission {
            Text(unavailableVoicePermission)
            Button("打开系统权限设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }.underline().frame(minHeight: 44)
        } else {
            Text(voice.commandWindow ? "请说出你想知道的事。" :
                 voice.canContinue ? "可以接着说，不用再叫我。" :
                 voice.standbyEnabled ? "叫「托瓦」或英文 TOVA，听到应声后再提问。" : "点按「说出问题」即可提问。")
                .font(.title3.weight(.medium))
        }
    }

    private var liveVoiceStrip: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                voiceStatus.fixedSize()
                Spacer(minLength: 0)
                askButton(compact: true).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 8) { voiceStatus; askButton() }
        }
        .padding(12).foregroundStyle(.white)
        .background(navy, in: RoundedRectangle(cornerRadius: 16))
    }

    private var voiceControls: some View {
        VStack(alignment: .leading, spacing: 16) {
            voiceStatus
            if dynamicType.isAccessibilitySize { askButton() }
            voiceGuidance
            if !dynamicType.isAccessibilitySize { askButton() }
        }.padding(20)
            .frame(maxWidth: .infinity, minHeight: engine.running ? 224 : nil, alignment: .center)
            .foregroundStyle(.white)
            .background(navy, in: RoundedRectangle(cornerRadius: 20))
    }

    private func askButton(compact: Bool = false) -> some View {
        Button { voice.listenOnce() } label: {
            Label(voice.oneShot ? "取消聆听" : "说出问题", systemImage: voice.oneShot ? "stop.fill" : "mic.fill")
                .font(.headline).padding(.horizontal, compact ? 12 : 0)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 48 : 56)
                .foregroundStyle(navy).background(.white, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
            .accessibilityHint(voice.oneShot ? "停止本次聆听。" : "直接提问，无需说唤醒词。询问周围时会打开摄像头。")
    }

    private func cameraControls(videoAbove: Bool, viewport: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if videoAbove {
                Label(engine.status, systemImage: "viewfinder").font(.headline)
            } else {
                Text("空间感知").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Label(engine.paused ? "已暂停" : engine.status, systemImage: "viewfinder")
                    .font(.subheadline)
                Button {
                    if engine.running { engine.pause() }
                    else if engine.paused { beginGuidedPerception(resuming: true) }
                    else { beginGuidedPerception() }
                } label: {
                    Label(engine.running ? "暂停感知" : engine.paused ? "恢复感知" : "开始感知",
                          systemImage: engine.running ? "pause.fill" : "play.fill")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                        .background(navy.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain)
            }
            if configuredService || cloudVision {
                Toggle("在线空间理解", isOn: Binding(get: { cloudVision }, set: setCloudVision))
                Text(cloudVision ? "在线理解会发送关键画面。可以说「托瓦，关闭在线空间理解」。" :
                    "开启后将发送画面和问题到空间服务。也可以说「托瓦，开启在线空间理解」。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if engine.running {
                if !videoAbove { fittedPreview(viewport) }
                Toggle("播报环境变化", isOn: Binding(get: { engine.narrating }, set: engine.setNarration))
                    .accessibilityHint("开启后会主动留意行人灯、公交站牌、地铁导向和售票处。说安静一点可暂停。")
                Button("描述一下周围") { engine.ask("描述一下周围") }.frame(minHeight: 44)
                if !engine.target.isEmpty {
                    LabeledContent("正在寻找", value: engine.target)
                    Button("结束寻找") { engine.cancelFind() }.frame(minHeight: 44)
                }
                if let time = engine.updated {
                    Divider()
                    Text("最近观测").font(.headline).accessibilityAddTraits(.isHeader)
                    Text(engine.observation)
                    Text(time.formatted(date: .omitted, time: .standard)).font(.subheadline).foregroundStyle(.secondary)
                }
                if cloudVision { Text(engine.cloudStatus).font(.subheadline).foregroundStyle(.secondary) }
            }
            if engine.running || engine.paused {
                Button("结束本次感知") { run(.stop) }.frame(minHeight: 44)
            }
        }
    }

    private var standbyControls: some View {
        Toggle("语音待命", isOn: Binding(get: { voice.standbyEnabled }, set: setStandby))
            .accessibilityHint("开启后可以说中文托瓦，或单独说英文 TOVA。关闭后仍可点按说出问题。")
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
        guard let address = UserDefaults.standard.string(forKey: "backendURL") else { return false }
        return BackendAccess.validBaseURL(address) && BackendAccess.hasToken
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
        #if DEBUG
        let defaults = UserDefaults.standard
        if configuredService && defaults.bool(forKey: "devServerPaired")
            && defaults.string(forKey: "devServerURL") == defaults.string(forKey: "backendURL")
            && !ServicePreference.wasSaved("cloudChat") {
            cloudChat = true
        }
        #endif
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
    var records: some View {
        let visible = history.filter { !$0.displayMessage.isEmpty }
        return List {
            if visible.isEmpty {
                ContentUnavailableView("还没有感知记录", systemImage: "clock",
                    description: Text(record ? "开启感知后可在这里回顾观测。" : "已关闭本机记录。"))
            }
            ForEach(visible) { entry in
                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.time.formatted() + " · " + entry.scene).font(.subheadline)
                    Text(entry.displayMessage)
                }.accessibilityElement(children: .combine)
            }.onDelete { offsets in
                let removed = Set(offsets.map { visible[$0].id })
                save(history.filter { !removed.contains($0.id) })
            }
        }.navigationTitle("感知记录").toolbar { if !visible.isEmpty { EditButton() } }
    }

    private var calibratedStepCentimeters: Int? {
        guard let meters = stepLengthMeters, (0.25...1.30).contains(meters) else { return nil }
        return Int((meters * 100).rounded())
    }

    var settings: some View {
        Form {
            Section("语音与聆听") {
                standbyControls
                Button("系统麦克风模式") { AVCaptureDevice.showSystemUserInterface(.microphoneModes) }
                    .accessibilityHint("系统支持时，可选择语音突显以减轻环境声。")
                    .disabled(!voice.enabled)
                Text("聆听时自动减弱低频噪声。嘈杂时，也可以在麦克风模式中选择“语音突显”。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Toggle("语音播报", isOn: $speech)
                VStack(alignment: .leading) {
                    Text("语速")
                    Slider(value: $rate, in: 0.35...0.65, step: 0.05).accessibilityLabel("语速")
                        .accessibilityValue(String(format: "%.1f 倍", rate * 2))
                }
                VStack(alignment: .leading) {
                    Text("播报音量")
                    Slider(value: $volume, in: 0...1, step: 0.05).accessibilityLabel("播报音量")
                        .accessibilityValue("\(Int((volume * 100).rounded()))%")
                }
                NavigationLink("语音用法") {
                    VoiceInstructions { run(.help) }
                }
            }
            Section {
                Picker("自动锁定界面", selection: $lockSeconds) {
                    Text("关闭").tag(0)
                    Text("1 分钟").tag(60)
                    Text("2 分钟").tag(120)
                }
            } header: { Text("感知防误触") } footer: {
                Text("仅锁定应用内操作，摄像头继续工作。长按解锁按钮两秒，或说“托瓦，解除防误触”。系统锁屏会结束感知并清空地图。")
            }
            Section("空间感知") {
                NavigationLink("地图标识速查") {
                    ScrollView { TrailLegend() }.background(.white).environment(\.colorScheme, .light)
                }
                Picker("描述等级", selection: $engine.level) { ForEach(levels, id: \.self) { Text($0) } }
                    .onChange(of: engine.level) { _, level in defaultLevel = level }
                Picker("场景模式", selection: $engine.mode) { ForEach(["自动识别", "室内", "室外"], id: \.self) { Text($0) } }
                LabeledContent("设备型号", value: engine.ranging.modelName)
                LabeledContent("后置测距", value: engine.ranging.mode(running: engine.running, receivingDepth: engine.receivingDepth))
                if engine.ranging.supportsDepth {
                    Text("优先使用后置激光雷达。深度不足时，地图自动改用视觉估算或只显示方向。").font(.footnote).foregroundStyle(.secondary)
                    Toggle("接近障碍提醒", isOn: $riskAlerts)
                    if riskAlerts {
                        Text("前进时接近障碍物，或前方人车持续靠近时提醒。").font(.subheadline)
                        Picker("提醒灵敏度", selection: $riskSensitivity) {
                            ForEach(["低", "标准", "高"], id: \.self) { Text($0) }
                        }
                        Toggle("风险震动提示", isOn: $riskHaptics)
                    }
                } else {
                    Text("此设备不支持后置场景深度。地图根据相机移动和地面位置估算，无法确定距离时只显示方向。").font(.footnote).foregroundStyle(.secondary)
                    LabeledContent("接近障碍提醒", value: "需要后置深度测距")
                }
                Picker("预览方向", selection: $previewCorrection) {
                    ForEach(CameraPreviewCorrection.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }.accessibilityHint("只调整屏幕上的视频，不改变识别和测距方向。")
                LabeledContent("摄像头", value: engine.status)
                Button("胸前佩戴说明") { showingWearGuide = true }
            }
            Section {
                Toggle("自定每步长度", isOn: Binding(
                    get: { calibratedStepCentimeters != nil },
                    set: { stepLengthMeters = $0 ? 0.65 : nil }
                ))
                if let centimeters = calibratedStepCentimeters {
                    Stepper("每步长度，\(centimeters) 厘米", value: Binding(
                        get: { calibratedStepCentimeters ?? 65 },
                        set: { stepLengthMeters = Double($0) / 100 }
                    ), in: 25...130)
                } else {
                    LabeledContent("默认每步长度", value: "65 厘米")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("默认每步长度").accessibilityValue("65 厘米")
                }
            } header: { Text("步数估算") } footer: {
                Text("根据测得的距离估算步数。可按平常步幅填写每走一步的长度。")
            }
            Section("隐私与无障碍") {
                Toggle("保存本地描述记录", isOn: $record)
                Button("空间服务与隐私") { showingConnection = true }
                Link("打开系统权限设置", destination: URL(string: UIApplication.openSettingsURLString)!)
            }
        }.navigationTitle("设置")
    }
}

/// A stacked preview follows the actual oriented image and stays within one screen.
private struct FittedCameraPreview: View {
    @ObservedObject var display: CameraDisplay
    let correction: CameraPreviewCorrection
    let viewport: CGSize

    var body: some View {
        let width = max(1, viewport.width - 40)
        let ratio = display.aspectRatio ?? (viewport.height >= viewport.width ? 3.0/4.0 : 4.0/3.0)
        let height = min(width / ratio, max(160, viewport.height - 190))
        Color.black.overlay { CameraPreview(display: display, correction: correction) }
            .frame(maxWidth: .infinity).frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 20)).accessibilityHidden(true)
    }
}

private struct VoiceInstructions: View {
    @AppStorage("speech") private var speech = true
    let replay: () -> Void

    var body: some View {
        List {
            Section("唤醒") {
                Text("语音待命时，单独说英文 TOVA（TOH-vuh），重音在第一节，第二节轻读，注意发 v 音。听到「诶，我在」再提问。")
                Text("中文仍可说「托瓦，前面有什么」。答复结束后 25 秒内可以接着聊。")
            }
            Section("出行提醒") { Text("开启空间感知和环境播报后，我会留意公交站牌、地铁导向和售票处。能确认行人灯时，我会说出拍摄时的灯色和看清的倒计时。信号可能已经变化，请独立确认过街条件。说「安静一点」可暂停自动播报。") }
            Section("使用旁白时") { Text("在空间首页用双指轻点两下，即可开始提问。再次双指轻点两下可取消本次聆听。") }
            Section("可以这样说") {
                ForEach(["前面有什么？", "帮我找手机", "开启空间感知", "安静一点", "你能做什么？"], id: \.self) { Text($0) }
            }
            Button("听取语音用法", action: replay).disabled(!speech)
        }.navigationTitle("语音用法")
    }
}

private enum ServicePreference {
    static func wasSaved(_ key: String) -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return UserDefaults.standard.persistentDomain(forName: id)?[key] != nil
    }
}

private struct ConnectionSettings: View {
    let prepareAnnouncement: (String) -> Void
    let resetConnection: () -> Void
    @AppStorage("backendURL") private var backendURL = ""
    @AppStorage("cloudVision") private var cloudVision = false
    @AppStorage("cloudSpeech") private var cloudSpeech = false
    @AppStorage("cloudChat") private var cloudChat = false
    @AppStorage("cloudTTS") private var cloudTTS = false
    @State private var configured = false
    @State private var selectingFile = false
    @State private var connecting = false
    @State private var status = ""
    @State private var connectionTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                LabeledContent("服务连接", value: configured ? "已设置" : "尚未设置")
                if configured {
                    Button("检查连接", systemImage: "network") { checkConnection() }
                        .disabled(connecting)
                }
                Button(connecting ? "正在连接…" : configured ? "更换服务连接" : "连接空间服务") {
                    selectingFile = true
                }.disabled(connecting)
                if !status.isEmpty { Text(status).font(.subheadline) }
            } footer: {
                Text(configured ? "检查连接仅验证服务和设备凭证，不发送语音或相机画面。使用局域网时请保持 Mac 唤醒并连接同一 Wi-Fi。" : "选择服务提供方给你的连接文件。")
            }
            Section {
                Toggle("在线空间理解", isOn: $cloudVision).disabled(!configured && !cloudVision)
            } footer: {
                Text("提问时会发送当前画面、问题和本机观测。开启环境播报后，还会发送关键画面。")
            }
            Section {
                Toggle("在线聊天", isOn: $cloudChat).disabled(!configured && !cloudChat)
            } footer: {
                Text("闲聊时只发送问题和最近四轮聊天文字。聊天不会启动摄像头。切到后台或关闭聊天后清除上下文。")
            }
            Section {
                Toggle("在线识别语音指令", isOn: $cloudSpeech).disabled(!configured && !cloudSpeech)
            } footer: {
                Text("唤醒词在本机识别。开启后，提问和指令的录音会发送到空间服务。")
            }
            Section {
                Toggle("在线朗读", isOn: $cloudTTS).disabled(!configured && !cloudTTS)
            } footer: {
                Text("默认使用手机本地朗读。在线朗读需要单独的语音服务，开启后会发送待朗读的文字。")
            }
        }
        .navigationTitle("空间服务与隐私")
        .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let file): connect(file)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { report("无法选择连接文件，请再试一次。") }
            }
        }
        .onAppear { configured = BackendAccess.validBaseURL(backendURL) && BackendAccess.hasToken }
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

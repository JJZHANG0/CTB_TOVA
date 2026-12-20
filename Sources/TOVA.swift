import SwiftUI
import ARKit
import Vision
import AVFoundation

final class Perception: NSObject, ObservableObject, ARSessionDelegate {
    let ranging = RearRanging.current
    @Published private(set) var receivingDepth = false
    @Published private(set) var trail: TrailMap?
    @Published var status = "待开启"
    @Published var observation = "等待摄像头"
    @Published private(set) var running = false
    @Published private(set) var paused = false
    @Published var level = "标准"
    @Published var scene = "未知"
    let display = CameraDisplay()
    @Published var updated: Date?
    @Published var positions = [CGFloat]()
    @Published var mode = "自动识别"
    @Published private(set) var target = ""
    let backend: SpatialBackend
    private let companion = Companion()
    var chatting: Bool { companion.chatting }
    var handlingChat: Bool { companion.active }

    init(backend: SpatialBackend = SpatialBackend()) {
        self.backend = backend
        super.init()
        analysis.async { [detector] in detector.prepare() }
        attention.onEvent = { [weak self] event, recheck in
            guard let self, running, narrating, !listeningForCommand else { return }
            pendingAttention[event] = (pendingAttention[event] ?? true) && recheck
            #if DEBUG
            if DevelopmentPairing.checksSceneFixture {
                DevelopmentPairing.recordVoiceEvent("detected-" + event.rawValue + (recheck ? "-recheck" : ""))
            }
            #endif
        }
    }

    @Published var cloudStatus = "正在本地观察"
    @Published private(set) var answerText = ""
    @Published private(set) var answering = false
    @Published private var approachText = ""
    @Published private var tooClose = false
    var riskText: String { tooClose ? "镜头前可能有障碍物，距离不足 20 厘米。" : approachText }
    @Published private(set) var proactiveText = ""

    private let detector = ObjectDetector()
    private let attention = AttentionDetector()
    private var pendingAttention = [AttentionEvent: Bool]()
    private var lastAttention = [AttentionEvent: (key: String, date: Date)]()
    private var attentionRetryAfter = Date.distantPast
    private var currentAttention: AttentionEvent?
    private var currentSignID: UUID?
    private var attentionCaptionID = UUID()
    private var proximityAnnouncement = UUID()
    private let doors = DoorDistance()
    private var priorCenterDepth: Float?
    private var stableCenterDepth: Float?
    private var lastAnalyzedPose: CameraPose?
    private var previous = [SeenObject]()
    private var surroundings = ""
    private var lastRoutine = Date.distantPast
    private var lastRoutineText = ""
    private var cloudNarrationUnavailable = false
    private var proximity = ProximityAlert()
    private var closeWarning = CloseWarning()
    private let closeSound = CloseWarningSound()
    private var lastCloseCheck = -Double.infinity
    private var evidence = SceneEvidence()
    private var narrationGate = SceneNarrationGate()
    private var analyzing = false
    private var session: ARSession?
    let speaker = SpeechOutput()
    private let analysis = DispatchQueue(label: "tova.frames", qos: .userInitiated)
    private var lastFrame = -Double.infinity
    private var imageOrientation: CGImagePropertyOrientation?
    private var generation = UUID()
    private var waitingQuestion: String?
    private var activeQuestion: String?
    private var openingQuestion = false
    private var firstObservation: String?
    private var questionFeedbackID = UUID()
    private var waitTimer: DispatchWorkItem?
    private var lastAnswer = ""
    private var lastOfflineAnswer: String?
    private var questionToRefresh: String?

    @Published private(set) var narrating = false
    @Published private(set) var waitingForDestination = false
    @Published private(set) var waitingForItem = false
    @Published private(set) var waitingForDoor = false
    var acknowledgeAddress = false
    var listeningForCommand = false
    var presentAccessibleAnswer: ((String) -> Bool)?
    var onAnswer: (() -> Void)?
    var onSessionEnd: (() -> Void)?
    private var acknowledgeStart = false
    private var resumeWithNarration = false
    private var routineSuppressedUntil = Date.distantPast
    private var cloudEnabled: Bool { UserDefaults.standard.bool(forKey: "cloudVision") }

    func resetCloud() {
        clearAttention()
        backend.stop()
        cloudStatus = "正在本地观察"
        cloudNarrationUnavailable = false
        if let question = activeQuestion {
            requestAnswer(question, opening: openingQuestion, presented: firstObservation)
        }
    }

    func setNarration(_ on: Bool) {
        clearAttention()
        narrating = on
        if on {
            narrationGate = SceneNarrationGate()
            backend.refreshScene()
            lastRoutine = .distantPast
            lastRoutineText = ""
        } else {
            speaker.stopRoutine()
            backend.cancelAutomatic()
        }
    }

    func startGuidedPerception() {
        beginGuidedSession(narrate: true)
    }

    func resumeGuidedPerception() {
        beginGuidedSession(narrate: paused ? resumeWithNarration : true)
    }

    private func beginGuidedSession(narrate: Bool) {
        routineSuppressedUntil = .distantPast
        setNarration(narrate)
        if running && fresh {
            if !narrate { say("空间感知已开启。") }
        } else {
            acknowledgeStart = true
            start()
        }
        // Starting perception is an explicit request to hear this view once.
        // Routine scene-change suppression applies only after the opening answer.
        if narrate { requestAnswer("前面有什么", opening: true) }
    }

    func interruptForVoice() {
        depthReadID = UUID()
        companion.cancel()
        proximityAnnouncement = UUID()
        // Discard queued and in-flight observations. Keep the sighting history
        // so a sign the user just interrupted does not immediately speak again.
        clearAttention(resetScanner: false)
        openingQuestion = false
        firstObservation = nil
        speaker.stop()
        backend.cancelPending()
        waitTimer?.cancel()
        waitTimer = nil
        waitingQuestion = nil
        activeQuestion = nil
        if answering { answerText = "" }
        answering = false
        acknowledgeStart = false
        routineSuppressedUntil = Date().addingTimeInterval(2)
    }

    // Depth can borrow an existing spatial session or open the sensor on its own.
    // In the second case the frame delegate returns before any RGB processing.
    static var supportsDepth: Bool { RearRanging.current.supportsDepth }

    // Both modes have a single camera owner. Never reuse an interrupted
    // ARSession: callbacks from an old delegate can still be queued on main.
    private func runCamera(_ configuration: ARWorldTrackingConfiguration) {
        let format = configuration.videoFormat
        let camera = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera
            ?? AVCaptureDevice.default(format.captureDeviceType, for: .video, position: format.captureDevicePosition)
        display.start(camera: camera)
        imageOrientation = nil
        let session = ARSession()
        self.session = session
        session.delegateQueue = .main
        session.delegate = self
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    private func releaseCamera() {
        session?.delegate = nil
        session?.pause()
        // A paused session can still own its last frame and detected planes.
        session = nil
        imageOrientation = nil
        receivingDepth = false
        display.stop()
    }

    let depthMap = DepthMap()
    @Published private(set) var depthActive = false
    @Published private(set) var depthIssue: String?
    private var depthPermissionID = UUID()
    private var depthReadID = UUID()

    func openDepth(readAloud: Bool = false) {
        guard Self.supportsDepth else {
            depthIssue = "这台设备不支持深度测量。"
            if readAloud { announceDepth("这台设备不支持深度测量。") }
            return
        }
        if !depthActive {
            depthIssue = nil
            depthActive = true
            depthMap.setEnabled(true)
            if !running {
                let token = UUID()
                depthPermissionID = token
                AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                    DispatchQueue.main.async {
                        guard let self, token == self.depthPermissionID, self.depthActive, !self.running else { return }
                        guard allowed else {
                            self.depthUnavailable("请在系统设置中允许摄像头访问")
                            return
                        }
                        let config = ARWorldTrackingConfiguration()
                        config.frameSemantics = [.sceneDepth]
                        self.runCamera(config)
                    }
                }
            }
        }
        if readAloud { readDepth() }
    }

    func closeDepth() {
        depthPermissionID = UUID()
        depthReadID = UUID()
        depthIssue = nil
        guard depthActive else { return }
        depthActive = false
        depthMap.setEnabled(false)
        if !running { releaseCamera() }
    }

    private func depthUnavailable(_ message: String) {
        closeDepth()
        depthIssue = message
        announceDepth(message)
    }

    private func announceDepth(_ text: String) {
        if presentAccessibleAnswer?(text) != true { say(text) }
    }

    func readDepth() {
        let token = UUID()
        depthReadID = token
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        func check() {
            guard depthActive, depthReadID == token else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if let snapshot = depthMap.snapshot, now - snapshot.timestamp < DepthMap.lifetime,
               let meters = snapshot.meters {
                let text = String(format: "镜头中心测距，约 %.1f 米", meters)
                // Do not queue a measurement behind an alert or another answer.
                guard !speaker.playingUrgent else { return }
                speaker.stopNonUrgent()
                announceDepth(text)
            } else if now >= deadline {
                announceDepth("暂时没有可靠读数，请对准要测量的表面。")
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: check)
            }
        }
        check()
    }

    func start() {
        guard !running else { return }
        if depthActive {
            // The normal pipeline takes ownership after an explicit visual question.
            depthPermissionID = UUID()
            depthReadID = UUID()
            releaseCamera()
            depthMap.clear()
        }
        backend.output = { [weak self] text, requested, expires in
            guard let self, self.running else { return }
            if requested {
                guard self.answering, self.waitingQuestion == nil else { return }
                self.cloudStatus = "已回答"
                self.cloudNarrationUnavailable = false
                #if DEBUG
                if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("online-scene-answer") }
                #endif
                self.reply(text, offlineText: expires == nil ? self.currentLocalAnswer : BackendAccess.expiredSignal, expires: expires)
            } else if self.narrating {
                self.cloudNarrationUnavailable = false
                self.cloudStatus = text
                self.describeChange(text, expires: expires)
            }
        }
        backend.failure = { [weak self] message, requested in
            guard let self, self.running else { return }
            self.cloudStatus = message
            self.cloudNarrationUnavailable = true
            if requested {
                guard self.answering, self.waitingQuestion == nil else { return }
                if let local = self.firstObservation ?? self.currentLocalAnswer {
                    #if DEBUG
                    if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("local-answer-after-network-failure") }
                    #endif
                    self.reply(local, offlineText: local)
                } else {
                    self.reply(message)
                }
            } else if self.narrating && self.fresh {
                self.describeChange(self.observation)
            }
        }
        paused = false
        trail = TrailMap()
        running = true
        status = "正在启动摄像头"
        let token = UUID()
        generation = token
        #if DEBUG
        if DevelopmentPairing.checksSceneFixture {
            guard let buffer = DevelopmentPairing.sceneFixture() else { unavailable("缺少测试画面"); return }
            let changing = ProcessInfo.processInfo.arguments.contains("--check-changing-signal")
            func feed() {
                guard generation == token, running else { return }
                let pose = CameraPose(time: ProcessInfo.processInfo.systemUptime, position: .zero,
                                      forward: SIMD3(0, 0, -1), tracked: true)
                let sample = changing ? (DevelopmentPairing.sceneFixture() ?? buffer) : buffer
                imageOrientation = DevelopmentPairing.fixtureOrientation
                display.present(sample, orientation: DevelopmentPairing.fixtureOrientation)
                analyze(sample, depth: nil, pose: pose, captured: Date(), orientation: DevelopmentPairing.fixtureOrientation)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: feed)
            }
            feed()
            return
        }
        #endif
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            DispatchQueue.main.async {
                guard token == self.generation else { return }
                guard allowed, ARWorldTrackingConfiguration.isSupported else {
                    self.unavailable(allowed ? "设备不支持空间跟踪" : "请在系统设置中允许摄像头访问")
                    return
                }
                self.trail?.locate()
                let config = ARWorldTrackingConfiguration()
                config.worldAlignment = .gravity
                self.ranging.configure(config)
                self.runCamera(config)
            }
        }
    }

    func pause() {
        guard running else { return }
        let wanted = target
        let wasNarrating = narrating
        stop()
        resumeWithNarration = wasNarrating
        target = wanted
        paused = true
        status = "已暂停"
    }

    func stop() {
        closeDepth()
        trail?.end()
        trail = nil
        companion.cancel(clear: true)
        clearAttention()
        openingQuestion = false
        firstObservation = nil
        waitingForItem = false
        waitingForDoor = false
        waitingForDestination = false
        generation = UUID()
        if running { releaseCamera() }
        doors.reset()
        priorCenterDepth = nil
        stableCenterDepth = nil
        lastAnalyzedPose = nil
        backend.stop()
        waitTimer?.cancel()
        waitTimer = nil
        waitingQuestion = nil
        answering = false
        answerText = ""
        lastAnswer = ""
        lastOfflineAnswer = nil
        questionToRefresh = nil
        activeQuestion = nil
        cloudStatus = "正在本地观察"
        cloudNarrationUnavailable = false
        evidence = SceneEvidence()
        narrationGate = SceneNarrationGate()
        previous = []
        surroundings = ""
        lastFrame = -.infinity
        lastRoutine = .distantPast
        lastRoutineText = ""
        narrating = false
        acknowledgeStart = false
        resumeWithNarration = false
        routineSuppressedUntil = .distantPast
        resetRiskAlerts()
        target = ""
        updated = nil
        positions = []
        scene = "未知"
        running = false
        paused = false
        status = "已停止"
        observation = "等待摄像头"
        speaker.endPerception()
        onSessionEnd?()
    }

    private func unavailable(_ message: String) {
        let requested = answering
        stop()
        status = message
        if requested { reply(message) } else { say(message) }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        guard session === self.session else { return }
        if running { unavailable("摄像头已暂停，可重新开启") }
        else if depthActive { depthUnavailable("摄像头已暂停，可重新开启") }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        guard session === self.session else { return }
        if running { unavailable("摄像头不可用，可重新开启") }
        else if depthActive { depthUnavailable("摄像头不可用，可重新开启") }
    }

    func say(_ text: String) {
        speaker.offer(text, priority: .requested)
    }

    func find(_ item: String) {
        let name = item.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        setTarget(name)
        requestAnswer("帮我找" + name, opening: false)
    }

    private func setTarget(_ name: String) {
        if target != name { narrationGate = SceneNarrationGate() }
        target = name
        waitingForItem = false
        waitingForDoor = false
        waitingForDestination = false
    }

    func cancelFind() {
        if let question = activeQuestion, isTargetQuestion(question) { interruptForVoice() }
        setTarget("")
    }

    func clearConversation() {
        if companion.active { interruptForVoice() }
        companion.cancel(clear: true)
    }

    func ask(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if waitingForDoor, case .ask(let clarified) = Command.doorReply(q) {
            requestAnswer(clarified, opening: false)
            return
        }
        if q == "重复上一条描述" { requestAnswer(q, opening: false); return }
        if q == Command.unspecifiedItemQuestion {
            interruptForVoice()
            setTarget("")
            waitingForItem = true
            reply("好呀，你想找什么物品？")
            return
        }
        let intent = companion.intent(q, observing: running)
        if intent == .scene {
            requestAnswer(q, opening: false)
            return
        }
        interruptForVoice()
        waitingForItem = false
        waitingForDoor = false
        waitingForDestination = false
        switch intent {
        case .local(let phrase):
            if phrase == "我在呢，主人。想聊点什么？" { companion.welcomeChat() }
            reply(phrase)
        case .chat:
            guard UserDefaults.standard.bool(forKey: "cloudChat") else {
                reply("在线聊天已关闭。你可以在空间服务与隐私里打开。")
                return
            }
            answering = true
            answerText = "正在想你的问题…"
            if acknowledgeAddress { acknowledgeQuestion() }
            companion.ask(q, backend: backend) { [weak self] answer in
                guard let self else { return }
                #if DEBUG
                if DevelopmentPairing.checksConversation {
                    DevelopmentPairing.recordVoiceEvent(answer.contains("连不上聊天服务") ? "chat-failed" : "chat-answer")
                    if answer.contains("小满") { DevelopmentPairing.recordVoiceEvent("fixture-name-recalled") }
                    if !self.running { DevelopmentPairing.recordVoiceEvent("chat-camera-off") }
                }
                #endif
                self.reply(answer)
            }
        case .scene: break
        }
    }

    private func acknowledgeQuestion() {
        speaker.offer(SpeechPrompt.acknowledgement, priority: .change)
        #if DEBUG
        DevelopmentPairing.recordVoiceEvent("request-acknowledged")
        #endif
    }

    private func requestAnswer(_ text: String, opening: Bool, presented: String? = nil) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        if !opening { clearAttention(resetScanner: false) }
        guard question.count <= 200 else {
            backend.cancelPending()
            reply("问题较长，请缩短至 200 字以内再提问。")
            return
        }
        // Another explicit query supersedes the previous one.
        if question == "重复上一条描述" {
            if let question = questionToRefresh {
                requestAnswer(question, opening: false)
                return
            }
            let replay = lastAnswer.isEmpty ? (fresh ? observation : "暂时没有可重复的描述") : lastAnswer
            // A repeat while a query is still running only replays the prior result.
            if !answering { answerText = replay }
            if presentAccessibleAnswer?(replay) != true {
                speaker.offer(replay, priority: .requested, offlineText: lastAnswer.isEmpty ? replay : lastOfflineAnswer)
            }
            onAnswer?()
            return
        }
        companion.returnToScene()
        backend.cancelPending()
        waitTimer?.cancel()
        firstObservation = presented
        waitingForItem = false
        waitingForDoor = false
        waitingForDestination = false
        if let destination = Command.wayfindingDestination(in: question) { setTarget(destination) }
        if Command.asksForDirections(question), target.isEmpty {
            speaker.stopNonUrgent()
            acknowledgeStart = false
            waitingForDestination = true
            reply("主人，你想去哪儿？")
            return
        }
        answering = true
        activeQuestion = question
        openingQuestion = opening
        waitingQuestion = question
        if !opening { speaker.stopNonUrgent() }
        if !running { narrating = false; start() }
        let feedbackID = UUID()
        questionFeedbackID = feedbackID
        let addressed = acknowledgeAddress
        // Do not play a filler over a result that is already available. A
        // standalone wake still gets its own immediate local acknowledgement.
        DispatchQueue.main.asyncAfter(deadline: .now() + (opening ? 0.40 : addressed ? 0.18 : 0.35)) { [weak self] in
            guard let self, self.answering, self.questionFeedbackID == feedbackID,
                  self.firstObservation == nil else { return }
            if addressed { self.acknowledgeQuestion() }
            else { self.speaker.offer(opening ? "好，主人，我来看看。" : "正在查看前方。", priority: .change) }
        }
        answerText = presented ?? "正在等待摄像头画面…"
        let door = Command.asksDoorDistance(question)
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.waitingQuestion == question, self.questionFeedbackID == feedbackID else { return }
            if door, self.fresh { self.answerDoor(question) }
            else { self.reply("还没有可用的实时画面，请确认相机权限并重新提问。") }
        }
        waitTimer = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + (door ? (fresh ? 1.25 : 3.5) : 12), execute: timeout)
        if recentView { submit(question) }
    }

    private var fresh: Bool { updated.map { abs($0.timeIntervalSinceNow) < 3 } ?? false }

    private var recentView: Bool {
        guard let updated, abs(updated.timeIntervalSinceNow) < 0.7 else { return false }
        if let pose = lastAnalyzedPose, let camera = session?.currentFrame?.camera {
            let axis = camera.transform.columns.2
            let now = -SIMD3(axis.x, axis.y, axis.z)
            if simd_dot(now, pose.forward) < 0.96 { return false }
            let location = camera.transform.columns.3
            if simd_distance(SIMD3(location.x, location.y, location.z), pose.position) > 0.35 { return false }
        }
        return true
    }

    private func asksForView(_ question: String) -> Bool {
        Command.quickOverview(question)
            || ["描述一下周围", "前面有什么", "我前面有什么", "我的前面有什么", "我面前有什么", "前方有什么", "详细描述一下周围环境", "详细描述一下这个空间"].contains(Command.normalize(question))
    }

    private func isTargetQuestion(_ question: String) -> Bool {
        Command.asksForDirections(question) || Command.wayfindingDestination(in: question) != nil
            || (!target.isEmpty && Command.normalize(question) == "帮我找" + target)
    }

    private func answerDoor(_ question: String) {
        let result = recentView ? doors.answer(for: question) : DoorObservations.unavailable
        waitingForDoor = result == DoorObservations.ambiguous
        #if DEBUG
        if DevelopmentPairing.checksConversation {
            DevelopmentPairing.recordVoiceEvent(result == DoorObservations.unavailable ? "door-unmeasured" : "door-result")
        }
        #endif
        reply(result, offlineText: result)
    }

    private func submit(_ question: String) {
        guard recentView else { return }
        if Command.asksDoorDistance(question) {
            // A missing depth sample must never fall through to a guessed
            // count from a photograph, even if the online service is active.
            guard doors.readyForQuestion() else { return }
            answerDoor(question)
            return
        }
        if cloudEnabled {
            presentFirstObservation(question)
            // The local frame can predate cloud opt-in. Wait for the next eligible frame.
            guard backend.ask(question, target: asksForView(question) ? "" : target) else { return }
            waitTimer?.cancel()
            waitTimer = nil
            waitingQuestion = nil
            answerText = firstObservation ?? "正在查看你提问时的画面…"
            if asksForView(question) || isTargetQuestion(question) {
                let id = questionFeedbackID
                let localDeadline = DispatchWorkItem { [weak self] in
                    guard let self, self.answering, self.questionFeedbackID == id,
                          self.firstObservation != nil || !self.previous.isEmpty || self.isTargetQuestion(question),
                          let local = self.firstObservation ?? self.currentLocalAnswer else { return }
                    #if DEBUG
                    if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("refinement-deadline") }
                    #endif
                    self.backend.cancelPending()
                    self.cloudStatus = "已使用本机识别"
                    self.reply(local, offlineText: local)
                }
                waitTimer = localDeadline
                DispatchQueue.main.asyncAfter(deadline: .now() + (Command.quickOverview(question) ? 6 : 8), execute: localDeadline)
            }
        } else {
            let local = firstObservation ?? localAnswer(question)
            reply(local, offlineText: local)
        }
    }

    private var currentLocalAnswer: String? {
        guard fresh, let question = activeQuestion else { return nil }
        let answer = localAnswer(question)
        return answer == "当前画面不足以回答这个问题。" ? nil : answer
    }

    // Prefer the object in the forward field to a high-confidence object
    // off to one side. This same ordering is used for spontaneous changes.
    private func landmark(in objects: [SeenObject]) -> SeenObject? {
        objects.min { a, b in
            let centeredA = (0.33...0.67).contains(a.rect.midX)
            let centeredB = (0.33...0.67).contains(b.rect.midX)
            if centeredA != centeredB { return centeredA }
            let near = a.distance ?? .infinity, far = b.distance ?? .infinity
            if near != far { return near < far }
            return abs(a.rect.midX - 0.5) < abs(b.rect.midX - 0.5)
        }
    }

    private func quickChange(_ items: [SeenObject], previous: [SeenObject]) -> Bool {
        guard level != "详细", recentView, let item = landmark(in: items),
              !target.isEmpty || ((0.33...0.67).contains(item.rect.midX) && (item.distance ?? .infinity) <= 3),
              previous.contains(where: {
                  $0.name == item.name && $0.rect.intersects(item.rect) && abs($0.rect.midX - item.rect.midX) < 0.12
              }) else { return false }
        return describeChange(item.describe())
    }

    private func presentFirstObservation(_ question: String) {
        guard firstObservation == nil, recentView else { return }
        let local: String
        if Command.quickOverview(question) {
            if let item = landmark(in: previous) {
                local = item.describe()
            } else if !openingQuestion, let range = stableCenterDepth {
                // Report only the sensor reading on an explicit question.
                // This is not a detection, a doorway range or a clear path.
                local = String(format: "镜头中心测距，约 %.1f 米", (range * 5).rounded()/5)
            } else { return }
        } else if !target.isEmpty, Command.normalize(question) == "帮我找" + target,
                  let item = previous.first(where: { $0.name == target }) {
            local = item.describe()
        } else { return }
        #if DEBUG
        DevelopmentPairing.recordVoiceEvent("first-local-observation")
        #endif
        firstObservation = local
        answerText = local
        lastAnswer = local
        lastOfflineAnswer = local
        questionToRefresh = nil
        if presentAccessibleAnswer?(local) != true {
            speaker.offer(local, priority: openingQuestion ? .change : .requested, offlineText: local)
        }
        onAnswer?()
    }

    private func reply(_ text: String, offlineText: String? = nil, expires: Date? = nil) {
        #if DEBUG
        if DevelopmentPairing.checksLocalPerception && fresh && !cloudEnabled {
            DevelopmentPairing.recordVoiceEvent("local-frame-answer-ready")
        }
        #endif
        let firstObservation = self.firstObservation
        let isOpening = openingQuestion
        let alreadyPresented = firstObservation == text
        openingQuestion = false
        self.firstObservation = nil
        waitTimer?.cancel()
        waitTimer = nil
        waitingQuestion = nil
        answering = false
        answerText = text
        let timeSensitive = expires != nil || text == BackendAccess.expiredSignal || activeQuestion.map(Command.asksDoorDistance) == true
        questionToRefresh = timeSensitive ? activeQuestion : nil
        activeQuestion = nil
        lastAnswer = text
        lastOfflineAnswer = offlineText
        guard !alreadyPresented else { return }
        if presentAccessibleAnswer?(text) != true {
            speaker.offer(text, priority: isOpening ? .change : .requested, offlineText: offlineText, expires: expires)
        }
        onAnswer?()
    }

    private func localAnswer(_ question: String) -> String {
        guard fresh else { return "暂时没有可用的实时画面" }
        let q = Command.normalize(question)
        let asksRoute = Command.asksForDirections(question)
        if !target.isEmpty, asksRoute || Command.wayfindingDestination(in: question) != nil {
            if let item = previous.first(where: { $0.name == target }) {
                return asksRoute ? item.describe() + "。当前画面不足以判断能否通行。" : item.describe()
            }
            return "还看不清通往目的地的方向。" + (previous.first?.describe() ?? "")
        }
        let findPrefix = ["帮我找一下", "帮我找", "我想找", "寻找", "找"].first { q.hasPrefix($0) }
        if let prefix = findPrefix {
            let name = String(q.dropFirst(prefix.count))
            if let item = previous.first(where: { $0.name == name }) {
                return item.describe()
            }
            return "当前画面暂未找到" + name
        }
        if ["附近有没有台阶", "前面有没有台阶"].contains(q) { return "当前无法可靠判断附近是否有台阶" }
        if asksForView(question) { return surroundings }
        let sideQuestions = ["左前方有什么", "左侧有什么", "左侧是什么", "左边有什么", "左边是什么",
                             "右前方有什么", "右侧有什么", "右侧是什么", "右边有什么", "右边是什么"]
        if sideQuestions.contains(q) {
            let left = q.contains("左")
            let items = previous.filter { left ? $0.rect.midX < 0.33 : $0.rect.midX > 0.67 }
            return items.isEmpty ? "这个方向还没有认出物体。" : items.prefix(3).map { $0.describe() }.joined(separator: "。")
        }
        return "当前画面不足以回答这个问题。"
    }

    @discardableResult
    private func describeChange(_ message: String, expires: Date? = nil) -> Bool {
        guard !answering, !listeningForCommand, Date() >= routineSuppressedUntil,
              riskText.isEmpty, message != lastRoutineText,
              Date().timeIntervalSince(lastRoutine) >= 6, !message.isEmpty else { return false }
        lastRoutine = Date()
        lastRoutineText = message
        speaker.offer(message, priority: .routine, expires: expires)
        return true
    }

    private func clearAttention(resetScanner: Bool = true) {
        if resetScanner {
            attention.reset()
            attentionRetryAfter = .distantPast
            lastAttention.removeAll()
        }
        if backend.inspectingAttention { backend.cancelAutomatic() }
        speaker.stopAttention()
        pendingAttention.removeAll()
        currentAttention = nil
        currentSignID = nil
        attentionCaptionID = UUID()
        if !proactiveText.isEmpty { proactiveText = "" }
    }

    private func reportBoard() {
        guard running, !answering, !listeningForCommand, riskText.isEmpty, !speaker.playingUrgent,
              !speaker.playingReply, !speaker.hasQueuedReply, !speaker.playingAttention,
              pendingAttention[.signal] == nil, !backend.inspectingAttention,
              Date() >= routineSuppressedUntil, let text = trail?.nextReport() else { return }
        speaker.readLocal(text, requested: false)
    }

    func readPin(_ pin: TrailPin?) {
        guard let id = pin?.id, let trail, let current = trail.pins.first(where: { $0.id == id }) else {
            speaker.readLocal("这次感知还没有记录到标牌或地标。")
            return
        }
        trail.select(id)
        speaker.readLocal("当时，" + current.spoken(full: true))
    }

    // This runs on receipt of a fresh camera sample, independently of the
    // movement threshold for routine scene descriptions. A stationary user at
    // a crossing still needs the next verified change in pedestrian signal.
    private func processAttention() {
        guard running, narrating, !listeningForCommand, riskText.isEmpty,
              !speaker.playingUrgent, Date() >= routineSuppressedUntil, recentView else { return }
        pendingAttention = pendingAttention.filter { attention.isVisible($0.key) }
        guard let event = [AttentionEvent.signal, .transit].first(where: { pendingAttention[$0] != nil }),
              let recheck = pendingAttention[event] else { return }
        let cue = event == .transit ? attention.transitPrompt : event.localPrompt
        let signID = event == .transit ? attention.transitID : nil
        if answering {
            // Refine the opening overview into the concrete landmark. Explicit
            // user questions, chat and search always finish ahead of automation.
            guard openingQuestion, waitingQuestion == nil else { return }
            backend.cancelPending()
            // An unverified candidate may be a vehicle light or a poster.
            // Acknowledge startup without naming it before verification.
            let first = firstObservation ?? "空间感知已开启。"
            reply(first, offlineText: first)
        }
        guard !speaker.playingReply else { return }
        let replacesSign = currentAttention == .transit && (event == .signal || currentSignID != signID)
        if speaker.playingAttention {
            guard replacesSign else { return }
            speaker.stopAttention()
        }
        if backend.inspectingAttention {
            guard replacesSign else { return }
            backend.cancelAutomatic()
        }
        pendingAttention[event] = nil
        currentAttention = event
        currentSignID = signID
        guard cloudEnabled, Date() >= attentionRetryAfter else {
            if !recheck { announceAttention(event, text: cue, fallback: nil, expires: nil) }
            return
        }
        let started = backend.inspectAttention(event.rawValue) { [weak self] result in
            guard let self, running, narrating, !answering, !listeningForCommand,
                  cloudEnabled, riskText.isEmpty, attention.isVisible(event), recentView,
                  event != .transit || signID == attention.transitID else { return }
            switch result {
            case .report(let text, let deadline):
                announceAttention(event, text: text, fallback: recheck ? nil : cue, expires: deadline)
            case .quiet:
                #if DEBUG
                if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("attention-quiet") }
                #endif
                break
            case .unavailable:
                attentionRetryAfter = Date().addingTimeInterval(20)
                if !recheck { announceAttention(event, text: cue, fallback: nil, expires: nil) }
            }
        }
        if !started { pendingAttention[event] = recheck }
    }

    private func announceAttention(_ event: AttentionEvent, text: String, fallback: String?, expires: Date?) {
        guard !speaker.playingReply, !speaker.playingUrgent,
              expires.map({ $0 > Date() }) ?? true else { return }
        let key = event == .signal
            ? text.replacingOccurrences(of: #"[0-9]+秒"#, with: "秒", options: .regularExpression)
            : (attention.transitID?.uuidString ?? "") + text
        if let previous = lastAttention[event], previous.key == key,
           Date().timeIntervalSince(previous.date) < (event == .signal ? 30 : 60) { return }
        lastAttention[event] = (key, Date())
        lastRoutine = Date()
        let id = UUID()
        attentionCaptionID = id
        proactiveText = text
        let lifetime = expires?.timeIntervalSinceNow ?? 8
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, lifetime)) { [weak self] in
            guard self?.attentionCaptionID == id else { return }
            self?.proactiveText = ""
        }
        // Repeating a signal must read a fresh frame. A previous countdown
        // is only a reading on a particular image, never a live timer.
        questionToRefresh = event == .signal ? "行人灯上显示什么" : nil
        lastAnswer = text
        lastOfflineAnswer = fallback ?? text
        if presentAccessibleAnswer?(text) != true {
            speaker.offer(text, priority: .attention, offlineText: fallback, expires: expires)
        }
        #if DEBUG
        if DevelopmentPairing.checksSceneFixture {
            DevelopmentPairing.recordVoiceEvent("attention-" + event.rawValue + (expires == nil ? "-local" : "-verified"))
            DevelopmentPairing.recordVoiceEvent("fixture-attention-text " + text)
        }
        #endif
        onAnswer?()
    }

    func resetRiskAlerts() {
        proximityAnnouncement = UUID()
        proximity = ProximityAlert()
        approachText = ""
        closeWarning = CloseWarning()
        lastCloseCheck = -.infinity
        tooClose = false
        closeSound.stop()
    }

    private func checkCloseObstacle(_ frame: ARFrame, depth: ARDepthData?) {
        let time = frame.timestamp
        guard time - lastCloseCheck >= 0.08 else { return }
        lastCloseCheck = time
        guard UserDefaults.standard.object(forKey: "riskAlerts") as? Bool != false else { return }
        let fresh = ProcessInfo.processInfo.systemUptime - time < 0.25
        let near = fresh && CloseObstacle.detected(in: frame, depth: depth)
        let play = closeWarning.update(near: near, time: time)
        if tooClose != closeWarning.active {
            tooClose = closeWarning.active
            if tooClose {
                proximityAnnouncement = UUID()
                approachText = ""
                speaker.stopRoutine()
                if play && UserDefaults.standard.bool(forKey: "riskHaptics") {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
            }
        }
        if play { closeSound.play() }
    }

    private func checkProximity(_ distance: Float?, objects: [SeenObject], pose: CameraPose) {
        guard !tooClose, UserDefaults.standard.object(forKey: "riskAlerts") as? Bool != false else { return }
        let sensitivity = UserDefaults.standard.string(forKey: "riskSensitivity") ?? "标准"
        let pathObjects = objects.compactMap { object -> PathObject? in
            guard let distance = object.distance else { return nil }
            return PathObject(name: object.name, rect: object.rect, distance: distance)
        }
        let entered = proximity.update(pose: pose, depth: distance, objects: pathObjects, sensitivity: sensitivity)
        if proximity.active == nil { approachText = "" }
        if entered != nil { approachText = proximity.descriptionAtAlert }
        guard entered != nil else { return }
        // A newly detected hazard must not be silenced for the whole command
        // window. Leave room for the short wake cue and recheck before speaking.
        let id = UUID()
        proximityAnnouncement = id
        let token = generation
        let speak = { [weak self] in
            guard let self, self.generation == token, self.proximityAnnouncement == id,
                  self.running, !self.tooClose, self.proximity.active != nil, !self.approachText.isEmpty,
                  UserDefaults.standard.object(forKey: "riskAlerts") as? Bool != false else { return }
            self.speaker.offer(self.approachText, priority: .urgent)
        }
        if listeningForCommand {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: speak)
        } else { speak() }
        if UserDefaults.standard.bool(forKey: "riskHaptics") {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    private func frameDescription(_ items: [SeenObject], empty: String) -> String {
        var parts = items.prefix(level == "详细" ? 3 : 2).map { $0.describe() }
        if parts.isEmpty { parts.append(empty) }
        if scene != "未知", level != "简洁" {
            parts.insert((mode == "自动识别" ? "可能位于" : "当前场景为") + scene, at: 0)
        }
        return parts.joined(separator: "。")
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard session === self.session, running || depthActive else { return }
        let time = frame.timestamp
        let transform = frame.camera.transform
        let tracked: Bool
        if case .normal = frame.camera.trackingState { tracked = true } else { tracked = false }
        let cameraUp = tracked ? SIMD2(transform.columns.0.y, transform.columns.1.y) : nil
        let rotations = display.rotations(cameraUp: cameraUp, previous: imageOrientation)
        let depth = tracked ? ranging.depth(in: frame) : nil
        if depthActive {
            if tracked { depthMap.present(depth, orientation: rotations.preview, timestamp: time) }
            else { depthMap.clear() }
        }
        guard running else { imageOrientation = rotations.capture; return }
        let orientation = rotations.capture
        let captured = Date(timeIntervalSinceNow: time - ProcessInfo.processInfo.systemUptime)
        display.present(frame.capturedImage, orientation: rotations.preview)
        if let imageOrientation, imageOrientation != orientation {
            // A previous left/right detection must not carry across the roll.
            clearAttention()
            updated = nil
            doors.reset()
            lastAnalyzedPose = nil
            stableCenterDepth = nil
            priorCenterDepth = nil
            previous = []
            positions = []
            proximity = ProximityAlert()
            approachText = ""
            narrationGate = SceneNarrationGate()
            lastFrame = -.infinity
            backend.observe(frame.capturedImage, local: "", captured: captured, target: target, orientation: orientation)
        }
        imageOrientation = orientation
        let position = transform.columns.3
        let zAxis = transform.columns.2
        let pose = CameraPose(time: time, position: SIMD3(position.x, position.y, position.z),
                              forward: -SIMD3(zAxis.x, zAxis.y, zAxis.z), tracked: tracked)
        trail?.update(pose)
        checkCloseObstacle(frame, depth: depth)
        let interval = waitingQuestion != nil ? 0.20 : 0.40
        guard !analyzing, time - lastFrame >= interval else { return }
        lastFrame = time
        if receivingDepth != (depth != nil) { receivingDepth = depth != nil }
        doors.observe(frame, orientation: orientation, depth: depth, supportsDepth: ranging.supportsDepth)
        analyze(frame.capturedImage, depth: depth, pose: pose, captured: captured,
                orientation: orientation, lens: trail?.lens(for: frame, orientation: orientation))
    }

    private func analyze(_ buffer: CVPixelBuffer, depth: ARDepthData?, pose: CameraPose, captured: Date,
                         orientation: CGImagePropertyOrientation, lens: TrailLens? = nil) {
        guard !analyzing else { return }
        analyzing = true
        let token = generation
        // Tracking loss must not attach a new board to the last known
        // observer position. Signal recognition can still use the image.
        var snapshot = pose.tracked ? trail?.pose : nil
        if let lens { snapshot?.point = lens.position }
        let viewpoint = snapshot
        let needsFirstAnswer = waitingQuestion != nil
        analysis.async {
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation)
            let detections = try? self.detector.detect(handler, depth: depth, orientation: orientation)
            let distance = depth?.centralDistance()
            // Indoor/outdoor classification is not needed to locate the first
            // object. Avoid serializing its cold start ahead of a spoken reply.
            var labels: [String]?
            if !needsFirstAnswer {
                let classifier = VNClassifyImageRequest()
                if (try? handler.perform([classifier])) != nil {
                    labels = classifier.results?.prefix(5).filter { $0.confidence >= 0.55 }.map(\.identifier)
                }
            }
            let sceneLabels = labels
            DispatchQueue.main.async {
                self.analyzing = false
                guard self.generation == token, self.imageOrientation == orientation, abs(captured.timeIntervalSinceNow) < 3 else { return }
                let objects = detections ?? []
                if let trail = self.trail {
                    let items = objects.prefix(48).compactMap { detection -> MapObject? in
                        guard let lens, let kind = MapKind.byName[detection.name] else { return nil }
                        return lens.object(kind, box: detection.rect, depth: detection.distance, floor: trail.survey.floor)
                    }
                    trail.show(items, age: -captured.timeIntervalSinceNow)
                }
                let inferred = sceneLabels.map { self.evidence.update(labels: $0) } ?? self.scene
                self.scene = self.mode == "自动识别" ? inferred : self.mode
                let selected = self.target.isEmpty ? objects : objects.filter { $0.name == self.target }
                let empty = detections == nil ? "暂时无法识别画面里的物品。" : "暂未确认主要物体"
                self.surroundings = self.frameDescription(objects, empty: empty)
                let message = self.target.isEmpty ? self.surroundings : self.frameDescription(selected, empty:
                    detections == nil ? empty : "当前画面暂未找到" + self.target)
                self.stableCenterDepth = nil
                if let distance, let prior = self.priorCenterDepth, let last = self.lastAnalyzedPose,
                   pose.tracked, last.tracked, pose.time - last.time < 0.8,
                   pose.headingAgrees(with: last, degrees: 8), abs(distance - prior) < 0.15 {
                    self.stableCenterDepth = distance
                }
                self.priorCenterDepth = distance
                self.lastAnalyzedPose = pose
                let priorObjects = self.previous
                self.previous = objects
                self.positions = objects.filter { $0.name == "人" }.map { $0.rect.midX }
                self.updated = captured
                self.observation = message
                self.status = "摄像头采集中"
                if self.acknowledgeStart {
                    self.acknowledgeStart = false
                    if !self.openingQuestion { self.say("空间感知已开启。") }
                }
                self.checkProximity(distance, objects: objects, pose: pose)
                // Use coarse directional/depth changes for upload scheduling. Keep the
                // detailed evidence from this exact frame for questions and replies.
                let landmarks = selected.prefix(4).map { object in
                    let side = object.rect.midX < 0.33 ? "左" : object.rect.midX > 0.67 ? "右" : "中"
                    let range = object.distance.map { $0 < 1 ? "近" : $0 < 2.5 ? "中" : "远" } ?? ""
                    return side + object.name + range
                }.sorted()
                let seesSignal = self.target.isEmpty && objects.contains { $0.name == "信号灯" }
                if let trail = self.trail {
                    self.attention.observe(buffer, orientation: orientation,
                                           seesSignal: objects.contains { $0.name == "信号灯" }, time: pose.time) { [weak self = self, weak trail] boards in
                        guard let self, let trail, self.trail === trail, let viewpoint else { return }
                        // OCR is asynchronous. Use only the depth paired with this image,
                        // never a later camera frame or a previous valid reading.
                        trail.record(boards, at: viewpoint, lens: lens) { center in
                            guard let depth, let uv = RearCameraProjection.depthPoint(for: center, orientation: orientation) else { return nil }
                            return depth.centralDistance(x: uv.x, y: uv.y, radius: 0.009)
                        }
                        self.reportBoard()
                    }
                }
                self.reportBoard()
                let sceneKey = ([self.scene, self.riskText, seesSignal ? "信号灯" : ""] + landmarks).joined(separator: "|")
                let mayNarrate = self.narrating && !self.answering && !self.listeningForCommand && !self.speaker.speaking
                    && self.riskText.isEmpty && Date() >= self.routineSuppressedUntil
                    && self.pendingAttention.isEmpty && !self.backend.inspectingAttention
                let targetX = self.target.isEmpty ? nil : selected.first?.rect.midX
                let newView = self.narrationGate.permits(pose: pose, key: sceneKey, targetX: targetX, seesTrafficSignal: seesSignal)
                // A stable named target or measured foreground landmark can
                // be spoken on the device as soon as the scene gate opens.
                let spokeChange = mayNarrate && newView && !seesSignal && self.quickChange(selected, previous: priorObjects)
                // Preserve scene landmarks for a route or a general follow-up, even
                // when the previous search is still active. Include a detected target first.
                let context = self.target.isEmpty || selected.isEmpty ? self.surroundings
                    : self.frameDescription(selected + objects.filter { $0.name != self.target }, empty: empty)
                let sent = self.backend.observe(buffer, local: context, captured: captured,
                                                analyzeChanges: mayNarrate && !spokeChange, target: self.target,
                                                sceneKey: sceneKey, allowNewAutomatic: newView, orientation: orientation)
                if !self.pendingAttention.isEmpty {
                    self.processAttention()
                    if self.backend.inspectingAttention || self.speaker.playingAttention {
                        self.narrationGate.accepted(pose: pose, key: sceneKey, targetX: targetX)
                    }
                }
                if self.answering && !self.target.isEmpty {
                    // A destination reset the scene gate. The current question
                    // already covers this view, so do not narrate it again.
                    self.narrationGate.accepted(pose: pose, key: sceneKey, targetX: targetX)
                }
                if let question = self.waitingQuestion {
                    self.submit(question)
                    if self.waitingQuestion == nil {
                        self.narrationGate.accepted(pose: pose, key: sceneKey, targetX: targetX)
                    }
                } else if self.answering, let question = self.activeQuestion {
                    self.presentFirstObservation(question)
                }
                let localDescription = !self.cloudEnabled || self.cloudNarrationUnavailable
                if sent || spokeChange || (mayNarrate && newView && localDescription && !selected.isEmpty && self.describeChange(message)) {
                    self.narrationGate.accepted(pose: pose, key: sceneKey, targetX: targetX)
                }
            }
        }
    }
}

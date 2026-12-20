import UIKit
import CoreLocation
import simd

// Only the remote transport is simulated. The production fixture camera feeds
// this synthetic cup to Vision, the bundled object detector, and SpatialBackend.
@MainActor
private final class Service {
    let id = UUID()
    var questions = [String]()
    var targets = [String]()
    var observations = [String]()
    var commits = 0
    var pending: CheckedContinuation<Data, Error>?

    func send(_ request: URLRequest) async throws -> Data {
        switch request.url!.lastPathComponent {
        case "sessions":
            return try JSONEncoder().encode(["id": id])
        case "query":
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            OrientationChecks.checkJPEG(Data(base64Encoded: body["jpeg"] as! String)!)
            precondition(!(body["local"] as! String).isEmpty)
            questions.append(body["question"] as! String)
            targets.append(body["target"] as! String)
            observations.append(body["local"] as! String)
            return try await withCheckedThrowingContinuation { pending = $0 }
        case "frames":
            return Data(#"{"summary":"画面无变化","duplicate":true}"#.utf8)
        case "commit":
            commits += 1
            return Data()
        default:
            precondition(request.httpMethod == "DELETE")
            return Data()
        }
    }

    func finish(_ summary: String = "迟到的测试答复", error: Error? = nil) {
        let reply = pending!
        pending = nil
        if let error {
            reply.resume(throwing: error)
        } else {
            reply.resume(returning: try! JSONSerialization.data(withJSONObject: ["summary": summary, "sufficient": true, "requires_commit": true]))
        }
    }

    func perception() -> Perception {
        Perception(backend: SpatialBackend(makeRequest: { _, _, _ in URLRequest(url: URL(string: "https://test.invalid/sessions")!) },
                                           send: { [self] in try await send($0) }))
    }
}

@main @MainActor struct Checks {
    static func wait(_ description: String, seconds: Double = 4, until condition: () -> Bool) async {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while !condition() && ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
        precondition(condition(), "Timed out: \(description)")
    }

    static func main() async throws {
        let cache = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let fixture = cache.appendingPathComponent("TOVASceneFixture.png")
        try OrientationChecks.image().write(to: fixture)
        defer { try? FileManager.default.removeItem(at: fixture) }
        OrientationChecks.checkDepth()
        OrientationChecks.checkPreview(DevelopmentPairing.sceneFixture()!, DevelopmentPairing.fixtureOrientation)
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "cloudVision")
        defaults.set(false, forKey: "speech")
        defaults.set(false, forKey: "riskAlerts")
        let service = Service()
        let engine = service.perception()
        var answers = [String]()
        engine.presentAccessibleAnswer = { text in answers.append(text); return true }
        engine.start()
        defer { engine.stop() }
        await wait("left-side cup detection", seconds: 20) { engine.observation.contains("镜头左侧可能有杯子") }

        engine.ask("描述一下周围")
        await wait("first visual request") { service.pending != nil }
        service.finish(error: URLError(.notConnectedToInternet))
        await wait("offline local answer") { answers.count == 1 && !engine.answering }
        precondition(!engine.answering && engine.answerText == answers[0] && answers[0].contains("杯子"))
        precondition(engine.cloudStatus.contains("网络未连接"))

        let start = ProcessInfo.processInfo.systemUptime
        engine.ask("我前面有什么？")
        await wait("second visual request") { service.pending != nil }
        await wait("useful first object before online response", seconds: 1) { answers.count == 2 }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        precondition(elapsed < 1 && engine.answering && engine.answerText == answers[1] && answers[1].contains("杯子"))
        await wait("cancel slow refinement", seconds: 7) { !engine.answering }
        precondition(engine.cloudStatus == "已使用本机识别" && answers.count == 2)
        service.finish()

        engine.ask("描述一下周围")
        await wait("third visual request") { service.pending != nil }
        precondition(answers.count == 3 && answers.last!.contains("杯子"))
        engine.interruptForVoice()
        service.finish()
        // Outlast the cancelled local-answer deadline and check both feedback
        // channels and the server's conversation history for a stray answer.
        try await Task.sleep(nanoseconds: 6_250_000_000)
        precondition(!engine.answering && engine.answerText.isEmpty && answers.count == 3 && service.commits == 0)
        precondition(service.questions == ["描述一下周围", "我前面有什么？", "描述一下周围"])
        engine.ask("从这里到那个门口，大概要走多少步？")
        await wait("no measured door, no inferred step count") { !engine.answering }
        precondition(answers.last == DoorObservations.unavailable && !engine.waitingForDoor && service.questions.count == 3)
        engine.ask("到门口还有几步")
        engine.interruptForVoice()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        precondition(answers.count == 4 && service.pending == nil)
        engine.stop()
        await checkOpeningAndWayfinding()
        await checkChat()
        if DevelopmentPairing.fixtureOrientation == .up {
            try await AttentionChecks.run(fixture: fixture)
        }
        print(String(format: "Perception query checks passed: offline cup answer, %.3fs local response, late replies and cancelled deadline suppressed.", elapsed))
    }

    static func checkChat() async {
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "cloudChat")
        defer { defaults.removeObject(forKey: "cloudChat") }
        var sent = [[String: Any]]()
        var pending: CheckedContinuation<Data, Error>?
        let backend = SpatialBackend(makeRequest: { path, method, body in
            precondition(path == "chat" && method == "POST")
            precondition(Set(body!.keys) == ["question", "history"])
            sent.append(body!)
            return URLRequest(url: URL(string: "https://test.invalid/chat")!)
        }, send: { _ in try await withCheckedThrowingContinuation { pending = $0 } })
        let engine = Perception(backend: backend)
        defer { engine.stop() }
        var answers = [String]()
        engine.presentAccessibleAnswer = { text in answers.append(text); return true }
        engine.ask("在吗")
        precondition(!engine.running && sent.isEmpty && answers.last == "嗯，我在。")
        engine.ask("我给阳台上的小番茄取名叫小满")
        await wait("text-only chat") { pending != nil }
        precondition(!engine.running && (sent.last!["history"] as! [[String: String]]).isEmpty)
        pending!.resume(returning: Data(#"{"answer":"小满这个名字很可爱。"}"#.utf8))
        pending = nil
        await wait("reply without camera") { !engine.answering }
        precondition(!engine.running && engine.chatting && answers.count == 2)
        engine.ask("那我刚才给它取的名字叫什么")
        await wait("carry previous user and assistant turn") { pending != nil }
        let history = sent.last!["history"] as! [[String: String]]
        precondition(history.map { $0["role"]! } == ["user", "assistant"])
        precondition(history.last!["content"] == answers.last)
        engine.interruptForVoice()
        pending!.resume(returning: Data(#"{"answer":"不应播出"}"#.utf8))
        pending = nil
        try? await Task.sleep(nanoseconds: 150_000_000)
        precondition(answers.count == 2 && !engine.answering)
        engine.clearConversation()
        engine.ask("能陪我聊一会儿吗")
        await wait("clear prior chat") { pending != nil }
        precondition((sent.last!["history"] as! [[String: String]]).isEmpty)
        pending!.resume(throwing: URLError(.notConnectedToInternet))
        pending = nil
        await wait("localized offline response") { !engine.answering }
        precondition(answers.last!.contains("连不上聊天服务") && !engine.running)
        defaults.set(false, forKey: "cloudChat")
        engine.ask("你有什么建议")
        precondition(sent.count == 3 && answers.last!.contains("在线聊天已关闭") && !engine.running)
        precondition(Companion.intent("帮我看看前面有什么", observing: false, chatting: true) == .scene)
        precondition(Companion.intent("从这里到那个门口要走多少步", observing: false, chatting: true) == .scene)
        precondition(Companion.intent("你最喜欢什么颜色", observing: true, chatting: false) == .chat)
        print("Text-only conversation, camera separation, recall, interruption, opt-out and offline response passed.")
    }

    static func checkOpeningAndWayfinding() async {
        let defaults = UserDefaults.standard
        let service = Service()
        let engine = service.perception()
        defer { engine.stop(); defaults.set(true, forKey: "cloudVision") }
        var answers = [String]()
        var ready = 0, ended = 0
        engine.presentAccessibleAnswer = { text in answers.append(text); return true }
        engine.onAnswer = { ready += 1 }
        engine.onSessionEnd = { ended += 1 }

        engine.ask(Command.unspecifiedItemQuestion)
        precondition(answers == ["好呀，你想找什么物品？"] && engine.waitingForItem && !engine.running)
        engine.interruptForVoice()
        precondition(engine.waitingForItem && service.questions.isEmpty)
        answers.removeAll()
        ready = 0
        engine.ask("我该往哪里走")
        precondition(!engine.waitingForItem)
        precondition(answers == ["主人，你想去哪儿？"] && engine.waitingForDestination && !engine.running)
        engine.interruptForVoice()
        precondition(engine.waitingForDestination && service.questions.isEmpty)

        engine.startGuidedPerception()
        await wait("first-frame local description precedes online answer", seconds: 15) { service.pending != nil && answers.count == 2 }
        let local = answers.last!
        precondition(local.contains("镜头左侧可能有杯子") && !engine.waitingForDestination && engine.answerText == local)
        service.finish("桌面左侧有一只带把手的杯子。")
        await wait("additional cloud detail") { answers.last == "桌面左侧有一只带把手的杯子。" }
        engine.startGuidedPerception()
        await wait("second guided opening") { service.pending != nil && answers.count == 4 }
        service.finish(error: URLError(.notConnectedToInternet))
        await wait("failed refinement completes") { !engine.answering }
        precondition(answers.count == 4 && answers.last == local && ready == answers.count)

        engine.setNarration(false)
        engine.ask("卫生间在哪里")
        await wait("public facility query") { service.pending != nil }
        precondition(engine.target == "卫生间" && service.targets.last == "卫生间")
        service.finish("画面里暂未看到卫生间标识。")
        await wait("facility query completes") { !engine.answering }
        engine.interruptForVoice()
        engine.ask(Command.routeChoiceQuestion)
        await wait("route uses the same destination") { service.pending != nil }
        precondition(service.questions.last == Command.routeChoiceQuestion && service.targets.last == "卫生间")
        service.finish(error: URLError(.notConnectedToInternet))
        await wait("grounded offline route fallback") { !engine.answering }
        precondition(answers.last!.contains("还看不清通往目的地的方向") && answers.last!.contains("左侧可能有杯子"))

        await wait("target remains active while surroundings change") { engine.observation.contains("暂未找到卫生间") }
        engine.startGuidedPerception()
        await wait("opening retains surrounding landmarks during a search") { service.pending != nil }
        precondition(service.targets.last == "" && service.observations.last!.contains("左侧可能有杯子"))
        let shownBeforeSwitch = answers.count
        defaults.set(false, forKey: "cloudVision")
        engine.resetCloud()
        service.finish()
        await wait("switch to local mode finishes opening") { !engine.answering }
        precondition(answers.count == shownBeforeSwitch && engine.answerText.contains("左侧可能有杯子"))
        let queryCount = service.questions.count
        engine.startGuidedPerception()
        await wait("local-only opening") { !engine.answering }
        precondition(answers.last!.contains("左侧可能有杯子") && service.questions.count == queryCount)
        engine.find("杯子")
        engine.ask(Command.routeChoiceQuestion)
        precondition(answers.last!.contains("左侧可能有杯子") && answers.last!.contains("不足以判断能否通行"))
        engine.ask("重复上一条描述")
        precondition(answers.last == answers.dropLast().last && ready == answers.count)
        engine.cancelFind()
        engine.ask(Command.routeChoiceQuestion)
        precondition(engine.waitingForDestination && answers.last == "主人，你想去哪儿？")
        engine.find("卫生间")
        precondition(!engine.waitingForDestination && engine.target == "卫生间")
        await checkTrailGeometry()
        let map = engine.trail!
        // The simulator has no scene depth. A failed request to borrow the
        // camera must leave the running perception session and its map intact.
        precondition(!Perception.supportsDepth)
        engine.openDepth()
        precondition(!engine.depthActive && engine.depthIssue != nil && engine.running && engine.trail === map)
        engine.closeDepth()
        precondition(engine.depthIssue == nil && engine.running && engine.trail === map)
        let entry = BoardReading(text: "左侧出口", x: 0.21, shop: false)
        let oldView = map.pose
        map.record([entry, entry], at: oldView)
        precondition(map.pins.count == 1 && map.nextReport()?.contains("左前方") == true)
        precondition(map.nextReport() == nil)
        map.update(CameraPose(time: 1, position: .zero, forward: SIMD3(0, 0, -1), tracked: true))
        map.update(CameraPose(time: 2, position: SIMD3(3, 1, -4), forward: SIMD3(1, 0, 0), tracked: true))
        precondition(map.path.count == 2 && map.pose.point == SIMD2(3, 4))
        precondition(abs(map.pose.angle - .pi/2) < 0.001)
        map.record([entry], at: map.pose)
        precondition(map.pins.count == 2)
        let location = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 31, longitude: 121), altitude: 0,
                                  horizontalAccuracy: 5, verticalAccuracy: -1, timestamp: Date())
        map.updateLocation(location)
        precondition(map.fix === location)
        engine.pause()
        map.updateLocation(location)
        map.record([entry], at: oldView)
        precondition(engine.trail == nil && map.fix == nil && map.northOffset == nil && map.pins.isEmpty && map.path.isEmpty && map.nextReport() == nil)
        engine.resumeGuidedPerception()
        precondition(engine.trail != nil && engine.trail !== map && engine.trail!.pins.isEmpty && engine.trail?.fix == nil)
        print("Temporary trail lifecycle, directions, deduplication and late callback checks passed.")
        precondition(ended == 1 && !engine.waitingForDestination)
        print("Guided opening, cloud refinement, destination clarification, grounded directions and conversation callbacks passed.")
    }

    @MainActor static func checkTrailGeometry() async {
        for label in ["自行车", "摩托车", "电瓶车", "电动自行车", "电动摩托车"] {
            let kind = MapKind.byName[label]!
            precondition(kind.style.name == "非机动车" && kind.style.symbol == "bicycle" && kind.onGround)
        }
        for label in ["汽车", "卡车", "公交车", "燃油车", "电动汽车", "新能源汽车"] {
            let kind = MapKind.byName[label]!
            precondition(kind.style.name == "机动车" && kind.style.symbol == "car.fill" && kind.onGround)
        }
        let computer = MapKind.byName["笔记本电脑"]!
        precondition(computer.style.name == "电脑" && computer.style.symbol == "laptopcomputer" && !computer.onGround)
        precondition(MapKind.byName["电视"] == nil && MapKind.byName["人"] == .person)
        print("Vehicle groups, computer icon and map labels passed.")
        let wall = SurfaceLine(a: [-2,4], b: [2,4], bottom: -1.5, top: 1)
        precondition(!wall.columnLike && SurfaceLine(a: [1,4], b: [1.5,4], bottom: -1.5, top: 1).columnLike)
        let straight = MapSight(origin: .zero, angle: 0)
        precondition(wall.intersection(from: .zero, along: straight.ray, elevation: 0, height: 0) == 4)
        precondition(wall.intersection(from: .zero, along: straight.ray, elevation: 1, height: 0) == nil)
        precondition(straight.crossing(MapSight(origin: [2,0], angle: 0)) == nil)
        let second = MapSight(origin: [2,0], angle: -atan(0.5))
        precondition(simd_distance(straight.crossing(second)!, [0,4]) < 0.001)
        let intrinsics = simd_float3x3(columns: ([400,0,0], [0,400,0], [200,200,1]))
        let lens = TrailLens(transform: matrix_identity_float4x4, intrinsics: intrinsics,
                             size: CGSize(width: 400, height: 400), orientation: .up, position: .zero)
        let box = CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.55)
        let mini = RearRanging(identifier: "iPhone14,4", supportsDepth: false, supportsDoorMesh: false)
        precondition(mini.modelName.hasPrefix("iPhone 13 mini"))
        precondition(mini.mode(running: true, receivingDepth: false) == "视觉估算")
        let plus = RearRanging(identifier: "iPhone15,5", supportsDepth: false, supportsDoorMesh: false)
        precondition(plus.modelName.hasPrefix("iPhone 15 Plus"))
        let next = RearRanging(identifier: "iPhone99,1", supportsDepth: true, supportsDoorMesh: false)
        precondition(next.modelName.hasPrefix("iPhone99,1"))
        precondition(next.mode(running: true, receivingDepth: true).contains("LiDAR"))
        precondition(next.mode(running: true, receivingDepth: false).contains("视觉估算"))
        precondition(!RearRanging.current.supportsDepth)
        print("Simulator model:", RearRanging.current.modelName)

        let measured = lens.object(.person, box: box, depth: 2, floor: -1.5)!
        precondition(measured.placement == .measured)
        precondition(simd_distance(measured.point!, [0,2]) < 0.001)
        for invalid in [Float.nan, .infinity, 0, 6] {
            let fallback = lens.object(.person, box: box, depth: invalid, floor: -1.5)!
            precondition(fallback.placement == .estimated)
            precondition(simd_distance(fallback.point!, [0,5]) < 0.001)
        }
        let store = BoardReading(text: "罗森", x: 0.75, shop: true, y: 0.65)
        let storeMap = TrailMap()
        storeMap.record([store], at: storeMap.pose, lens: lens)
        let id = storeMap.pins.first!.id
        precondition(storeMap.pins[0].placement == .directionOnly)
        precondition(storeMap.nextReport() == "右前方有罗森。距离未知。")
        let moved = TrailLens(transform: lens.transform, intrinsics: intrinsics, size: lens.size,
                              orientation: .up, position: [1,0])
        let otherView = BoardReading(text: "罗森", x: 0.5, shop: true, y: 0.65)
        storeMap.record([otherView], at: TrailPose(point: [1,0]), lens: moved)
        precondition(storeMap.pins.count == 1 && storeMap.pins[0].placement == .estimated)
        precondition(storeMap.pins[0].spoken(full: true) == "右前方有罗森。位置为估算。")
        precondition(storeMap.nextReport() == nil)
        storeMap.record([store], at: storeMap.pose, lens: lens) { center in
            precondition(center == CGPoint(x: 0.75, y: 0.65))
            return 3
        }
        precondition(storeMap.pins.count == 1 && storeMap.pins[0].measured && storeMap.pins[0].id == id)
        precondition(storeMap.pins[0].placement == .measured)
        precondition(storeMap.pins[0].spoken(full: true) == "右前方有罗森。已测距。")
        precondition(simd_distance(storeMap.pins[0].location!, [0.75,3]) < 0.001)
        storeMap.record([store], at: storeMap.pose, lens: lens)
        precondition(storeMap.pins[0].measured && storeMap.nextReport() == nil)
        storeMap.end()
        print("Depth priority, outlier fallback and sign upgrade without duplicate speech passed.")
        let person = lens.object(.person, box: box, depth: nil, floor: -1.5)!
        precondition(simd_distance(person.point!, [0,5]) < 0.001)
        precondition(lens.object(.person, box: box.offsetBy(dx: 0, dy: -0.2), depth: nil, floor: -1.5)!.point == nil)
        precondition(lens.object(.phone, box: box, depth: nil, floor: -1.5)!.point == nil)
        precondition(lens.object(.computer, box: box, depth: nil, floor: -1.5)!.placement == .directionOnly)
        let map = TrailMap()
        for i in 0..<4100 {
            map.update(CameraPose(time: Double(i), position: SIMD3(Float(i), 0, 0), forward: [0,0,-1], tracked: true))
            precondition(map.path.count <= 2048)
        }
        for i in 0..<260 {
            map.record([BoardReading(text: "出口"+String(i), x: 0.5, shop: false)], at: map.pose)
        }
        precondition(map.pins.count == 256 && map.path.first == .zero)
        func fix(age: TimeInterval, accuracy: Double = 5) -> CLLocation {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: 31, longitude: 121), altitude: 0,
                       horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: Date().addingTimeInterval(-age))
        }
        for invalid in [fix(age: 11), fix(age: -30), fix(age: 0, accuracy: -1), fix(age: 0, accuracy: .infinity)] {
            map.updateLocation(invalid)
            precondition(map.fix == nil)
        }
        let cached = fix(age: 9.8)
        map.updateLocation(cached)
        map.updateLocation(fix(age: 9.95))
        precondition(map.fix === cached)
        map.show(Array(repeating: person, count: 30), age: 1.4)
        precondition(map.objects.count == 24)
        await wait("cached GPS and object expiry", seconds: 2) { map.fix == nil && map.objects.isEmpty }
        precondition(map.locationStatus.contains("相对轨迹") && map.pins.count == 256 && !map.path.isEmpty)
        map.show([person], age: 1.51)
        precondition(map.objects.isEmpty)
        map.show([person], age: 0)
        map.end()
        map.show([person], age: 0)
        precondition(map.objects.isEmpty && map.survey.surfaces.isEmpty && map.path.isEmpty && map.pins.isEmpty)
        print("Trail geometry, cropped feet, capacity, expiry and teardown passed.")
    }
}

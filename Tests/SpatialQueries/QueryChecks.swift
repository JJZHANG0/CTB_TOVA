import Foundation
import CoreVideo

private final class UnavailableService: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        precondition(request.url?.path == "/api/v1/status" && request.httpMethod == "GET" && request.httpBody == nil)
        precondition(request.timeoutInterval == 10 && request.cachePolicy == .reloadIgnoringLocalCacheData)
        let endpoint = request.url!
        let payload: String
        switch endpoint.host {
        case "unconfigured.invalid": payload = #"{"service":"tova","vision_configured":false}"#
        case "different.invalid": payload = #"{"service":"other","vision_configured":true}"#
        case "redirected.invalid": payload = #"{"service":"tova","vision_configured":true}"#
        default: preconditionFailure("Unexpected probe")
        }
        let finalURL = endpoint.host == "redirected.invalid" ? URL(string: "https://other.invalid/api/v1/status")! : endpoint
        let response = HTTPURLResponse(url: finalURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
private final class TestService {
    let sessionID = UUID()
    var queries: [[String: Any]] = []
    var frames: [[String: Any]] = []
    var commits: [[String: Any]] = []
    var delayCommit = false
    private var replies = [Int: CheckedContinuation<Data, Error>]()
    private var commitReply: CheckedContinuation<Data, Error>?
    private var calls = 0

    func send(_ request: URLRequest) async throws -> Data {
        let endpoint = request.url!.lastPathComponent
        let payload = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        switch endpoint {
        case "sessions": return try JSONEncoder().encode(["id": sessionID])
        case "query", "frames":
            if endpoint == "query" { queries.append(payload) } else { frames.append(payload) }
            let index = calls
            calls += 1
            return try await withCheckedThrowingContinuation { replies[index] = $0 }
        case "commit":
            commits.append(payload)
            if delayCommit { return try await withCheckedThrowingContinuation { commitReply = $0 } }
            return Data()
        default: return Data()
        }
    }

    func answer(_ index: Int, _ text: String, sufficient: Bool = true, supportsTurns: Bool = true, timeSensitive: Bool = false) {
        let data = try! JSONSerialization.data(withJSONObject: ["summary": text, "sufficient": sufficient,
                                                                  "requires_commit": supportsTurns, "time_sensitive": timeSensitive])
        replies.removeValue(forKey: index)!.resume(returning: data)
    }

    func fail(_ index: Int, error: Error = URLError(.timedOut)) {
        replies.removeValue(forKey: index)!.resume(throwing: error)
    }

    func report(_ index: Int, kind: String, valid: Bool = true, duplicate: Bool = false, confidence: Double = 0.9,
                announce: Bool = true, sensitive: Bool? = nil) {
        let fields: [String: Any] = ["attention": kind, "summary": kind == "signal" ? "拍摄时行人灯亮红灯。" : "有公交站牌。",
                                    "announce": announce, "sufficient": valid, "duplicate": duplicate,
                                    "confidence": confidence, "time_sensitive": sensitive ?? (kind == "signal")]
        replies.removeValue(forKey: index)!.resume(returning: try! JSONSerialization.data(withJSONObject: fields))
    }

    func confirm() {
        delayCommit = false
        commitReply?.resume(returning: Data())
        commitReply = nil
    }
}

@MainActor
private final class Run {
    let service = TestService()
    let client: SpatialBackend
    private let image: CVPixelBuffer
    var requested: [String] = []
    var automatic: [String] = []
    var failures: [String] = []
    var deadline: Date?

    init() {
        var pixel: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess)
        image = pixel!
        client = SpatialBackend(makeRequest: { _, _, _ in URLRequest(url: URL(string: "https://test.invalid/api/v1/sessions")!) },
                                send: { [service] req in try await service.send(req) })
        client.output = { [unowned self] text, manual, expires in
            deadline = expires
            if manual { requested.append(text) } else { automatic.append(text) }
        }
        client.failure = { [unowned self] text, _ in failures.append(text) }
    }

    func frame(_ key: String, target: String = "", automatic: Bool = false, age: Double = 0, buffer: CVPixelBuffer? = nil) {
        client.observe(buffer ?? image, local: key, captured: Date(timeIntervalSinceNow: -age), analyzeChanges: automatic,
                       target: target, sceneKey: key)
    }

    func wait(_ condition: () -> Bool) async {
        for _ in 0..<500 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        preconditionFailure("Timed out. Queries \(service.queries.count), frames \(service.frames.count), commits \(service.commits.count), answers \(requested), failures \(failures)")
    }
}

@main struct QueryChecks {
    @MainActor static func main() async {
        let suite = "TOVA.preferences.\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let services = ["cloudVision", "cloudSpeech", "cloudChat", "cloudTTS"]
        BackendAccess.initializeOnlinePreferences(in: preferences)
        precondition(services.allSatisfy { preferences.bool(forKey: $0) })
        for key in services {
            preferences.set(false, forKey: key)
            BackendAccess.initializeOnlinePreferences(in: preferences)
            precondition(!preferences.bool(forKey: key))
        }
        preferences.removeObject(forKey: "cloudSpeech")
        BackendAccess.initializeOnlinePreferences(in: preferences)
        precondition(services.filter { preferences.bool(forKey: $0) } == ["cloudSpeech"])
        print("Online defaults passed: first connection, individual opt-outs and upgrade.")
        let defaults = UserDefaults.standard
        let keys = services + ["backendURL"]
        let before = keys.map { defaults.string(forKey: $0) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UnavailableService.self]
        let probe = URLSession(configuration: configuration)
        for name in ["unconfigured", "different", "redirected"] {
            let candidate = try! JSONEncoder().encode(["url": "https://\(name).invalid", "token": "test-only"])
            do {
                try await BackendAccess.connect(using: candidate, verificationSession: probe)
                preconditionFailure("An invalid service replaced the current connection.")
            } catch {
                precondition(error.localizedDescription == "空间服务暂时不可用。")
            }
            precondition(before == keys.map { defaults.string(forKey: $0) })
        }
        probe.invalidateAndCancel()
        print("Unconfigured, unrelated and redirected services rejected without changing preferences.")
        let old = defaults.object(forKey: "cloudVision")
        defaults.set(true, forKey: "cloudVision")
        defer { defaults.set(old, forKey: "cloudVision") }
        await refreshAndFollowUp()
        await continuedMotion()
        await changeInCameraPixels()
        await cancelSupersededQuery()
        await automaticRefresh()
        await olderService()
        await refreshFailure(sufficient: true)
        await refreshFailure(sufficient: false)
        await noCurrentFrame()
        await serviceFailure()
        await signalSnapshot()
        await dedicatedAttention()
        print("Spatial query checks passed: live frame selection, service failures and recovery, fresh retry, stable target, single delivered turn, follow-up ordering, bounded moving-view answer, cancellation, automatic update and legacy compatibility.")
    }

    @MainActor static func dedicatedAttention() async {
        let run = Run()
        var reports = [String](), silent = 0
        func receive(_ result: SpatialBackend.AttentionResult) {
            switch result {
            case let .report(message, deadline):
                precondition(deadline.timeIntervalSinceNow > 0 && deadline.timeIntervalSinceNow <= 6)
                reports.append(message)
            case .quiet: silent += 1
            case .unavailable: preconditionFailure("Unexpected error")
            }
        }
        run.frame("旧画面", age: 2)
        precondition(!run.client.inspectAttention("signal", completion: receive))
        run.frame("不上传这段识别文字", target: "钥匙")
        precondition(!run.client.inspectAttention("unknown", completion: receive))
        precondition(run.client.inspectAttention("signal", completion: receive))
        await run.wait { run.service.frames.count == 1 }
        let frame = run.service.frames[0]
        precondition(frame["attention"] as? String == "signal" && frame["question"] as? String == ""
                     && frame["local"] as? String == "" && frame["target"] as? String == "")
        run.frame("不上传这段识别文字", target: "钥匙")
        precondition(run.client.inspectingAttention)
        run.service.report(0, kind: "signal")
        await run.wait { reports.count == 1 }
        for i in 1...6 {
            run.frame("同一盏灯")
            precondition(run.client.inspectAttention("signal", completion: receive))
            await run.wait { run.service.frames.count == i+1 }
            if i == 6 { run.frame("已经转身") }
            run.service.report(i, kind: "signal", valid: i != 1, duplicate: i == 2, confidence: i == 3 ? 0.2 : 1,
                               announce: i != 4, sensitive: i != 5)
            await run.wait { silent == i }
        }
        run.frame("地铁指示")
        precondition(run.client.inspectAttention("transit", completion: receive))
        await run.wait { run.service.frames.count == 8 }
        precondition(run.client.ask("左边有什么"))
        await run.wait { run.service.queries.count == 1 }
        precondition(!run.client.inspectAttention("signal", completion: receive))
        run.service.report(7, kind: "transit")
        run.service.answer(8, "左边有长椅。")
        await run.wait { run.requested.count == 1 }
        run.frame("公交站")
        precondition(run.client.inspectAttention("transit", completion: receive))
        await run.wait { run.service.frames.count == 9 }
        run.client.cancelAutomatic()
        run.service.report(9, kind: "transit")
        try? await Task.sleep(nanoseconds: 100_000_000)
        precondition(reports.count == 1 && silent == 6 && !run.client.inspectingAttention)
        print("Attention checks passed: current-frame only, minimal payload, confidence, duplicates, expiry, interruption and cancellation.")
    }

    @MainActor static func signalSnapshot() async {
        let run = Run()
        run.frame("行人信号")
        precondition(run.client.ask("行人灯上显示什么"))
        await run.wait { run.service.queries.count == 1 }
        let snapshot = "拍摄时行人灯显示绿灯，读数为 12 秒。"
        run.service.answer(0, snapshot, timeSensitive: true)
        await run.wait { run.requested.count == 1 }
        precondition(run.requested[0] == snapshot && (run.deadline?.timeIntervalSinceNow ?? 0) > 0)
        run.frame("横道")
        precondition(run.client.ask("行人灯上显示什么"))
        await run.wait { run.service.queries.count == 2 }
        run.frame("已经转身")
        run.service.answer(1, snapshot, supportsTurns: false, timeSensitive: true)
        await run.wait { run.requested.count == 2 }
        precondition(run.requested.last == BackendAccess.expiredSignal && run.deadline == nil)
    }

    @MainActor static func noCurrentFrame() async {
        let run = Run()
        precondition(!run.client.ask("描述周围"))
        run.frame("已过期的画面", automatic: true, age: 4)
        run.frame("异常时间戳", automatic: true, age: -300)
        precondition(!run.client.ask("描述周围"))
        run.frame("当前画面")
        run.frame("迟到的一帧", automatic: true, age: 1)
        precondition(run.client.ask("描述周围"))
        await run.wait { run.service.queries.count == 1 }
        precondition(run.service.queries[0]["question"] as? String == "描述周围")
        precondition(run.service.queries[0]["local"] as? String == "当前画面")
        run.service.answer(0, "前方有一张桌子。")
        await run.wait { run.requested.count == 1 }
        precondition(run.service.frames.isEmpty && run.failures.isEmpty)
        run.client.stop()
        precondition(!run.client.ask("描述周围"))
    }

    @MainActor static func serviceFailure() async {
        let run = Run()
        var failures: [(Error, String)] = [
            (URLError(.notConnectedToInternet), "网络未连接，可继续使用本机识别。"),
            (URLError(.networkConnectionLost), "暂时无法连接空间服务，请检查网络后重试。"),
            (URLError(.cannotConnectToHost), "暂时无法连接空间服务，请检查网络后重试。"),
            (URLError(.timedOut), "空间服务回应超时，请稍后再问。")
        ]
        for (status, expected) in [(401, "空间服务连接已失效，请在设置中重新连接。"),
                                   (504, "空间服务回应超时，请稍后再问。"),
                                   (503, "空间服务暂时不可用。")] {
            let response = HTTPURLResponse(url: URL(string: "https://test.invalid")!, statusCode: status,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
            do {
                try BackendAccess.validate(response)
                preconditionFailure("Accepted HTTP \(status)")
            } catch { failures.append((error, expected)) }
        }
        for (index, failure) in failures.enumerated() {
            run.frame("桌子")
            precondition(run.client.ask("描述一下周围"))
            await run.wait { run.service.queries.count == index + 1 }
            run.service.fail(index, error: failure.0)
            await run.wait { run.failures.count == index + 1 }
            precondition(run.failures.last == failure.1 && run.requested.isEmpty && run.service.commits.isEmpty)
        }
        run.frame("当前画面")
        precondition(run.client.ask("描述一下周围"))
        await run.wait { run.service.queries.count == failures.count + 1 }
        run.service.answer(failures.count, "左边有一扇门。")
        await run.wait { run.requested == ["左边有一扇门。"] }
    }

    @MainActor static func refreshAndFollowUp() async {
        let run = Run()
        run.frame("桌子", target: "杯子")
        precondition(run.client.ask("手机在哪里？", target: "手机"))
        await run.wait { run.service.queries.count == 1 }
        run.frame("椅子", target: "钥匙")
        run.service.answer(0, "旧帧")
        await run.wait { run.service.queries.count == 2 }
        let q = run.service.queries
        precondition(q[0]["turn"] as? String == q[1]["turn"] as? String && q[0]["frame"] as? String != q[1]["frame"] as? String)
        precondition(q.allSatisfy { $0["question"] as? String == "手机在哪里？" && $0["target"] as? String == "手机" })
        precondition(q[1]["local"] as? String == "椅子" && run.service.commits.isEmpty)
        run.service.delayCommit = true
        run.service.answer(1, "手机在椅子上。")
        await run.wait { run.requested.count == 1 && run.service.commits.count == 1 }
        precondition(run.requested == ["手机在椅子上。"] && run.failures.isEmpty)
        precondition(run.service.commits[0]["frame"] as? String == q[1]["frame"] as? String)
        precondition(run.client.ask("它在左边吗？"))
        try? await Task.sleep(nanoseconds: 60_000_000)
        precondition(run.service.queries.count == 2)
        run.service.confirm()
        await run.wait { run.service.queries.count == 3 }
        run.service.answer(2, "在左边。")
        await run.wait { run.requested.count == 2 }
    }

    @MainActor static func continuedMotion() async {
        let run = Run()
        run.frame("门")
        precondition(run.client.ask("门在哪里？"))
        await run.wait { run.service.queries.count == 1 }
        run.frame("左侧有门")
        run.service.answer(0, "第一幅。")
        await run.wait { run.service.queries.count == 2 }
        run.frame("右边是窗")
        run.service.answer(1, "门在左侧。")
        await run.wait { run.service.commits.count == 1 }
        precondition(run.requested.count == 1 && run.requested[0].contains("秒前") && run.requested[0].contains("门在左侧"))
        precondition(run.failures.isEmpty && run.service.queries.count == 2)
    }

    @MainActor static func changeInCameraPixels() async {
        func cameraImage(reversed: Bool) -> CVPixelBuffer {
            var raw: CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &raw) == kCVReturnSuccess)
            let pixel = raw!
            CVPixelBufferLockBaseAddress(pixel, [])
            let yPlane = CVPixelBufferGetBaseAddressOfPlane(pixel, 0)!.assumingMemoryBound(to: UInt8.self)
            let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(pixel, 0)
            for y in 0..<64 {
                for x in 0..<64 { yPlane[y*rowBytes+x] = UInt8(reversed ? 250-x*3 : 15+x*3) }
            }
            memset(CVPixelBufferGetBaseAddressOfPlane(pixel, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(pixel, 1)*32)
            CVPixelBufferUnlockBaseAddress(pixel, [])
            return pixel
        }
        let initial = cameraImage(reversed: false), changed = cameraImage(reversed: true)
        precondition((FrameFingerprint.make(initial)! ^ FrameFingerprint.make(changed)!).nonzeroBitCount >= 18)
        let run = Run()
        run.frame("室内", buffer: initial)
        precondition(run.client.ask("前面有什么？"))
        await run.wait { run.service.queries.count == 1 }
        run.frame("室内", buffer: changed)
        run.service.answer(0, "先前有椅子。")
        await run.wait { run.service.queries.count == 2 }
        run.service.answer(1, "新视野看不清。", sufficient: false)
        await run.wait { run.service.commits.count == 1 }
        precondition(run.requested[0].contains("秒前") && run.requested[0].contains("椅子"))
        precondition(run.service.commits[0]["frame"] as? String == run.service.queries[0]["frame"] as? String)
    }

    @MainActor static func cancelSupersededQuery() async {
        let run = Run()
        run.frame("门")
        precondition(run.client.ask("门呢？"))
        await run.wait { run.service.queries.count == 1 }
        run.client.cancelPending()
        precondition(run.client.ask("窗呢？"))
        await run.wait { run.service.queries.count == 2 }
        run.service.answer(1, "窗在前方。")
        run.service.answer(0, "迟到的答复。")
        await run.wait { run.service.commits.count == 1 }
        precondition(run.requested == ["窗在前方。"] && run.failures.isEmpty)
    }

    @MainActor static func automaticRefresh() async {
        let run = Run()
        run.frame("旧环境", automatic: true)
        await run.wait { run.service.frames.count == 1 }
        run.frame("新环境", automatic: true)
        run.service.answer(0, "旧环境。")
        await run.wait { run.service.frames.count == 2 }
        run.service.answer(1, "新环境。")
        await run.wait { !run.automatic.isEmpty }
        precondition(run.automatic == ["新环境。"] && run.service.commits.isEmpty && run.failures.isEmpty)
    }

    @MainActor static func olderService() async {
        let run = Run()
        run.frame("初始画面")
        precondition(run.client.ask("刚才有什么？"))
        await run.wait { run.service.queries.count == 1 }
        run.frame("已转向")
        run.service.answer(0, "右侧是门。", supportsTurns: false)
        await run.wait { !run.requested.isEmpty }
        precondition(run.requested[0].contains("秒前") && run.service.commits.isEmpty && run.service.queries.count == 1)
    }

    @MainActor static func refreshFailure(sufficient: Bool) async {
        let run = Run()
        run.frame("旧画面")
        precondition(run.client.ask("左边有什么？"))
        await run.wait { run.service.queries.count == 1 }
        run.frame("新画面")
        run.service.answer(0, "左侧是椅子。", sufficient: sufficient)
        await run.wait { run.service.queries.count == 2 }
        run.service.fail(1)
        await run.wait { !run.requested.isEmpty }
        precondition(run.requested.count == 1 && run.failures.isEmpty)
        precondition(run.requested[0].contains("左侧是椅子") == sufficient)
        precondition(run.requested[0].contains("可以把镜头对准") == !sufficient)
    }
}

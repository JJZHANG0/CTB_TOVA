import Foundation
import CoreImage
import Security

private enum VisionServiceError: LocalizedError {
    case message(String)
    case http(Int, String)
    case frameExpired

    var errorDescription: String? {
        switch self {
        case .message(let text), .http(_, let text): return text
        case .frameExpired: return "暂时没有可用的实时画面"
        }
    }

    static func describe(_ error: Error) -> String {
        if let serviceError = error as? VisionServiceError, let message = serviceError.errorDescription {
            return message
        }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet: return "网络未连接，可继续使用本机识别。"
        case .timedOut: return "空间服务回应超时，请稍后再问。"
        case .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return "暂时无法连接空间服务，请检查网络后重试。"
        default: return "暂时无法分析画面，请稍后再问。"
        }
    }
}

enum BackendAccess {
    static var isConfigured: Bool {
        guard let address = UserDefaults.standard.string(forKey: "backendURL") else { return false }
        return validBaseURL(address) && hasToken
    }

    /// Set defaults only for a working connection, never overwrite an opt-out.
    static func initializeOnlinePreferences(in defaults: UserDefaults = .standard) {
        for key in ["cloudVision", "cloudSpeech", "cloudChat", "cloudTTS"] where defaults.object(forKey: key) == nil {
            defaults.set(true, forKey: key)
        }
    }

    static let expiredSignal = "行人信号可能已经变化，当前灯色和读数需要重新确认。"
    private static let account: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.tova.spatial.backend",
        kSecAttrAccount as String: "device"
    ]

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        #if DEBUG
        return URLSession(configuration: config, delegate: DevelopmentServerTrust(), delegateQueue: nil)
        #else
        return URLSession(configuration: config)
        #endif
    }()

    private static var token: String? {
        var query = account
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static var hasToken: Bool { token?.isEmpty == false }

    @discardableResult
    static func save(_ value: String) -> Bool {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            let status = SecItemDelete(account as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let changes = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(account as CFDictionary, changes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var record = account.merging(changes) { _, new in new }
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(record as CFDictionary, nil) == errSecSuccess
    }

    static func validBaseURL(_ text: String) -> Bool {
        guard let parts = URLComponents(string: text), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.url != nil else { return false }
        switch parts.scheme?.lowercased() {
        case "https": return true
        case "http": return ["localhost", "127.0.0.1", "[::1]"].contains(host.lowercased())
        default: return false
        }
    }

    static func request(_ path: String, method: String, body: [String: Any]? = nil) throws -> URLRequest {
        guard let address = UserDefaults.standard.string(forKey: "backendURL"),
              validBaseURL(address), let base = URL(string: address), let token, !token.isEmpty else {
            throw VisionServiceError.message("请在设置中连接空间服务。")
        }
        return try request(path, method: method, body: body, base: base, token: token)
    }

    private static func request(_ path: String, method: String, body: [String: Any]? = nil, base: URL, token: String) throws -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent("api/v1").appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 25
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    static func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            try Task.checkCancellation()
            throw VisionServiceError.message(VisionServiceError.describe(error))
        }
        try validate(response)
        return data
    }

    static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            let message: String
            switch http.statusCode {
            case 401, 403: message = "空间服务连接已失效，请在设置中重新连接。"
            case 404: message = "空间服务暂时不可用。"
            case 408, 504: message = VisionServiceError.describe(URLError(.timedOut))
            case 500...599: message = "空间服务暂时不可用。"
            case 422: message = "服务未接受这次提问或画面，请重新提问。"
            default: message = "暂时无法分析画面，请稍后再问。"
            }
            throw VisionServiceError.http(http.statusCode, message)
        }
    }

    static func send(_ path: String, method: String, body: [String: Any]? = nil) async throws -> Data {
        try await send(request(path, method: method, body: body))
    }

    static func checkVision() async throws {
        try await verify(request("status", method: "GET"), using: session)
    }

    private static func verify(_ request: URLRequest, using verificationSession: URLSession) async throws {
        struct Status: Decodable { let service: String; let vision_configured: Bool }
        var probe = request
        probe.timeoutInterval = 10
        probe.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await verificationSession.data(for: probe)
        try validate(response)
        guard response.url == probe.url, let status = try? JSONDecoder().decode(Status.self, from: data),
              status.service == "tova", status.vision_configured else {
            throw VisionServiceError.message("空间服务暂时不可用。")
        }
    }

    @MainActor static func connect(using data: Data, verificationSession: URLSession = session) async throws {
        struct Connection: Decodable { let url: String; let token: String }
        guard data.count <= 32_768, let connection = try? JSONDecoder().decode(Connection.self, from: data),
              validBaseURL(connection.url), let base = URL(string: connection.url), base.scheme?.lowercased() == "https",
              (1...4096).contains(connection.token.utf8.count),
              connection.token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw VisionServiceError.message("请选取有效的 TOVA 连接文件。")
        }
        try await verify(request("status", method: "GET", base: base, token: connection.token),
                         using: verificationSession)
        try Task.checkCancellation()
        guard save(connection.token) else { throw VisionServiceError.message("请解锁手机后再连接。") }
        let defaults = UserDefaults.standard
        defaults.set(connection.url, forKey: "backendURL")
        initializeOnlinePreferences(in: defaults)
    }
}

final class SpatialBackend {
    private struct Sample {
        let buffer: CVPixelBuffer
        let orientation: CGImagePropertyOrientation
        let local: String
        let target: String
        let sceneKey: String
        let captured: Date
        let fingerprint: UInt64?
    }

    // Capture the authenticated delete request at creation so changing server settings
    // can't redirect cleanup or expose a session ID to the new server.
    private struct Session {
        let id: UUID
        let cleanup: URLRequest

        func post(_ path: String, _ body: [String: Any]) throws -> URLRequest {
            var request = cleanup
            request.url?.appendPathComponent(path)
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            return request
        }
    }

    private struct Candidate {
        let session: Session
        let frame: UUID
        let captured: Date
        let summary: String?
        let requiresCommit: Bool
        let sufficient: Bool?
        let timeSensitive: Bool
    }

    typealias CreateRequest = (String, String, [String: Any]?) throws -> URLRequest
    typealias SendRequest = (URLRequest) async throws -> Data
    private let makeRequest: CreateRequest
    private let send: SendRequest
    private var pendingCommit: Task<Void, Never>?

    init(makeRequest: @escaping CreateRequest = BackendAccess.request,
         send: @escaping SendRequest = BackendAccess.send) {
        self.makeRequest = makeRequest
        self.send = send
    }

    private let renderer = CIContext()
    private var currentSession: Session?
    private var job: Task<Void, Never>?
    private var requestID = UUID()
    private var latest: Sample?
    private var lastUpload = Date.distantPast
    private var lastFingerprint: UInt64?
    private var lastOrientation: CGImagePropertyOrientation?
    private var lastScene: String?
    private var lastTarget = ""
    private var nextAutomaticAttempt = Date.distantPast
    private var answering = false
    private(set) var inspectingAttention = false

    enum AttentionResult {
        case report(String, expires: Date)
        case quiet
        case unavailable
    }

    var output: ((String, Bool, Date?) -> Void)?
    var failure: ((String, Bool) -> Void)?

    func cancelPending() {
        if job != nil { lastScene = nil }
        requestID = UUID()
        job?.cancel()
        job = nil
        answering = false
        inspectingAttention = false
    }

    func cancelAutomatic() {
        if !answering { cancelPending() }
    }

    func refreshScene() {
        lastScene = nil
        nextAutomaticAttempt = .distantPast
    }

    func stop() {
        cancelPending()
        latest = nil
        lastUpload = .distantPast
        nextAutomaticAttempt = .distantPast
        lastFingerprint = nil
        lastOrientation = nil
        lastScene = nil
        lastTarget = ""
        answering = false
        pendingCommit?.cancel()
        pendingCommit = nil
        if let cleanup = currentSession?.cleanup {
            Task { [send] in _ = try? await send(cleanup) }
        }
        currentSession = nil
    }

    @discardableResult
    func observe(_ buffer: CVPixelBuffer, local: String, captured: Date = Date(), analyzeChanges: Bool = false, target: String = "", sceneKey: String = "", allowNewAutomatic: Bool = true, orientation: CGImagePropertyOrientation = .up) -> Bool {
        guard UserDefaults.standard.bool(forKey: "cloudVision"), Self.isRecent(captured) else { return false }
        if let latest, Self.isRecent(latest.captured), latest.captured > captured { return false }
        let sample = Sample(buffer: buffer, orientation: orientation, local: local, target: target, sceneKey: sceneKey, captured: captured, fingerprint: FrameFingerprint.make(buffer))
        latest = sample
        guard analyzeChanges else {
            // The next camera sample must update our freshness check even if
            // the user is hearing a local cue for the dedicated sign request.
            if job != nil && !inspectingAttention { cancelAutomatic() }
            return false
        }
        guard allowNewAutomatic, job == nil, Date() >= nextAutomaticAttempt else { return false }
        let changed = orientation != lastOrientation || target != lastTarget || sceneKey != lastScene || hashDifference(sample.fingerprint, lastFingerprint) >= 14
        guard lastScene == nil || (changed && -lastUpload.timeIntervalSinceNow >= 4) else { return false }
        submit(sample, question: nil)
        return true
    }

    func ask(_ text: String, target: String? = nil) -> Bool {
        guard UserDefaults.standard.bool(forKey: "cloudVision"), let latest,
              Self.isRecent(latest.captured) else { return false }
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return false }
        cancelPending()
        submit(latest, question: question, target: target ?? latest.target)
        return true
    }

    /// Recheck one verified local cue even when the user and phone are still.
    /// A user request always takes priority. A failed recheck has no fallback
    /// to a previous frame or to a generic scene description.
    @discardableResult
    func inspectAttention(_ kind: String, completion: @escaping (AttentionResult) -> Void) -> Bool {
        guard kind == "signal" || kind == "transit", !answering, !inspectingAttention,
              UserDefaults.standard.bool(forKey: "cloudVision"), let sample = latest,
              Self.isRecent(sample.captured, within: 0.95) else { return false }
        cancelAutomatic()
        let id = UUID()
        requestID = id
        inspectingAttention = true
        let deadline = sample.captured.addingTimeInterval(kind == "signal" ? 6 : 12)
        job = Task { @MainActor in
            let result: AttentionResult
            do {
                let candidate = try await infer(sample, question: nil, target: "", turn: nil,
                                                before: deadline, attention: kind)
                if let summary = candidate.summary, deadline > Date(), matchesCurrentView(sample) {
                    result = .report(summary, expires: deadline)
                } else {
                    result = .quiet
                }
            } catch {
                result = .unavailable
            }
            guard requestID == id, !Task.isCancelled else { return }
            inspectingAttention = false
            job = nil
            completion(result)
        }
        return true
    }

    func chat(_ question: String, history: [[String: String]]) async throws -> String {
        var request = try makeRequest("chat", "POST", ["question": question, "history": history])
        request.timeoutInterval = 12
        let data = try await send(request)
        try Task.checkCancellation()
        struct ChatAnswer: Decodable { let answer: String }
        let reply = try JSONDecoder().decode(ChatAnswer.self, from: data).answer
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty, reply.count <= 1200 else { throw URLError(.cannotParseResponse) }
        return reply
    }

    private func hashDifference(_ a: UInt64?, _ b: UInt64?) -> Int {
        guard let a, let b else { return 0 }
        return (a ^ b).nonzeroBitCount
    }

    private static func isRecent(_ captured: Date, within seconds: TimeInterval = 3) -> Bool {
        // Capture dates are estimated from ARKit's monotonic clock.
        (-0.1..<seconds).contains(-captured.timeIntervalSinceNow)
    }

    private func jpeg(_ buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) async throws -> Data {
        let result = await Task.detached(priority: .userInitiated) { [renderer] () -> Data? in
            let input = CIImage(cvPixelBuffer: buffer).oriented(orientation)
            // Retain lettering and narrow obstructions when the upload budget permits.
            for size in [1024.0, 768.0, 512.0] {
                let scale = min(1, size / max(input.extent.width, input.extent.height))
                let image = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
                if let data = renderer.jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB(),
                                                          options: [quality: 0.72]), data.count <= 337_500 {
                    return data
                }
            }
            return nil
        }.value
        guard let result else { throw VisionServiceError.message("这帧画面无法压缩，请重新提问。") }
        return result
    }

    private func sendBefore(_ deadline: Date, request original: URLRequest) async throws -> Data {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { throw URLError(.timedOut) }
        var request = original
        request.timeoutInterval = min(request.timeoutInterval, remaining)
        return try await send(request)
    }

    @MainActor private func session(before deadline: Date) async throws -> Session {
        if let currentSession { return currentSession }
        let request = try makeRequest("sessions", "POST", nil)
        #if DEBUG
        if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("session-start") }
        #endif
        let data = try await sendBefore(deadline, request: request)
        #if DEBUG
        if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("session-ready") }
        #endif
        struct Created: Decodable { let id: UUID }
        let created = try JSONDecoder().decode(Created.self, from: data)
        var cleanup = request
        cleanup.url?.appendPathComponent(created.id.uuidString.lowercased())
        cleanup.httpMethod = "DELETE"
        let session = Session(id: created.id, cleanup: cleanup)
        if Task.isCancelled {
            Task { [send] in _ = try? await send(cleanup) }
            throw CancellationError()
        }
        currentSession = session
        return session
    }

    @MainActor private func infer(_ sample: Sample, question: String?, target: String, turn: UUID?,
                                  before deadline: Date, attention: String? = nil) async throws -> Candidate {
        let image = try await jpeg(sample.buffer, orientation: sample.orientation)
        try Task.checkCancellation()
        let frame = UUID()
        var payload: [String: Any] = ["jpeg": image.base64EncodedString(), "local": String(sample.local.prefix(600)),
                                      "frame": frame.uuidString, "captured": sample.captured.timeIntervalSince1970,
                                      "question": question ?? "", "target": String(target.prefix(80))]
        if let turn { payload["turn"] = turn.uuidString }
        if let attention {
            payload["attention"] = attention
            payload["local"] = ""
        }
        for attempt in 0...1 {
            let session = try await session(before: deadline)
            try Task.checkCancellation()
            guard Self.isRecent(sample.captured, within: 9) else { break }
            do {
                let request = try session.post(question == nil ? "frames" : "query", payload)
                #if DEBUG
                if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("frame-sent") }
                #endif
                let data = try await sendBefore(deadline, request: request)
                #if DEBUG
                if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("frame-received") }
                #endif
                struct Answer: Decodable {
                    let summary: String
                    let announce: Bool?
                    let duplicate: Bool?
                    let sufficient: Bool?
                    let time_sensitive: Bool?
                    let requires_commit: Bool?
                    let attention: String?
                    let confidence: Double?
                }
                let result = try JSONDecoder().decode(Answer.self, from: data)
                let summary = result.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !summary.isEmpty else { throw VisionServiceError.message("暂时无法分析画面，请稍后再问。") }
                var silent = question == nil && (result.announce == false || result.duplicate == true)
                if let attention {
                    guard result.attention == attention else { throw URLError(.cannotParseResponse) }
                    // An older server, a mismatched topic, or weak evidence
                    // cannot turn a general response into a proactive alert.
                    silent = silent || result.announce != true || result.sufficient != true
                        || !(0.7...1).contains(result.confidence ?? 0)
                        || result.time_sensitive != (attention == "signal")
                }
                return Candidate(session: session, frame: frame, captured: sample.captured,
                                 summary: silent ? nil : summary, requiresCommit: result.requires_commit == true,
                                 sufficient: result.sufficient, timeSensitive: result.time_sensitive == true)
            } catch VisionServiceError.http(404, _) where attempt == 0 {
                try Task.checkCancellation()
                currentSession = nil
            }
        }
        throw VisionServiceError.frameExpired
    }

    private func matchesCurrentView(_ sample: Sample) -> Bool {
        guard let latest, latest.orientation == sample.orientation,
              Self.isRecent(latest.captured), Self.isRecent(sample.captured, within: 15) else { return false }
        guard let prior = sample.fingerprint, let current = latest.fingerprint else {
            return latest.sceneKey == sample.sceneKey
        }
        guard (prior ^ current).nonzeroBitCount < 18 else { return false }
        // A near-uniform wall or a dark frame can share a hash with a different
        // view. Use the actual recognized landmarks as a second check there.
        if !(5...59).contains(prior.nonzeroBitCount) { return latest.sceneKey == sample.sceneKey }
        return true
    }

    private func replacement(for sample: Sample, before deadline: Date) -> Sample? {
        guard deadline.timeIntervalSinceNow >= 3, let latest,
              latest.captured > sample.captured, Self.isRecent(latest.captured) else { return nil }
        return latest
    }

    private func deliver(_ answer: Candidate, turn: UUID?, historical: Bool) {
        guard let summary = answer.summary else { return }
        let expires = answer.timeSensitive ? answer.captured.addingTimeInterval(6) : nil
        if let expires, historical || expires <= Date() {
            if turn != nil { output?(BackendAccess.expiredSignal, true, nil) }
            return
        }
        var text = summary
        if historical {
            let age = max(1, Int(-answer.captured.timeIntervalSinceNow))
            guard age <= 25, answer.sufficient != false else {
                output?("画面仍在变化，暂时无法确认眼前的情况。可以把镜头对准想了解的位置。", true, nil)
                return
            }
            text = "这是约\(age)秒前画面里的情况，眼前可能已有变化。" + summary
        }
        if let turn, answer.requiresCommit,
           let request = try? answer.session.post("query/commit", ["turn": turn.uuidString, "frame": answer.frame.uuidString]) {
            // Display immediately. The next query waits for this local service
            // acknowledgement so its follow-up context contains the shown frame.
            pendingCommit = Task { [send] in
                var fast = request
                fast.timeoutInterval = 2
                for _ in 0..<2 {
                    if Task.isCancelled { return }
                    if (try? await send(fast)) != nil { return }
                }
            }
        }
        output?(text, turn != nil, expires)
    }

    private func submit(_ initial: Sample, question: String?, target: String? = nil) {
        let id = UUID()
        requestID = id
        let turn = question.map { _ in UUID() }
        answering = question != nil
        let deadline = Date().addingTimeInterval(22)
        job = Task { @MainActor in
            defer {
                if requestID == id { job = nil; answering = false }
            }
            var sample = initial
            var best: Candidate?
            do {
                if turn != nil { await pendingCommit?.value }
                for attempt in 0..<2 {
                    try Task.checkCancellation()
                    lastUpload = Date()
                    lastScene = sample.sceneKey
                    lastTarget = sample.target
                    lastFingerprint = sample.fingerprint
                    lastOrientation = sample.orientation
                    let candidate: Candidate
                    do {
                        candidate = try await infer(sample, question: question, target: target ?? sample.target,
                                                    turn: turn, before: deadline)
                    } catch VisionServiceError.frameExpired {
                        if attempt == 0, let fresh = replacement(for: sample, before: deadline) {
                            sample = fresh
                            continue
                        }
                        throw VisionServiceError.frameExpired
                    }
                    guard requestID == id, !Task.isCancelled else { return }
                    if matchesCurrentView(sample), turn != nil || latest?.target == sample.target {
                        if turn != nil, candidate.sufficient == false, let best, best.sufficient == true {
                            deliver(best, turn: turn, historical: true)
                        } else {
                            deliver(candidate, turn: turn, historical: false)
                        }
                        return
                    }
                    if candidate.summary != nil, best == nil || candidate.sufficient != false { best = candidate }
                    // Older services already committed their first query and do
                    // not understand logical turns. Don't duplicate its history.
                    if attempt == 0, turn == nil || candidate.requiresCommit,
                       let fresh = replacement(for: sample, before: deadline) {
                        sample = fresh
                        continue
                    }
                    break
                }
                guard requestID == id, !Task.isCancelled else { return }
                if turn != nil, let best {
                    deliver(best, turn: turn, historical: true)
                } else if turn == nil {
                    lastScene = nil
                    nextAutomaticAttempt = Date().addingTimeInterval(2)
                }
            } catch {
                guard requestID == id, !Task.isCancelled else { return }
                if turn != nil, let best {
                    deliver(best, turn: turn, historical: true)
                } else {
                    lastScene = nil
                    nextAutomaticAttempt = Date().addingTimeInterval(30)
                    failure?(VisionServiceError.describe(error), turn != nil)
                }
            }
        }
    }
}

#if DEBUG
import Foundation
import Network
import Security
import Speech
import AVFoundation
import CoreImage

/// A developer can provision this file into the sandbox of an installed Debug app
/// over Xcode's paired-device connection. It contains only the device credential
/// and the public TLS certificate for that specific development server.
enum DevelopmentPairing {
    private struct Pair: Decodable {
        let url: String
        let certificate: Data
    }

    private static var cache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    static let usesBargeInClip = ProcessInfo.processInfo.arguments.contains("--check-barge-in-clip")
    static let usesCommandClip = ProcessInfo.processInfo.arguments.contains("--check-command-clip")
    static let checksLiveRoute = ProcessInfo.processInfo.arguments.contains("--check-live-route")
    static let checksLiveWake = checksLiveRoute && ProcessInfo.processInfo.arguments.contains("--check-wake-during-help")
    static let checksLocalPerception = usesCommandClip && ProcessInfo.processInfo.arguments.contains("--check-local-perception")
    static var isolatesVoiceInput: Bool { usesBargeInClip || usesCommandClip }
    static var bargeInClip: URL { cache.appendingPathComponent("TOVABargeInFixture.aiff") }

    static let checksSceneFixture = usesCommandClip && ProcessInfo.processInfo.arguments.contains("--check-scene-fixture")
    static let checksConversation = checksSceneFixture && ProcessInfo.processInfo.arguments.contains("--check-conversation")
    static func conversationClip(_ turn: Int) -> URL {
        turn == 0 ? bargeInClip : cache.appendingPathComponent("TOVATurn-\(turn).aiff")
    }
    static let fixtureOrientation: CGImagePropertyOrientation = {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--fixture-portrait") { return .right }
        if args.contains("--fixture-portrait-upside-down") { return .left }
        return args.contains("--fixture-landscape-left") ? .down : .up
    }()

    // Fixtures enter at the two sensor boundaries; camera and microphone stay closed.
    static func sceneFixture() -> CVPixelBuffer? {
        guard checksSceneFixture, let input = CIImage(contentsOf: cache.appendingPathComponent("TOVASceneFixture.png")),
              input.extent.width > 0, input.extent.height > 0,
              max(input.extent.width, input.extent.height) <= 2048 else { return nil }
        // Invert the display transform to encode an upright test image in sensor coordinates.
        let inverse: CGImagePropertyOrientation = fixtureOrientation == .right ? .left :
            fixtureOrientation == .left ? .right : fixtureOrientation
        let raw = input.oriented(inverse)
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, Int(raw.extent.width), Int(raw.extent.height), kCVPixelFormatType_32BGRA,
                                  [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CIContext().render(raw, to: buffer, bounds: raw.extent, colorSpace: CGColorSpaceCreateDeviceRGB())
        return buffer
    }

    static func recordVoiceStatus(_ status: String) {
        guard ProcessInfo.processInfo.arguments.contains("--check-hands-free") else { return }
        let result = cache.appendingPathComponent("TOVAStartupCheck.txt")
        try? Data(status.utf8).write(to: result, options: .atomic)
    }

    // Sensor readiness only. Never write utterances, images or the user's history.
    static func recordGuardReadiness(_ state: String) {
        try? Data(state.utf8).write(to: cache.appendingPathComponent("TOVAGuardCheck.txt"), options: .atomic)
    }

    /// Physical acoustic test marks only control events. No microphone data or
    /// recognized conversation is saved in this receipt.
    static func recordVoiceEvent(_ event: String) {
        guard isolatesVoiceInput || checksLiveRoute || ProcessInfo.processInfo.arguments.contains("--check-barge-in") else { return }
        let url = cache.appendingPathComponent("TOVAVoiceEvents.txt")
        var log = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        if event == "launch" { log = "" }
        log += String(format: "%.3f %@\n", Date().timeIntervalSince1970, event)
        try? Data(log.suffix(checksConversation ? 8192 : 2048).utf8).write(to: url, options: .atomic)
    }

    // The speaker test reports only a match against predetermined two-syllable
    // probes. Never put free-form microphone transcripts in diagnostic output.
    static func markWakeProbe(_ candidates: [String]) {
        let probes = ["偷王", "头王", "偷娃", "托瓦", "头娃", "偷网", "头网", "投网", "偷完", "偷玩",
                      "偷往", "头往", "投往", "投王", "托王", "偷望", "头望", "头旺", "偷旺", "偷啊", "抽啊"]
        for (rank, candidate) in candidates.prefix(5).enumerated() {
            let text = Command.normalize(candidate)
            guard let index = probes.firstIndex(where: text.hasSuffix) else { continue }
            recordVoiceEvent("probe-\(index)-rank-\(rank)")
            return
        }
    }

    // Only a test clip copied over the paired developer connection triggers
    // this check. The URL recognition request never opens the microphone.
    private static var recognition: SFSpeechRecognitionTask?

    static func checkWakeFixture() {
        guard !isolatesVoiceInput else { return }
        let clip = cache.appendingPathComponent("TOVAWakeFixture.aiff")
        guard FileManager.default.fileExists(atPath: clip.path) else { return }
        let report = cache.appendingPathComponent("TOVAWakeCheck.txt")
        func finish(_ text: String) {
            try? Data(text.utf8).write(to: report, options: .atomic)
            try? FileManager.default.removeItem(at: clip)
            recognition = nil
        }
        let mic = AVAudioApplication.shared.recordPermission == .granted
        let allowed = SFSpeechRecognizer.authorizationStatus() == .authorized
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
        let capable = recognizer?.supportsOnDeviceRecognition == true
        let status = "麦克风已授权 \(mic)，语音已授权 \(allowed)，支持本机普通话 \(capable)。"
        guard allowed, capable, let recognizer, recognizer.isAvailable else {
            finish(status + " 暂不能执行离线测试。")
            return
        }
        let request = SFSpeechURLRecognitionRequest(url: clip)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.contextualStrings = Command.recognitionHints
        recognition = recognizer.recognitionTask(with: request) { result, error in
            if let result, result.isFinal {
                let candidates = result.transcriptions.map(\.formattedString)
                let selected = Command.preferredTranscript(candidates, playback: [])
                let passed = selected.flatMap(Command.init) == .pause
                finish(status + " 测试音频首选“" + result.bestTranscription.formattedString
                       + "”，采用“" + (selected ?? "") + "”，路由到暂停感知 \(passed)。")
            } else if let error {
                finish(status + " 离线测试：" + error.localizedDescription)
            }
        }
    }

    static func importIfPresent() {
        let input = cache.appendingPathComponent("TOVAPairing.json")
        guard let file = try? FileHandle(forReadingFrom: input) else { checkDynamicSpeech(); return }
        defer { try? file.close() }
        let result = cache.appendingPathComponent("TOVAConnectionCheck.txt")
        // Consume the one-time transfer even when its contents are invalid.
        try? FileManager.default.removeItem(at: input)
        guard let data = try? file.read(upToCount: 32_769), data.count <= 32_768,
              let pair = try? JSONDecoder().decode(Pair.self, from: data), let url = URL(string: pair.url),
              SecCertificateCreateWithData(nil, pair.certificate as CFData) != nil else {
            try? Data("配对文件无效，请重新导入。".utf8).write(to: result, options: .atomic)
            return
        }

        try? Data("正在检查空间服务。".utf8).write(to: result, options: .atomic)
        // Keep the candidate pin isolated until the authenticated status check succeeds.
        Task { @MainActor in
            let trust = DevelopmentServerTrust(candidate: (url, pair.certificate))
            let probe = URLSession(configuration: .ephemeral, delegate: trust, delegateQueue: nil)
            defer { probe.invalidateAndCancel() }
            let wifi = NWPathMonitor(requiredInterfaceType: .wifi)
            wifi.start(queue: DispatchQueue(label: "tova.pairing.wifi"))
            defer { wifi.cancel() }
            let outcome: String
            do {
                try await BackendAccess.connect(using: data, verificationSession: probe)
                let defaults = UserDefaults.standard
                defaults.set(pair.certificate, forKey: "devServerCertificate")
                defaults.set(pair.url, forKey: "devServerURL")
                defaults.set(true, forKey: "devServerPaired")
                outcome = "iPhone 已连接空间服务。"
                checkDynamicSpeech()
            } catch {
                let link = wifi.currentPath.status == .satisfied ? "Wi-Fi 可用。" : "Wi-Fi 暂不可用。"
                let reason = (error as? URLError).map { "网络错误（\($0.errorCode)）。" } ?? error.localizedDescription
                outcome = "配对检查失败。" + reason + link
            }
            try? Data(outcome.utf8).write(to: result, options: .atomic)
        }
    }

    private static var checkingSpeech = false
    private static func checkDynamicSpeech() {
        guard ProcessInfo.processInfo.arguments.contains("--check-speech-stream"), !checkingSpeech else { return }
        checkingSpeech = true
        let report = cache.appendingPathComponent("TOVASpeechStream.txt")
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let prefix = "build=\(build) launched=\(ISO8601DateFormatter().string(from: Date()))"
        func write(_ result: String) {
            try? Data((prefix + " " + result + "\n").utf8).write(to: report, options: .atomic)
        }
        write("pending")
        Task {
            let start = ProcessInfo.processInfo.systemUptime
            var first = 0.0
            var blocks = 0
            var pcm = Data()
            do {
                let bytes = try await CloudVoice.audioBytes(for: "这是托瓦的动态语音测试。")
                for try await line in bytes.lines {
                    guard let data = Data(base64Encoded: line), !data.isEmpty,
                          pcm.count + data.count <= 2_000_000 else { throw URLError(.cannotDecodeContentData) }
                    if blocks == 0 { first = ProcessInfo.processInfo.systemUptime - start }
                    pcm.append(data)
                    blocks += 1
                }
                guard pcm.count > 4800, pcm.count.isMultiple(of: 2) else { throw URLError(.zeroByteResource) }
                let voiced = stride(from: 0, to: pcm.count, by: 2).contains { i in
                    let bits = UInt16(pcm[i]) | (UInt16(pcm[i+1]) << 8)
                    return abs(Int(Int16(bitPattern: bits))) > 100
                }
                guard voiced else { throw URLError(.cannotDecodeContentData) }
                write(String(format: "ok http=200 pcm_hz=24000 blocks=%d bytes=%d first_ms=%.0f total_ms=%.0f",
                             blocks, pcm.count, first * 1000, (ProcessInfo.processInfo.systemUptime - start) * 1000))
            } catch {
                let error = error as NSError
                write("failed domain=\(error.domain) code=\(error.code)")
            }
        }
    }
}

final class DevelopmentServerTrust: NSObject, URLSessionTaskDelegate {
    private let candidate: (url: URL, certificate: Data)?

    init(candidate: (URL, Data)? = nil) {
        self.candidate = candidate
    }

    // The candidate certificate pins exactly one endpoint. Do not follow a
    // redirect during its authenticated probe, even to another trusted host.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(candidate == nil ? request : nil)
    }

    // AsyncBytes has a task-specific delegate; both entry points enforce the same pinned TLS policy.
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        let defaults = UserDefaults.standard
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let paired = candidate?.url ?? defaults.string(forKey: "devServerURL").flatMap(URL.init(string:)),
              space.host.lowercased() == paired.host?.lowercased(), space.port == (paired.port ?? 443),
              let certificate = candidate?.certificate ?? defaults.data(forKey: "devServerCertificate") else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        // A pin mismatch for the paired endpoint fails closed. Keep the TLS policy
        // created by URLSession so host name, validity period and TLS usage are checked.
        guard let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first, SecCertificateCopyData(leaf) as Data == certificate,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}
#endif

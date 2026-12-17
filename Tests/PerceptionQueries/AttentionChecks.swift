import CoreImage
import UIKit

@MainActor enum AttentionChecks {
    private enum Sign: String, CaseIterable {
        case red17, red14, green17, bus, ticket

        var imageURL: URL { Bundle.main.url(forResource: rawValue, withExtension: "png")! }

        var report: String {
            switch self {
            case .red17: return "拍摄时，前方面向这处横道的行人灯亮红灯，倒计时显示17秒。"
            case .red14: return "拍摄时，前方面向这处横道的行人灯亮红灯，倒计时显示14秒。"
            case .green17: return "拍摄时，前方面向这处横道的行人灯亮绿灯，倒计时显示17秒。"
            case .bus: return "画面里有公交站牌，上面有52路。"
            case .ticket: return "画面里有售票处标识。"
            }
        }

        var topic: String {
            switch self {
            case .bus, .ticket: return "transit"
            case .red14, .red17, .green17: return "signal"
            }
        }

        func show(in fixture: URL) throws {
            try Data(contentsOf: imageURL).write(to: fixture, options: .atomic)
        }
    }

    /// Decode the actual upload to choose the scripted reply. Reading the
    /// current fixture file here would let a stale camera frame pass the test.
    @MainActor private final class Service {
        private let renderer = CIContext()
        private var references = [Sign: [UInt8]]()
        private let id = UUID()
        private(set) var calls = 0
        private(set) var inspected = [Sign]()
        var holdBus = true
        var waitingBus: CheckedContinuation<Void, Never>?

        init() {
            for sign in Sign.allCases {
                references[sign] = samples(CIImage(contentsOf: sign.imageURL)!)
            }
        }

        private func samples(_ input: CIImage) -> [UInt8] {
            let width = 156, height = 112
            let scale = CGAffineTransform(scaleX: CGFloat(width) / input.extent.width, y: CGFloat(height) / input.extent.height)
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            renderer.render(input.transformed(by: scale), toBitmap: &bytes, rowBytes: width * 4,
                            bounds: CGRect(x: 0, y: 0, width: width, height: height),
                            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return bytes
        }

        private func identify(_ data: Data) -> Sign {
            let pixels = samples(CIImage(data: data)!)
            let matches = references.map { sign, image in
                let error = zip(image, pixels).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
                return (sign, error)
            }.sorted { $0.1 < $1.1 }
            precondition(matches[0].1 < 8 * pixels.count && matches[0].1 < matches[1].1, "Unknown or ambiguous uploaded test image")
            return matches[0].0
        }

        func makeEngine() -> Perception {
            Perception(backend: SpatialBackend(makeRequest: { _, _, _ in URLRequest(url: URL(string: "https://test.invalid/sessions")!) },
                                               send: { [self] in try await send($0) }))
        }

        private func send(_ request: URLRequest) async throws -> Data {
            calls += 1
            if request.httpMethod == "DELETE" { return Data() }
            if request.url!.lastPathComponent == "sessions" { return try JSONEncoder().encode(["id": id]) }
            precondition(request.url!.lastPathComponent == "frames" && request.httpMethod == "POST")
            let payload = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            guard let topic = payload["attention"] as? String else {
                return Data(#"{"summary":"无变化","duplicate":true}"#.utf8)
            }
            precondition(payload["question"] as? String == "" && payload["local"] as? String == "")
            let sign = identify(Data(base64Encoded: payload["jpeg"] as! String)!)
            let verified = sign.topic == topic
            if verified {
                inspected.append(sign)
                if sign == .bus && holdBus {
                    precondition(waitingBus == nil)
                    await withCheckedContinuation { waitingBus = $0 }
                }
            }
            return try JSONSerialization.data(withJSONObject: [
                "summary": verified ? sign.report : "当前画面没有对应标识。", "attention": topic,
                "announce": verified, "sufficient": verified, "confidence": 0.99, "time_sensitive": topic == "signal"
            ])
        }
    }

    static func run(fixture: URL) async throws {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "cloudVision")
        defer { defaults.set(previous, forKey: "cloudVision") }

        defaults.set(false, forKey: "cloudVision")
        try Sign.ticket.show(in: fixture)
        let offline = Service()
        let local = offline.makeEngine()
        var localReports = [String]()
        local.presentAccessibleAnswer = { localReports.append($0); return true }
        local.start()
        local.setNarration(true)
        await Checks.wait("offline ticket sign through the actual camera and OCR", seconds: 22) { !localReports.isEmpty }
        precondition(localReports == [Sign.ticket.report] && local.proactiveText == Sign.ticket.report && offline.calls == 0)
        local.stop()

        defaults.set(true, forKey: "cloudVision")
        try Sign.red17.show(in: fixture)
        let service = Service()
        let engine = service.makeEngine()
        defer { engine.stop() }
        var reports = [String]()
        engine.presentAccessibleAnswer = { reports.append($0); return true }
        engine.start()
        engine.setNarration(true)
        await Checks.wait("red pedestrian signal", seconds: 22) { reports == [Sign.red17.report] }
        precondition(engine.proactiveText == Sign.red17.report && service.inspected.contains(.red17))

        try Sign.red14.show(in: fixture)
        await Checks.wait("red signal recheck with changed digits", seconds: 22) {
            service.inspected.contains(.red14) && !engine.backend.inspectingAttention
        }
        precondition(reports == [Sign.red17.report], "Only the countdown changed")
        try Sign.green17.show(in: fixture)
        await Checks.wait("new green pedestrian signal", seconds: 22) { reports.last == Sign.green17.report }
        let confirmed = [Sign.red17.report, Sign.green17.report]
        precondition(reports == confirmed && service.inspected.contains(.green17))

        try Sign.bus.show(in: fixture)
        await Checks.wait("bus-sign image awaiting verification", seconds: 22) { service.waitingBus != nil }
        precondition(engine.backend.inspectingAttention && reports == confirmed)
        engine.interruptForVoice()
        precondition(!engine.backend.inspectingAttention && engine.proactiveText.isEmpty)
        service.holdBus = false
        service.waitingBus!.resume()
        service.waitingBus = nil
        let interrupted = Date()
        await Checks.wait("received fresh samples after releasing the interrupted bus reply", seconds: 8) {
            (engine.updated?.timeIntervalSince(interrupted) ?? 0) > 2.25
        }
        precondition(reports == confirmed && engine.proactiveText.isEmpty, "An interrupted bus report must stay silent")

        // The very same verified response should be audible in a fresh observation.
        engine.setNarration(false)
        engine.setNarration(true)
        await Checks.wait("bus report after re-enabling narration", seconds: 22) { reports.last == Sign.bus.report }
        precondition(reports == confirmed + [Sign.bus.report] && engine.proactiveText == Sign.bus.report)
        print("Proactive attention checks passed: offline ticket sign, red 17→14 silent, green spoken, interrupted bus reply silent, fresh bus report spoken.")
    }
}

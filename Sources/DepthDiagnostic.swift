#if DEBUG
import AVFoundation
import Foundation

/// On-device smoke test. Opt in explicitly, with speech, recording and cloud
/// processing off. Only test results are written, never images or measurements.
enum DepthDiagnostic {
    static let requested = ProcessInfo.processInfo.arguments.contains("--check-depth-camera")

    @MainActor static func run(_ engine: Perception, selectDepth: (Bool) -> Void) async {
        let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TOVADepthCheck.txt")
        var steps = [String]()
        func report(_ result: String) {
            steps.append(result)
            try? Data(steps.joined(separator: "\n").utf8).write(to: file, options: .atomic)
        }
        let settings = UserDefaults.standard
        let off = ["record", "automaticVoice", "speech", "cloudVision", "cloudSpeech", "cloudChat", "cloudTTS"]
        guard requested, off.allSatisfy({ settings.object(forKey: $0) != nil && !settings.bool(forKey: $0) }),
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
              !engine.running && !engine.depthActive else { report("preconditions-unmet"); return }
        guard Perception.supportsDepth else { report("unsupported"); return }
        report("supported")
        defer {
            engine.stop()
            selectDepth(false)
            report("stopped")
        }
        func receive() async -> Bool {
            var seen = Set<TimeInterval>()
            var hasCenter = false
            for _ in 0..<65 {
                guard !Task.isCancelled, engine.depthActive else { return false }
                if let frame = engine.depthMap.snapshot {
                    seen.insert(frame.timestamp)
                    hasCenter = hasCenter || frame.meters != nil
                    if hasCenter && seen.count >= 5 { break }
                }
                try? await Task.sleep(for: .milliseconds(120))
            }
            report("frames=\(seen.count) center=\(hasCenter)")
            return seen.count >= 3
        }
        selectDepth(true)
        engine.openDepth()
        guard await receive(), !engine.running, engine.updated == nil else { report("standalone-failed"); return }
        selectDepth(false)
        try? await Task.sleep(for: .milliseconds(450))
        guard !engine.depthActive, engine.depthMap.snapshot == nil, !Task.isCancelled else { report("close-failed"); return }
        report("standalone-ok")
        engine.start()
        for _ in 0..<55 where engine.updated == nil {
            guard !Task.isCancelled && engine.running else { return }
            try? await Task.sleep(for: .milliseconds(120))
        }
        guard engine.updated != nil else { report("rgb-timeout"); return }
        selectDepth(true)
        try? await Task.sleep(for: .milliseconds(300))
        guard await receive() else { report("sharing-failed"); return }
        let last = engine.updated
        selectDepth(false)
        try? await Task.sleep(for: .seconds(1.6))
        guard engine.running, !engine.depthActive, engine.depthMap.snapshot == nil, engine.updated != last
        else { report("resume-failed"); return }
        report("shared-ok")
    }
}
#endif

import SwiftUI
import ARKit
import Vision
import AVFoundation

final class Perception: NSObject, ObservableObject, ARSessionDelegate {
    @Published var status = "待开启"
    @Published var observation = "等待摄像头"
    @Published var running = false
    @Published var level = "标准"
    @Published var scene = "未知"
    let display = CameraDisplay()
    @Published var updated: Date?
    @Published var positions = [CGFloat]()
    @Published var mode = "自动识别"
    @Published var target = ""
    let backend = SpatialBackend()
    @Published var cloudStatus = "本地感知"
    private let detector = ObjectDetector()
    private var previous = [SeenObject]()
    private var lastRoutine = Date.distantPast
    private var evidence = SceneEvidence()
    private var analyzing = false
    let session = ARSession()
    let speaker = SpeechOutput()
    private let analysis = DispatchQueue(label: "tova.frames")
    private var lastFrame = -Double.infinity
    private var generation = UUID()

    func start() {
        guard !running else { return }
        backend.output = { [weak self] text, requested in
            guard let self, self.running else { return }
            self.cloudStatus = text
            if requested { self.say(text) }
        }
        backend.failure = { [weak self] in self?.cloudStatus = "云端暂不可用，继续本地感知" }
        running = true
        status = "正在初始化"
        let token = UUID()
        generation = token
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            DispatchQueue.main.async {
                guard token == self.generation else { return }
                guard allowed, ARWorldTrackingConfiguration.isSupported else {
                    self.stop()
                    self.status = allowed ? "设备不支持空间跟踪" : "请在设置中允许摄像头访问"
                    return
                }
                let config = ARWorldTrackingConfiguration()
                if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
                    config.frameSemantics.insert(.sceneDepth)
                }
                self.session.delegate = self
                self.session.run(config)
                self.say("空间描述已开启。你想找什么？可以说，托瓦，找椅子，也可以直接听周围的情况。")
            }
        }
    }

    func stop() {
        backend.stop()
        cloudStatus = "本地感知"
        generation = UUID()
        evidence = SceneEvidence()
        previous = []
        lastRoutine = .distantPast
        target = ""
        updated = nil
        positions = []
        scene = "未知"
        session.pause()
        running = false
        status = "已停止"
        observation = "等待摄像头"
        speaker.stop()
    }

    func sessionWasInterrupted(_ session: ARSession) {
        guard running else { return }
        stop()
        status = "摄像头已暂停，可重新开启"
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        guard running else { return }
        stop()
        status = "摄像头不可用，可重新开启"
    }

    func say(_ text: String) {
        speaker.offer(text, priority: .requested)
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard running else { return }
        display.present(frame.capturedImage)
        guard !analyzing, frame.timestamp - lastFrame >= 0.45 else { return }
        analyzing = true
        lastFrame = frame.timestamp
        let token = generation
        let detail = level
        let buffer = frame.capturedImage
        let depth = frame.sceneDepth
        let time = frame.timestamp
        let wanted = target
        let prior = previous
        analysis.async {
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right)
            do {
                let classifier = VNClassifyImageRequest()
                try handler.perform([classifier])
                let objects = try self.detector.detect(handler, depth: depth, time: time)
                let labels = classifier.results?.prefix(5).filter { $0.confidence >= 0.55 }.map(\.identifier) ?? []
                let centers = objects.filter { $0.name == "人" }.map { $0.rect.midX }
                let selected = wanted.isEmpty ? objects : objects.filter { $0.name == wanted }
                var message = selected.prefix(detail == "详细" ? 3 : 1).map { $0.describe(previous: prior, detailed: detail == "详细") }.joined(separator: "。")
                if message.isEmpty { message = wanted.isEmpty ? "暂未确认主要物体" : "当前画面暂未找到" + wanted }
                let distance = depth?.centralDistance()
                let nearSurface = distance.map { $0 < 0.65 } ?? false
                if nearSurface { message += "。镜头中央可能有近距离表面" }
                if let distance, detail != "简洁" {
                    message += String(format: "。镜头中央表面约 %.1f 米", distance)
                }
                DispatchQueue.main.async {
                    self.analyzing = false
                    guard self.generation == token else { return }
                    let previousScene = self.scene
                    self.previous = objects
                    self.positions = centers
                    self.updated = Date()
                    let inferred = self.evidence.update(labels: labels)
                    self.scene = self.mode == "自动识别" ? inferred : self.mode
                    if self.scene != "未知", detail != "简洁" { message = (self.mode == "自动识别" ? "可能位于" : "手动模式：") + self.scene + "。" + message }
                    self.backend.observe(buffer, local:message)
                    self.status = "摄像头采集中"
                    if self.observation != message {
                        self.observation = message
                        if nearSurface || Date().timeIntervalSince(self.lastRoutine) >= 4 {
                            self.lastRoutine = Date()
                            self.speaker.offer(message, priority: nearSurface ? .urgent : previousScene != self.scene ? .change : .routine)
                        }
                    }
                }
            } catch {
                DispatchQueue.main.async { self.analyzing = false; if self.generation == token { self.status = "画面分析失败" } }
            }
        }
    }
}


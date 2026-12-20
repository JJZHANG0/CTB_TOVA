import Foundation
import Speech

/// A small, local Mandarin phrase model. Recognition can start while it is being prepared.
final class WakeLanguageModel: @unchecked Sendable {
    static let shared = WakeLanguageModel()
    private static let version = "11"
    private let lock = NSLock()
    private var state = "idle"
    private var configuration: SFSpeechLanguageModel.Configuration?
    private var lastAttempt = Date.distantPast

    var configurationIfReady: SFSpeechLanguageModel.Configuration? {
        lock.withLock { configuration }
    }

    var status: String { lock.withLock { state } }

    func prepareIfNeeded() {
        let shouldStart = lock.withLock {
            guard state != "ready", state != "preparing", Date().timeIntervalSince(lastAttempt) > 60 else {
                return false
            }
            state = "preparing"
            lastAttempt = Date()
            return true
        }
        guard shouldStart else { return }
        let directory = Self.directory(in: .cachesDirectory)
        if let cached = Self.cachedConfiguration(in: directory) {
            publish(cached)
            return
        }
        Task.detached(priority: .utility) { [self] in
            let prepared = try? await Self.prepare(in: directory)
            publish(prepared)
        }
    }

    private func publish(_ prepared: SFSpeechLanguageModel.Configuration?) {
        lock.withLock {
            configuration = prepared
            state = prepared == nil ? "unavailable" : "ready"
        }
    }

    private static func directory(in cache: URL) -> URL {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let folder = "zh-CN-v\(version)-\(os.majorVersion).\(os.minorVersion)"
        return cache.appendingPathComponent("TOVAWakeModel", isDirectory: true).appendingPathComponent(folder, isDirectory: true)
    }

    private static func cachedConfiguration(in directory: URL) -> SFSpeechLanguageModel.Configuration? {
        let ready = directory.appendingPathComponent("ready")
        let model = directory.appendingPathComponent("wake.lm")
        guard let signature = try? Data(contentsOf: ready),
              let size = try? model.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, signature == Data(String(size).utf8) else { return nil }
        return SFSpeechLanguageModel.Configuration(languageModel: model)
    }

    private static func prepare(in directory: URL) async throws -> SFSpeechLanguageModel.Configuration {
        let model = directory.appendingPathComponent("wake.lm")
        let ready = directory.appendingPathComponent("ready")
        let files = FileManager.default
        let configuration = SFSpeechLanguageModel.Configuration(languageModel: model)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        if files.fileExists(atPath: ready.path) { try files.removeItem(at: ready) }
        let asset = directory.appendingPathComponent("phrases.bin")
        let identifier = (Bundle.main.bundleIdentifier ?? "com.tova") + ".wake.zh-CN"
        let data = SFCustomLanguageModelData(locale: Locale(identifier: "zh-CN"), identifier: identifier, version: version)
        let commands = ["恢复感知", "开启感知", "开启空间理解", "恢复空间感知", "前面有什么", "给我播放周围环境", "描述一下周围",
                        "解锁", "解除防误触", "关闭防误触", "解除锁屏", "重读路牌", "重读标牌",
                        "听听隐私政策", "朗读隐私摘要", "打开深度相机", "关闭深度相机", "读出中心距离",
                        "帮我看看前面", "查看前面的东西", "从这里到那个门口要走多少步", "到门口还有几步", "门口离我有多远",
                        "开启空间感知", "你给我开启空间感知吧", "我前面有什么", "我的前面有什么", "我想找东西", "我想找一下我的钥匙你能帮我找到吗", Command.routeChoiceQuestion, "我该往哪里走", "卫生间在哪里", "帮我找厕所", "我想上个厕所", "我想去吸烟区", "哪里可以抽烟"]
        // This full phrase was heard on the phone; the common noun alone cannot wake the assistant.
        data.insert(phraseCount: .init(phrase: "头脑开启空间感知", count: 5))
        for command in commands {
            data.insert(phraseCount: .init(phrase: command, count: 5))
        }
        for address in Command.wangAddresses + ["托瓦", "嘿托瓦", "头瓦", "嘿头瓦", "偷娃", "偷瓦", "嘿偷娃", "头娃", "托哇", "头哇", "嘿头哇", "TOVA", "嘿TOVA", "Hey TOVA"] {
            data.insert(phraseCount: .init(phrase: address, count: Command.wangAddresses.contains(address) ? 20 : 6))
            for command in commands {
                let phrase = address.last?.isASCII == true ? address + " " + command : address + command
                data.insert(phraseCount: .init(phrase: phrase, count: 10))
            }
        }
        try await data.export(to: asset)
        if #available(iOS 26, macOS 26, *) {
            try await SFSpeechLanguageModel.prepareCustomLanguageModel(for: asset, configuration: configuration)
        } else {
            try await SFSpeechLanguageModel.prepareCustomLanguageModel(
                for: asset, clientIdentifier: identifier, configuration: configuration)
        }
        guard let size = try model.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try Data(String(size).utf8).write(to: ready, options: .atomic)
        return configuration
    }
}

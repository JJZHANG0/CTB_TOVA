import Foundation
import AVFoundation

/// The speech service streams little-endian 24 kHz mono PCM. Start playback with the first playable block.
final class CloudVoice {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()

    init() {
        engine.attach(player)
        engine.attach(pitch)
    }

    func stop() {
        player.stop()
        engine.stop()
    }

    static func audioBytes(for text: String) async throws -> URLSession.AsyncBytes {
        var req = try BackendAccess.request("tts", method: "POST", body: ["text": text, "pcm": true])
        req.timeoutInterval = 6
        #if DEBUG
        let (bytes, response) = try await BackendAccess.session.bytes(for: req, delegate: DevelopmentServerTrust())
        #else
        let (bytes, response) = try await BackendAccess.session.bytes(for: req)
        #endif
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return bytes
    }

    @MainActor func speak(_ text: String, startBefore deadlineToStart: Date? = nil) async throws {
        let bytes = try await Self.audioBytes(for: text)
        try Task.checkCancellation()
        let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
        engine.connect(player, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
        pitch.rate = PromptCatalog.rate
        player.volume = PromptCatalog.volume
        defer { stop() }

        var totalSamples = 0
        var playedBuffers = 0
        var scheduledBuffers = 0
        var carry = Data()
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let data = Data(base64Encoded: line) else { throw URLError(.cannotDecodeContentData) }
            carry.append(data)
            let count = carry.count / 2
            guard count > 0 else { continue }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                  let destination = buffer.floatChannelData?[0] else { throw URLError(.cannotDecodeContentData) }
            carry.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let source = raw.bindMemory(to: UInt8.self)
                for i in 0..<count {
                    let bits = UInt16(source[2*i]) | (UInt16(source[2*i+1]) << 8)
                    destination[i] = Float(Int16(bitPattern: bits)) / 32768
                }
            }
            carry = Data(carry.suffix(carry.count % 2))
            buffer.frameLength = AVAudioFrameCount(count)
            if scheduledBuffers == 0 {
                if let deadlineToStart, deadlineToStart <= Date() { throw URLError(.timedOut) }
                try PromptCatalog.preparePlayback()
                try engine.start()
            }
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
                DispatchQueue.main.async { playedBuffers += 1 }
            }
            scheduledBuffers += 1
            totalSamples += count
            if scheduledBuffers == 1 {
                player.play()
                #if DEBUG
                if DevelopmentPairing.checksSceneFixture { DevelopmentPairing.recordVoiceEvent("cloud-audio-started") }
                #endif
            }
        }
        guard scheduledBuffers > 0, carry.isEmpty else { throw URLError(.cannotDecodeContentData) }
        let deadline = Date().addingTimeInterval(Double(totalSamples) / (24_000 * Double(pitch.rate)) + 3)
        while playedBuffers < scheduledBuffers {
            try Task.checkCancellation()
            guard player.isPlaying, engine.isRunning, Date() < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #if DEBUG
        if DevelopmentPairing.checksSceneFixture {
            DevelopmentPairing.recordVoiceEvent("cloud-audio-played")
        }
        #endif
    }
}

import Foundation
import AVFoundation

/// The backend emits one base64 PCM block per line. The player can start
/// before the synthesizer finishes the sentence.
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

    @MainActor func speak(_ text: String) async throws {
        let req = try BackendAccess.request("tts", method:"POST", body:["text":text,"pcm":true])
        let (bytes,response) = try await URLSession.shared.bytes(for:req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let format = AVAudioFormat(standardFormatWithSampleRate:24000, channels:1)!
        engine.connect(player,to:pitch,format:format)
        engine.connect(pitch,to:engine.mainMixerNode,format:format)
        pitch.rate = Float(UserDefaults.standard.object(forKey:"rate") as? Double ?? 0.5)*2
        player.volume = Float(UserDefaults.standard.object(forKey:"volume") as? Double ?? 1)
        try engine.start()
        player.play()
        var scheduled = 0
        var carry = Data()
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let data = Data(base64Encoded:line) else { throw URLError(.cannotDecodeContentData) }
            carry.append(data)
            let count = carry.count/2
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count)),
                  let samples = buffer.floatChannelData?[0] else { continue }
            let raw = [UInt8](carry)
            for i in 0..<count {
                samples[i] = Float(Int16(bitPattern:UInt16(raw[i*2]) | UInt16(raw[i*2+1]) << 8))/32768
            }
            carry = Data(raw.dropFirst(count*2))
            buffer.frameLength = AVAudioFrameCount(count)
            player.scheduleBuffer(buffer, completionHandler:nil)
            scheduled += count
        }
        guard scheduled > 0 else { throw URLError(.zeroByteResource) }
        while player.isPlaying {
            try Task.checkCancellation()
            if let render = player.lastRenderTime, let time = player.playerTime(forNodeTime:render), time.sampleTime >= scheduled { break }
            try await Task.sleep(nanoseconds:20_000_000)
        }
        stop()
    }
}

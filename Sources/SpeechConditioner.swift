import AVFoundation
import Accelerate

/// Detect a pause after sustained activity, never a word or an intent.
/// Short gaps between syllables and isolated handling noises do not count.
struct SpeechPause {
    private var activity = 0.0
    private var quiet = 0.0
    private(set) var stillQuiet = false

    mutating func update(active: Bool, duration: Double) -> Bool {
        if active {
            stillQuiet = false
            activity += duration
            quiet = 0
            return false
        }
        quiet += duration
        guard quiet >= 0.52 else { return false }
        let ended = activity >= 0.12
        activity = 0
        if ended { stillQuiet = true }
        return ended
    }
}

/// One instance per input tap. Keep continuous samples (including the first
/// consonant); reduce handling rumble and steady low-level noise, never mute.
final class SpeechConditioner {
    private let pole: Float
    private var previous: [(input: Float, output: Float)]
    private var noise: Float = 0.001
    private var gain: Float = 1
    private var hangover: Double = 0
    private(set) var voiceActivity = false

    init(format: AVAudioFormat) {
        pole = Float(exp(-2 * Double.pi * 80 / max(1, format.sampleRate)))
        previous = Array(repeating: (0, 0), count: Int(format.channelCount))
    }

    func process(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        voiceActivity = false
        let count = Int(input.frameLength)
        guard count > 0, !input.format.isInterleaved, Int(input.format.channelCount) == previous.count,
              let source = input.floatChannelData,
              let output = AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: input.frameLength),
              let data = output.floatChannelData else { return input }
        output.frameLength = input.frameLength
        var level: Float = 0
        for channel in previous.indices {
            var state = previous[channel]
            for i in 0..<count {
                let x = source[channel][i]
                let y = pole * (state.output + x - state.input)
                data[channel][i] = y
                state = (x, y)
            }
            previous[channel] = state
            var rms: Float = 0
            vDSP_rmsqv(data[channel], 1, &rms, vDSP_Length(count))
            level = max(level, rms)
        }

        // Track quieter intervals quickly. A voice must not raise the floor
        // during a sentence. Clamp attenuation so quiet voices still reach ASR.
        let duration = Double(count) / input.format.sampleRate
        let tau = level < noise ? 0.18 : 2.5
        noise += (min(level, 0.012) - noise) * Float(1 - exp(-duration / tau))
        let ratio = level / max(0.0001, noise)
        voiceActivity = ratio > 2.2 && level > 0.0006
        hangover = ratio > 2.2 ? 0.22 : max(0, hangover - duration)
        let target: Float = hangover > 0 ? 1 : min(1, max(0.32, 0.32 + (ratio - 1) * 0.7))
        let finalGain = target > gain ? target : gain + (target - gain) * Float(1 - exp(-duration / 0.12))
        let fade = max(1, min(count, Int(input.format.sampleRate * 0.004)))
        for channel in previous.indices {
            for i in 0..<fade {
                data[channel][i] *= gain + (finalGain - gain) * Float(i + 1) / Float(fade)
            }
            if fade < count {
                var scale = finalGain
                let tail = data[channel] + fade
                vDSP_vsmul(tail, 1, &scale, tail, 1, vDSP_Length(count - fade))
            }
        }
        gain = finalGain
        return output
    }
}

import AVFoundation
import Accelerate

/// Compare the two syllables of a short, isolated call with local reference
/// pronunciations. No speaker identity, accent label or audio is persisted.
enum EnglishWake {
    typealias Frame = SIMD16<Float>
    typealias Pattern = [Frame]

    /// Only inspect a complete, isolated call. Do not slide a search window
    /// over conversations, or retry a rejected word during trailing silence.
    struct Endpoint {
        private var voiced = 0.0
        private var quiet = 0.0
        private var span = 0.0

        mutating func update(active: Bool, duration: Double) -> Double? {
            if active {
                voiced += duration
                quiet = 0
            } else if voiced == 0 { return nil }
            else { quiet += duration }
            span += duration
            guard quiet >= 0.16 else { return nil }
            defer { self = Endpoint() }
            guard voiced >= 0.115, (0.18...0.90).contains(span - quiet) else { return nil }
            return min(1.15, span + 0.065)
        }
    }

    struct Match {
        let target: Float
        let other: Float
        var accepted: Bool { target < 0.20 && target < other * 0.90 }
    }

    static let references: [(Bool, Pattern)] = {
        guard let url = Bundle.main.url(forResource: "EnglishWake", withExtension: "bin"),
              let data = try? Data(contentsOf: url) else { return [] }
        return decode(data)
    }()

    // A short sequence of normalized spectral shapes, quantized to one byte
    // per band. The first byte of each pattern encodes its class and length.
    static func decode(_ data: Data) -> [(Bool, Pattern)] {
        var result: [(Bool, Pattern)] = []
        var index = 0
        while index < data.count {
            let header = data[index]
            index += 1
            let count = Int(header & 127)
            guard (8...64).contains(count), index + count*16 <= data.count else { return [] }
            var pattern = Pattern()
            for _ in 0..<count {
                var frame = Frame.zero
                for band in 0..<16 {
                    frame[band] = Float(Int8(bitPattern: data[index])) / 127
                    index += 1
                }
                pattern.append(frame)
            }
            result.append((header & 128 != 0, pattern))
        }
        return result
    }

    static func match(_ buffers: [AVAudioPCMBuffer], against library: [(Bool, Pattern)] = references) -> Match? {
        guard !library.isEmpty, let query = features(buffers) else { return nil }
        var target = Float.infinity, other = Float.infinity
        for (positive, reference) in library {
            let cost = distance(query, reference)
            if positive { target = min(target, cost) } else { other = min(other, cost) }
        }
        guard target.isFinite, other.isFinite else { return nil }
        return Match(target: target, other: other)
    }

    // Constrained dynamic time warping allows ordinary changes in speaking
    // speed without treating an arbitrary substring as a complete call.
    private static func distance(_ a: Pattern, _ b: Pattern) -> Float {
        guard min(a.count, b.count) * 2 >= max(a.count, b.count) else { return .infinity }
        var previous = [Float](repeating: .infinity, count: b.count + 1)
        var row = previous
        previous[0] = 0
        for i in 1...a.count {
            let center = i * b.count / a.count
            let low = max(1, center - 5), high = min(b.count, center + 5)
            row[low-1] = .infinity
            for j in low...high {
                let delta = a[i-1] - b[j-1]
                let cost = (delta * delta).sum()
                row[j] = cost + min(previous[j-1], min(previous[j], row[j-1]) + 0.035)
            }
            if high < b.count { row[high+1] = .infinity }
            swap(&row, &previous)
        }
        return previous[b.count] / Float(max(a.count, b.count))
    }

    static func features(_ buffers: [AVAudioPCMBuffer]) -> Pattern? {
        guard let rate = buffers.first?.format.sampleRate, rate >= 8000 else { return nil }
        var source = [Float]()
        for block in buffers {
            guard block.format.sampleRate == rate, !block.format.isInterleaved,
                  let channel = block.floatChannelData?[0] else { return nil }
            source.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(block.frameLength)))
        }
        let step = rate / 16000
        let count = Int(Double(source.count) / step)
        guard (3200...32000).contains(count) else { return nil }
        var audio = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let lo = Int(Double(i)*step)
            let hi = min(source.count, max(lo+1, Int(Double(i+1)*step)))
            var sum: Float = 0
            for k in lo..<hi { sum += source[k] }
            audio[i] = sum / Float(hi-lo)
        }
        let hop = 240, width = 400
        let starts = stride(from: 0, through: count-width, by: hop)
        var levels = [Float]()
        for start in starts {
            var rms: Float = 0
            audio.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + start, 1, &rms, vDSP_Length(width)) }
            levels.append(rms)
        }
        guard let peak = levels.max(), peak.isFinite, peak > 0.001,
              let first = levels.firstIndex(where: { $0 > peak * 0.065 }),
              let last = levels.lastIndex(where: { $0 > peak * 0.065 }),
              (11...55).contains(last-first),
              let fft = vDSP_DFT_zop_CreateSetup(nil, 512, .FORWARD) else { return nil }
        defer { vDSP_DFT_DestroySetup(fft) }
        var window = [Float](repeating: 0, count: width)
        vDSP_hann_window(&window, vDSP_Length(width), Int32(vDSP_HANN_NORM))
        let edges = [3, 7, 11, 15, 20, 26, 33, 41, 51, 63, 77, 94, 114, 138, 167, 206]
        var input = [Float](repeating: 0, count: 512)
        let zero = input
        var real = input, imag = input
        var pattern = Pattern()
        for t in max(0,first-1)...last {
            let offset = t * hop
            for i in 0..<width {
                let k = offset+i
                input[i] = (audio[k] - 0.96 * audio[max(0,k-1)]) * window[i]
            }
            vDSP_DFT_Execute(fft, input, zero, &real, &imag)
            var frame = Frame.zero
            for band in 0..<15 {
                var power: Float = 0
                for k in edges[band]..<edges[band+1] { power += real[k]*real[k] + imag[k]*imag[k] }
                frame[band] = log(max(0.00001, power / (peak*peak*Float(edges[band+1]-edges[band]))))
            }
            let mean = frame.sum() / 15
            frame -= Frame(repeating: mean)
            frame[15] = 0
            frame /= max(4, sqrt((frame * frame).sum()))
            frame[15] = max(-1, 0.35 * log(max(0.01, levels[t]/peak)))
            pattern.append(frame)
        }
        return pattern
    }
}

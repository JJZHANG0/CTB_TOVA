import ARKit
import SwiftUI

/// A view of the existing rear-camera session. Only the depth and confidence
/// buffers of one frame may be in flight; never hold an ARFrame while rendering.
final class DepthMap: ObservableObject {
    struct Snapshot {
        let image: CGImage
        let meters: Float?
        let timestamp: TimeInterval

        func displayImage(correction: CameraPreviewCorrection) -> Image {
            let orientation: Image.Orientation
            switch correction {
            case .automatic: orientation = .up
            case .rotate180: orientation = .down
            case .flipVertical: orientation = .downMirrored
            }
            return Image(decorative: image, scale: 1, orientation: orientation)
        }
    }

    static let minimum: Float = 0.2
    static let maximum: Float = 5
    static let lifetime: TimeInterval = 0.8

    // Use the same equally spaced stops for the on-screen key and the pixels.
    private static let stops: [(Int, Int, Int)] = [
        (255, 111, 94), (255, 198, 91), (53, 218, 199), (62, 132, 234), (61, 53, 140)
    ]
    static let colors = stops.map { r, g, b in
        Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }

    @Published private(set) var snapshot: Snapshot?
    private let queue = DispatchQueue(label: "tova.depth.render", qos: .userInitiated)
    private var enabled = false
    private var rendering = false
    private var revision: UInt = 0
    private var orientation: CGImagePropertyOrientation?
    private var lastFrame = -Double.infinity
    private var expiry: DispatchWorkItem?

    // Perception's ARSessionDelegate and all view updates run on the main queue.
    func setEnabled(_ value: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard enabled != value else { return }
        enabled = value
        clear()
    }

    func clear() {
        dispatchPrecondition(condition: .onQueue(.main))
        revision &+= 1
        expiry?.cancel()
        expiry = nil
        orientation = nil
        lastFrame = -.infinity
        if snapshot != nil { snapshot = nil }
    }

    func present(_ data: ARDepthData?, orientation: CGImagePropertyOrientation, timestamp: TimeInterval) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard enabled, let data, let confidence = data.confidenceMap else { return }
        present(depth: data.depthMap, confidence: confidence, orientation: orientation, timestamp: timestamp)
    }

    func present(depth: CVPixelBuffer, confidence: CVPixelBuffer, orientation direction: CGImagePropertyOrientation,
                 timestamp: TimeInterval) {
        dispatchPrecondition(condition: .onQueue(.main))
        let age = ProcessInfo.processInfo.systemUptime - timestamp
        guard enabled, (-0.05..<Self.lifetime).contains(age), timestamp > lastFrame else { return }
        if direction != orientation { clear(); orientation = direction }
        guard !rendering, timestamp - lastFrame >= 1.0 / 12 else { return }
        let token = revision
        lastFrame = timestamp
        rendering = true
        queue.async { [weak self] in
            let result = Self.render(depth, confidence: confidence, orientation: direction, timestamp: timestamp)
            DispatchQueue.main.async {
                guard let self else { return }
                self.rendering = false
                guard self.enabled, token == self.revision else { return }
                let remaining = timestamp + Self.lifetime - ProcessInfo.processInfo.systemUptime
                self.expiry?.cancel()
                guard let result, remaining > 0 else {
                    if self.snapshot != nil { self.snapshot = nil }
                    return
                }
                // A stalled sensor may deliver no further callbacks at all.
                let expiry = DispatchWorkItem { [weak self] in
                    guard let self, self.revision == token, self.snapshot?.timestamp == timestamp else { return }
                    self.snapshot = nil
                }
                self.expiry = expiry
                DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: expiry)
                self.snapshot = result
            }
        }
    }

    private static let palette: [UInt32] = (0...480).map { index in
        let position = Double(index) * Double(stops.count - 1) / 480
        let left = min(Int(position), stops.count - 2)
        let t = position - Double(left)
        let (r, g, b) = stops[left], (r2, g2, b2) = stops[left + 1]
        func blend(_ from: Int, _ to: Int) -> UInt32 {
            UInt32((Double(from) + t * Double(to - from)).rounded())
        }
        let rgba = (blend(r, r2) << 24) | (blend(g, g2) << 16) | (blend(b, b2) << 8) | 255
        return rgba.bigEndian
    }

    static func render(_ depth: CVPixelBuffer, confidence: CVPixelBuffer,
                       orientation: CGImagePropertyOrientation, timestamp: TimeInterval) -> Snapshot? {
        let width = CVPixelBufferGetWidth(depth), height = CVPixelBufferGetHeight(depth)
        guard width > 0, height > 0,
              CVPixelBufferGetWidth(confidence) == width, CVPixelBufferGetHeight(confidence) == height,
              CVPixelBufferGetPixelFormatType(depth) == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferGetPixelFormatType(confidence) == kCVPixelFormatType_OneComponent8 else { return nil }

        // Map sensor rows directly into the oriented RGBA raster, without a second image rotation.
        let outputWidth: Int, start: Int, rowStep: Int, pixelStep: Int
        switch orientation {
        case .up:    (outputWidth, start, rowStep, pixelStep) = (width, 0, width, 1)
        case .down:  (outputWidth, start, rowStep, pixelStep) = (width, width * height - 1, -width, -1)
        case .right: (outputWidth, start, rowStep, pixelStep) = (height, height - 1, -1, height)
        case .left:  (outputWidth, start, rowStep, pixelStep) = (height, (width - 1) * height, 1, -height)
        default: return nil
        }

        let median = DepthEstimate.sample(depth, confidence: confidence, at: CGPoint(x: 0.5, y: 0.5), radius: 0.03)
        guard CVPixelBufferLockBaseAddress(depth, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(depth, .readOnly) }
        guard CVPixelBufferLockBaseAddress(confidence, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) }
        guard let ranges = CVPixelBufferGetBaseAddress(depth),
              let scores = CVPixelBufferGetBaseAddress(confidence) else { return nil }
        let depthStride = CVPixelBufferGetBytesPerRow(depth)
        let confidenceStride = CVPixelBufferGetBytesPerRow(confidence)
        let threshold = UInt8(ARConfidenceLevel.medium.rawValue)
        let highest = UInt8(ARConfidenceLevel.high.rawValue)
        let black = UInt32(0x000000FF).bigEndian
        let lookup = palette
        let scale = Float(lookup.count - 1) / (maximum - minimum)
        var bytes = Data(count: width * height * 4)
        var anyValid = false
        var center: Float?
        bytes.withUnsafeMutableBytes { raw in
            let pixels = raw.bindMemory(to: UInt32.self)
            for y in 0..<height {
                let meters = ranges.advanced(by: y * depthStride).assumingMemoryBound(to: Float.self)
                let levels = scores.advanced(by: y * confidenceStride).assumingMemoryBound(to: UInt8.self)
                var output = start + y * rowStep
                for x in 0..<width {
                    let d = meters[x]
                    if levels[x] >= threshold, levels[x] <= highest, d >= minimum, d <= maximum {
                        pixels[output] = lookup[Int(((d - minimum) * scale).rounded())]
                        anyValid = true
                        // Do not report a background median when the crosshair is on an edge or a hole.
                        if x == width / 2, y == height / 2, let median, abs(median - d) <= max(0.12, median * 0.15) {
                            center = median
                        }
                    } else {
                        pixels[output] = black
                    }
                    output += pixelStep
                }
            }
        }
        guard anyValid, let provider = CGDataProvider(data: bytes as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: outputWidth, height: width * height / outputWidth,
                                  bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: outputWidth * 4,
                                  space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return Snapshot(image: image, meters: center, timestamp: timestamp)
    }
}

import ARKit
import AVFoundation

/// Current-frame evidence only. The distance is from the rear camera, in metres.
enum CloseObstacle {
    static let limit: Float = 0.20

    static func detected(in frame: ARFrame, depth: ARDepthData?) -> Bool {
        let camera = frame.camera
        if let depth, let confidence = depth.confidenceMap {
            return nearSurface(depth.depthMap, confidence: confidence,
                               intrinsics: camera.intrinsics, image: camera.imageResolution)
        }
        guard case .normal = camera.trackingState, let cloud = frame.rawFeaturePoints else { return false }
        return nearFeatures(cloud.points, worldToCamera: camera.transform.inverse,
                            intrinsics: camera.intrinsics, image: camera.imageResolution)
    }

    // Scene depth is axial. Check a small contiguous patch and correct for
    // off-axis pixels so an object at the edge isn't treated as closer.
    static func nearSurface(_ depth: CVPixelBuffer, confidence: CVPixelBuffer,
                            intrinsics: simd_float3x3, image: CGSize) -> Bool {
        let width = CVPixelBufferGetWidth(depth), height = CVPixelBufferGetHeight(depth)
        guard width >= 3, height >= 3,
              CVPixelBufferGetPixelFormatType(depth) == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferGetPixelFormatType(confidence) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferGetWidth(confidence) == width, CVPixelBufferGetHeight(confidence) == height,
              CVPixelBufferLockBaseAddress(depth, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(depth, .readOnly) }
        guard CVPixelBufferLockBaseAddress(confidence, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) }
        guard let data = CVPixelBufferGetBaseAddress(depth)?.assumingMemoryBound(to: Float.self),
              let scores = CVPixelBufferGetBaseAddress(confidence)?.assumingMemoryBound(to: UInt8.self) else { return false }
        let strideZ = CVPixelBufferGetBytesPerRow(depth) / MemoryLayout<Float>.stride
        let strideC = CVPixelBufferGetBytesPerRow(confidence)
        let sx = Float(image.width) / Float(width), sy = Float(image.height) / Float(height)
        let minimum = UInt8(ARConfidenceLevel.medium.rawValue)
        for y in stride(from: 1, to: height - 1, by: 3) {
            for x in stride(from: 1, to: width - 1, by: 3) {
                let center = data[y * strideZ + x]
                guard center > 0, center < limit, scores[y * strideC + x] >= minimum else { continue }
                var hits = 0
                for row in (y-1)...(y+1) {
                    let dy = ((Float(row) + 0.5) * sy - intrinsics[2].y) / intrinsics[1].y
                    for column in (x-1)...(x+1) {
                        let z = data[row * strideZ + column]
                        guard scores[row * strideC + column] >= minimum, z > 0, z < limit,
                              abs(z - center) < 0.025 else { continue }
                        let dx = ((Float(column) + 0.5) * sx - intrinsics[2].x) / intrinsics[0].x
                        if z * z * (1 + dx * dx + dy * dy) < limit * limit {
                            hits += 1
                            if hits >= 5 { return true }
                        }
                    }
                }
            }
        }
        return false
    }

    // Feature points are sparse estimates. Require a cluster inside the current
    // rear field of view, excluding points behind or beside the camera.
    static func nearFeatures(_ points: [SIMD3<Float>], worldToCamera: simd_float4x4,
                             intrinsics: simd_float3x3, image: CGSize) -> Bool {
        var bins = SIMD32<UInt8>(repeating: 0)
        for point in points {
            let p = worldToCamera * SIMD4<Float>(point, 1)
            let z = -p.z
            guard z > 0, z < limit, p.x * p.x + p.y * p.y + z * z < limit * limit else { continue }
            let u = (intrinsics[0].x * p.x / z + intrinsics[2].x) / Float(image.width)
            let v = (intrinsics[2].y - intrinsics[1].y * p.y / z) / Float(image.height)
            guard u >= 0, u < 1, v >= 0, v < 1 else { continue }
            let bin = Int(v * 5) * 5 + Int(u * 5)
            bins[bin] += 1
            if bins[bin] >= 3 { return true }
        }
        return false
    }
}

/// No repeating timer. Only fresh, consecutive observations can trigger another sound.
struct CloseWarning {
    private var lastHit = -Double.infinity
    private var lastTone = -Double.infinity
    private(set) var active = false

    mutating func update(near: Bool, time: TimeInterval) -> Bool {
        let elapsed = time - lastHit
        active = near && elapsed > 0 && elapsed <= 0.25
        lastHit = near ? time : -.infinity
        guard active, time - lastTone >= 1.2 else { return false }
        lastTone = time
        return true
    }
}

final class CloseWarningSound {
    private var player: AVAudioPlayer?

    func play() {
        let volume = PromptCatalog.volume
        guard volume > 0, let url = Bundle.main.url(forResource: "CloseWarning", withExtension: "wav") else { return }
        do {
            try PromptCatalog.preparePlayback()
            if player == nil { player = try AVAudioPlayer(contentsOf: url) }
            player?.volume = min(1, volume * 1.12)
            player?.currentTime = 0
            if player?.play() != true { player = nil }
        } catch { player = nil }
    }

    func stop() {
        player?.stop()
        player = nil
    }
}

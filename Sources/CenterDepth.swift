import ARKit

extension ARDepthData {
    func centralDistance(x centerX: CGFloat = 0.5, y centerY: CGFloat = 0.5, radius: CGFloat = 0.03) -> Float? {
        let depth = depthMap
        guard let confidence = confidenceMap,
              CVPixelBufferGetWidth(confidence) == CVPixelBufferGetWidth(depth),
              CVPixelBufferGetHeight(confidence) == CVPixelBufferGetHeight(depth),
              CVPixelBufferLockBaseAddress(depth, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(depth, .readOnly) }
        guard CVPixelBufferLockBaseAddress(confidence, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) }
        guard let distances = CVPixelBufferGetBaseAddress(depth),
              let scores = CVPixelBufferGetBaseAddress(confidence) else { return nil }
        var samples = [Float]()
        for dy in [-radius, 0, radius] {
            let y = min(CVPixelBufferGetHeight(depth)-1, max(0, Int(CGFloat(CVPixelBufferGetHeight(depth)) * (centerY+dy))))
            let scoreRow = scores.advanced(by: y * CVPixelBufferGetBytesPerRow(confidence)).assumingMemoryBound(to: UInt8.self)
            let depthRow = distances.advanced(by: y * CVPixelBufferGetBytesPerRow(depth)).assumingMemoryBound(to: Float.self)
            for dx in [-radius, 0, radius] {
                let x = min(CVPixelBufferGetWidth(depth)-1, max(0, Int(CGFloat(CVPixelBufferGetWidth(depth)) * (centerX+dx))))
                if scoreRow[x] >= ARConfidenceLevel.medium.rawValue { samples.append(depthRow[x]) }
            }
        }
        return DepthEstimate.meters(samples)
    }
}

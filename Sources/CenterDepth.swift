import ARKit

extension ARDepthData {
    func centralDistance(x centerX: CGFloat = 0.5, y centerY: CGFloat = 0.5, radius: CGFloat = 0.03) -> Float? {
        guard let confidence = confidenceMap else { return nil }
        return DepthEstimate.sample(depthMap, confidence: confidence, at: CGPoint(x: centerX, y: centerY), radius: radius)
    }
}

extension DepthEstimate {
    static func sample(_ depth: CVPixelBuffer, confidence: CVPixelBuffer, at point: CGPoint, radius: CGFloat) -> Float? {
        guard CVPixelBufferGetWidth(confidence) == CVPixelBufferGetWidth(depth),
              CVPixelBufferGetHeight(confidence) == CVPixelBufferGetHeight(depth),
              CVPixelBufferLockBaseAddress(depth, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(depth, .readOnly) }
        guard CVPixelBufferLockBaseAddress(confidence, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) }
        guard let distances = CVPixelBufferGetBaseAddress(depth),
              let scores = CVPixelBufferGetBaseAddress(confidence) else { return nil }
        var samples = [Float]()
        for dy in [-radius, 0, radius] {
            let y = min(CVPixelBufferGetHeight(depth)-1, max(0, Int(CGFloat(CVPixelBufferGetHeight(depth)) * (point.y+dy))))
            let scoreRow = scores.advanced(by: y * CVPixelBufferGetBytesPerRow(confidence)).assumingMemoryBound(to: UInt8.self)
            let depthRow = distances.advanced(by: y * CVPixelBufferGetBytesPerRow(depth)).assumingMemoryBound(to: Float.self)
            for dx in [-radius, 0, radius] {
                let x = min(CVPixelBufferGetWidth(depth)-1, max(0, Int(CGFloat(CVPixelBufferGetWidth(depth)) * (point.x+dx))))
                if scoreRow[x] >= ARConfidenceLevel.medium.rawValue { samples.append(depthRow[x]) }
            }
        }
        return DepthEstimate.meters(samples)
    }
}

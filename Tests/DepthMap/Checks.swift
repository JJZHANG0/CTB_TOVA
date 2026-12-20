import ARKit

private struct Frame {
    let depth: CVPixelBuffer
    let confidence: CVPixelBuffer

    // Odd dimensions exercise padding and both horizontal and vertical strides.
    init(width: Int = 101, height: Int = 67, pixel: (Int, Int) -> (Float, UInt8)) {
        func make(_ format: OSType) -> CVPixelBuffer {
            var result: CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil, width, height, format, nil, &result) == kCVReturnSuccess)
            return result!
        }
        depth = make(kCVPixelFormatType_DepthFloat32)
        confidence = make(kCVPixelFormatType_OneComponent8)
        CVPixelBufferLockBaseAddress(depth, [])
        CVPixelBufferLockBaseAddress(confidence, [])
        defer {
            CVPixelBufferUnlockBaseAddress(confidence, [])
            CVPixelBufferUnlockBaseAddress(depth, [])
        }
        for y in 0..<height {
            let d = CVPixelBufferGetBaseAddress(depth)!.advanced(by: y * CVPixelBufferGetBytesPerRow(depth))
            let c = CVPixelBufferGetBaseAddress(confidence)!.advanced(by: y * CVPixelBufferGetBytesPerRow(confidence))
            for x in 0..<width {
                let pair = pixel(x, y)
                d.assumingMemoryBound(to: Float.self)[x] = pair.0
                c.assumingMemoryBound(to: UInt8.self)[x] = pair.1
            }
        }
    }

    func snapshot(_ orientation: CGImagePropertyOrientation = .up) -> DepthMap.Snapshot? {
        DepthMap.render(depth, confidence: confidence, orientation: orientation, timestamp: 42)
    }
}

@main enum DepthMapChecks {
    private static func color(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        let data = image.dataProvider!.data!
        let start = y * image.bytesPerRow + 4 * x
        return Array(UnsafeBufferPointer(start: CFDataGetBytePtr(data)! + start, count: 4))
    }

    @MainActor static func main() async {
        let frame = Frame { x, y in
            if y == 0, x == 0 { return (0.2, 2) }
            if y == 0, x == 100 { return (5, 1) }
            if y == 0, x == 1 { return (.nan, 2) }
            if y == 0, x == 2 { return (2, 0) }
            return (2.6, 2)
        }
        let up = frame.snapshot()!
        precondition(up.timestamp == 42 && up.meters == 2.6)
        precondition(up.image.width == 101 && up.image.height == 67)
        let near: [UInt8] = [255, 111, 94, 255]
        precondition(color(up.image, x: 0, y: 0) == near)
        precondition(color(up.image, x: 1, y: 0) == [0, 0, 0, 255])
        precondition(color(up.image, x: 2, y: 0) == [0, 0, 0, 255])
        precondition(color(up.image, x: 100, y: 0) == [61, 53, 140, 255])
        precondition(color(up.image, x: 50, y: 33) == [53, 218, 199, 255])
        let right = frame.snapshot(.right)!.image
        precondition(right.width == 67 && right.height == 101)
        precondition(color(right, x: 66, y: 0) == near)
        precondition(color(frame.snapshot(.left)!.image, x: 0, y: 100) == near)
        precondition(color(frame.snapshot(.down)!.image, x: 100, y: 66) == near)
        precondition(frame.snapshot(.upMirrored) == nil)
        let blank = Frame { _, _ in (1.8, 0) }
        precondition(blank.snapshot() == nil)
        let invalid = Frame { x, _ in (x % 2 == 0 ? 5.1 : .infinity, 2) }
        precondition(invalid.snapshot() == nil)
        let edge = Frame { x, y in (x == 50 && y == 33 ? 0.5 : 2.6, 2) }
        precondition(edge.snapshot()!.meters == nil)
        let hole = Frame { x, y in (1.5, x == 50 && y == 33 ? 0 : 1) }
        precondition(hole.snapshot()!.meters == nil)
        precondition(DepthMap.render(frame.depth, confidence: frame.depth, orientation: .up, timestamp: 0) == nil)

        let feed = DepthMap()
        func send(_ offset: TimeInterval = 0) {
            feed.present(depth: frame.depth, confidence: frame.confidence, orientation: .up,
                         timestamp: ProcessInfo.processInfo.systemUptime + offset)
        }
        send()
        try? await Task.sleep(for: .milliseconds(80))
        precondition(feed.snapshot == nil)
        feed.setEnabled(true)
        send(-2)
        try? await Task.sleep(for: .milliseconds(80))
        precondition(feed.snapshot == nil)
        send()
        feed.clear()
        try? await Task.sleep(for: .milliseconds(80))
        precondition(feed.snapshot == nil)
        send()
        for _ in 0..<40 where feed.snapshot == nil { try? await Task.sleep(for: .milliseconds(10)) }
        precondition(feed.snapshot?.meters == 2.6)
        feed.setEnabled(false)
        precondition(feed.snapshot == nil)
        feed.setEnabled(true)
        send()
        for _ in 0..<40 where feed.snapshot == nil { try? await Task.sleep(for: .milliseconds(10)) }
        precondition(feed.snapshot != nil)
        try? await Task.sleep(for: .seconds(DepthMap.lifetime + 0.1))
        precondition(feed.snapshot == nil)
        print("Depth map checks passed: palette, invalid samples, center agreement, rotation, cancellation and expiry.")
    }
}

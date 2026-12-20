import ARKit
import AVFoundation
import CoreImage
import UIKit

@MainActor enum OrientationChecks {
    static var size: CGSize {
        switch DevelopmentPairing.fixtureOrientation {
        case .right, .left: return CGSize(width: 420, height: 800)
        default: return CGSize(width: 800, height: 420)
        }
    }
    private static let renderer = CIContext()

    static func image() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.red.setFill()
            context.fill(CGRect(x: 6, y: 5, width: 40, height: 30))
            UIColor.blue.setFill()
            context.fill(CGRect(x: size.width - 46, y: size.height - 35, width: 40, height: 30))
            let pointSize: CGFloat = size.width < size.height ? 180 : 280
            ("☕️" as NSString).draw(at: CGPoint(x: 12, y: 50), withAttributes: [.font: UIFont.systemFont(ofSize: pointSize)])
        }
    }

    static func checkJPEG(_ jpeg: Data) {
        let image = CIImage(data: jpeg, options: [.applyOrientationProperty: true])!
        precondition(image.extent.size == size)
        func color(_ x: CGFloat, _ yFromTop: CGFloat) -> [UInt8] {
            var pixel = [UInt8](repeating: 0, count: 4)
            renderer.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: size.height-yFromTop-1, width: 1, height: 1),
                            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return pixel
        }
        let upperLeft = color(20, 20), lowerRight = color(size.width - 20, size.height - 20)
        precondition(upperLeft[0] > 190 && upperLeft[2] < 60 && lowerRight[2] > 190 && lowerRight[0] < 60,
                     "Uploaded image lost the upper-left red or lower-right blue marker")
    }

    static func checkPreview(_ buffer: CVPixelBuffer, _ orientation: CGImagePropertyOrientation) {
        // Extra width exercises aspect-fit letterboxing on the visible UIKit surface.
        let canvas = CGSize(width: size.width + 200, height: size.height)
        let surface = CameraSurface(frame: CGRect(origin: .zero, size: canvas))
        let displayImage = CameraSurface.thumbnail(buffer, orientation: orientation, fitting: size, renderer: renderer)!
        precondition(displayImage.width == Int(size.width) && displayImage.height == Int(size.height))
        surface.show(displayImage)
        let sample = snapshot(surface)
        let left = color(sample, x: 120, y: 20)
        let right = color(sample, x: Int(size.width) + 80, y: Int(size.height) - 20)
        precondition(left[0] > 190 && left[2] < 60 && right[2] > 190 && right[0] < 60)
        precondition(color(sample, x: 60, y: 20)[0] < 20)

        // Raw luma is written in native sensor order independently of Core Image.
        // Test with a new orientation on the same surface, including user corrections.
        let raw = sensorFrame()
        let arrangements: [(CGImagePropertyOrientation, [Int])] = [
            (.up, [0, 1, 2, 3]), (.right, [1, 3, 0, 2]), (.down, [3, 2, 1, 0]), (.left, [2, 0, 3, 1])
        ]
        for (rotation, expected) in arrangements {
            let portrait = rotation == .right || rotation == .left
            let width = portrait ? 120 : 240, height = portrait ? 240 : 120
            surface.bounds.size = CGSize(width: width, height: height)
            let preview = CameraSurface.thumbnail(raw, orientation: rotation, fitting: surface.bounds.size, renderer: renderer)!
            precondition(preview.width == width && preview.height == height)
            surface.show(preview)
            for (correction, indices) in [(CameraPreviewCorrection.automatic, expected),
                                          (.rotate180, expected.map { 3 - $0 }), (.flipVertical, expected.map { $0 ^ 2 })] {
                surface.correction = correction
                let screen = snapshot(surface)
                let values = (0..<4).map { index in
                    color(screen, x: width / 4 + (index % 2) * (width / 2), y: height / 4 + (index / 2) * (height / 2))[0]
                }
                let ranked = values.indices.sorted { values[$0] > values[$1] }
                precondition(ranked == indices && Int(values[ranked[0]]) - Int(values[ranked[3]]) > 150,
                             "UIKit preview quadrants: \(rotation), \(correction), \(values)")
            }
        }
    }

    private static func sensorFrame() -> CVPixelBuffer {
        let width = 240, height = 120
        var result: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        precondition(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                         attributes, &result) == kCVReturnSuccess)
        let buffer = result!
        CVPixelBufferLockBaseAddress(buffer, [])
        let luminance: [UInt8] = [232, 160, 92, 24]
        for y in 0..<height {
            let row = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.advanced(by: y * CVPixelBufferGetBytesPerRowOfPlane(buffer, 0))
                .assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let quadrant = (y >= height/2 ? 2 : 0) + (x >= width/2 ? 1 : 0)
                row[x] = luminance[quadrant]
            }
        }
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * height/2)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private static func snapshot(_ surface: CameraSurface) -> CIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let result = UIGraphicsImageRenderer(size: surface.bounds.size, format: format).image { context in
            surface.layer.render(in: context.cgContext)
        }
        return CIImage(cgImage: result.cgImage!)
    }

    private static func color(_ image: CIImage, x: Int, y: Int) -> [UInt8] {
        var rgba = [UInt8](repeating: 0, count: 4)
        renderer.render(image, toBitmap: &rgba, rowBytes: 4,
                        bounds: CGRect(x: CGFloat(x), y: image.extent.height-CGFloat(y)-1, width: 1, height: 1),
                        format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return rgba
    }

    static func checkDepth() {
        func buffer(_ type: OSType) -> CVPixelBuffer {
            var result: CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil, 40, 40, type, nil, &result) == kCVReturnSuccess)
            return result!
        }
        let depth = buffer(kCVPixelFormatType_DepthFloat32), confidence = buffer(kCVPixelFormatType_OneComponent8)
        CVPixelBufferLockBaseAddress(depth, [])
        CVPixelBufferLockBaseAddress(confidence, [])
        for y in 0..<40 {
            let row = CVPixelBufferGetBaseAddress(depth)!.advanced(by: y * CVPixelBufferGetBytesPerRow(depth)).assumingMemoryBound(to: Float.self)
            let scores = CVPixelBufferGetBaseAddress(confidence)!.advanced(by: y * CVPixelBufferGetBytesPerRow(confidence)).assumingMemoryBound(to: UInt8.self)
            for x in 0..<40 {
                row[x] = Float(1 + x / 20 + 2 * (y / 20))
                scores[x] = UInt8(ARConfidenceLevel.high.rawValue)
            }
        }
        CVPixelBufferUnlockBaseAddress(depth, [])
        CVPixelBufferUnlockBaseAddress(confidence, [])
        let upperLeftVision = CGPoint(x: 0.2, y: 0.75)
        let directions: [(UIInterfaceOrientation, CGImagePropertyOrientation, Float)] = [
            (.landscapeRight, .up, 1), (.landscapeLeft, .down, 4), (.portrait, .right, 3), (.portraitUpsideDown, .left, 2)]
        for (interface, rotation, meters) in directions {
            precondition(RearCameraProjection.orientation(interface: interface, cameraUp: nil, previous: nil) == rotation)
            let point = RearCameraProjection.depthPoint(for: upperLeftVision, orientation: rotation)!
            precondition(DepthEstimate.sample(depth, confidence: confidence, at: point, radius: 0.025) == meters)
        }
        CVPixelBufferLockBaseAddress(confidence, [])
        memset(CVPixelBufferGetBaseAddress(confidence)!, 0, CVPixelBufferGetBytesPerRow(confidence) * 40)
        CVPixelBufferUnlockBaseAddress(confidence, [])
        precondition(DepthEstimate.sample(depth, confidence: confidence, at: upperLeftVision, radius: 0.025) == nil)
        checkCloseWarning(depth, confidence)
        precondition(RearCameraProjection.orientation(interface: .landscapeRight, cameraUp: SIMD2(0,-1), previous: nil) == .down)
        precondition(RearCameraProjection.orientation(interface: .unknown, cameraUp: SIMD2(0,0.1), previous: .down) == .down)
        // During AR relocalization the physical camera still supplies capture
        // and preview angles. If both readings vanish, keep the last world
        // direction for recognition, but keep the preview in the screen frame.
        let relocalizing = RearCameraProjection.rotations(interface: .landscapeRight, cameraUp: nil, previous: .down,
                                                         captureDegrees: nil, previewDegrees: nil)
        precondition(relocalizing.capture == .down && relocalizing.preview == .up)
        let rotated = RearCameraProjection.rotations(interface: .portrait, cameraUp: nil, previous: .down,
                                                    captureDegrees: nil, previewDegrees: nil, previousInterface: .landscapeLeft)
        precondition(rotated.capture == .right && rotated.preview == .right)
        let tilted = RearCameraProjection.rotations(interface: .landscapeRight, cameraUp: SIMD2(0.09,-0.48), previous: .up,
                                                   captureDegrees: nil, previewDegrees: nil)
        precondition(tilted.capture == .down && tilted.preview == .up)
        let diagonal = RearCameraProjection.rotations(interface: .landscapeRight, cameraUp: nil, previous: .up,
                                                     captureDegrees: 46, previewDegrees: 0)
        precondition(diagonal.capture == .up)
    }

    private static func checkCloseWarning(_ depth: CVPixelBuffer, _ confidence: CVPixelBuffer) {
        let intrinsics = simd_float3x3(columns: ([40,0,0], [0,40,0], [20,20,1]))
        let size = CGSize(width: 40, height: 40)
        func patch(_ meters: Float, score: ARConfidenceLevel = .medium, radius: Int = 1) -> Bool {
            CVPixelBufferLockBaseAddress(depth, [])
            CVPixelBufferLockBaseAddress(confidence, [])
            let values = CVPixelBufferGetBaseAddress(depth)!.assumingMemoryBound(to: Float.self)
            let scores = CVPixelBufferGetBaseAddress(confidence)!.assumingMemoryBound(to: UInt8.self)
            for y in (19-radius)...(19+radius) {
                for x in (19-radius)...(19+radius) {
                    values[y * CVPixelBufferGetBytesPerRow(depth) / 4 + x] = meters
                    scores[y * CVPixelBufferGetBytesPerRow(confidence) + x] = UInt8(score.rawValue)
                }
            }
            CVPixelBufferUnlockBaseAddress(confidence, [])
            CVPixelBufferUnlockBaseAddress(depth, [])
            return CloseObstacle.nearSurface(depth, confidence: confidence, intrinsics: intrinsics, image: size)
        }
        precondition(!patch(0.19, radius: 0) && !patch(0.19, score: .low))
        precondition(patch(0.19) && !patch(0.20) && !patch(0.21))
        precondition(!patch(.nan) && !patch(0))
        func cluster(_ z: Float, x: Float = 0) -> Bool {
            let points = [-0.003, 0, 0.003].map { SIMD3<Float>(x, Float($0), z) }
            return CloseObstacle.nearFeatures(points, worldToCamera: matrix_identity_float4x4,
                                              intrinsics: intrinsics, image: size)
        }
        precondition(cluster(-0.19) && !cluster(-0.20) && !cluster(0.15))
        precondition(!cluster(-0.1, x: 0.12) && !cluster(-0.19, x: 0.08))
        var warning = CloseWarning()
        precondition(!warning.update(near: true, time: 0))
        precondition(warning.update(near: true, time: 0.1))
        for step in 2...12 { precondition(!warning.update(near: true, time: Double(step) / 10)) }
        precondition(warning.update(near: true, time: 1.3))
        precondition(!warning.update(near: false, time: 1.4) && !warning.active)
        precondition(!warning.update(near: true, time: 1.5))
        precondition(!warning.update(near: true, time: 1.6))
        precondition(!warning.update(near: true, time: 3.0) && !warning.active)
        precondition(warning.update(near: true, time: 3.1))
        let sound = try! AVAudioPlayer(contentsOf: Bundle.main.url(forResource: "CloseWarning", withExtension: "wav")!)
        precondition(abs(sound.duration - 0.21) < 0.01 && sound.numberOfLoops == 0)
        print("Close warning passed: depth, 13 mini visual estimates, 20 cm boundary, cadence and tone.")
    }
}

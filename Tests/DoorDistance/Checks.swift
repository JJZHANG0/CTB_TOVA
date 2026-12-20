import ARKit

private struct DepthFrame {
    let map: CVPixelBuffer
    let confidence: CVPixelBuffer

    init(_ pixel: (CGFloat, CGFloat) -> (Float, UInt8)) {
        let width = 256, height = 192
        func make(_ type: OSType) -> CVPixelBuffer {
            var value: CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil, width, height, type, nil, &value) == kCVReturnSuccess)
            return value!
        }
        map = make(kCVPixelFormatType_DepthFloat32)
        confidence = make(kCVPixelFormatType_OneComponent8)
        CVPixelBufferLockBaseAddress(map, [])
        CVPixelBufferLockBaseAddress(confidence, [])
        defer {
            CVPixelBufferUnlockBaseAddress(confidence, [])
            CVPixelBufferUnlockBaseAddress(map, [])
        }
        for y in 0..<height {
            let depths = CVPixelBufferGetBaseAddress(map)!.advanced(by: y * CVPixelBufferGetBytesPerRow(map)).assumingMemoryBound(to: Float.self)
            let levels = CVPixelBufferGetBaseAddress(confidence)!.advanced(by: y * CVPixelBufferGetBytesPerRow(confidence)).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let value = pixel((CGFloat(x) + 0.5) / CGFloat(width), (CGFloat(y) + 0.5) / CGFloat(height))
                depths[x] = value.0
                levels[x] = value.1
            }
        }
    }

    func distance(at point: CGPoint) -> Float? {
        DepthEstimate.sample(map, confidence: confidence, at: point, radius: 0.008)
    }
}

@main enum DoorChecks {
    private static func lens(_ orientation: CGImagePropertyOrientation = .up) -> DoorLens {
        DoorLens(transform: matrix_identity_float4x4,
                 intrinsics: simd_float3x3(columns: (SIMD3(250,0,0), SIMD3(0,250,0), SIMD3(320,240,1))),
                 size: CGSize(width: 640, height: 480), orientation: orientation)
    }

    private static func door(x: Float = 0, z: Float = -2.6, width: Float = 0.92, height: Float = 1.90, angle: Float = 0) -> DoorPatch? {
        let center = SIMD3(x, 0, z)
        let edge = width / 2 * SIMD3(cos(angle), 0, sin(angle))
        let top = SIMD3<Float>(0, height / 2, 0)
        return DoorPatch(vertices: [center-edge-top, center+edge-top, center+edge+top, center-edge+top])
    }

    static func main() {
        let query = "到那个门口大概多少步"
        let high = UInt8(ARConfidenceLevel.high.rawValue)
        let patch = door()!
        let frame = DepthFrame { x, _ in ((0.45...0.55).contains(x) ? 4.8 : 2.6, high) }
        let center = DoorCandidate.observe(patch, lens: lens(), depth: frame.distance)!
        precondition(abs(center.meters! - 2.6) < 0.001)
        // A far wall through an opening cannot become its threshold distance.
        let farWall = DepthFrame { _, _ in (4.8, high) }
        precondition(DoorCandidate.observe(patch, lens: lens(), depth: farWall.distance)!.meters == nil)
        // A single side wall, low-confidence return, or nearer foreground occlusion must not yield steps.
        let oneSide = DepthFrame { x, _ in (x < 0.48 ? 2.6 : 4.0, high) }
        let uncertainFrame = DepthFrame { _, y in (2.6, y > 0.5 ? 0 : high) }
        let occlusion = DepthFrame { x, _ in ((0.45...0.55).contains(x) ? 1.0 : 2.6, high) }
        for rejected in [oneSide, uncertainFrame, occlusion] {
            precondition(DoorCandidate.observe(patch, lens: lens(), depth: rejected.distance)!.meters == nil)
        }
        precondition(door(width: 0.15) == nil && door(height: 0.16) == nil && door(width: 4) == nil)
        precondition(DoorCandidate.observe(door(angle: .pi/2)!, lens: lens(), depth: frame.distance)!.meters == nil)
        precondition(DoorCandidate.observe(door(z: 2.5)!, lens: lens(), depth: frame.distance) == nil)

        var group = DoorFaceGroup()
        // Two 72 cm doors with a 12 cm jamb. A room-scale mesh anchor can
        // contain both. A single fitted patch would measure the jamb instead.
        for x: Float in [-0.42, 0.42] {
            let a = SIMD3(x - 0.36, -0.95, -2.6)
            let b = SIMD3(x + 0.36, -0.95, -2.6)
            let c = SIMD3(x + 0.36, 0.95, -2.6)
            let d = SIMD3(x - 0.36, 0.95, -2.6)
            group.add([a, c, d], camera: .zero)
            group.add([a, b, c], camera: .zero)
        }
        // A horizontal face abutting both doors must not join them.
        group.add([SIMD3(-1, -0.95, -2.6), SIMD3(1, -0.95, -2.6), SIMD3(0, -0.95, -2)], camera: .zero)
        let patches = group.patches().sorted { $0.center.x < $1.center.x }
        precondition(patches.count == 2)
        precondition(abs(patches[0].center.x + 0.42) < 0.001 && abs(patches[1].center.x - 0.42) < 0.001)
        precondition(patches.allSatisfy { abs($0.width - 0.72) < 0.001 })

        let suite = "TOVAWalkChecks-" + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        precondition(!StepLength.hasPriorSetup(preferences))
        preferences.set(0.52, forKey: StepLength.key)
        precondition(StepLength.hasPriorSetup(preferences))
        preferences.removeObject(forKey: StepLength.key)
        preferences.set(true, forKey: StepLength.completedKey)
        precondition(StepLength.hasPriorSetup(preferences))
        precondition(StepLength.centimeters(.infinity) == nil && StepLength.centimeters(1.31) == nil)
        precondition(StepLength.centimeters(0.25) == 25 && StepLength.centimeters(1.30) == 130)

        // Suggestions are deliberately absent for an empty form, gender alone or an unsupported age.
        precondition(WalkingProfile().suggestion == nil)
        precondition(WalkingProfile(gender: .male).suggestion == nil)
        precondition(WalkingProfile(age: .outsideSample, height: 150).suggestion == nil)
        precondition(WalkingProfile(age: .twenties, height: 119).suggestion == nil)
        precondition(WalkingProfile(height: 221).suggestion == nil)
        precondition(WalkingProfile(height: 170).suggestion == 60)
        precondition(WalkingProfile(age: .twenties).suggestion == 61)
        precondition(WalkingProfile(age: .oldest, gender: .male).suggestion == 45)
        let suggested = WalkingProfile(age: .twenties, gender: .female, height: 150).suggestion!
        precondition(suggested == 56 && StepLength.steps(horizontalMeters: 2.6, centimeters: suggested) == 5)
        for age in WalkingProfile.Age.allCases where age != .outsideSample {
            for gender in WalkingProfile.Gender.allCases {
                for height in 120...220 {
                    let cm = WalkingProfile(age: age, gender: gender, height: height).suggestion!
                    precondition(StepLength.validRange.contains(cm))
                    precondition(StepLength.centimeters(Double(cm) / 100) == cm)
                }
            }
        }
        precondition(WalkingProfile.calibratedCentimeters("6,2") == 62)
        precondition(WalkingProfile.calibratedCentimeters("5.75") == 58)
        precondition(WalkingProfile.calibratedCentimeters("2.5") == 25)
        precondition(WalkingProfile.calibratedCentimeters("13") == 130)
        for bad in ["", "-5", "2.49", "13.1", "nan", "7.0.2", "1e1"] {
            precondition(WalkingProfile.calibratedCentimeters(bad) == nil)
        }

        var observations = DoorObservations()
        func answer(_ request: String = "那个门口", at time: Double, step: Double? = nil) -> String {
            observations.answer(for: request, now: time, stepLength: step)
        }
        observations.update([], time: 12)
        precondition(observations.ready(now: 12) && answer(at: 12) == DoorObservations.unavailable)
        observations.update([center], time: 12.5)
        precondition(!observations.ready(now: 12.5) && answer(at: 12.5) == DoorObservations.unavailable)
        observations.update([center], time: 13)
        let result = answer(query, at: 13)
        precondition(observations.ready(now: 13) && result == "前方的门口，水平直线距离约 2.6 米。暂按每步 65 厘米估算，约 4 步。")
        precondition(answer(at: 13, step: 0.4).contains("约 7 步"))
        precondition(answer(at: 13, step: 0.5).contains("按你设置的每步 50 厘米估算，约 5 步"))
        precondition(answer(at: 13, step: Double(suggested) / 100).contains("按你设置的每步 56 厘米估算，约 5 步"))
        precondition(answer(at: 13, step: .nan) == result && answer(at: 13, step: 0) == result)
        precondition(!observations.ready(now: 14.7) && answer(at: 14.7) == DoorObservations.unavailable)

        let left = DoorCandidate.observe(door(x: -1.2)!, lens: lens()) { _ in 2.6 }!
        let right = DoorCandidate.observe(door(x: 1.2)!, lens: lens()) { _ in 2.6 }!
        precondition(abs(left.meters! - hypotf(1.2,2.6)) < 0.002)
        let upsideDown = DoorCandidate.observe(door(x: -1.2)!, lens: lens(.down)) { _ in 2.6 }!
        precondition(left.x < 0.38 && upsideDown.x > 0.62 && upsideDown.meters == left.meters)
        observations.update([left, right], time: 15)
        observations.update([left, right], time: 15.5)
        precondition(answer(at: 15.5) == DoorObservations.ambiguous)
        precondition(answer("左边那个门", at: 15.5).hasPrefix("左前方的门口，水平直线距离约 2.9 米"))
        precondition(answer("到右边的门多少步", at: 15.5).hasPrefix("右前方的门口"))
        precondition(answer("正前方的门", at: 15.5) == DoorObservations.unavailable)
        let adjacent = patches.compactMap { patch in
            DoorCandidate.observe(patch, lens: lens()) { _ in 2.6 }
        }
        observations.update(adjacent, time: 15.7)
        observations.update(adjacent, time: 15.9)
        precondition(answer(at: 15.9) == DoorObservations.ambiguous)
        precondition(answer("到左边的门口还有几步", at: 15.9).contains("2.6 米"))
        precondition(answer("到右边的门口还有几步", at: 15.9).contains("2.6 米"))
        observations.update([], time: 16)
        precondition(answer(at: 16) == DoorObservations.unavailable)
        observations.update([left], time: 15.6)
        precondition(answer(at: 16) == DoorObservations.unavailable)
        precondition(!DoorDistance().readyForQuestion(now: 20))
        print("Door distance checks passed: classified geometry, open doorway and occlusions, confidence, multiple targets, temporal evidence, rotation, optional walking profile, ten-step calibration and step conversion.")
    }
}

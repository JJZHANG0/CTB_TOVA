import Foundation
import CoreGraphics
import simd

enum DepthEstimate {
    static func meters(_ samples: [Float]) -> Float? {
        let valid = samples.filter { $0.isFinite && (0.2...5).contains($0) }.sorted()
        guard valid.count >= 5 else { return nil }
        let median = valid[valid.count / 2]
        let agreeing = valid.filter { abs($0 - median) <= max(0.12, median * 0.15) }
        return agreeing.count > valid.count / 2 ? median : nil
    }
}

struct CameraPose {
    let time: TimeInterval
    let position: SIMD3<Float>
    let forward: SIMD3<Float>
    let tracked: Bool

    func headingAgrees(with other: CameraPose, degrees: Float) -> Bool {
        simd_dot(forward, other.forward) >= cos(degrees * .pi / 180)
    }
}

struct PathObject {
    let name: String
    let rect: CGRect
    let distance: Float

    var movingObjectCue: ApproachCue? {
        switch name {
        case "人": return .person
        case "自行车", "摩托车", "汽车", "公交车", "卡车": return .vehicle
        default: return nil
        }
    }

    func overlaps(_ other: PathObject) -> Bool {
        guard name == other.name else { return false }
        let intersection = rect.intersection(other.rect)
        guard !intersection.isNull else { return false }
        let area = intersection.width * intersection.height
        let union = rect.width * rect.height + other.rect.width * other.rect.height - area
        return union > 0 && area / union > 0.32
    }
}

enum ApproachCue: String {
    case obstacle = "你正在靠近前方的障碍物，请留意。"
    case person = "前方有人靠近，请留意。"
    case vehicle = "前方有车辆靠近，请留意。"
}

struct ProximityAlert {
    private struct Sample {
        let pose: CameraPose
        let depth: Float?
        let objects: [PathObject]
    }
    private var samples: [Sample] = []
    private var lastAlert = -Double.infinity
    private var lastEvidence = -Double.infinity
    private var latched: ApproachCue?
    private var clearSince: TimeInterval?
    private(set) var active: ApproachCue?
    private(set) var descriptionAtAlert = ""

    // Associate a class with the central range only when a single detection covers
    // the depth sample, agrees in range, and also matched the preceding frame.
    private func centeredObject(range: Float) -> PathObject? {
        guard let end = samples.last, let prior = samples.dropLast().last else { return nil }
        let candidates = end.objects.filter {
            $0.rect.contains(CGPoint(x: 0.5, y: 0.5)) && abs($0.distance - range) <= 0.2
        }
        guard candidates.count == 1, let object = candidates.first,
              prior.objects.filter({ $0.overlaps(object) }).count == 1 else { return nil }
        return object
    }

    mutating func update(pose: CameraPose, depth: Float?, objects: [PathObject], sensitivity: String) -> ApproachCue? {
        let now = pose.time
        guard pose.tracked, abs(pose.forward.y) < 0.48 else {
            samples.removeAll()
            clearSince = nil
            active = nil
            return nil
        }
        if let prior = samples.last {
            let elapsed = now - prior.pose.time
            if elapsed <= 0 || elapsed > 1.15 || !pose.headingAgrees(with: prior.pose, degrees: 14)
                || simd_distance(pose.position, prior.pose.position) > Float(elapsed) * 2.8 {
                samples.removeAll()
                clearSince = nil
                active = nil
            }
        }
        let inPath = objects.filter {
            (0.2...5).contains($0.distance) && abs($0.rect.midX - 0.5) < 0.19 && (0.17...0.84).contains($0.rect.midY)
        }
        samples.append(Sample(pose: pose, depth: depth, objects: inPath))
        samples.removeAll { now - $0.pose.time > 2.8 }

        let threshold: Float
        switch sensitivity {
        case "低": threshold = 0.85
        case "高": threshold = 1.65
        default: threshold = 1.25
        }

        // Rearm only after measured clearance, not after missing LiDAR samples.
        let movingDistance = threshold + 0.5
        let measuredClear = depth.map { $0 > threshold + 0.35 } ?? inPath.contains { $0.distance > movingDistance + 0.35 }
        if measuredClear, !inPath.contains(where: { $0.movingObjectCue != nil && $0.distance <= movingDistance + 0.35 }) {
            if clearSince == nil { clearSince = now }
            if now - (clearSince ?? now) >= 2 { latched = nil }
        } else { clearSince = nil }

        let moving = approachingObject(limit: movingDistance)
        let cue = moving?.movingObjectCue ?? walkingTowardSurface(limit: threshold)
        guard let cue else {
            if now - lastEvidence >= 1 { active = nil }
            return nil
        }
        lastEvidence = now
        active = cue
        guard cue != latched, now - lastAlert >= 6 else { return nil }
        latched = cue
        if let range = moving?.distance ?? depth {
            let name = moving?.name ?? centeredObject(range: range)?.name ?? "物体"
            let rangePhrase = String(format: "，约 %.1f 米", (range * 5).rounded() / 5)
            let detail = "镜头前方可能有" + name + rangePhrase
            descriptionAtAlert = moving == nil ? detail : cue.rawValue + detail
        } else {
            descriptionAtAlert = cue.rawValue
        }
        lastAlert = now
        return cue
    }

    private func walkingTowardSurface(limit: Float) -> ApproachCue? {
        guard let end = samples.last, let nearest = end.depth, nearest <= limit,
              samples.count >= 4 else { return nil }
        // A sustained, roughly level advance along the camera heading is needed.
        // Examine contiguous windows so turning onto a new path doesn't mask it.
        for start in samples.indices.dropLast(3) {
            let window = samples[start...]
            let first = samples[start]
            let elapsed = end.pose.time - first.pose.time
            guard elapsed >= 1.25, let far = first.depth, far - nearest >= 0.35 else { continue }
            let heading = simd_normalize(SIMD2(first.pose.forward.x, first.pose.forward.z))
            let delta = end.pose.position - first.pose.position
            let horizontal = SIMD2(delta.x, delta.z)
            let advance = simd_dot(horizontal, heading)
            guard advance >= 0.60, advance >= 0.82 * simd_length(horizontal),
                  abs((far - nearest) - advance) <= max(0.25, advance * 0.50) else { continue }
            let consistent = zip(window, window.dropFirst()).allSatisfy { earlier, later in
                guard first.pose.headingAgrees(with: later.pose, degrees: 16),
                      abs(later.pose.position.y - first.pose.position.y) <= 0.15,
                      let a = earlier.depth, let b = later.depth else { return false }
                let step = later.pose.position - earlier.pose.position
                let forwardStep = simd_dot(SIMD2(step.x, step.z), heading)
                // Reject leaning in once and then holding position, changing
                // support surfaces, or a single spuriously short range.
                return forwardStep >= 0.065 && a - b >= 0.025 && abs((a - b) - forwardStep) <= 0.32
            }
            if consistent { return .obstacle }
        }
        return nil
    }

    private func approachingObject(limit: Float) -> PathObject? {
        let recent = samples.suffix(3)
        guard recent.count == 3, let first = recent.first, let end = recent.last,
              end.pose.time - first.pose.time >= 0.8,
              recent.allSatisfy({ simd_distance($0.pose.position, first.pose.position) <= 0.10
                  && $0.pose.headingAgrees(with: first.pose, degrees: 7) }) else { return nil }
        for object in end.objects.sorted(by: { $0.distance < $1.distance }) {
            guard object.movingObjectCue != nil, object.distance <= limit else { continue }
            var later = object
            var matched = true
            for sample in recent.dropLast().reversed() {
                let candidates = sample.objects.filter { $0.overlaps(later) }
                guard candidates.count == 1, let prior = candidates.first,
                      (0.09...1.8).contains(prior.distance - later.distance) else { matched = false; break }
                later = prior
            }
            if matched, later.distance - object.distance >= 0.4,
               object.rect.width * object.rect.height >= later.rect.width * later.rect.height * 1.18 { return object }
        }
        return nil
    }
}

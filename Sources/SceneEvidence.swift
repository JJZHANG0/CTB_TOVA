import Foundation

struct SceneEvidence {
    private var previous = "未知"
    private var consecutive = 0
    mutating func update(labels: [String]) -> String {
        let indoor = Set(["living_room", "bedroom", "kitchen", "corridor", "office", "bathroom", "sofa", "refrigerator"])
        let outdoor = Set(["street", "highway", "sidewalk", "crosswalk", "forest", "beach", "mountain"])
        let words = Set(labels.flatMap { $0.lowercased().components(separatedBy: ", ") })
        let inside = !words.isDisjoint(with: indoor)
        let outside = !words.isDisjoint(with: outdoor)
        let candidate = inside == outside ? "未知" : inside ? "室内" : "室外"
        consecutive = candidate == previous ? consecutive + 1 : 1
        previous = candidate
        return consecutive >= 2 ? candidate : "未知"
    }
}

/// Keep small movements, depth jitter and detector label flicker from opening
/// another narration turn. A requested question always bypasses this gate.
struct SceneNarrationGate {
    private var anchor: CameraPose?
    private var anchorKey = ""
    private var anchorTargetX: CGFloat?
    private var candidateKey = ""
    private var consecutive = 0
    private var firstSample: TimeInterval?
    private var needsNewAnchor = false
    private var signalFrames = 0
    private var anchorHadSignal = false

    mutating func permits(pose: CameraPose, key: String, targetX: CGFloat?, seesTrafficSignal: Bool = false) -> Bool {
        signalFrames = seesTrafficSignal ? min(signalFrames + 1, 3) : 0
        consecutive = candidateKey == key ? min(consecutive + 1, 3) : 1
        candidateKey = key
        guard let anchor else {
            if firstSample == nil { firstSample = pose.time }
            // A first description can use the image even while AR is localizing.
            return consecutive >= 2 || pose.time - (firstSample ?? pose.time) >= 1
        }
        guard pose.tracked else { needsNewAnchor = true; return false }
        if !anchor.tracked || needsNewAnchor {
            accepted(pose: pose, key: key, targetX: targetX)
            return false
        }
        if signalFrames >= 3 && !anchorHadSignal && pose.time - anchor.time >= 4 { return true }
        // Finding a previously absent search target should not have to
        // wait through the normal scene-description cooldown.
        if targetX != nil && anchorTargetX == nil && consecutive >= 2 && pose.time - anchor.time >= 0.6 { return true }
        guard pose.time - anchor.time >= 10 else { return false }
        let delta = pose.position - anchor.position
        let moved = hypot(delta.x, delta.z)
        if moved >= 2.5 { return true }
        guard consecutive >= 3, key != anchorKey else { return false }
        let targetMoved = targetX.map { x in anchorTargetX.map { abs($0 - x) >= 0.32 } ?? true } ?? false
        return targetMoved || moved >= 1.0 || !pose.headingAgrees(with: anchor, degrees: 55)
    }

    mutating func accepted(pose: CameraPose, key: String, targetX: CGFloat?) {
        anchorHadSignal = signalFrames > 0
        anchor = pose
        needsNewAnchor = false
        anchorKey = key
        anchorTargetX = targetX
    }
}

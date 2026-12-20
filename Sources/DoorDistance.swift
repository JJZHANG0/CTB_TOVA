import ARKit

/// Geometry is in ARKit's gravity-aligned world; depth samples use the native
/// rear-camera sensor coordinates, before the user-visible image is rotated.
struct DoorPatch {
    let center: SIMD3<Float>
    let across: SIMD3<Float>
    let width: Float
    let height: Float

    init?(vertices: [SIMD3<Float>]) {
        guard vertices.count >= 4, vertices.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return nil }
        let mean = vertices.reduce(SIMD3<Float>.zero, +) / Float(vertices.count)
        // Principal direction of a vertical patch projected onto the floor.
        var xx: Float = 0, xz: Float = 0, zz: Float = 0
        for vertex in vertices {
            let d = vertex - mean
            xx += d.x * d.x
            xz += d.x * d.z
            zz += d.z * d.z
        }
        let angle = 0.5 * atan2(2 * xz, xx - zz)
        let wide = SIMD3<Float>(cos(angle), 0, sin(angle))
        let normal = SIMD3<Float>(-wide.z, 0, wide.x)
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        for vertex in vertices {
            let d = vertex - mean
            let local = SIMD3(simd_dot(d, wide), d.y, simd_dot(d, normal))
            lo = simd_min(lo, local)
            hi = simd_max(hi, local)
        }
        let extent = hi - lo
        guard (0.5...1.85).contains(extent.x), (1.0...3.0).contains(extent.y), extent.z <= 0.16 else { return nil }
        let middle = (hi + lo) / 2
        center = mean + wide * middle.x + SIMD3(0, middle.y, 0) + normal * middle.z
        across = wide
        width = extent.x
        height = extent.y
    }
}

struct DoorLens {
    let cameraToWorld: simd_float4x4
    let worldToCamera: simd_float4x4
    let intrinsics: simd_float3x3
    let size: CGSize
    let orientation: CGImagePropertyOrientation

    init(transform: simd_float4x4, intrinsics: simd_float3x3, size: CGSize, orientation: CGImagePropertyOrientation) {
        cameraToWorld = transform
        worldToCamera = transform.inverse
        self.intrinsics = intrinsics
        self.size = size
        self.orientation = orientation
    }

    func project(_ world: SIMD3<Float>) -> (point: CGPoint, depth: Float)? {
        let p = worldToCamera * SIMD4(world.x, world.y, world.z, 1)
        let z = -p.z
        guard (0.25...5.0).contains(z), size.width > 0, size.height > 0 else { return nil }
        let u = CGFloat(intrinsics[0].x * p.x / z + intrinsics[2].x) / size.width
        let v = CGFloat(intrinsics[2].y - intrinsics[1].y * p.y / z) / size.height
        guard (0.02...0.98).contains(u), (0.02...0.98).contains(v) else { return nil }
        return (CGPoint(x: u, y: v), z)
    }

    func horizontalCoordinate(_ sensor: CGPoint) -> CGFloat {
        switch orientation {
        case .down: return 1 - sensor.x
        case .right: return 1 - sensor.y
        case .left: return sensor.y
        default: return sensor.x
        }
    }
}

struct DoorCandidate {
    let world: SIMD3<Float>
    let x: CGFloat
    let meters: Float?

    static func observe(_ patch: DoorPatch, lens: DoorLens, depth: (CGPoint) -> Float?) -> DoorCandidate? {
        guard let center = lens.project(patch.center) else { return nil }
        let col = lens.cameraToWorld.columns.3
        let delta = SIMD2(patch.center.x - col.x, patch.center.z - col.z)
        let range = simd_length(delta)
        let x = lens.horizontalCoordinate(center.point)
        let uncertain = DoorCandidate(world: patch.center, x: x, meters: nil)
        let normal = SIMD2(-patch.across.z, patch.across.x)
        guard (0.4...5.0).contains(range), abs(simd_dot(normal, delta) / range) > 0.55 else { return uncertain }

        // Confirm the plane on the two flanking jamb/wall strips, at two
        // heights. A swinging leaf, a side wall alone or a partial doorway
        // cannot substitute one-sided depth for the entrance. Looking through
        // an open door may return a distant wall; never use its depth as range.
        for side: Float in [-1, 1] {
            for fraction: Float in [-0.18, 0.18] {
                let edge = patch.center + patch.across * (side * (patch.width/2 + 0.08))
                    + SIMD3(0, patch.height * fraction, 0)
                guard let projected = lens.project(edge), let measurement = depth(projected.point),
                      abs(measurement - projected.depth) <= max(0.10, 0.045 * projected.depth) else { return uncertain }
            }
        }
        if let middle = depth(center.point), middle + max(0.15, center.depth * 0.06) < center.depth { return uncertain }
        return DoorCandidate(world: patch.center, x: x, meters: range)
    }
}

struct DoorObservations {
    private var previous = [DoorCandidate]()
    private var latest = [DoorCandidate]()
    private var stamp = -Double.infinity
    private var completed = false
    static let unavailable = "还没可靠测到门口的距离。请把镜头对准整扇门和两侧门框。"
    static let ambiguous = "画面里有不止一扇门。你指的是哪一扇？"

    mutating func update(_ observed: [DoorCandidate], time: TimeInterval) {
        guard time > stamp else { return }
        let recent = (0.15...1.5).contains(time - stamp)
        latest = observed.map { object in
            guard recent, let meters = object.meters,
                  previous.contains(where: { prior in
                      prior.meters != nil && simd_distance(prior.world, object.world) < 0.28
                  }) else { return DoorCandidate(world: object.world, x: object.x, meters: nil) }
            return DoorCandidate(world: object.world, x: object.x, meters: meters)
        }
        completed = latest.contains { $0.meters != nil } || !observed.contains { $0.meters != nil }
        previous = observed
        stamp = time
    }

    func ready(now: TimeInterval) -> Bool {
        completed && (0...1.6).contains(now - stamp)
    }

    func answer(for question: String, now: TimeInterval, stepLength: Double?) -> String {
        guard (0...1.6).contains(now - stamp) else { return Self.unavailable }
        let left = question.contains("左"), right = question.contains("右")
        let center = question.contains("中间") || question.contains("正前")
        var options = latest.filter { object in
            if left != right { return left ? object.x < 0.38 : object.x > 0.62 }
            if center { return (0.38...0.62).contains(object.x) }
            return true
        }
        // “左边那扇” may name the left member of a pair of doors, both
        // straight ahead. Only separate them if their projected centers differ.
        let relativeSide = question.contains("左边") || question.contains("右边")
        if relativeSide, left != right, latest.count > 1, options.count != 1 {
            let ordered = latest.sorted { left ? $0.x < $1.x : $0.x > $1.x }
            let plausibleSide = left ? ordered[0].x <= 0.62 : ordered[0].x >= 0.38
            if plausibleSide, abs(ordered[0].x - ordered[1].x) >= 0.08 {
                options = [ordered[0]]
            } else {
                return Self.ambiguous
            }
        }
        guard options.count <= 1 else { return Self.ambiguous }
        guard let target = options.first, let meters = target.meters else { return Self.unavailable }
        guard meters.isFinite, (0.4...5.0).contains(meters) else { return Self.unavailable }
        let calibrated = StepLength.centimeters(stepLength)
        let length = calibrated ?? StepLength.standard
        let steps = StepLength.steps(horizontalMeters: Double(meters), centimeters: length)
        let side = target.x < 0.38 ? "左前方" : target.x > 0.62 ? "右前方" : "前方"
        let distance = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), meters)
        let basis = calibrated == nil ? "暂按每步" : "按你设置的每步"
        return "\(side)的门口，水平直线距离约 \(distance) 米。\(basis) \(length) 厘米估算，约 \(steps) 步。"
    }
}

/// Joins adjacent door-classified triangles across mesh-anchor boundaries.
struct DoorFaceGroup {
    private var cells = [SIMD2<Int>: [SIMD3<Float>]]()
    private static let cellWidth: Float = 0.04

    mutating func add(_ triangle: [SIMD3<Float>], camera: SIMD3<Float>) {
        guard triangle.count == 3 else { return }
        let a = triangle[0], b = triangle[1], c = triangle[2]
        let normal = simd_normalize(simd_cross(b - a, c - a))
        guard abs(normal.y) < 0.4, simd_distance((a + b + c) / 3, camera) < 6.5 else { return }
        // Map each face's footprint even when the mesh is sparsely tessellated.
        // Keep cells smaller than a typical jamb separating adjacent doors.
        for index in triangle.indices {
            let start = triangle[index]
            let edge = triangle[(index + 1) % 3] - start
            let span = simd_length(SIMD2(edge.x, edge.z))
            guard span.isFinite, span < 3 else { continue }
            let segments = max(1, Int(ceil(span / (Self.cellWidth * 0.65))))
            for k in 0...segments {
                let point = start + edge * (Float(k) / Float(segments))
                let key = SIMD2(Int(floor(point.x / Self.cellWidth)), Int(floor(point.z / Self.cellWidth)))
                cells[key, default: []].append(point)
            }
        }
    }

    mutating func patches() -> [DoorPatch] {
        var result = [DoorPatch]()
        while let start = cells.keys.first {
            var work = [start], vertices = [SIMD3<Float>]()
            while let key = work.popLast() {
                guard let points = cells.removeValue(forKey: key) else { continue }
                vertices += points
                for dx in -1...1 {
                    for dz in -1...1 {
                        let neighbor = key &+ SIMD2(dx, dz)
                        if cells[neighbor] != nil { work.append(neighbor) }
                    }
                }
            }
            if let patch = DoorPatch(vertices: vertices) { result.append(patch) }
        }
        return result
    }
}

final class DoorDistance {
    private let queue = DispatchQueue(label: "tova.door.geometry", qos: .userInitiated)
    private var revision = UUID()
    private var busy = false
    private var observations = DoorObservations()

    static func configure(_ config: ARWorldTrackingConfiguration) {
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
            config.planeDetection.insert(.vertical)
        }
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        }
    }

    /// Called on the camera delegate's main queue, alongside throttled Vision sampling.
    func observe(_ frame: ARFrame, orientation: CGImagePropertyOrientation) {
        guard case .normal = frame.camera.trackingState else {
            reset()
            return
        }
        guard let depth = frame.sceneDepth, depth.confidenceMap != nil else {
            reset()
            if !ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
                observations.update([], time: frame.timestamp)
            }
            return
        }
        guard !busy else { return }
        busy = true
        let token = revision, time = frame.timestamp
        let camera = frame.camera
        let lens = DoorLens(transform: camera.transform, intrinsics: camera.intrinsics, size: camera.imageResolution, orientation: orientation)
        let anchors = frame.anchors
        queue.async {
            let candidates = Self.candidates(anchors, lens: lens) { point in
                depth.centralDistance(x: point.x, y: point.y, radius: 0.008)
            }
            DispatchQueue.main.async {
                guard self.revision == token else { return }
                self.busy = false
                self.observations.update(candidates, time: time)
            }
        }
    }

    func reset() {
        revision = UUID()
        observations = DoorObservations()
        busy = false
    }

    func readyForQuestion(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        observations.ready(now: now)
    }

    func answer(for question: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> String {
        let length = UserDefaults.standard.object(forKey: StepLength.key) as? Double
        return observations.answer(for: question, now: now, stepLength: length)
    }

    private static func world(_ point: SIMD3<Float>, transform: simd_float4x4) -> SIMD3<Float> {
        let p = transform * SIMD4(point.x, point.y, point.z, 1)
        return SIMD3(p.x, p.y, p.z)
    }

    private static func candidates(_ anchors: [ARAnchor], lens: DoorLens, depth: (CGPoint) -> Float?) -> [DoorCandidate] {
        var patches = [DoorPatch]()
        var group = DoorFaceGroup()
        for anchor in anchors {
            if let plane = anchor as? ARPlaneAnchor, plane.alignment == .vertical, plane.classification == .door,
               let patch = DoorPatch(vertices: plane.geometry.boundaryVertices.map { world($0, transform: plane.transform) }) {
                patches.append(patch)
            } else if let mesh = anchor as? ARMeshAnchor {
                collectDoorFaces(mesh, lens: lens, into: &group)
            }
        }
        patches += group.patches()
        var result = [DoorCandidate]()
        for patch in patches {
            guard let candidate = DoorCandidate.observe(patch, lens: lens, depth: depth) else { continue }
            if let i = result.firstIndex(where: { simd_distance($0.world, candidate.world) < 0.38 }) {
                if result[i].meters == nil && candidate.meters != nil { result[i] = candidate }
            } else { result.append(candidate) }
        }
        return result
    }

    private static func collectDoorFaces(_ mesh: ARMeshAnchor, lens: DoorLens, into group: inout DoorFaceGroup) {
        let geometry = mesh.geometry, verts = geometry.vertices, faces = geometry.faces
        guard faces.count > 0, let labels = geometry.classification, labels.format == .uchar, labels.count >= faces.count,
              labels.stride >= 1, labels.offset + (labels.count - 1) * labels.stride < labels.buffer.length,
              verts.format == .float3, verts.stride >= 12, verts.count > 0,
              verts.offset + (verts.count - 1) * verts.stride + 12 <= verts.buffer.length,
              faces.indexCountPerPrimitive == 3, [2, 4].contains(faces.bytesPerIndex),
              faces.count * 3 * faces.bytesPerIndex <= faces.buffer.length else { return }
        let tag = UInt8(ARMeshClassification.door.rawValue)
        let classes = labels.buffer.contents().advanced(by: labels.offset).assumingMemoryBound(to: UInt8.self)
        let indices = faces.buffer.contents(), positions = verts.buffer.contents().advanced(by: verts.offset)
        let camera = lens.cameraToWorld.columns.3
        for face in 0..<faces.count where classes[face * labels.stride] == tag {
            var triangle = [SIMD3<Float>]()
            for corner in 0..<3 {
                let i = face * 3 + corner
                let index = faces.bytesPerIndex == 4 ? Int(indices.load(fromByteOffset: i*4, as: UInt32.self))
                                                     : Int(indices.load(fromByteOffset: i*2, as: UInt16.self))
                guard index < verts.count else { break }
                let v = positions.advanced(by: index * verts.stride).assumingMemoryBound(to: Float.self)
                triangle.append(world(SIMD3(v[0], v[1], v[2]), transform: mesh.transform))
            }
            guard triangle.count == 3 else { continue }
            group.add(triangle, camera: SIMD3(camera.x, camera.y, camera.z))
        }
    }
}

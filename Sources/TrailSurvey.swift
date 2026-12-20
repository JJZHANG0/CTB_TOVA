import ARKit
import simd

typealias MapPoint = SIMD2<Double>

struct SurfaceLine {
    let a: MapPoint
    let b: MapPoint
    let bottom: Double
    let top: Double
    var width: Double { simd_distance(a, b) }
    var center: MapPoint { (a + b) / 2 }
    // A slim wall return or a cabinet can also meet this test.
    var columnLike: Bool { (0.16...1.05).contains(width) && top - bottom > max(1.2, width * 2.1) }

    func intersection(from origin: MapPoint, along ray: MapPoint, elevation: Double, height: Double) -> Double? {
        let edge = b - a
        let d = cross2(ray, edge)
        guard abs(d) > 0.08 else { return nil }
        let t = cross2(a - origin, edge) / d
        let u = cross2(a - origin, ray) / d
        guard (0...1).contains(u), (0.4...24).contains(t),
              (bottom-0.15...top+0.15).contains(height + t * elevation) else { return nil }
        return t
    }
}

private func cross2(_ a: MapPoint, _ b: MapPoint) -> Double { a.x * b.y - a.y * b.x }

struct MapSight {
    let origin: MapPoint
    let angle: Double
    var ray: MapPoint { MapPoint(sin(angle), cos(angle)) }

    func crossing(_ other: Self) -> MapPoint? {
        let baseline = other.origin - origin
        let d = cross2(ray, other.ray)
        guard simd_length(baseline) >= 0.85, abs(d) > 0.20 else { return nil }
        let t = cross2(baseline, other.ray) / d
        let u = cross2(baseline, ray) / d
        guard (0.6...30).contains(t), (0.6...30).contains(u) else { return nil }
        return origin + t * ray
    }
}

enum MapKind: String, CaseIterable {
    case person, shop, sign, column, wall, chair, table, bench, sofa, plant
    case nonMotorVehicle, motorVehicle, hydrant, light, backpack, suitcase, dog, phone, computer, bottle, cup
    var style: (name: String, symbol: String) {
        switch self {
        case .person: return ("行人", "circle.fill")
        case .shop: return ("店铺 / 地标", "storefront.fill")
        case .sign: return ("路牌 / 告示", "signpost.right.fill")
        case .column: return ("疑似柱体", "square.dashed")
        case .wall: return ("墙面 / 立面", "rectangle.fill")
        case .chair: return ("椅子", "chair.fill")
        case .table: return ("桌子", "table.furniture.fill")
        case .bench: return ("长椅", "figure.seated.side")
        case .sofa: return ("沙发", "sofa.fill")
        case .plant: return ("盆栽", "leaf.fill")
        case .nonMotorVehicle: return ("非机动车", "bicycle")
        case .motorVehicle: return ("机动车", "car.fill")
        case .hydrant: return ("消防栓", "drop.fill")
        case .light: return ("信号灯", "light.beacon.max.fill")
        case .backpack: return ("背包", "backpack.fill")
        case .suitcase: return ("行李箱", "suitcase.rolling.fill")
        case .dog: return ("狗", "pawprint.fill")
        case .phone: return ("手机", "iphone")
        case .computer: return ("电脑", "laptopcomputer")
        case .bottle: return ("瓶子", "waterbottle.fill")
        case .cup: return ("杯子", "cup.and.saucer.fill")
        }
    }

    // Only the map groups vehicle detections. Keep the specific names for
    // object search, spoken descriptions and proximity warnings.
    static let byName: [String: MapKind] = {
        var kinds = Dictionary(uniqueKeysWithValues: allCases.map { ($0.style.name, $0) })
        kinds["人"] = .person
        for name in ["自行车", "摩托车", "电瓶车", "电动自行车", "电动摩托车", "电动车"] {
            kinds[name] = .nonMotorVehicle
        }
        for name in ["汽车", "卡车", "公交车", "货车", "轿车", "客车", "大巴车", "面包车", "燃油车", "油车", "电车", "电动汽车", "新能源汽车", "混合动力汽车"] {
            kinds[name] = .motorVehicle
        }
        kinds["笔记本电脑"] = .computer
        kinds["台式电脑"] = .computer
        return kinds
    }()
    var onGround: Bool {
        switch self {
        case .person, .nonMotorVehicle, .motorVehicle, .dog, .suitcase, .chair, .table, .sofa, .bench, .plant, .hydrant: return true
        default: return false
        }
    }
}

enum MapPlacement: String {
    case measured = "深度测距"
    case estimated = "位置估算"
    case directionOnly = "仅知方向"

    init(point: MapPoint?, measured: Bool) {
        guard point != nil else { self = .directionOnly; return }
        self = measured ? .measured : .estimated
    }
}

struct MapObject {
    let kind: MapKind
    let sight: MapSight
    let point: MapPoint?
    let placement: MapPlacement

    init(kind: MapKind, sight: MapSight, point: MapPoint?, measured: Bool = false) {
        self.kind = kind
        self.sight = sight
        self.point = point
        placement = MapPlacement(point: point, measured: measured)
    }
}

// Tiny value-type snapshot for asynchronous OCR. Never retain an ARFrame,
// pixel buffer, mesh, or point cloud in the map.
struct TrailLens {
    let transform: simd_float4x4
    let intrinsics: simd_float3x3
    let size: CGSize
    let orientation: CGImagePropertyOrientation
    let position: MapPoint
    var height: Double { Double(transform.columns.3.y) }

    func direction(_ center: CGPoint) -> (sight: MapSight, slope: Double)? {
        guard let uv = RearCameraProjection.depthPoint(for: center, orientation: orientation) else { return nil }
        let x = (Float(uv.x * size.width) - intrinsics.columns.2.x) / intrinsics.columns.0.x
        let y = (intrinsics.columns.2.y - Float(uv.y * size.height)) / intrinsics.columns.1.y
        let vector = transform * SIMD4<Float>(x, y, -1, 0)
        let flat = MapPoint(Double(vector.x), -Double(vector.z))
        guard simd_length(flat) > 0.15 else { return nil }
        return (MapSight(origin: position, angle: atan2(flat.x, flat.y)), Double(vector.y) / simd_length(flat))
    }

    // ARKit depth is the z distance in camera coordinates. Remove pitch
    // and account for off-axis pixels before placing a point on the 2D map.
    func measuredPoint(_ view: (sight: MapSight, slope: Double), depth: Float?) -> MapPoint? {
        guard let depth, (0.2...5).contains(depth) else { return nil }
        let axis = transform.columns.2
        let dot = view.sight.ray.x * -Double(axis.x) + view.sight.ray.y * Double(axis.z) - view.slope * Double(axis.y)
        guard dot > 0.45 else { return nil }
        return position + view.sight.ray * (Double(depth) / dot)
    }

    func object(_ kind: MapKind, box: CGRect, depth: Float?, floor: Double?) -> MapObject? {
        guard let view = direction(CGPoint(x: box.midX, y: box.midY)) else { return nil }
        if let point = measuredPoint(view, depth: depth) {
            return MapObject(kind: kind, sight: view.sight, point: point, measured: true)
        }
        var point: MapPoint?
        if kind.onGround, let floor, box.minY > 0.025,
                  let feet = direction(CGPoint(x: box.midX, y: box.minY)), feet.slope < -0.10 {
            let t = (floor - height) / feet.slope
            if (0.45...12).contains(t) { point = position + feet.sight.ray * t }
        }
        return MapObject(kind: kind, sight: view.sight, point: point)
    }
}

struct TrailSurvey {
    private(set) var surfaces = [SurfaceLine]()
    private(set) var floor: Double?
    private var last = -Double.infinity

    mutating func sample(_ frame: ARFrame, offset: MapPoint) {
        guard frame.timestamp - last >= 0.8 else { return }
        last = frame.timestamp
        var walls = [SurfaceLine]()
        var floorHeight: Double?
        let eye = frame.camera.transform.columns.3
        // On a long walk keep the nearest walls, independent of anchor order.
        var candidates = [(plane: ARPlaneAnchor, distance: Float)]()
        for case let plane as ARPlaneAnchor in frame.anchors {
            let transform = plane.transform
            let center = transform * SIMD4<Float>(plane.center, 1)
            let extent = plane.planeExtent
            if plane.alignment == .horizontal {
                let drop = eye.y - center.y
                guard (0.65...2.1).contains(drop), extent.width * extent.height > 1.4,
                      hypot(eye.x-center.x, eye.z-center.z) < 6 else { continue }
                floorHeight = min(floorHeight ?? .infinity, Double(center.y))
                continue
            }
            guard plane.alignment == .vertical, extent.width >= 0.16, extent.height >= 0.65 else { continue }
            let distance = hypot(eye.x-center.x, eye.z-center.z)
            if candidates.count == 96, distance >= candidates[95].distance { continue }
            let index = candidates.firstIndex { $0.distance > distance } ?? candidates.count
            if candidates.count == 96 { candidates.removeLast() }
            candidates.insert((plane, distance), at: index)
        }
        for (plane, _) in candidates {
            let transform = plane.transform
            let center = transform * SIMD4<Float>(plane.center, 1)
            let normal = transform.columns.1
            let tangent = MapPoint(Double(normal.z), Double(normal.x))
            guard simd_length(tangent) > 0.9 else { continue }
            let direction = simd_normalize(tangent)
            let origin = MapPoint(Double(center.x), -Double(center.z)) + offset
            var lo = Double.infinity, hi = -Double.infinity
            var bottom = Double.infinity, top = -Double.infinity
            for vertex in plane.geometry.boundaryVertices.prefix(128) {
                let p = transform * SIMD4<Float>(vertex, 1)
                let t = simd_dot(MapPoint(Double(p.x), -Double(p.z)) + offset - origin, direction)
                lo = min(lo, t); hi = max(hi, t)
                bottom = min(bottom, Double(p.y)); top = max(top, Double(p.y))
            }
            guard hi - lo >= 0.16, top - bottom >= 0.65 else { continue }
            walls.append(SurfaceLine(a: origin + direction * lo, b: origin + direction * hi, bottom: bottom, top: top))
        }
        surfaces = walls
        floor = floorHeight
    }
}

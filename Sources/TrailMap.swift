import ARKit
import CoreLocation
import Combine
import simd

// Positions are metres in the horizontal camera-tracking plane. A pin stores the
// observer's position and sight line, never a made-up range to an OCR target.
struct TrailPose {
    var point = SIMD2<Double>.zero
    var angle = 0.0
}

struct TrailPin: Identifiable {
    let id = UUID()
    let pose: TrailPose
    let reading: BoardReading
    let time = Date()
    var calibratedBearing: Double?
    var location: MapPoint?
    var measured = false
    var placement: MapPlacement { MapPlacement(point: location, measured: measured) }
    var bearing: Double { calibratedBearing ?? pose.angle + (reading.x - 0.5) * .pi / 2 }
    var summary: String {
        guard message.count > 42 else { return message }
        let first = message.prefix(42)
        let boundary = first.lastIndex { "，。；！".contains($0) }
        if let boundary, first.distance(from: first.startIndex, to: boundary) > 12 {
            return String(first[..<boundary]) + "。可重读完整标牌。"
        }
        return side + "有长告示，" + String(reading.spoken.prefix(16)) + "。可重读完整标牌。"
    }
    private var side: String {
        reading.x < 0.36 ? "左前方" : reading.x > 0.64 ? "右前方" : "前方"
    }
    var message: String {
        side + (reading.shop ? "有" : "的标牌写着，") + reading.spoken
    }

    // The direction belongs to the observation, even if a later fix improved the pin.
    func spoken(full: Bool) -> String {
        let content = full ? message : summary
        let pause = content.last.map { "。！？.!?".contains($0) } == true ? "" : "。"
        switch placement {
        case .directionOnly: return content + pause + "距离未知。"
        case .estimated: return content + pause + "位置为估算。"
        case .measured: return content + pause + "已测距。"
        }
    }
}

final class TrailMap: NSObject, ObservableObject, CLLocationManagerDelegate {
    let id = UUID()
    @Published private(set) var pose = TrailPose()
    @Published private(set) var path = [SIMD2<Double>.zero]
    @Published private(set) var pins = [TrailPin]()
    @Published private(set) var selected: UUID?
    @Published private(set) var northOffset: Double?
    @Published private(set) var fix: CLLocation?
    @Published private(set) var locationStatus = "正在定位"
    @Published private(set) var objects = [MapObject]()
    @Published private(set) var survey = TrailSurvey()
    private var expiry: Task<Void, Never>?
    private var fixExpiry: Task<Void, Never>?
    private var manager: CLLocationManager?
    private var origin: SIMD2<Double>?
    private var gpsAnchor: (CLLocation, SIMD2<Double>)?
    private var correction = SIMD2<Double>.zero
    private var lastUpdate = -Double.infinity
    private var active = true
    private var pending = [(id: UUID, time: Date)]()
    private var strideMeters = 0.8
    private static let fixLifetime: TimeInterval = 10

    private func clearLocation(_ status: String) {
        fixExpiry?.cancel()
        fixExpiry = nil
        fix = nil
        gpsAnchor = nil
        northOffset = nil
        locationStatus = status
    }

    private func acceptsUpdates(from source: CLLocationManager) -> Bool {
        guard active, source === manager else { return false }
        switch source.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return true
        default: return false
        }
    }

    func locate() {
        guard active, manager == nil else { return }
        let source = CLLocationManager()
        manager = source
        source.desiredAccuracy = kCLLocationAccuracyBest
        source.distanceFilter = 2
        source.headingFilter = 3
        source.delegate = self
        if source.authorizationStatus == .notDetermined {
            source.requestWhenInUseAuthorization()
        } else { locationManagerDidChangeAuthorization(source) }
    }

    func locationManagerDidChangeAuthorization(_ source: CLLocationManager) {
        guard active, source === manager else { return }
        switch source.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            source.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { source.startUpdatingHeading() }
        default:
            source.stopUpdatingLocation()
            source.stopUpdatingHeading()
            clearLocation("未授权定位 · 相对轨迹")
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard acceptsUpdates(from: manager) else { return }
        clearLocation("定位暂不可用 · 相对轨迹")
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
        guard acceptsUpdates(from: manager), origin != nil, (0...35).contains(heading.headingAccuracy),
              (-1..<Self.fixLifetime).contains(-heading.timestamp.timeIntervalSinceNow) else { return }
        let degrees = heading.trueHeading >= 0 ? heading.trueHeading : heading.magneticHeading
        guard (0..<360).contains(degrees) else { return }
        let offset = degrees * .pi / 180 - pose.angle
        // Keep fast turns responsive through AR yaw; only slowly correct compass drift.
        if let old = northOffset {
            let delta = atan2(sin(offset - old), cos(offset - old))
            if abs(delta) < 0.6 { northOffset = old + delta * 0.06 }
        } else { northOffset = offset }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard acceptsUpdates(from: manager), let point = locations.last else { return }
        updateLocation(point)
    }

    // Core Location can deliver a cached fix and then stop sending updates
    // indoors. Expire the original sample, not the time of its callback.
    func updateLocation(_ point: CLLocation) {
        let age = -point.timestamp.timeIntervalSinceNow
        guard active, (-1..<Self.fixLifetime).contains(age),
              CLLocationCoordinate2DIsValid(point.coordinate),
              (0..<Double(Int.max)).contains(point.horizontalAccuracy),
              fix.map({ point.timestamp > $0.timestamp }) ?? true else { return }
        fixExpiry?.cancel()
        fix = point
        locationStatus = "定位 ±\(Int(ceil(point.horizontalAccuracy))) 米"
        fixExpiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(Self.fixLifetime - max(0, age))) } catch { return }
            guard !Task.isCancelled, self?.fix === point else { return }
            self?.clearLocation("定位已过期 · 相对轨迹")
        }
        guard let angle = northOffset, point.horizontalAccuracy <= 12, origin != nil else { return }
        guard let (base, start) = gpsAnchor else { gpsAnchor = (point, pose.point); return }
        let distance = point.distance(from: base)
        guard distance > max(15, 2 * point.horizontalAccuracy) else { return }
        let a = base.coordinate, b = point.coordinate
        let bearing = atan2((b.longitude - a.longitude) * cos(a.latitude * .pi / 180), b.latitude - a.latitude) - angle
        let delta = start + distance * SIMD2(sin(bearing), cos(bearing)) - pose.point
        let error = simd_length(delta)
        // Ignore fixes inside the uncertainty radius, and jumps from poor indoor reception.
        if error > point.horizontalAccuracy && error < max(25, distance * 0.25) {
            correction += delta * min(0.08, 0.45 / error)
        }
    }

    func update(_ sample: CameraPose) {
        guard active, sample.tracked, sample.time - lastUpdate >= 0.1 else { return }
        lastUpdate = sample.time
        let raw = SIMD2(Double(sample.position.x), -Double(sample.position.z))
        if origin == nil { origin = raw }
        let position = raw - (origin ?? raw) + correction
        let forward = SIMD2(Double(sample.forward.x), -Double(sample.forward.z))
        let yaw = simd_length(forward) > 0.2 ? atan2(forward.x, forward.y) : pose.angle
        pose = TrailPose(point: position, angle: yaw)
        if let last = path.last, simd_distance(last, position) >= strideMeters {
            if path.count >= 2048 {
                path = path.enumerated().compactMap { $0.offset.isMultiple(of: 2) ? $0.element : nil }
                strideMeters = min(8, strideMeters * 1.5)
            }
            path.append(position)
        }
    }

    func lens(for frame: ARFrame, orientation: CGImagePropertyOrientation) -> TrailLens? {
        guard active, let origin, case .normal = frame.camera.trackingState else { return nil }
        let transform = frame.camera.transform
        let raw = MapPoint(Double(transform.columns.3.x), -Double(transform.columns.3.z))
        let offset = correction - origin
        survey.sample(frame, offset: offset)
        return TrailLens(transform: transform, intrinsics: frame.camera.intrinsics,
                         size: frame.camera.imageResolution, orientation: orientation, position: raw + offset)
    }

    func show(_ observations: [MapObject], age: TimeInterval) {
        guard active else { return }
        expiry?.cancel()
        objects = (-0.05..<1.5).contains(age) ? Array(observations.prefix(24)) : []
        guard !objects.isEmpty else { return }
        expiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(1.5 - max(0, age))) } catch { return }
            guard !Task.isCancelled else { return }
            self?.objects = []
        }
    }

    func record(_ boards: [BoardReading], at sample: TrailPose, lens: TrailLens? = nil,
                depthAt: (CGPoint) -> Float? = { _ in nil }) {
        guard active else { return }
        for board in boards {
            var pin = TrailPin(pose: sample, reading: board)
            let center = CGPoint(x: board.x, y: board.y)
            if let lens, let view = lens.direction(center) {
                pin.calibratedBearing = view.sight.angle
                if let measured = lens.measuredPoint(view, depth: depthAt(center)) {
                    pin.location = measured
                    pin.measured = true
                } else {
                    let ranges = survey.surfaces.compactMap {
                        $0.intersection(from: view.sight.origin, along: view.sight.ray, elevation: view.slope, height: lens.height)
                    }
                    if let t = ranges.min() { pin.location = view.sight.origin + view.sight.ray * t }
                }
            }
            if let index = pins.lastIndex(where: {
                guard $0.reading.key == board.key, simd_distance($0.pose.point, sample.point) < 14 else { return false }
                if let first = $0.location, let next = pin.location { return simd_distance(first, next) < 4 }
                return cos($0.bearing - pin.bearing) > 0.25
            }) {
                let old = pins[index]
                if pin.measured && !old.measured {
                    // Upgrade in place so a better fix never repeats the announcement.
                    pins[index].location = pin.location
                    pins[index].measured = true
                } else if old.location == nil {
                    let first = MapSight(origin: old.pose.point, angle: old.bearing)
                    let second = MapSight(origin: sample.point, angle: pin.bearing)
                    let intersection = old.calibratedBearing != nil && pin.calibratedBearing != nil ? first.crossing(second) : nil
                    if let estimate = pin.location ?? intersection { pins[index].location = estimate }
                }
                continue
            }
            pins.append(pin)
            pending.append((pin.id, pin.time))
            if pins.count > 256 {
                if selected == pins.first?.id { selected = nil }
                pins.removeFirst()
            }
            if pending.count > 12 { pending.removeFirst() }
        }
    }

    func select(_ id: UUID) {
        guard active else { return }
        selected = id
        pending.removeAll { $0.id == id }
    }

    func nextReport() -> String? {
        while !pending.isEmpty {
            let item = pending.removeFirst()
            if item.time.timeIntervalSinceNow > -12, let pin = pins.first(where: { $0.id == item.id }) {
                let prefix = item.time.timeIntervalSinceNow < -3 ? "刚才，" : ""
                return prefix + pin.spoken(full: false)
            }
        }
        return nil
    }

    func end() {
        active = false
        expiry?.cancel()
        expiry = nil
        objects = []
        survey = TrailSurvey()
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        manager?.stopUpdatingHeading()
        manager = nil
        path = []
        pins = []
        pending = []
        origin = nil
        clearLocation("定位已停止")
        pose = TrailPose()
        correction = .zero
        selected = nil
    }
}

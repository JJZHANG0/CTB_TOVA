import SwiftUI
import CoreLocation
import simd

struct TrailView: View {
    @ObservedObject var map: TrailMap
    let read: (TrailPin) -> Void
    @Environment(\.dynamicTypeSize) private var type
    @State private var overview = false
    @State private var expanded = false
    @State private var showFix = false
    @State private var legend = false
    @State private var zoom = 1
    private let ranges = [4.0, 8, 16, 32]

    private var focus: TrailPin? {
        map.pins.first { $0.id == map.selected } ?? map.pins.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let header = type.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            header {
                Text("本次路线").font(.headline).accessibilityAddTraits(.isHeader)
                if !type.isAccessibilitySize { Spacer() }
                HStack(spacing: 0) {
                    mode("附近", false)
                    mode("全程", true)
                }.padding(3).background(trailBlue.opacity(0.08), in: Capsule())
                Button { legend.toggle() } label: {
                    Text(legend ? "收起" : "图例").font(.subheadline.bold()).foregroundStyle(TovaStyle.accent)
                        .frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel(legend ? "收起地图图例" : "查看地图图例")
            }
            TrailDrawing(map: map, overview: overview, radius: ranges[zoom], focused: focus?.id, read: read)
                .frame(height: overview ? 314 : 250)
                .overlay(alignment: .bottomTrailing) {
                    if !overview {
                        VStack(spacing: 0) {
                            zoomButton("plus", -1)
                            Divider().frame(width: 25)
                            zoomButton("minus", 1)
                        }.background(.white, in: RoundedRectangle(cornerRadius: 12))
                            .shadow(color: navy.opacity(0.15), radius: 4, y: 1).padding(7)
                    }
                }
                .background(.white).clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(facadeEdge.opacity(0.55)))
            if legend { TrailLegend().padding(.horizontal, -12) }
            header {
                Button { showFix.toggle() } label: {
                    Label(map.locationStatus, systemImage: "location").font(.subheadline).frame(minHeight: 44)
                }.disabled(map.fix == nil)
                    .accessibilityHint(map.fix == nil ? "" : showFix ? "收起经纬度" : "查看经纬度")
                if !type.isAccessibilitySize { Spacer() }
                Text("地标与标牌 \(map.pins.count)").font(.caption.monospacedDigit())
            }
            if showFix, let fix = map.fix {
                Text(String(format: "纬度 %.5f   经度 %.5f", fix.coordinate.latitude, fix.coordinate.longitude))
                    .font(.caption.monospacedDigit())
            }
            if let pin = focus {
                row(pin)
                if map.pins.count > 1 {
                    DisclosureGroup("全部标牌与地标", isExpanded: $expanded) {
                        if expanded {
                            LazyVStack {
                                ForEach(map.pins.reversed()) { item in row(item) }
                            }
                        }
                    }
                }
            } else {
                Text("开启语音播报后会自动读出标牌和店招，点图钉可重听。").font(.subheadline)
            }
            Text("实心表示深度测距，虚线边框表示估算，虚线连线只表示方向。空白处不代表可通行。暂停、结束或退到后台即清空。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: map.fix == nil) { _, unavailable in
            if unavailable { showFix = false }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14).padding(.bottom, 14)
        .background(.white, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(navy.opacity(0.14)))
        .environment(\.colorScheme, .light)
    }

    private func mode(_ title: String, _ full: Bool) -> some View {
        Button { overview = full } label: {
            Text(title).font(.subheadline.bold()).frame(minWidth: 52, minHeight: 44)
                .foregroundStyle(overview == full ? Color.white : navy)
                .background(overview == full ? TovaStyle.accent : .clear, in: Capsule())
        }.accessibilityAddTraits(overview == full ? .isSelected : [])
    }

    private func zoomButton(_ symbol: String, _ change: Int) -> some View {
        let enabled = ranges.indices.contains(zoom + change)
        return Button { if enabled { zoom += change } } label: {
            Image(systemName: symbol).font(.body.bold()).frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(change < 0 ? "放大附近地图" : "缩小附近地图").disabled(!enabled).opacity(enabled ? 1 : 0.3)
    }

    private func row(_ pin: TrailPin) -> some View {
        Button { read(pin) } label: {
            HStack(spacing: 12) {
                TrailGlyph(kind: pin.reading.shop ? .shop : .sign, placement: pin.placement).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(pin.time, style: .time)
                        Text(pin.placement.rawValue).fontWeight(.semibold)
                    }.font(.caption).foregroundStyle(.secondary)
                    Text(map.selected == pin.id ? pin.message : pin.summary).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "speaker.wave.2").accessibilityHidden(true)
            }.frame(minHeight: 48).contentShape(Rectangle())
        }.accessibilityHint("重读当时看到的内容")
    }
}

// All layers share a single transform. A sight line without a range is
// deliberately drawn in screen points, independent of the metre scale.
private struct TrailPlot {
    let center: MapPoint
    let scale: Double
    let rotation: Double
    let size: CGSize

    static func rotate(_ v: MapPoint, _ a: Double) -> MapPoint {
        MapPoint(v.x*cos(a) + v.y*sin(a), v.x*sin(a) - v.y*cos(a))
    }

    init(_ map: TrailMap, size: CGSize, overview: Bool, radius: Double) {
        self.size = size
        let angle = map.northOffset ?? 0
        rotation = angle
        let user = Self.rotate(map.pose.point, angle)
        if overview {
            var low = user, high = user
            func include(_ p: MapPoint) {
                let q = Self.rotate(p, angle)
                low = simd_min(low, q)
                high = simd_max(high, q)
            }
            map.path.forEach(include)
            for pin in map.pins { include(pin.location ?? pin.pose.point) }
            for edge in map.survey.surfaces { include(edge.a); include(edge.b) }
            for item in map.objects { if let point = item.point { include(point) } }
            center = (low + high) / 2
            let margin = map.pins.contains(where: { $0.location == nil }) ? 132.0 : 88.0
            scale = max(0.01, min((size.width-margin)/max(8, high.x-low.x), (size.height-max(108, margin))/max(8, high.y-low.y)))
        } else {
            center = user
            scale = max(1, min(size.width, size.height) / (2 * radius))
        }
    }

    func point(_ position: MapPoint) -> CGPoint {
        let v = (Self.rotate(position, rotation) - center) * scale
        return CGPoint(x: size.width / 2 + v.x, y: size.height / 2 + v.y)
    }

    func bearing(_ sight: MapSight, length: Double) -> CGPoint {
        let p = point(sight.origin)
        let a = sight.angle + rotation
        return CGPoint(x: p.x + sin(a)*length, y: p.y - cos(a)*length)
    }

    struct Marker: Identifiable {
        let pin: TrailPin
        var id: UUID { pin.id }
        let point: CGPoint
        let label: CGPoint?
    }

    func markers(_ pins: [TrailPin], user: CGPoint, focused: UUID?, overview: Bool) -> [Marker] {
        var output = [Marker]()
        let area = CGRect(origin: .zero, size: size)
        var occupied = [CGRect(x: user.x-20, y: user.y-20, width: 40, height: 40)]
        if !overview { occupied.append(CGRect(x: size.width-48, y: size.height-90, width: 48, height: 90)) }
        let sorted = pins.filter { $0.id == focused } + pins.reversed().filter { $0.id != focused }
        for pin in sorted {
            let sight = MapSight(origin: pin.pose.point, angle: pin.bearing)
            // Only direction-only markers may slide along their ray. Keep
            // ranged pins at their measured position, even across zoom levels.
            let candidates: [CGPoint]
            if let position = pin.location {
                candidates = [point(position)]
            } else {
                candidates = (overview ? [50.0, 84] : [66.0, 102, 50]).map { bearing(sight, length: $0) }
            }
            for q in candidates {
                let icon = CGRect(x: q.x-14, y: q.y-14, width: 28, height: 28)
                guard area.contains(icon), !occupied.contains(where: { $0.intersects(icon) }) else { continue }
                occupied.append(icon)
                output.append(Marker(pin: pin, point: q, label: nil))
                break
            }
            if output.count == 16 { break }
        }
        return output.map { marker in
            let q = marker.point
            let width = CGFloat(min(6, marker.pin.reading.text.count)) * 12 + 10
            for dy in [25.0, -25] {
                let text = CGRect(x: q.x-width/2, y: q.y+dy-9, width: width, height: 18)
                if area.contains(text), !occupied.contains(where: { $0.intersects(text) }) {
                    occupied.append(text)
                    return Marker(pin: marker.pin, point: q, label: CGPoint(x: q.x, y: q.y+dy))
                }
            }
            return marker
        }
    }
}

struct TrailDrawing: View {
    @ObservedObject var map: TrailMap
    let overview: Bool
    let radius: Double
    let focused: UUID?
    let read: (TrailPin) -> Void

    private var heading: String {
        guard let north = map.northOffset else { return "相对朝向" }
        let degrees = (Int(((map.pose.angle + north) * 180 / .pi).rounded()) % 360 + 360) % 360
        return "↑ 北  ·  朝向 \(degrees)°"
    }

    var body: some View {
        GeometryReader { proxy in
            let plot = TrailPlot(map, size: proxy.size, overview: overview, radius: radius)
            let me = plot.point(map.pose.point)
            let markers = plot.markers(map.pins, user: me, focused: focused, overview: overview)
            let objects = map.objects
            let columns = map.survey.surfaces.filter(\.columnLike)
            ZStack {
                Canvas { ctx, _ in
                    background(&ctx, plot, markers, objects)
                }.accessibilityHidden(true)
                ForEach(columns.indices, id: \.self) { i in
                    TrailGlyph(kind: .column, placement: .estimated).position(plot.point(columns[i].center))
                }
                ForEach(objects.indices, id: \.self) { i in
                    let item = objects[i]
                    TrailGlyph(kind: item.kind, size: overview ? 18 : 22, placement: item.placement)
                        .position(item.point.map(plot.point) ?? plot.bearing(item.sight, length: overview ? 30 : 54))
                }
                ForEach(markers) { marker in
                    let pin = marker.pin
                    if let label = marker.label {
                        Text(String(pin.reading.text.prefix(6))).font(.system(size: 12, weight: .semibold))
                            .lineLimit(1).padding(.horizontal, 4).background(.white.opacity(0.92), in: Capsule())
                            .accessibilityHidden(true).allowsHitTesting(false).position(label)
                    }
                    Button { read(pin) } label: {
                        TrailGlyph(kind: pin.reading.shop ? .shop : .sign, size: 27, placement: pin.placement)
                            .overlay(Circle().stroke(navy, lineWidth: map.selected == pin.id ? 2 : 0).padding(-3))
                            .frame(width: 44, height: 44).contentShape(Circle())
                    }.accessibilityLabel("重读，" + pin.placement.rawValue + "，" + pin.message).position(marker.point)
                }
                TrailArrow().rotationEffect(.radians(map.pose.angle + plot.rotation))
                    .position(me).accessibilityLabel("我的位置，" + heading).allowsHitTesting(false)
            }
            .overlay(alignment: .topLeading) {
                Text(heading).font(.caption.bold()).padding(5).background(.white.opacity(0.92), in: Capsule()).padding(5)
            }
            .overlay(alignment: .bottomLeading) {
                let metres = [1,2,5,10,20,50,100,200,500,1000,2000].last { Double($0)*plot.scale <= 62 } ?? 1
                VStack(spacing: 1) {
                    Text("\(metres) 米").font(.caption2.bold())
                    Rectangle().frame(width: CGFloat(metres)*plot.scale, height: 2)
                }.padding(5).background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 5)).padding(5)
            }
        }.background(.white).foregroundStyle(navy).clipped()
    }

    private func background(_ ctx: inout GraphicsContext, _ plot: TrailPlot, _ markers: [TrailPlot.Marker], _ objects: [MapObject]) {
        var walls = Path()
        for wall in map.survey.surfaces where !wall.columnLike {
            walls.move(to: plot.point(wall.a))
            walls.addLine(to: plot.point(wall.b))
        }
        let thickness = min(12, max(4, plot.scale * 0.55))
        ctx.stroke(walls, with: .color(facadeEdge), style: StrokeStyle(lineWidth: thickness+2, lineCap: .square))
        ctx.stroke(walls, with: .color(facadeFill), style: StrokeStyle(lineWidth: thickness, lineCap: .square))
        let me = plot.point(map.pose.point)
        let direction = map.pose.angle + plot.rotation - .pi/2
        var sector = Path()
        sector.move(to: me)
        sector.addArc(center: me, radius: 62, startAngle: .radians(direction-0.54), endAngle: .radians(direction+0.54), clockwise: false)
        sector.closeSubpath()
        ctx.fill(sector, with: .radialGradient(Gradient(colors: [trailBlue.opacity(0.23), trailBlue.opacity(0.015)]), center: me, startRadius: 8, endRadius: 62))
        if let start = map.path.first {
            let p = plot.point(start)
            var route = Path()
            route.move(to: p)
            for v in map.path.dropFirst() { route.addLine(to: plot.point(v)) }
            route.addLine(to: me)
            ctx.stroke(route, with: .color(.white), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            ctx.stroke(route, with: .color(trailBlue), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x-5, y: p.y-5, width: 10, height: 10)), with: .color(trailBlue))
        }
        var rays = Path()
        for marker in markers where marker.pin.location == nil {
            rays.move(to: plot.point(marker.pin.pose.point))
            rays.addLine(to: marker.point)
        }
        for item in objects where item.point == nil {
            rays.move(to: plot.point(item.sight.origin))
            rays.addLine(to: plot.bearing(item.sight, length: overview ? 30 : 54))
        }
        ctx.stroke(rays, with: .color(navy.opacity(0.6)), style: StrokeStyle(lineWidth: 1.4, dash: [4,3]))
    }
}

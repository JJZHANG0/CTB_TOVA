import SwiftUI

extension MapKind {
    var tint: Color {
        switch self {
        case .person: return Color(red: 1, green: 0.8, blue: 0.02)
        case .shop: return Color(red: 0.96, green: 0.41, blue: 0.08)
        case .sign, .plant: return Color(red: 0, green: 0.55, blue: 0.41)
        case .column, .wall: return Color(red: 0.40, green: 0.47, blue: 0.57)
        case .nonMotorVehicle, .motorVehicle: return Color(red: 0.23, green: 0.35, blue: 0.65)
        case .light, .hydrant, .dog: return Color(red: 0.84, green: 0.28, blue: 0.16)
        default: return Color(red: 0.46, green: 0.34, blue: 0.73)
        }
    }
}

let trailBlue = Color(red: 0.04, green: 0.43, blue: 0.98)
let facadeFill = Color(red: 0.89, green: 0.91, blue: 0.94)
let facadeEdge = Color(red: 0.65, green: 0.71, blue: 0.79)

struct TrailArrow: View {
    var body: some View {
        Image(systemName: "location.north.fill").font(.system(size: 20, weight: .bold))
            .foregroundStyle(.white).frame(width: 34, height: 34)
            .background(trailBlue, in: Circle()).overlay(Circle().stroke(.white, lineWidth: 2.5))
            .shadow(color: trailBlue.opacity(0.36), radius: 3, y: 2)
    }
}

struct TrailGlyph: View {
    let kind: MapKind
    var size: CGFloat = 25
    var placement: MapPlacement? = nil

    private var outlined: Bool { placement == .directionOnly || placement == .estimated }

    var body: some View {
        Group {
            switch kind {
            case .person:
                Circle().fill(kind.tint).overlay(Circle().stroke(Color(red: 0.57, green: 0.36, blue: 0), lineWidth: 1.3))
                    .frame(width: 11, height: 11).padding(1.5).background(.white, in: Circle())
            case .column:
                RoundedRectangle(cornerRadius: 3).fill(facadeFill)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(kind.tint, style: StrokeStyle(lineWidth: 1.7, dash: [4,2])))
                    .frame(width: 16, height: 16)
            case .wall:
                RoundedRectangle(cornerRadius: 2).fill(facadeFill)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(facadeEdge))
                    .frame(width: 28, height: 11).rotationEffect(.degrees(-25))
            default:
                Image(systemName: kind.style.symbol).font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(outlined ? kind.tint : .white).frame(width: size, height: size)
                    .background(outlined ? Color.white : kind.tint, in: Circle())
                    .overlay {
                        if placement == .estimated {
                            Circle().fill(kind.tint.opacity(0.10))
                                .overlay(Circle().strokeBorder(kind.tint, style: StrokeStyle(lineWidth: 2, dash: [4, 2])))
                        } else {
                            Circle().strokeBorder(outlined ? kind.tint : .white, lineWidth: 1.6)
                        }
                    }
            }
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(kind.style.name + (placement.map { "，" + $0.rawValue } ?? ""))
    }
}

struct TrailLegend: View {
    @Environment(\.dynamicTypeSize) private var type
    private let road: [MapKind] = [.nonMotorVehicle, .motorVehicle, .bench, .hydrant, .light, .dog]
    private let home: [MapKind] = [.phone, .computer, .chair, .table, .sofa, .plant, .backpack, .suitcase, .bottle, .cup]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("TOVA").font(.headline.bold()).tracking(2).foregroundStyle(trailBlue)
                Spacer()
                Text("二维相对地图").font(.subheadline).foregroundStyle(.secondary)
            }
            Text("地图标识速查").font(.title.bold()).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: type.isAccessibilitySize ? 2 : 4), spacing: 12) {
                key("本人朝向") { TrailArrow() }
                key("行人") { TrailGlyph(kind: .person) }
                key("已走路线") { Capsule().fill(trailBlue).frame(width: 30, height: 4) }
                key("仅知方向") {
                    Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: 32, y: 0)) }
                        .stroke(Color.gray, style: StrokeStyle(lineWidth: 2, dash: [4,3])).frame(width: 32, height: 1)
                }
            }.padding(.vertical, 10).background(trailBlue.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
            HStack(spacing: 4) {
                ForEach([MapPlacement.measured, .estimated, .directionOnly], id: \.self) { placement in
                    key(placement.rawValue) { TrailGlyph(kind: .shop, size: 29, placement: placement) }
                }
            }
            Text("实心图标表示已用深度测距。虚线边框表示估算位置。空心图标连着虚线时，只能判断当时的方向，线长与距离无关。")
            section("地点和建筑", [.shop, .sign, .wall, .column], columns: 4)
            section("道路与常见障碍", road)
            Text("本图将自行车、摩托车和电瓶车归为“非机动车”。汽车、卡车和公交车等统一归为“机动车”，不区分燃油和电动。")
                .foregroundStyle(.secondary)
            section("日常物品", home)
            Divider()
            Text("灰色立面和疑似柱体是估计，行人黄点会随画面消失。信号灯图标不表示灯色。")
            Text("台阶、坑洞和玻璃门等可能漏检。空白处不代表安全可通行。").fontWeight(.semibold)
        }.font(.footnote).foregroundStyle(navy).padding(20).background(.white)
    }

    private func section(_ title: String, _ items: [MapKind], columns: Int = 2) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: type.isAccessibilitySize ? 1 : columns), spacing: 12) {
                ForEach(items, id: \.self) { item in
                    if columns == 4 {
                        key(item.style.name.replacingOccurrences(of: " / ", with: "·")) { TrailGlyph(kind: item, size: 29) }
                    } else {
                        HStack(spacing: 6) {
                            TrailGlyph(kind: item, size: 27).accessibilityHidden(true)
                            Text(item.style.name).font(.subheadline)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func key<Glyph: View>(_ name: String, @ViewBuilder icon: () -> Glyph) -> some View {
        VStack(spacing: 5) {
            icon().frame(height: 34).accessibilityHidden(true)
            Text(name).font(.caption).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity)
    }
}

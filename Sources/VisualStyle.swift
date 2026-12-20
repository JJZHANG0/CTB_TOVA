import SwiftUI

let navy = Color(red: 23/255, green: 39/255, blue: 68/255)

/// Shared with the printed wordmark. Keep secondary text dark enough to read
/// on both the grouped canvas and the white controls.
enum TovaStyle {
    static let canvas = Color(red: 243/255, green: 246/255, blue: 250/255)
    static let muted = Color(red: 78/255, green: 95/255, blue: 117/255)
    static let teal = Color(red: 0, green: 104/255, blue: 96/255)
    static let accent = Color(red: 27/255, green: 82/255, blue: 186/255)
    static let mint = Color(red: 128/255, green: 246/255, blue: 218/255)
    static let coral = Color(red: 169/255, green: 52/255, blue: 33/255)
    static let night = LinearGradient(colors: [navy, Color(red: 0.085, green: 0.24, blue: 0.37)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension View {
    func tovaPanel(padding: CGFloat = 18) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct PrimaryAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var fill = TovaStyle.accent
    var ink = Color.white

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline)
            .multilineTextAlignment(.center)
            .padding(.vertical, 12).padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(ink)
            .background(fill, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .contentShape(Rectangle()).opacity(!enabled ? 0.56 : configuration.isPressed ? 0.76 : 1)
    }
}

/// A stylized field of view, never live sensor data. It is decoration only.
struct VoiceField: View {
    var body: some View {
        Canvas { context, size in
            let radius = min(size.height * 0.43, size.width * 0.34)
            let center = CGPoint(x: size.width * 0.84, y: size.height * 0.43)
            for scale in [0.52, 0.85, 1.18, 1.51] {
                let r = radius * scale
                let rect = CGRect(x: center.x - r, y: center.y - r, width: 2*r, height: 2*r)
                context.stroke(Path(ellipseIn: rect), with: .color(TovaStyle.mint.opacity(0.16)), lineWidth: 1)
            }
            var beam = Path()
            beam.move(to: center)
            beam.addArc(center: center, radius: radius * 1.54, startAngle: .degrees(-125), endAngle: .degrees(-18), clockwise: false)
            beam.closeSubpath()
            context.fill(beam, with: .radialGradient(
                Gradient(colors: [TovaStyle.mint.opacity(0.36), TovaStyle.mint.opacity(0)]),
                center: center, startRadius: 0, endRadius: radius * 1.5))
            let bars: [CGFloat] = [6, 16, 32, 12, 24, 14, 6]
            for (i, h) in bars.enumerated() {
                let x = center.x + CGFloat(i - 3) * 6
                context.fill(Path(roundedRect: CGRect(x: x - 1.75, y: center.y - h / 2, width: 3.5, height: h), cornerRadius: 2),
                             with: .color(TovaStyle.mint))
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

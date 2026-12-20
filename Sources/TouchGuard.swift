import SwiftUI

@MainActor
final class TouchGuard: ObservableObject {
    enum Mode: Equatable {
        case manual
        case timed(UUID)
    }

    @Published private(set) var mode: Mode?
    var locked: Bool { mode != nil }
    var manual: Bool { mode == .manual }
    let haptics = GuardHaptics()

    func lock() {
        guard !locked else { return }
        mode = .manual
        haptics.confirm()
    }

    // A timed shield must always offer a touch escape, even without a microphone.
    func lockForSession(_ session: UUID) {
        guard !locked else { return }
        mode = .timed(session)
    }

    func unlock() {
        haptics.cancelAll()
        mode = nil
    }
}

struct TouchGuardCard: View {
    @ObservedObject var guardState: TouchGuard
    let ready: Bool
    let waiting: Bool
    let needsPermission: Bool
    let enableStandby: () -> Void
    let lock: () -> Void

    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @State private var pressedAt: Date?
    @State private var accessibleStart: Date?
    private static let duration: TimeInterval = 3

    private var canEnable: Bool { !ready && !waiting && !needsPermission }

    var body: some View {
        if guardState.locked {
            panel
        } else if ready {
            panel
                .onLongPressGesture(minimumDuration: Self.duration, maximumDistance: 28) {
                    guard phase == .active, accessibleStart == nil else { return }
                    lock()
                    resetHold()
                } onPressingChanged: { touching in
                    guard accessibleStart == nil else { return }
                    if touching && phase == .active {
                        pressedAt = Date()
                        guardState.haptics.begin()
                    } else { resetHold() }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("锁屏防误触")
                .accessibilityValue(accessibleStart == nil ? "未锁定" : "正在锁定")
                .accessibilityHint(accessibleStart == nil
                    ? "轻点两下开始三秒倒计时，三次短震后长震表示锁定。再次轻点两下可取消。叫我后说解锁，可恢复触控。"
                    : "再次轻点两下取消锁定。")
                .accessibilityAction {
                    if accessibleStart != nil { resetHold() }
                    else if phase == .active {
                        accessibleStart = Date()
                        guardState.haptics.begin()
                    }
                }
                .task(id: accessibleStart) {
                    guard let start = accessibleStart else { return }
                    do { try await Task.sleep(for: .seconds(Self.duration)) }
                    catch { return }
                    guard phase == .active, accessibleStart == start else { return }
                    lock()
                    resetHold()
                }
                .onChange(of: phase) { _, state in if state != .active { resetHold() } }
                .onDisappear { resetHold() }
                .id(phase == .active)
        } else if canEnable {
            Button(action: enableStandby) { panel }
                .buttonStyle(.plain)
                .accessibilityLabel("开启语音待命")
                .accessibilityHint("语音就绪后，可按住这张卡片锁定触控。")
        } else {
            panel.accessibilityElement(children: .combine)
        }
    }

    private func resetHold() {
        pressedAt = nil
        accessibleStart = nil
        guardState.haptics.cancelHold()
    }

    private var detail: String {
        if guardState.locked { return "仅支持语音操作，画面继续更新。\n说「托瓦，解锁」恢复触控。" }
        if needsPermission { return "请先允许麦克风和语音识别，才能用语音解锁。" }
        if !ready { return waiting ? "语音就绪后，按住整张卡片 3 秒即可锁定。" : "点按这张卡片开启语音待命，就绪后长按 3 秒即可锁定。" }
        return "每秒短震一次，长震表示已锁定。\n说「托瓦，解锁」恢复触控。"
    }

    private func headline(elapsed: Double) -> String {
        if guardState.locked { return "已锁定触控" }
        if needsPermission { return "需要语音权限" }
        if !ready { return waiting ? "等待语音就绪" : "开启语音待命" }
        if pressedAt == nil && accessibleStart == nil { return "按住 3 秒锁定" }
        let seconds = max(1, Int(ceil(Self.duration - elapsed)))
        return accessibleStart == nil ? "继续按住 · \(seconds) 秒" : "\(seconds) 秒后锁定"
    }

    private var panel: some View {
        let start = accessibleStart ?? pressedAt
        let locked = guardState.locked
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return TimelineView(.animation(minimumInterval: reduceMotion ? 0.2 : 1 / 30, paused: start == nil)) { context in
            let elapsed = start.map { max(0, context.date.timeIntervalSince($0)) } ?? 0
            let count = locked ? 4 : start == nil ? 0 : min(3, 1 + Int(elapsed))
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("锁屏防误触", systemImage: locked ? "lock.shield.fill" : "lock.shield")
                        .font(.title3.bold()).foregroundStyle(TovaStyle.teal)
                    Spacer(minLength: 0)
                    if !type.isAccessibilitySize {
                        HStack(spacing: 5) {
                            ForEach(0..<4, id: \.self) { i in
                                Capsule().fill(TovaStyle.teal.opacity(i < count ? 1 : 0.24))
                                    .frame(width: i == 3 ? 28 : 8, height: 8)
                            }
                        }.accessibilityHidden(true)
                    }
                }
                Text(headline(elapsed: elapsed)).font(.title.bold().monospacedDigit()).foregroundStyle(navy)
                Text(detail).font(.body).foregroundStyle(navy.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
            .padding(20)
            .background {
                Color(red: 0.886, green: 0.966, blue: 0.95)
                    .overlay(alignment: .leading) {
                        if start != nil && !reduceMotion {
                            GeometryReader { proxy in
                                TovaStyle.teal.opacity(0.13)
                                    .frame(width: proxy.size.width * min(1, elapsed / Self.duration))
                            }
                        }
                    }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(TovaStyle.teal.opacity(start == nil ? 0.20 : 0.85), lineWidth: start == nil ? 1 : 2))
            .contentShape(Rectangle())
        }
        .contentShape(Rectangle())
    }
}

/// A sibling of the app's hosting view intercepts touches above UIKit's native
/// tab bar. No presentation, screenshot, brightness setting or camera restart.
struct TouchGuardShield: UIViewRepresentable {
    let locked: Bool
    let risk: String

    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.isUserInteractionEnabled = false
        return anchor
    }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.update(locked: locked, risk: risk)
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) { anchor.removeShield() }

    final class Anchor: UIView {
        private var locked = false
        private let shield = UIView()
        private weak var content: UIView?
        private var interaction = true
        private var hiddenFromAccessibility = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if shield.superview !== window { removeShield() }
            if locked { installShield() }
        }

        func update(locked: Bool, risk: String) {
            self.locked = locked
            shield.accessibilityValue = risk.isEmpty ? nil : risk
            if locked { installShield() }
            else { removeShield() }
        }

        private func installShield() {
            guard shield.superview == nil, let window, let root = window.rootViewController?.viewIfLoaded else { return }
            content = root
            interaction = root.isUserInteractionEnabled
            hiddenFromAccessibility = root.accessibilityElementsHidden
            shield.frame = window.bounds
            shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            shield.backgroundColor = UIColor(white: 0, alpha: 0.36)
            shield.isAccessibilityElement = true
            shield.accessibilityTraits = .staticText
            shield.accessibilityViewIsModal = true
            shield.accessibilityIdentifier = "touchGuardShield"
            shield.accessibilityLabel = "已开启锁屏防误触。仅支持语音操作。"
            shield.accessibilityHint = "叫我后说解锁，可恢复触控。语音无响应时，回到主屏幕再打开本应用。"
            window.addSubview(shield)
            root.isUserInteractionEnabled = false
            root.accessibilityElementsHidden = true
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .screenChanged, argument: shield)
            }
        }

        func removeShield() {
            guard shield.superview != nil else { return }
            content?.isUserInteractionEnabled = interaction
            content?.accessibilityElementsHidden = hiddenFromAccessibility
            content = nil
            shield.removeFromSuperview()
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .screenChanged, argument: nil)
            }
        }
    }
}

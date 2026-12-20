import SwiftUI

/// An optional reference available from Settings after hands-free launch.
struct Onboarding: View {
    static var instructions: String { PromptCatalog.guide(5)?.text ?? "手机可以横放或竖放。固定在胸前，后置摄像头朝正前方。" }
    @Environment(\.dismiss) private var dismiss
    @AppStorage("speech") private var speech = true
    let replay: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(Self.instructions).font(.title3)
                Button("重听佩戴说明", action: replay)
                    .buttonStyle(PrimaryAction()).disabled(!speech)
            }.frame(maxWidth: 620, alignment: .leading).padding(24)
                .frame(maxWidth: .infinity)
        }
        .navigationTitle("胸前佩戴说明")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
    }
}

struct WelcomeQuestions: View {
    @StateObject private var speaker = SpeechOutput()
    let finish: (Bool, String, Int) -> Void
    @State private var step = 0
    @State private var voice = UserDefaults.standard.object(forKey: "automaticVoice") as? Bool ?? true
    @State private var level = UserDefaults.standard.string(forKey: "defaultLevel") ?? "标准"
    @State private var delay = UserDefaults.standard.object(forKey: "touchLockSeconds") as? Int ?? 60
    @AccessibilityFocusState private var focused: Bool

    private var question: String {
        switch step {
        case 0: return "你想怎么提问？"
        case 1: return "希望听到多少细节？"
        case 2: return "多久后自动锁定？"
        default: return "准备好开始了吗？"
        }
    }

    private var hint: String {
        switch step {
        case 0: return "待命时可以说“托瓦，前面有什么”，或单独说英文 TOVA，听到应声后提问。也可以点按按钮再说话。"
        case 1: return "选择环境描述的详细程度。开启语音播报后，标牌和店招会自动读出。想再听一次，可以说“托瓦，重读路牌”。"
        case 2: return "停留在空间页时，感知可继续运行并自动锁定触控。长按解锁按钮两秒即可恢复。"
        default: return "把后置摄像头朝前，点“开始感知”。允许定位可辅助校准路线，拒绝后仍可查看相对轨迹。地图只供参考，不能判断能否通行。暂停、结束或切到后台，地图就会清空。"
        }
    }

    private var choices: [String] {
        switch step {
        case 0: return ["语音唤醒", "点按提问"]
        case 1: return ["简洁", "标准", "详细"]
        case 2: return ["1 分钟", "2 分钟", "不自动锁定"]
        default: return []
        }
    }

    private var selected: String {
        switch step {
        case 0: return voice ? "语音唤醒" : "点按提问"
        case 1: return level
        case 2: return delay == 60 ? "1 分钟" : delay == 120 ? "2 分钟" : "不自动锁定"
        default: return ""
        }
    }

    private func read() {
        let options = choices.isEmpty ? "" : "选项有" + choices.joined(separator: "，") + "。当前选择" + selected + "。"
        speaker.readLocal(question + hint + options)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("TOVA  /  初次使用").font(.headline)
                    Spacer()
                    Text("\(step + 1) / 4").monospacedDigit()
                }
                ProgressView(value: Double(step + 1), total: 4).tint(navy)
                Image(systemName: ["waveform", "speaker.wave.2", "lock.shield", "map"][step])
                    .font(.largeTitle).foregroundStyle(TovaStyle.teal).padding(.top, 8).accessibilityHidden(true)
                Text(question).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader).accessibilityFocused($focused)
                Text(hint).font(.title3).lineSpacing(5)
                ForEach(choices, id: \.self) { choice in
                    Button {
                        switch step {
                        case 0: voice = choice == "语音唤醒"
                        case 1: level = choice
                        default: delay = choice == "1 分钟" ? 60 : choice == "2 分钟" ? 120 : 0
                        }
                    } label: {
                        HStack {
                            Text(choice).font(.headline)
                            Spacer()
                            Image(systemName: choice == selected ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
                        }.padding(16).background(navy.opacity(choice == selected ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 14))
                    }.accessibilityAddTraits(choice == selected ? .isSelected : [])
                }
                Button(step == 3 ? "保存并继续" : "下一步") {
                    if step < 3 { step += 1 }
                    else { speaker.stop(); finish(voice, level, delay) }
                }.buttonStyle(PrimaryAction())
                HStack {
                    if step > 0 { Button { step -= 1 } label: { Text("上一步").frame(minHeight: 44) } }
                    Spacer()
                    Button(action: read) { Label("重听问题", systemImage: "speaker.wave.2").frame(minHeight: 44) }
                        .disabled(!SpeechOutput.isEnabled || PromptCatalog.volume == 0)
                }.frame(minHeight: 44)
            }.frame(maxWidth: 560).padding(26).frame(maxWidth: .infinity)
        }.foregroundStyle(navy)
        .id(step)
        .onDisappear { speaker.stop() }
        .onChange(of: step, initial: true) { _, _ in
            speaker.stop()
            focused = true
            if !UIAccessibility.isVoiceOverRunning { read() }
        }
    }
}

struct TouchShield: View {
    let voiceActive: Bool
    let risk: String
    let unlock: () -> Void
    @AccessibilityFocusState private var focused: Bool
    @State private var pressing = false

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    Label("感知中 · 已自动锁定", systemImage: "lock.fill")
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if !risk.isEmpty {
                        Label(risk, systemImage: "exclamationmark.triangle.fill")
                            .font(.headline).foregroundStyle(.yellow)
                    }
                    Text(pressing ? "继续按住即可解锁" : "长按 2 秒解锁")
                        .font(.title3.bold()).padding(.horizontal, 24).frame(minWidth: 216, minHeight: 76)
                        .background(pressing ? Color.white : TovaStyle.mint, in: RoundedRectangle(cornerRadius: 22))
                        .foregroundStyle(navy).contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration: 2, maximumDistance: 36, perform: unlock,
                                            onPressingChanged: { pressing = $0 })
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("已自动锁定，解锁触控")
                        .accessibilityHint("轻点两下即可恢复触控。")
                        .accessibilityAction { unlock() }
                        .accessibilityFocused($focused)
                    if voiceActive { Text("也可以说“托瓦，解除防误触”") }
                }
                .multilineTextAlignment(.center).foregroundStyle(.white).padding(20)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
        .background(navy.opacity(0.96).ignoresSafeArea())
        .contentShape(Rectangle()).accessibilityAddTraits(.isModal)
        .onAppear { focused = true }
    }
}

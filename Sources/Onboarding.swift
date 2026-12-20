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
    @State private var delay = 60
    @AccessibilityFocusState private var focused: Bool

    private var question: String {
        switch step {
        case 0: return "你想怎么提问？"
        case 1: return "希望听到多少细节？"
        case 2: return "多久后防止误触？"
        default: return "准备好开始了吗？"
        }
    }

    private var hint: String {
        switch step {
        case 0: return "语音待命时，说“托瓦，前面有什么”。也可以只在点按按钮后说话。"
        case 1: return "标牌和店招会自动读出。你还可以说“托瓦，重读路牌”。"
        case 2: return "感知中可自动锁住界面，语音照常使用。长按屏幕上的解锁按钮两秒即可解除。"
        default: return "把后置摄像头朝前，点“开始感知”。允许定位可辅助校准方向和路线。图钉只记录看到标牌时的方向，不能作为通行依据。暂停、结束或切到后台，地图就会清空。"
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
        speaker.readLocal(question + hint + choices.joined(separator: "，"))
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
                    .font(.system(size: 38)).padding(.top, 16).accessibilityHidden(true)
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
                            Image(systemName: choice == selected ? "checkmark.circle.fill" : "circle")
                        }.padding(16).background(navy.opacity(choice == selected ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 14))
                    }.accessibilityAddTraits(choice == selected ? .isSelected : [])
                }
                Button(step == 3 ? "进入空间助手" : "下一步") {
                    if step < 3 { step += 1 }
                    else { speaker.stop(); finish(voice, level, delay) }
                }.buttonStyle(PrimaryAction())
                HStack {
                    if step > 0 { Button("上一步") { step -= 1 } }
                    Spacer()
                    Button("重听问题", systemImage: "speaker.wave.2", action: read)
                }.frame(minHeight: 44)
            }.frame(maxWidth: 560).padding(26).frame(maxWidth: .infinity)
        }.foregroundStyle(navy)
        .onDisappear { speaker.stop() }
        .onChange(of: step, initial: true) { _, _ in
            focused = true
            if !UIAccessibility.isVoiceOverRunning { read() }
        }
    }
}

struct TouchShield: View {
    let voiceActive: Bool
    let unlock: () -> Void
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 24) {
                Image(systemName: "lock.fill").font(.largeTitle)
                Text("感知中 · 防误触已开启").font(.title2.bold())
                if voiceActive { Text("说“托瓦，解除防误触”") }
                Text("长按这里 2 秒解锁").font(.headline).padding(24)
                    .background(.white.opacity(0.18), in: Capsule())
                    .onLongPressGesture(minimumDuration: 2, maximumDistance: 36, perform: unlock)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { unlock() }
            }.multilineTextAlignment(.center).foregroundStyle(.white).padding()
        }.contentShape(Rectangle()).accessibilityAddTraits(.isModal)
    }
}

import SwiftUI

struct SpaceView: View {
    @ObservedObject var engine: Perception
    @ObservedObject var voice: Voice
    @ObservedObject var touchGuard: TouchGuard
    let permissionIssue: String?
    let sendsKeyframes: Bool
    let homeFocus: AccessibilityFocusState<Bool>.Binding
    let settings: () -> Void
    let wearGuide: () -> Void
    let enableStandby: () -> Void
    let lockTouches: () -> Void
    let run: (Command) -> Void

    @AppStorage("previewCorrection") private var correction: CameraPreviewCorrection = .automatic
    @AppStorage("speech") private var speech = true
    @AppStorage("volume") private var volume = 1.0
    @State private var configured = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.openURL) private var openURL
    private var canHear: Bool { speech && volume > 0 }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let wide = size.width > size.height && size.width >= 640 && !type.isAccessibilitySize
            ScrollView {
                VStack(alignment: .leading, spacing: wide ? 12 : 16) {
                    header
                    if !engine.riskText.isEmpty {
                        Label(engine.riskText, systemImage: "exclamationmark.triangle.fill")
                            .font(.headline).foregroundStyle(TovaStyle.coral).tovaPanel()
                            .accessibilityLabel("风险提醒，" + engine.riskText)
                    }
                    if wide {
                        Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 14) {
                            GridRow {
                                voicePanel(wide: true)
                                if engine.running {
                                    preview.gridCellUnsizedAxes(.vertical)
                                } else { startPanel(wide: true) }
                            }
                        }.frame(maxWidth: .infinity)
                    } else {
                        if engine.running && !type.isAccessibilitySize {
                            voiceStrip
                        } else { voicePanel(wide: false) }
                        if engine.running {
                            FittedCameraPreview(display: engine.display, correction: correction, viewport: size)
                        } else { startPanel(wide: false) }
                    }
                    if !engine.running { touchGuardCard }
                    if let issue = permissionIssue {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(issue)
                            Button("打开系统权限设置") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }.frame(minHeight: 44).foregroundStyle(TovaStyle.accent)
                        }.tovaPanel()
                    }
                    if !engine.proactiveText.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("出行提醒", systemImage: "signpost.right.fill").foregroundStyle(TovaStyle.teal)
                                .font(.headline).accessibilityAddTraits(.isHeader)
                            Text(engine.proactiveText)
                        }.tovaPanel()
                    }
                    if !engine.answerText.isEmpty { answer }
                    if engine.running {
                        liveControls
                        if let map = engine.trail {
                            TrailView(map: map) { engine.readPin($0) }.id(map.id)
                        }
                        touchGuardCard
                    }
                    if engine.running || engine.paused {
                        Button { run(.stop) } label: {
                            Label("结束本次感知", systemImage: "stop.circle").font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }.foregroundStyle(TovaStyle.coral)
                    }
                    support
                }
                .frame(maxWidth: wide ? 1060 : 720)
                .padding(.horizontal, 20).padding(.top, wide ? 6 : 12).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { configured = BackendAccess.isConfigured }
        .background(TovaStyle.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .foregroundStyle(navy)
    }

    private var touchGuardCard: some View {
        TouchGuardCard(guardState: touchGuard, ready: voice.readyForTouchGuard, waiting: voice.standbyEnabled || voice.oneShot,
                       needsPermission: permissionIssue != nil, enableStandby: enableStandby, lock: lockTouches)
    }

    private var header: some View {
        HStack(spacing: 10) {
            if !type.isAccessibilitySize {
                Image("Wordmark").resizable().scaledToFit().frame(width: 88).accessibilityHidden(true)
                Rectangle().fill(navy.opacity(0.20)).frame(width: 1, height: 19).accessibilityHidden(true)
            }
            Text("空间助手").font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("TOVA 空间助手").accessibilityAddTraits(.isHeader)
                .accessibilityFocused(homeFocus)
            Spacer(minLength: 0)
            if engine.running {
                Button { engine.pause() } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("暂停感知", systemImage: "pause.fill").fixedSize()
                        Image(systemName: "pause.fill").dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                    .font(.subheadline.bold()).padding(.horizontal, 12)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(.white, in: Capsule())
                }.accessibilityLabel("暂停感知")
            }
            Button(action: settings) {
                Image(systemName: "gearshape").font(.title3.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 46, height: 46).background(.white, in: Circle())
            }.accessibilityLabel("打开设置")
        }
    }

    private var voiceStatus: some View {
        let active = voice.standbyEnabled || voice.oneShot
        return Label(voice.status == "已关闭" ? "语音待命已关闭" : voice.status,
                     systemImage: active ? "waveform" : "mic.slash")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(active ? TovaStyle.mint : Color.white)
    }

    private var voiceGuidance: String {
        if permissionIssue != nil { return "需要语音权限" }
        if voice.commandWindow || voice.oneShot { return "请说，我在听" }
        if voice.canContinue { return "接着说，我在听" }
        return voice.standbyEnabled ? "叫我「托瓦」" : "点按下方提问"
    }

    private func voicePanel(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: wide ? 13 : 18) {
            voiceStatus
            if type.isAccessibilitySize { ask(compact: false) }
            if !type.isAccessibilitySize || voice.standbyEnabled || permissionIssue != nil {
                VStack(alignment: .leading, spacing: 7) {
                    Text(voiceGuidance).font(wide ? .title2.bold() : .title.bold())
                        .fixedSize(horizontal: false, vertical: true)
                    if !wide && !type.isAccessibilitySize && permissionIssue == nil {
                        Text(voice.canContinue || voice.commandWindow ? "不用再叫名字，直接问就好。" :
                                voice.standbyEnabled ? "也可以单独说英文 TOVA，听到应声后提问。" : "在设置里开启语音待命。")
                            .font(.subheadline).foregroundStyle(Color.white.opacity(0.87))
                    }
                }
            }
            if !type.isAccessibilitySize { ask(compact: false) }
        }
        .frame(maxWidth: .infinity, minHeight: wide ? 172 : nil, alignment: .leading)
        .padding(wide ? 18 : 21).foregroundStyle(.white)
        .background {
            ZStack {
                TovaStyle.night
                if type < .xxLarge { VoiceField() }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var voiceStrip: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                voiceStatus.fixedSize()
                Spacer(minLength: 0)
                ask(compact: true).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 10) { voiceStatus; ask(compact: false) }
        }
        .padding(.leading, 16).padding([.vertical, .trailing], 10)
        .foregroundStyle(.white).background(TovaStyle.night, in: RoundedRectangle(cornerRadius: 20))
    }

    private func ask(compact: Bool) -> some View {
        Button { voice.listenOnce() } label: {
            Label(voice.oneShot ? "取消聆听" : "说出问题", systemImage: voice.oneShot ? "stop.fill" : "mic.fill")
                .font(.headline).padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 46 : 54)
                .foregroundStyle(navy).background(.white, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
            .accessibilityHint(voice.oneShot ? "停止本次聆听。" : "直接提问，无需说唤醒词。询问周围时会打开摄像头。")
    }

    private func startPanel(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    cameraTitle.fixedSize()
                    Spacer(minLength: 8)
                    cameraState.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) { cameraTitle; cameraState }
            }
            Text(engine.paused ? "恢复后继续查看镜头前的环境。" : "查看前方的物品、方位和距离，留意环境变化。")
                .font(.body).foregroundStyle(TovaStyle.muted).fixedSize(horizontal: false, vertical: true)
            if configured || sendsKeyframes { onlineControl }
            Button { run(engine.paused ? .resume : .start) } label: {
                Label(engine.paused ? "恢复感知" : "开始感知", systemImage: "play.fill")
            }.buttonStyle(PrimaryAction())
        }
        .frame(minHeight: wide ? 168 : nil)
        .tovaPanel(padding: 20)
    }

    private var cameraTitle: some View {
        Label("空间感知", systemImage: "viewfinder")
            .font(.title3.bold()).accessibilityAddTraits(.isHeader)
    }
    private var cameraState: some View {
        Text(engine.paused ? "已暂停" : engine.status)
            .font(.subheadline.weight(.medium)).foregroundStyle(TovaStyle.muted)
    }
    private var onlineControl: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("在线空间理解", isOn: Binding(get: { sendsKeyframes }, set: { run(.cloudVision($0)) }))
                .frame(minHeight: 44).tint(TovaStyle.teal)
            Label(sendsKeyframes ? "会发送关键画面。可说「托瓦，关闭在线空间理解」。" : "开启后将向空间服务发送关键画面。",
                  systemImage: "lock.shield")
                .font(.subheadline).foregroundStyle(TovaStyle.muted)
        }
    }

    private var preview: some View {
        Color.black.overlay { CameraPreview(display: engine.display, correction: correction) }
            .clipShape(RoundedRectangle(cornerRadius: 22)).accessibilityHidden(true)
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(engine.answering ? (engine.handlingChat ? "正在回应" : "正在查看") : "最近答复",
                  systemImage: "waveform").font(.headline).foregroundStyle(TovaStyle.teal)
                .accessibilityAddTraits(.isHeader)
            Text(engine.answerText).font(.body).lineSpacing(4)
            if !engine.answering && (UIAccessibility.isVoiceOverRunning || canHear) {
                Button { engine.ask("重复上一条描述") } label: {
                    Label("重听答复", systemImage: "speaker.wave.2").frame(minHeight: 44)
                }.foregroundStyle(TovaStyle.accent)
            }
        }.tovaPanel()
    }

    private var liveControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(engine.status, systemImage: "viewfinder").font(.headline).accessibilityAddTraits(.isHeader)
            Toggle("播报环境变化", isOn: Binding(get: { engine.narrating }, set: engine.setNarration))
                .frame(minHeight: 44).tint(TovaStyle.teal)
                .accessibilityHint("开启后会主动留意行人灯、公交站牌、地铁导向和售票处。说安静一点可暂停。")
            Button { engine.ask("描述一下周围") } label: {
                Label("描述一下周围", systemImage: "speaker.wave.2")
            }.buttonStyle(PrimaryAction())
            if !engine.target.isEmpty {
                LabeledContent("正在寻找", value: engine.target)
                Button("结束寻找") { engine.cancelFind() }.frame(minHeight: 44).foregroundStyle(TovaStyle.accent)
            }
            if let time = engine.updated, engine.observation != engine.answerText {
                Divider()
                LabeledContent("最近观测", value: time.formatted(date: .omitted, time: .standard))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(TovaStyle.muted)
                Text(engine.observation)
            }
            if sendsKeyframes { Text(engine.cloudStatus).font(.subheadline).foregroundStyle(TovaStyle.muted) }
            if configured || sendsKeyframes { onlineControl }
        }.tovaPanel()
    }

    private var support: some View {
        VStack(spacing: 0) {
            Button { run(.help) } label: {
                supportLabel("听取使用方法", icon: "headphones", trailing: "play.circle")
            }.disabled(!canHear).opacity(canHear ? 1 : 0.55)
            Divider()
            Button(action: wearGuide) {
                supportLabel("胸前佩戴说明", icon: "person.crop.rectangle", trailing: "chevron.right")
            }
            Divider()
            NavigationLink {
                PrivacyPolicyView(speaker: engine.speaker)
            } label: {
                supportLabel("隐私政策", icon: "hand.raised", trailing: "chevron.right")
            }
        }.buttonStyle(.plain).padding(.horizontal, 18).tovaPanel(padding: 0)
    }

    private func supportLabel(_ text: String, icon: String, trailing: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 24).foregroundStyle(TovaStyle.teal).accessibilityHidden(true)
            Text(text).font(.body.weight(.medium))
            Spacer()
            Image(systemName: trailing).foregroundStyle(TovaStyle.muted).accessibilityHidden(true)
        }.padding(.vertical, 12).frame(minHeight: 60).contentShape(Rectangle())
    }
}

private struct FittedCameraPreview: View {
    @ObservedObject var display: CameraDisplay
    let correction: CameraPreviewCorrection
    let viewport: CGSize

    var body: some View {
        let width = max(1, min(720, viewport.width - 40))
        let ratio = display.aspectRatio ?? (viewport.height >= viewport.width ? 3.0/4.0 : 4.0/3.0)
        let height = min(width / ratio, max(160, viewport.height - 216))
        Color.black.overlay { CameraPreview(display: display, correction: correction) }
            .frame(maxWidth: .infinity).frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 22)).accessibilityHidden(true)
    }
}

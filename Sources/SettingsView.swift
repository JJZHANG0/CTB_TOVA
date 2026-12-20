import SwiftUI
import AVFoundation

struct SettingsView: View {
    @ObservedObject var engine: Perception
    @ObservedObject var voice: Voice
    let setStandby: (Bool) -> Void
    let showWearGuide: () -> Void
    let showConnection: () -> Void
    let replayHelp: () -> Void

    @AppStorage("touchLockSeconds") private var lockSeconds = 60
    @AppStorage("record") private var record = true
    @AppStorage("speech") private var speech = true
    @AppStorage("rate") private var rate = 0.5
    @AppStorage("volume") private var volume = 1.0
    @AppStorage("defaultLevel") private var defaultLevel = "标准"
    @AppStorage("previewCorrection") private var previewCorrection: CameraPreviewCorrection = .automatic
    @AppStorage("riskAlerts") private var riskAlerts = true
    @AppStorage("riskSensitivity") private var riskSensitivity = "标准"
    @AppStorage("riskHaptics") private var riskHaptics = false
    @AppStorage(StepLength.key) private var stepLengthMeters: Double?
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Pane: String, Hashable {
        case playback = "语速与音量"
        case perception = "描述与画面"
        case risk = "接近障碍提醒"
        case lock = "感知防误触"
        case legend = "地图标识速查"
        case steps = "步数估算"
        case help = "语音用法"
    }

    private var rateText: String { String(format: "%.1f 倍", rate * 2) }
    private var volumeText: String { "\(Int((volume * 100).rounded()))%" }
    private var stepSummary: String {
        if let cm = StepLength.centimeters(stepLengthMeters) { return "每步 \(cm) 厘米" }
        return "默认 \(StepLength.standard) 厘米"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                voiceSection
                spaceSection
                privacySection
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(navy)
        .background(TovaStyle.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: Pane.self) { pane in
            detail(pane)
                .navigationTitle(pane.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
                .scrollContentBackground(.hidden)
                .background(TovaStyle.canvas)
                .tint(TovaStyle.teal)
        }
    }

    private var header: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 6) {
                Text("设置").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("调整语音、感知与隐私偏好")
                    .font(.subheadline).foregroundStyle(TovaStyle.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
            NavigationLink(value: Pane.help) {
                Label("语音用法", systemImage: "book")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(TovaStyle.accent)
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(.white, in: Capsule())
            }.buttonStyle(.plain).layoutPriority(1)
        }
    }

    private var voiceSection: some View {
        settingsGroup("语音与聆听") {
            Toggle(isOn: Binding(get: { voice.standbyEnabled }, set: setStandby)) {
                row("语音待命", icon: "ear", tint: TovaStyle.teal)
            }
            .accessibilityLabel("语音待命")
            .accessibilityHint("开启后说托瓦或单独说英文 TOVA 即可唤醒。关闭后仍可点按提问。")
            separator
            Toggle(isOn: $speech) {
                row("语音播报", icon: "speaker.wave.2.fill", tint: TovaStyle.teal)
            }.accessibilityLabel("语音播报")
            separator
            NavigationLink(value: Pane.playback) {
                row(Pane.playback.rawValue, icon: "slider.horizontal.3", tint: TovaStyle.teal,
                    value: "\(rateText) · \(volumeText)", accessory: "chevron.right")
            }
            separator
            Button { AVCaptureDevice.showSystemUserInterface(.microphoneModes) } label: {
                row("系统麦克风模式", icon: "mic.fill", tint: TovaStyle.teal,
                    value: voice.enabled ? nil : "聆听时可用", accessory: "arrow.up.right")
            }
            .disabled(!voice.enabled)
            .accessibilityHint("系统支持时，可选择语音突显以减轻环境声。")
        }
    }

    private var spaceSection: some View {
        settingsGroup("空间感知") {
            NavigationLink(value: Pane.perception) {
                row(Pane.perception.rawValue, icon: "viewfinder", tint: TovaStyle.accent,
                    value: "\(engine.mode) · \(engine.level)", accessory: "chevron.right")
            }
            separator
            NavigationLink(value: Pane.legend) {
                row(Pane.legend.rawValue, icon: "map", tint: TovaStyle.accent, accessory: "chevron.right")
            }
            separator
            NavigationLink(value: Pane.lock) {
                row(Pane.lock.rawValue, icon: "lock.shield", tint: TovaStyle.accent,
                    value: lockSeconds == 0 ? "不自动锁定" : "自动 · \(lockSeconds / 60) 分钟", accessory: "chevron.right")
            }
            separator
            NavigationLink(value: Pane.risk) {
                row(Pane.risk.rawValue, icon: "exclamationmark.triangle.fill", tint: TovaStyle.accent,
                    value: riskAlerts ? (engine.ranging.supportsDepth ? riskSensitivity : "20 厘米 · 视觉估算") : "已关闭",
                    accessory: "chevron.right")
            }
            separator
            NavigationLink(value: Pane.steps) {
                row(Pane.steps.rawValue, icon: "figure.walk", tint: TovaStyle.accent,
                    value: stepSummary, accessory: "chevron.right")
            }
            .accessibilityIdentifier("walk.settings")
            separator
            Button(action: showWearGuide) {
                row("胸前佩戴说明", icon: "iphone", tint: TovaStyle.accent, accessory: "chevron.right")
            }
        }
    }

    private var privacySection: some View {
        settingsGroup("记录与隐私") {
            Toggle(isOn: $record) {
                row("保存本地描述记录", icon: "clock.arrow.circlepath", tint: navy)
            }.accessibilityLabel("保存本地描述记录")
            separator
            Button(action: showConnection) {
                row("空间服务与隐私", icon: "lock.shield.fill", tint: navy, accessory: "chevron.right")
            }
            separator
            NavigationLink {
                PrivacyPolicyView(speaker: engine.speaker)
            } label: {
                row("隐私政策", icon: "hand.raised.fill", tint: navy, accessory: "chevron.right")
            }
            .accessibilityHint("查看安全说明与联系方式，或听取隐私摘要。")
            separator
            Link(destination: URL(string: UIApplication.openSettingsURLString)!) {
                row("打开系统权限设置", icon: "gearshape.fill", tint: navy, accessory: "arrow.up.right")
            }
        }
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: content)
                .buttonStyle(.plain)
                .tint(TovaStyle.teal)
                .padding(.horizontal, 16)
                .background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private var separator: some View {
        Divider().padding(.leading, typeSize.isAccessibilitySize ? 0 : 46)
    }

    private func row(_ title: String, icon: String, tint: Color, value: String? = nil,
                     accessory: String? = nil) -> some View {
        HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: icon)
                    .font(.body.weight(.medium)).foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
            }
            let name = Text(title).font(.body.weight(.medium))
            if let value {
                let summary = Text(value).font(.subheadline).monospacedDigit().foregroundStyle(TovaStyle.muted)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        name.fixedSize()
                        Spacer(minLength: 0)
                        summary.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        name
                        summary
                    }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                name.frame(maxWidth: .infinity, alignment: .leading)
            }
            if let accessory {
                Image(systemName: accessory).font(.footnote.bold()).foregroundStyle(TovaStyle.muted)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func detail(_ pane: Pane) -> some View {
        switch pane {
        case .playback:
            Form {
                Section {
                    soundSlider("语速", value: $rate, range: 0.35...0.65, summary: rateText)
                    soundSlider("播报音量", value: $volume, range: 0...1, summary: volumeText)
                } footer: {
                    if !speech {
                        Text("语音播报已关闭。重新开启后，将使用这里的语速和音量。")
                    }
                }
                Button(action: replayHelp) {
                    Label("试听语音用法", systemImage: "play.fill").frame(minHeight: 44)
                }.disabled(!speech || volume == 0)
            }
        case .perception:
            Form {
                Section("空间描述") {
                    Picker("描述等级", selection: $engine.level) {
                        ForEach(["简洁", "标准", "详细"], id: \.self) { Text($0) }
                    }.onChange(of: engine.level) { _, level in defaultLevel = level }
                    Picker("场景模式", selection: $engine.mode) {
                        ForEach(["自动识别", "室内", "室外"], id: \.self) { Text($0) }
                    }
                }
                Section {
                    LabeledContent("设备型号", value: engine.ranging.modelName)
                    LabeledContent("后置测距", value: engine.ranging.mode(running: engine.running, receivingDepth: engine.receivingDepth))
                } header: { Text("地图测距") } footer: {
                    Text(engine.ranging.supportsDepth
                         ? "优先使用后置激光雷达。深度不足时，地图会改用视觉估算或只显示方向。"
                         : "地图根据相机移动和地面位置估算距离，无法确定距离时只显示方向。门距需要后置场景深度，20 厘米提醒使用视觉估算。")
                }
                Section {
                    LabeledContent("摄像头", value: engine.status)
                    Picker("预览方向", selection: $previewCorrection) {
                        ForEach(CameraPreviewCorrection.allCases, id: \.self) { option in
                            Text(option.title).tag(option)
                        }
                    }
                } header: { Text("摄像头预览") } footer: {
                    Text("预览方向只影响屏幕上的画面，不改变识别和测距方向。")
                }
            }
        case .legend:
            ScrollView { TrailLegend().frame(maxWidth: 700) }
        case .lock:
            Form {
                Section {
                    Picker("自动锁定界面", selection: $lockSeconds) {
                        Text("不自动锁定").tag(0)
                        Text("1 分钟").tag(60)
                        Text("2 分钟").tag(120)
                    }.pickerStyle(.inline)
                } footer: {
                    Text("感知时停留在空间首页，到时会锁定应用内触控。长按解锁按钮两秒，或在语音待命时说“托瓦，解除防误触”。解锁后重新计时。")
                }
                Section("手动锁定") {
                    Text("语音待命就绪后，也可以按住空间页的防误触卡片 3 秒。手动锁定时说“托瓦，解锁”恢复触控。")
                    Text("回到手机主屏幕可解除两种锁定，同时结束感知并清空临时地图。")
                }
            }
        case .risk:
            Form {
                Section {
                    Toggle("接近障碍提醒", isOn: $riskAlerts)
                        .onChange(of: riskAlerts) { _, enabled in if !enabled { engine.resetRiskAlerts() } }
                    if riskAlerts {
                        if engine.ranging.supportsDepth {
                            Picker("持续接近提醒灵敏度", selection: $riskSensitivity) {
                                ForEach(["低", "标准", "高"], id: \.self) { Text($0) }
                            }
                        }
                        Toggle("风险震动提示", isOn: $riskHaptics)
                    }
                } footer: {
                    Text("估计人或物体距后置镜头不足 20 厘米时，约每 1.2 秒响两声。提示音跟随播报音量，独立于语音播报开关。近距离测量可能失效，视觉估算尤其容易漏报。")
                }
            }
        case .steps:
            WalkingSetupView()
        case .help:
            VoiceInstructions(replay: replayHelp)
        }
    }

    private func soundSlider(_ name: String, value: Binding<Double>,
                             range: ClosedRange<Double>, summary: String) -> some View {
        VStack(spacing: 4) {
            LabeledContent(name, value: summary).monospacedDigit().accessibilityHidden(true)
            Slider(value: value, in: range, step: 0.05).frame(minHeight: 44)
                .accessibilityLabel(name).accessibilityValue(summary)
        }.padding(.vertical, 4)
    }
}

private struct VoiceInstructions: View {
    @AppStorage("speech") private var speech = true
    let replay: () -> Void

    var body: some View {
        List {
            Section {
                Button(action: replay) {
                    Label("听取语音用法", systemImage: "play.fill").frame(minHeight: 44)
                }.disabled(!speech)
            }
            Section("唤醒与打断") {
                Text("前台待命时，叫「托瓦」「头瓦」「偷娃」或「偷王」可以打断播报。中文叫名可以连着说指令。也可以单独说英文 TOVA，听到「诶，我在」再提问。答复结束后 25 秒内可以直接追问。")
                Text("聆听时会自动减弱低频噪声。周围嘈杂时，可在「系统麦克风模式」中选择「语音突显」。")
            }
            Section("可以这样说") {
                ForEach(["前面有什么？", "帮我找手机", "开启空间感知", "重读路牌", "安静一点", "你能做什么？", "听听隐私政策"], id: \.self) {
                    Text("「\($0)」")
                }
            }
            Section("自动防误触") {
                Text("在「设置」的「感知防误触」中选择自动锁定时间。自动锁定后可长按解锁按钮两秒，或在语音待命时说「托瓦，解锁」。使用旁白时，轻点两下解锁按钮即可。")
            }
            Section("手动防误触") {
                Text("语音待命就绪后，按住整张防误触卡片。按下时短震，此后每秒短震一次，共三次。满 3 秒时长震确认。提前松手即可取消。使用旁白时，轻点两下开始倒计时，再次轻点两下可取消。")
                Text("锁定后画面调暗，触控暂停。相机画面与识别信息继续更新，仍可用语音操作。")
                Text("叫我后说「解锁」就能恢复触控。如果语音无响应，回到手机主屏幕再打开 TOVA，空间感知需要重新开启。")
            }
            Section("深度相机") {
                Text("在支持测距的设备上，说「托瓦，打开深度相机」便可听到中心距离。再次测量时说「托瓦，读出中心距离」。结束时说「托瓦，关闭深度相机」。")
            }
            Section("出行提醒") {
                Text("开启空间感知和环境播报后，TOVA 会留意公交站牌、地铁导向和售票处。辨认出行人灯时，会说明拍摄时的灯色和看清的倒计时。信号可能已经变化，请独立确认过街条件。说「安静一点」可暂停自动播报。")
            }
            Section("使用旁白时") {
                Text("在空间首页用双指轻点两下，即可开始提问。再次双指轻点两下可取消本次聆听。")
            }
        }
    }
}

import SwiftUI
import AVFoundation

struct DepthView: View {
    @ObservedObject var engine: Perception
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage("speech") private var speech = true
    @AppStorage("volume") private var volume = 1.0
    @Environment(\.openURL) private var openURL

    private var permissionDenied: Bool {
        let state = AVCaptureDevice.authorizationStatus(for: .video)
        return state == .denied || state == .restricted
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let wide = size.width >= 640 && size.width > size.height && !type.isAccessibilitySize
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                              : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            ScrollView {
                VStack(alignment: .leading, spacing: wide ? 12 : 20) {
                    heading(wide: wide)
                    layout {
                        if engine.depthActive {
                            LiveDepthPanel(map: engine.depthMap, viewport: size, wide: wide)
                        } else { standby(wide: wide) }
                        VStack(alignment: .leading, spacing: 16) {
                            if engine.depthActive {
                                Button { engine.readDepth() } label: {
                                    Label("读出中心距离", systemImage: "speaker.wave.2.fill")
                                }.buttonStyle(PrimaryAction())
                                    .disabled(!voiceOver && (!speech || volume == 0))
                                if !voiceOver && (!speech || volume == 0) {
                                    Text("打开语音播报并调高音量，即可听取距离。")
                                        .font(.subheadline).foregroundStyle(TovaStyle.muted)
                                }
                            }
                            legend
                            if engine.depthActive {
                                Text(engine.running ? "空间感知仍在运行。关闭深度画面不会停止感知。" : "仅在本机测距，离开此页自动关闭深度相机。")
                                    .foregroundStyle(TovaStyle.muted).font(.subheadline)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.frame(maxWidth: wide ? 1060 : 720, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, wide ? 6 : 16).padding(.bottom, 28)
                    .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(navy)
        .background(TovaStyle.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityAction(.magicTap) {
            if engine.depthActive { engine.readDepth() }
            else { engine.openDepth(readAloud: true) }
        }
    }

    private func heading(wide: Bool) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                              : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 6) {
                Text("深度").font(wide ? .title2.bold() : .largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if !wide {
                    Text(engine.depthActive ? "深度相机已开启" : "用颜色查看物体与镜头的距离")
                        .font(.subheadline).foregroundStyle(TovaStyle.muted)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if engine.depthActive {
                Button { engine.closeDepth() } label: {
                    Label("关闭深度", systemImage: "stop.fill").font(.headline)
                        .padding(.horizontal, 14).frame(minHeight: 44).background(.white, in: Capsule())
                }.layoutPriority(1).accessibilityHint(engine.running ? "继续运行空间感知。" : "关闭深度相机。")
            }
        }
    }

    private func standby(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if !wide {
                DepthContours().frame(height: 124).accessibilityHidden(true)
                    .background(TovaStyle.night, in: RoundedRectangle(cornerRadius: 18))
            }
            if !Perception.supportsDepth {
                Label("此设备不支持深度测量", systemImage: "camera.fill")
                    .font(.headline)
                Text("需要配备激光雷达扫描仪并支持场景深度的设备。仍可在「空间」中使用语音功能。")
                    .foregroundStyle(TovaStyle.muted)
            } else if permissionDenied {
                Label("需要相机权限", systemImage: "camera.fill").font(.headline)
                Text("请在系统设置里允许 TOVA 访问相机，再回来开启测距。").foregroundStyle(TovaStyle.muted)
                Button("打开系统权限设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }.buttonStyle(PrimaryAction())
            } else {
                Text(engine.depthIssue ?? (engine.running ? "查看当前镜头的实时深度图，不中断空间感知。" : "把镜头对准要测量的表面。单独测距时，深度图只在本机显示。"))
                    .foregroundStyle(TovaStyle.muted)
                Button { engine.openDepth(readAloud: UIAccessibility.isVoiceOverRunning) } label: {
                    Label(engine.running ? "查看深度图" : "打开深度相机", systemImage: "square.3.layers.3d")
                }.buttonStyle(PrimaryAction())
            }
        }.tovaPanel()
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("距离色标").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 8) {
                LinearGradient(colors: DepthMap.colors, startPoint: .leading, endPoint: .trailing)
                    .frame(height: 14).clipShape(Capsule())
                HStack {
                    Text("近  0.2 米")
                    Spacer()
                    Text("远  5 米")
                }.font(.subheadline.weight(.semibold).monospacedDigit())
            }.accessibilityElement(children: .ignore)
                .accessibilityLabel("由近到远，从红色的 0.2 米到蓝紫色的 5 米。")
            Text("黑色区域没有可靠读数。中心距离只代表准星附近的表面，不能用来判断能否通行。")
                .foregroundStyle(TovaStyle.muted).font(.subheadline).lineSpacing(3)
        }.tovaPanel()
    }
}

/// Isolate display-rate updates from navigation, speech and the records list.
private struct LiveDepthPanel: View {
    @ObservedObject var map: DepthMap
    let viewport: CGSize
    let wide: Bool
    @AppStorage("previewCorrection") private var correction: CameraPreviewCorrection = .automatic
    @Environment(\.dynamicTypeSize) private var type
    private var reading: String {
        guard let meters = map.snapshot?.meters else { return map.snapshot == nil ? "等待深度画面" : "暂无可靠读数" }
        return String(format: "约 %.1f 米", meters)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                Color.black
                if let frame = map.snapshot {
                    frame.displayImage(correction: correction).resizable().interpolation(.none).scaledToFit()
                    Circle().stroke(.black.opacity(0.8), lineWidth: 5).frame(width: 23, height: 23)
                    Circle().stroke(.white, lineWidth: 2.5).frame(width: 23, height: 23)
                } else {
                    Image(systemName: "viewfinder").font(.largeTitle).foregroundStyle(.white)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: wide ? min(380, max(145, viewport.height - 162)) : min(500, max(200, viewport.height * 0.43)))
            .clipShape(RoundedRectangle(cornerRadius: 15)).accessibilityHidden(true)
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                  : AnyLayout(HStackLayout())
            layout {
                Text("镜头中心").font(.subheadline.weight(.medium))
                if !type.isAccessibilitySize { Spacer(minLength: 8) }
                Text(reading).font(.title3.bold().monospacedDigit()).foregroundStyle(TovaStyle.mint)
            }.padding(.horizontal, 6).padding(.bottom, 4)
                .accessibilityElement(children: .ignore).accessibilityLabel("镜头中心测距")
                .accessibilityValue(reading)
                .accessibilityHint("双指轻点两下，读出此时的中心距离。")
        }.padding(12).foregroundStyle(.white)
            .background(navy, in: RoundedRectangle(cornerRadius: 24))
    }
}

/// Decorative contour lines introduce the color scale before the camera opens.
private struct DepthContours: View {
    var body: some View {
        Canvas { context, size in
            let colors = Array(DepthMap.colors.reversed())
            for i in 0..<21 {
                let ratio = CGFloat(i) / 20
                let y = size.height * (0.30 + 0.57 * ratio)
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addCurve(to: CGPoint(x: size.width * 0.55, y: y + 8 - ratio * 25),
                              control1: CGPoint(x: size.width * 0.29, y: y - 74 + ratio * 86),
                              control2: CGPoint(x: size.width * 0.35, y: y + 66 - ratio * 34))
                line.addCurve(to: CGPoint(x: size.width, y: y - 1),
                              control1: CGPoint(x: size.width * 0.75, y: y - 50 - ratio * 16),
                              control2: CGPoint(x: size.width * 0.80, y: y + ratio * 25))
                context.stroke(line, with: .color(colors[min(4, i/4)].opacity(0.84)), lineWidth: 1.25)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

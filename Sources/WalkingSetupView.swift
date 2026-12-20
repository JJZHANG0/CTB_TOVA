import SwiftUI

struct WalkingSetupView: View {
    private enum Method: String, CaseIterable {
        case estimate = "按资料估算", direct = "直接填写", ten = "测量 10 步"
    }
    private enum Field { case height, direct, ten }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage(StepLength.key) private var storedMeters: Double?
    @FocusState private var focused: Field?
    @State private var method: Method
    @State private var age = WalkingProfile.Age.unspecified
    @State private var gender = WalkingProfile.Gender.unspecified
    @State private var height = ""
    @State private var direct = ""
    @State private var ten = ""
    @State private var confirmingReset = false

    private let finishSetup: (() -> Void)?
    private var firstLaunch: Bool { finishSetup != nil }
    private var current: Int? { StepLength.centimeters(storedMeters) }

    init(finishSetup: (() -> Void)? = nil) {
        self.finishSetup = finishSetup
        let saved = StepLength.centimeters(UserDefaults.standard.object(forKey: StepLength.key) as? Double)
        _method = State(initialValue: saved == nil ? .estimate : .direct)
    }

    private var suggestion: Int? {
        switch method {
        case .estimate:
            guard height.isEmpty || Int(height) != nil else { return nil }
            return WalkingProfile(age: age, gender: gender, height: Int(height)).suggestion
        case .direct:
            guard let cm = Int(direct), StepLength.validRange.contains(cm) else { return nil }
            return cm
        case .ten:
            return WalkingProfile.calibratedCentimeters(ten)
        }
    }

    private var inputMessage: String? {
        switch method {
        case .estimate:
            if age == .outsideSample { return "参考数据仅覆盖 21 至 90 岁。请改用实测步长，或暂用默认值。" }
            if !height.isEmpty && suggestion == nil { return "请输入 120 至 220 之间的整数，或留空。" }
            if age == .unspecified && gender != .unspecified && height.isEmpty { return "请再选年龄段或填写身高。仅凭性别无法估算。" }
        case .direct:
            if !direct.isEmpty && suggestion == nil { return "请输入 25 至 130 之间的整数，单位是厘米。" }
        case .ten:
            if !ten.isEmpty && suggestion == nil { return "请输入 2.5 至 13 米之间的距离。" }
        }
        return nil
    }

    private var canUseDefault: Bool {
        firstLaunch && method == .estimate && height.isEmpty && age == .unspecified && gender == .unspecified
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                intro
                preview
                VStack(alignment: .leading, spacing: 0) {
                    menu("步长来源", selection: $method, id: "walk.method")
                    Divider()
                    switch method {
                    case .estimate:
                        menu("年龄段", selection: $age, id: "walk.age")
                        Divider()
                        menu("性别", selection: $gender, id: "walk.gender")
                        Divider()
                        number("身高", value: $height, placeholder: "选填", unit: "厘米", field: .height, id: "walk.height")
                    case .direct:
                        number("每步长度", value: $direct, placeholder: current.map(String.init) ?? "25–130",
                               unit: "厘米", field: .direct, id: "walk.direct")
                        Divider()
                        Stepper("微调步长", value: Binding(
                            get: { suggestion ?? current ?? StepLength.standard },
                            set: { direct = String($0) }
                        ), in: StepLength.validRange)
                        .accessibilityValue("\(suggestion ?? current ?? StepLength.standard) 厘米")
                        .frame(minHeight: 54)
                    case .ten:
                        number("10 步总距离", value: $ten, placeholder: "如 6.2", unit: "米", field: .ten, id: "walk.ten")
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 4)
                .background(.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                if let inputMessage {
                    Text(inputMessage).font(.subheadline.weight(.medium)).foregroundStyle(TovaStyle.coral)
                }
                guidance
                actions
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, firstLaunch ? 8 : 20).padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .background(TovaStyle.canvas.ignoresSafeArea())
        .foregroundStyle(navy)
        .tint(TovaStyle.accent)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: method) { _, _ in focused = nil }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focused = nil }
            }
        }
        .confirmationDialog("清除已保存的步长？", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("恢复默认步长", role: .destructive) { save(nil) }
            Button("取消", role: .cancel) {}
        } message: { Text("以后将按每步 65 厘米估算。") }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            if firstLaunch {
                HStack {
                    Image("Wordmark").resizable().scaledToFit().frame(width: 92).accessibilityHidden(true)
                    Spacer()
                    Button("跳过") { finishSetup?() }
                        .font(.body.weight(.semibold)).frame(minWidth: 56, minHeight: 44)
                        .accessibilityHint("保留每步 \(current ?? StepLength.standard) 厘米的设置。之后可以在设置中修改。")
                        .accessibilityIdentifier("walk.skip")
                }
            }
            Text(firstLaunch ? "你的一步有多远？" : "我的步长")
                .font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                .accessibilityLabel(firstLaunch ? "欢迎使用 TOVA。你的一步有多远？" : "我的步长")
                .accessibilitySortPriority(2)
            Text(firstLaunch
                 ? "选填年龄段或身高，TOVA 就能按你的步长估算到门口要走几步。"
                 : "当前每步 \(current ?? StepLength.standard) 厘米。可以重新估算，或换成自己量过的步长。")
                .foregroundStyle(TovaStyle.muted)
                .accessibilitySortPriority(1)
        }
    }

    private var preview: some View {
        let cm = suggestion ?? current ?? StepLength.standard
        let steps = StepLength.steps(horizontalMeters: 2.6, centimeters: cm)
        let label = suggestion == nil ? (current == nil ? "默认步长" : "当前步长")
            : method == .estimate ? "建议步长" : method == .ten ? "平均步长" : "自定步长"
        return VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(TovaStyle.mint)
            HStack(spacing: 12) {
                (Text("\(cm)").font(.largeTitle.bold().monospacedDigit()) + Text(" 厘米").font(.headline))
                    .fixedSize(horizontal: false, vertical: true)
                if !type.isAccessibilitySize {
                    Spacer(minLength: 0)
                    StepTrail(count: steps).frame(width: 112, height: 46)
                }
            }
            Text("示例 · 直线 2.6 米，约 \(steps) 步")
                .font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white).padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(TovaStyle.night, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)，每步 \(cm) 厘米。示例，水平直线距离 2.6 米，约 \(steps) 步。")
        .accessibilityIdentifier("walk.preview")
    }

    @ViewBuilder private var guidance: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch method {
            case .estimate:
                Label("仅在本机计算，只保存你确认的步长。", systemImage: "lock")
                Text("估算参考 21 至 90 岁人群的平均值。已量过步长？点「步长来源」可直接填写。")
            case .direct:
                Text("一步是从一只脚落地到另一只脚落地的距离。请填平常走路时的平均值。")
            case .ten:
                Text("在熟悉、平坦、无障碍的地方，请人协助量出自然走 10 步的总距离。左右脚每次落地各算一步。")
            }
        }.font(.subheadline).foregroundStyle(TovaStyle.muted)
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                if let suggestion { save(suggestion) }
                else if canUseDefault { finishSetup?() }
            } label: {
                Text(canUseDefault ? "使用默认步长" : firstLaunch ? "确认步长并继续" : "保存步长")
            }
            .buttonStyle(PrimaryAction())
            .disabled(suggestion == nil && !canUseDefault)
            .accessibilityValue(suggestion.map { cm in
                let steps = StepLength.steps(horizontalMeters: 2.6, centimeters: cm)
                return "每步 \(cm) 厘米，直线 2.6 米约 \(steps) 步"
            } ?? "")
            .accessibilityIdentifier("walk.save")
            Text("仅估算到门口的水平直线步数，未计入绕障和转弯。请继续使用日常出行辅助工具。")
                .font(.footnote).foregroundStyle(TovaStyle.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !firstLaunch && current != nil {
                Button("恢复默认步长", role: .destructive) { confirmingReset = true }
                    .frame(minHeight: 44).accessibilityIdentifier("walk.reset")
            }
        }
    }

    private func menu<Option: RawRepresentable & CaseIterable & Hashable>(
        _ title: String, selection: Binding<Option>, id: String
    ) -> some View where Option.RawValue == String {
        rowLayout {
            Text(title).fontWeight(.medium).accessibilityHidden(true)
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            Picker(title, selection: selection) {
                ForEach(Array(Option.allCases), id: \.self) { option in Text(option.rawValue).tag(option) }
            }
            .pickerStyle(.menu).labelsHidden().accessibilityLabel(title)
            .accessibilityValue(selection.wrappedValue.rawValue)
            .accessibilityIdentifier(id)
            .frame(minHeight: 44)
        }.padding(.vertical, 5)
    }

    private var rowLayout: AnyLayout {
        type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
    }

    private func number(_ title: String, value: Binding<String>, placeholder: String, unit: String,
                        field: Field, id: String) -> some View {
        rowLayout {
            Text(title).fontWeight(.medium).layoutPriority(1).accessibilityHidden(true)
            HStack(spacing: 8) {
                TextField("", text: value, prompt: Text(placeholder).foregroundColor(TovaStyle.muted))
                    .onChange(of: value.wrappedValue) { _, input in
                        let normalized = input.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
                        if normalized != input { value.wrappedValue = normalized }
                    }
                    .focused($focused, equals: field)
                    .multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing)
                    .monospacedDigit().foregroundStyle(TovaStyle.accent)
                    .keyboardType(field == .ten ? .decimalPad : .numberPad)
                    .accessibilityLabel("\(title)，单位\(unit)").accessibilityIdentifier(id)
                    .frame(minHeight: 44)
                Text(unit).foregroundStyle(TovaStyle.muted).accessibilityHidden(true)
            }
        }.padding(.vertical, 5)
    }

    private func save(_ centimeters: Int?) {
        storedMeters = centimeters.map { Double($0) / 100 }
        if let finishSetup { finishSetup() } else { dismiss() }
    }
}

/// One alternating shoe print per step in the example, hidden from VoiceOver.
private struct StepTrail: View {
    let count: Int

    var body: some View {
        Canvas { context, size in
            let gap = size.width / CGFloat(count)
            let scale = min(1, gap / 18)
            for i in 0..<count {
                let left = i.isMultiple(of: 2)
                var print = context
                print.translateBy(x: gap * (CGFloat(i) + 0.5), y: size.height * (left ? 0.27 : 0.73))
                print.rotate(by: .degrees(left ? -9 : 9))
                print.scaleBy(x: scale, y: left ? 1 : -1)
                let ink = GraphicsContext.Shading.color(TovaStyle.mint.opacity(0.52 + 0.48 * Double(i + 1) / Double(count)))
                print.fill(Path(roundedRect: CGRect(x: -10, y: -3.8, width: 6, height: 7.6), cornerRadius: 2.8), with: ink)
                var sole = Path()
                sole.move(to: CGPoint(x: -1.5, y: -4))
                sole.addCurve(to: CGPoint(x: 10, y: 0), control1: CGPoint(x: 5, y: -6), control2: CGPoint(x: 10, y: -5))
                sole.addCurve(to: CGPoint(x: -1.5, y: 3), control1: CGPoint(x: 10, y: 6), control2: CGPoint(x: 3, y: 6))
                sole.closeSubpath()
                print.fill(sole, with: ink)
            }
        }.accessibilityHidden(true)
    }
}

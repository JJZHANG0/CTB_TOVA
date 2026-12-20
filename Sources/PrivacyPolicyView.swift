import SwiftUI

/// The policy is shipped in the app. Opening it doesn't require a service
/// connection or load any remote content.
struct PrivacyPolicyView: View {
    @ObservedObject var speaker: SpeechOutput
    @AppStorage("speech") private var speech = true
    @AppStorage("volume") private var volume = 1.0

    private var playing: Bool {
        speaker.speaking && speaker.spokenText == SpeechPrompt.privacySummary
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                introduction
                VStack(alignment: .leading, spacing: 22) {
                    section("信息的收集与使用", icon: "viewfinder") {
                        Text("TOVA 使用相机和可用的深度信息理解环境、寻找物品并提示风险。语音待命在前台使用麦克风，唤醒词在本机识别。提问或寻物也可能启动相机。")
                        Text("空间感知会在本机生成临时地图，包含相对轨迹和识别到的标牌文字。允许定位后，位置和方向可辅助校准路线。拒绝定位仍可查看相对轨迹。")
                        Text("临时地图不写入描述记录。暂停、结束感知或切到后台时，路线和图钉会清空。")
                        Text("你可以在系统设置中管理相机、麦克风、语音识别、定位和本地网络权限。拒绝授权会影响对应功能。")
                    }
                    Divider()
                    section("在线服务", icon: "network") {
                        Text("首次连接后，在线服务默认开启。为理解环境、识别语音、回答问题和朗读结果，TOVA 会按需将关键画面、指令语音和相关文字加密发送至在线服务。")
                        Text("感知期间，TOVA 也可能根据环境变化自动选取并发送画面，用于更新描述和提供提醒。")
                        NavigationLink {
                            OnlineServiceDetailsView()
                        } label: {
                            HStack(spacing: 10) {
                                Label("在线服务说明", systemImage: "info.circle")
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").accessibilityHidden(true)
                            }
                            .font(.body.weight(.semibold))
                            .foregroundStyle(TovaStyle.accent)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityHint("查看谁会接收信息，以及这些信息的用途。")
                        Text("画面和声音可能包含他人或敏感信息。请尊重他人隐私，避开证件、密码、私人谈话和禁止拍摄的场所。")
                        Text("TOVA 不出售你的个人信息，也不将感知内容用于广告投放。")
                    }
                    Divider()
                    section("保存与保护", icon: "lock.shield") {
                        Text("本机保存你的偏好设置，默认保留最近 300 条文字描述，直至你删除或新记录将其替换。TOVA 不在感知记录中保存原始音视频。")
                        Text("步数估算可跳过。年龄段、性别、身高和十步距离仅用于当次本机计算，不会保存或上传。确认后的步长保存在本机，可在「设置 → 步数估算」修改或恢复默认。")
                        Text("为方便你追问，TOVA 空间服务会短期保留摘要和问答。会话结束时，应用会请求删除这些内容。服务会定期清理闲置超过 10 分钟的会话，网络或服务中断可能延迟清理。")
                    }
                    Divider()
                    section("你的选择与权利", icon: "hand.raised") {
                        Text("你可以在「设置」调整语音、记录和在线服务，在「记录」中删除已保存的描述。关闭记录不会删除已有内容。")
                        Text("你可以联系我们查阅、复制、更正或删除个人信息，撤回授权或提出投诉。我们会在必要的身份核验后依法处理。撤回授权不影响此前依法进行的处理。")
                    }
                    Divider()
                    section("未成年人保护", icon: "person.2") {
                        Text("未成年人请在监护人指导下使用。未满 14 周岁的用户应先取得监护人同意。监护人可以联系我们管理或删除相关信息。")
                    }
                }.tovaPanel(padding: 20)

                section("安全使用", icon: "exclamationmark.triangle") {
                    Text("识别结果可能遗漏、出错或延迟。请继续使用日常出行辅助工具，切勿仅凭播报决定过街、上下楼梯或避让车辆。")
                    Text("防误触只锁定应用内触控，感知和聆听仍可继续。录屏或分享画面前，请检查是否包含私人信息。")
                }.tovaPanel(padding: 20)

                section("政策更新与联系", icon: "envelope") {
                    Text("如本政策发生重大变化，我们会通过应用提示你，并在依法需要时重新征得同意。")
                    Text("如有疑问或需要行使个人信息权利，请联系 TOVA 托瓦科技有限公司。")
                    Link(destination: URL(string: "mailto:tova@worldshaper.cn")!) {
                        Text("tova@worldshaper.cn").font(.body.weight(.semibold))
                            .frame(minHeight: 44, alignment: .leading)
                    }.accessibilityHint("打开邮件应用，联系隐私负责人。")
                    Text("请勿在邮件中附上密码、连接文件或未经他人同意的影像。")
                        .font(.subheadline).foregroundStyle(TovaStyle.muted)
                }.tovaPanel(padding: 20)
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 20).padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("隐私政策")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .background(TovaStyle.canvas.ignoresSafeArea())
        .foregroundStyle(navy)
        .tint(TovaStyle.accent)
        .onDisappear { if playing { speaker.stop() } }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("隐私与安全", systemImage: "hand.raised.fill")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("TOVA 托瓦科技有限公司").font(.headline)
            Text("2026 年 12 月 17 日更新并生效").font(.subheadline)
                .foregroundStyle(.white.opacity(0.90))
            if speech && volume > 0 {
                Button {
                    if playing { speaker.stop() }
                    else { speaker.playPrivacySummary() }
                } label: {
                    Label(playing ? "停止朗读" : "听取隐私摘要",
                          systemImage: playing ? "stop.fill" : "speaker.wave.2.fill")
                }.buttonStyle(PrimaryAction(fill: .white, ink: navy))
                    .accessibilityHint("使用本机录音，可随时停止。")
            }
        }.foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(TovaStyle.night, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func section<Content: View>(_ title: String, icon: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(TovaStyle.teal)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .lineSpacing(5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

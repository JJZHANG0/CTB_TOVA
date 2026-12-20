import SwiftUI

struct OnlineServiceDetailsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Label("信息接收方", systemImage: "network")
                        .font(.headline).foregroundStyle(TovaStyle.teal)
                        .accessibilityAddTraits(.isHeader)
                    Text("TOVA 空间服务按需将以下信息发送给火山引擎，使用其人工智能服务。唤醒词在本机识别。")
                    Link(destination: URL(string: "https://docs.volcengine.com/docs/legal-agreements/volcano-engines-privacy-policy?lang=zh")!) {
                        Label("火山引擎隐私政策", systemImage: "arrow.up.right.square")
                            .frame(minHeight: 44, alignment: .leading)
                    }.accessibilityHint("在浏览器中查看服务商的数据处理说明。")
                }.tovaPanel(padding: 20)
                VStack(alignment: .leading, spacing: 16) {
                    purpose("空间理解", "根据关键画面、寻找目标、问题和相关环境描述，识别物体、解读标牌并提供提醒。")
                    Divider()
                    purpose("语音识别", "将提问时的指令音频转成文字。录音片段可能包含附近的声音。")
                    Divider()
                    purpose("对话与朗读", "根据问题和近期对话生成回答，将需要朗读的文字转换为语音。内置录音可直接在手机上播放。")
                }.tovaPanel(padding: 20)
                Text("你可以在「设置」的「空间服务与隐私」中分别调整在线功能。")
                    .foregroundStyle(TovaStyle.muted)
            }
            .lineSpacing(5)
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("在线服务说明")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .background(TovaStyle.canvas.ignoresSafeArea())
        .foregroundStyle(navy)
        .tint(TovaStyle.accent)
    }

    private func purpose(_ name: String, _ details: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.headline).foregroundStyle(TovaStyle.teal)
                .accessibilityAddTraits(.isHeader)
            Text(details)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

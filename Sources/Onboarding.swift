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

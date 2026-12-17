import Foundation

/// Only text from an addressed conversation is eligible for chat. No camera,
/// visual session, target, position or saved observation is included.
final class Companion {
    enum Intent: Equatable { case local(String), chat, scene }
    private var turns = [[String: String]]()
    private var lastExchange = Date.distantPast
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private static let lifetime: TimeInterval = 120
    var active: Bool { task != nil }
    private var lastTurnWasChat = false
    var chatting: Bool { lastTurnWasChat && -lastExchange.timeIntervalSinceNow < Self.lifetime }

    func welcomeChat() {
        if -lastExchange.timeIntervalSinceNow >= Self.lifetime { turns.removeAll() }
        lastTurnWasChat = true
        lastExchange = Date()
    }

    static func intent(_ text: String, observing: Bool, chatting: Bool) -> Intent {
        let q = Command.normalize(text)
        switch q {
        case "你好", "你好呀", "嗨", "早上好", "晚上好", "陪我聊会天", "我们聊聊天吧", "聊聊天吧":
            return .local("我在呢，主人。想聊点什么？")
        case "在吗", "你在吗", "在不在", "听得见吗", "你能听到我说话吗", "听得到吗", "你在听吗":
            return .local("嗯，我在。")
        case "谢谢", "谢谢你", "谢谢你啊", "辛苦了", "多谢":
            return .local("不客气，主人。")
        default: break
        }

        if Command.asksDoorDistance(text) || Command.asksForDirections(text) || Command.wayfindingDestination(in: text) != nil { return .scene }
        // A clear request to inspect the surroundings wins even during a chat.
        let view = ["帮我找", "描述一下周围", "前面", "前方", "正前", "左边", "右边", "左侧", "右侧", "附近", "眼前",
                    "镜头", "画面", "摄像头", "周围", "周边", "路口", "人行道", "台阶", "楼梯", "指示牌", "斑马线",
                    "盲道", "红绿灯", "行人灯", "交通灯", "倒计时", "挡路", "障碍", "怎么走", "往哪", "过街", "通行",
                    "看得见", "看得到", "看见了", "看到了", "帮我看看", "帮我看下", "帮我读", "读一下", "看一下",
                    "我手里", "我面前", "这边", "那边", "写着", "上面写", "什么颜色", "多远", "几米", "离我", "在哪边",
                    "这是啥", "这是什么", "那是什么", "是什么东西", "在哪里", "在哪儿", "再详细说一下"]
        let social = ["聊聊", "聊天", "陪我", "笑话", "故事", "你觉得", "你喜欢", "你叫", "你是谁", "你记得", "还记得",
                      "刚才说", "我的名字", "取名", "我最近", "我给", "聊两句", "我喜欢", "我最喜欢", "我叫", "我今天", "我心情", "我有点", "我觉得", "我想听", "鼓励我", "你会不会",
                      "给我讲", "帮我想", "你知道", "为什么", "怎么理解", "什么意思", "解释一下", "建议"]
        if ["笑话", "故事", "是什么意思", "怎么理解", "还记得我", "你叫什么", "你喜欢什么颜色", "我喜欢什么颜色", "你最喜欢什么颜色"].contains(where: q.contains) { return .chat }
        if view.contains(where: q.contains) { return .scene }
        if social.contains(where: q.contains) { return .chat }
        // Unknown questions should not switch on a camera. While looking around,
        // elliptical references belong to the previous visual turn.
        return observing && !chatting ? .scene : .chat
    }

    func intent(_ text: String, observing: Bool) -> Intent {
        Self.intent(text, observing: observing, chatting: chatting)
    }

    func cancel(clear: Bool = false) {
        generation = UUID()
        task?.cancel()
        task = nil
        if clear {
            turns.removeAll()
            lastTurnWasChat = false
            lastExchange = .distantPast
        }
    }

    func returnToScene() {
        cancel()
        lastTurnWasChat = false
    }

    func ask(_ question: String, backend: SpatialBackend, completion: @escaping (String) -> Void) {
        cancel()
        if -lastExchange.timeIntervalSinceNow >= Self.lifetime { turns.removeAll() }
        let recent = turns
        let id = generation
        task = Task { @MainActor [weak self] in
            let answer = try? await backend.chat(question, history: recent)
            guard let self, self.generation == id, !Task.isCancelled else { return }
            self.task = nil
            guard let answer else {
                completion("我在。现在连不上聊天服务，还是可以帮你看周围。")
                return
            }
            self.turns.append(["role": "user", "content": question])
            self.turns.append(["role": "assistant", "content": answer])
            self.turns = Array(self.turns.suffix(8))
            self.lastTurnWasChat = true
            self.lastExchange = Date()
            completion(answer)
        }
    }
}

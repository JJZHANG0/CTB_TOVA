import Foundation
for phrase in ["重读路牌", "重读标牌", "重读指示牌", "重读告示牌", "刚才的路牌", "刚才的标牌", "重读地标"] {
    precondition(Command("托瓦，" + phrase) == .replayBoard, phrase)
    precondition(Command("托瓦，不要" + phrase) != .replayBoard)
    precondition(Command.itemReply(phrase) == nil)
}
for phrase in ["打开深度相机", "读出中心距离", "关闭深度相机"] {
    precondition(Command.itemReply(phrase) == nil)
}
precondition(Command("托瓦，解除防误触") == .unlockTouch)
precondition(Command("托瓦，不要解除防误触") != .unlockTouch)
let commands: [(String, Command)] = [
    ("执行空间描述", .start), ("请你执行空间描述", .start), ("开启空间描述", .start),
    ("关闭空间描述", .stop), ("退出语音待命", .exit), ("切换简洁描述", .level("简洁")),
    ("切换标准描述", .level("标准")), ("切换详细描述", .level("详细"))
]
for (words, expected) in commands {
    precondition(Command("TOVA，" + words) == expected)
    precondition(Command("托瓦 " + words) == expected)
    precondition(Command(words) == nil)
    precondition(Command("TOVA，" + words + "是什么意思") == nil)
}
var scene = SceneEvidence()
precondition(scene.update(labels: ["bedroom"]) == "未知")
precondition(scene.update(labels: ["bedroom"]) == "室内")
precondition(scene.update(labels: ["street"]) == "未知")
precondition(scene.update(labels: ["street"]) == "室外")
precondition(scene.update(labels: ["street", "bedroom"]) == "未知")
print("37 command and scene assertions passed")
precondition(DepthEstimate.meters([]) == nil)
precondition(DepthEstimate.meters([0, .nan, .infinity, 1, 1]) == nil)
precondition(DepthEstimate.meters([1, 1, 1, 1, 4]) == 1)
precondition(DepthEstimate.meters([1, 2, 3, 4, 5]) == nil)
print("4 depth assertions passed")
for q in ["前方有什么", "左前方有什么", "右侧是什么", "附近有没有台阶", "详细描述一下这个空间", "重复上一条描述"] {
    precondition(Command("TOVA，" + q + "？") == .ask(q))
    precondition(Command(q) == nil)
}
print("12 query assertions passed")
for wake in Command.wakeWords {
    precondition(Command(wake + "，开启空间描述") == .start)
    precondition(Command(wake) == nil)
    precondition(Command("听说" + wake + "开启空间描述") == nil)
}
for name in ["偷王", "嘿，偷王", "头王", "嘿头王", "偷娃", "偷瓦", "头娃", "嘿，偷娃"] {
    precondition(Command.wakeWords.contains(Command.normalize(name)))
    precondition(Command(name + "我前面有什么") == .ask("前面有什么"))
    precondition(Command(name + "，帮我找手机") == .find("手机"))
}
for ambient in ["偷王先生的钱包", "有人喊偷王", "不要喊偷王", "他说偷王开启在线空间理解", "那个偷娃的新闻", "偷娃娃的人回来了", "偷娃的新闻", "不要喊偷瓦", "他说偷娃开启在线空间理解"] {
    precondition(Command(ambient) == nil)
}
for spelling in ["Towa", "Hey Towa", "To Wa", "Tava", "Toba", "Nova"] {
    precondition(!Command.wakeWords.contains(Command.normalize(spelling)))
    precondition(Command(spelling + "，开启感知") == nil)
}
for spelling in ["TOVA", "Hey, Tova", "To Wa", "Ｔ。Ｏ。Ｖ。Ａ", "抽啊", "托法"] {
    precondition(Command.needsWakeAudio(spelling))
}
precondition(!Command.needsWakeAudio("托瓦") && !Command.needsWakeAudio("偷王"))
let recordedCue = ["诶我在", "我在请说"]
let repeated = Command.repeatedAddress("偷娃，诶我在，偷偷", acknowledgements: recordedCue)
precondition(repeated == nil)
let correctedWake = Command.repeatedAddress("偷娃，诶我在，偷瓦，我前面有什么", acknowledgements: recordedCue)
precondition(correctedWake?.count == 2 && correctedWake?.latest == "偷瓦，我前面有什么")
precondition(Command.repeatedAddress("ToVa，托瓦，偷娃", acknowledgements: [])?.count == 3)
precondition(Command.repeatedAddress("托瓦，她说偷娃", acknowledgements: recordedCue) == nil)
precondition(Command.repeatedAddress("“偷娃，偷瓦”", acknowledgements: recordedCue) == nil)
let interruptedSentence = "前方有两级台阶。需要时可以叫托瓦。"
precondition(Command.userUtterance("前方有偷娃两级台阶", playback: [interruptedSentence]) == "偷娃")
precondition(Command.userUtterance("需要时可以叫偷瓦", playback: [interruptedSentence]) == nil)
precondition(Command.userUtterance("偷娃", playback: ["托瓦，前面有什么"]) == nil)
precondition(Command.recognitionHints.contains("偷王"))
precondition(Command.userUtterance("前方有偷王两级台阶", playback: [interruptedSentence]) == "偷王")
precondition(Command.userUtterance("前方有两级台阶偷王", playback: ["前方有两级台阶。"]) == "偷王")
precondition(Command.userUtterance("偷王", playback: ["托瓦，前面有什么"]) == nil)
precondition(Command.repeatedAddress("偷王，诶我在，偷王", acknowledgements: recordedCue)?.count == 2)
let livePrompt = ["我说话时，叫我的名字就能打断我。"]
precondition(Command.localPlaybackWake(["投网", "偷王"], playback: livePrompt))
precondition(Command.localPlaybackWake(["嘿头往", "嘿投网", "嘿头王"], playback: livePrompt))
precondition(Command.localPlaybackWake(["头汪"], playback: livePrompt))
precondition(!Command.localPlaybackWake(["偷玩"], playback: livePrompt))
precondition(!Command.localPlaybackWake(["头往左转"], playback: livePrompt))
precondition(!Command.localPlaybackWake(["头往"], playback: ["把头往左转。"]))
precondition(!Command.localPlaybackWake(["投网", "偷王"], playback: []))
precondition(!Command.localPlaybackWake(["投网", "偷王"], playback: ["可以叫托瓦。"]))
for words in [["不要", "偷王"], ["有人叫他", "偷王"], ["你好", "偷王开启在线空间理解"], ["你好", "“偷王”"], ["请帮我问他", "嘿头王"]] {
    precondition(!Command.localPlaybackWake(words, playback: livePrompt))
}
print("Wake variant checks passed")
precondition(Command("TOVA 开启开始空间描述") == .start)
precondition(Command("托瓦，帮我找椅子") == .find("椅子"))
precondition(Command("托瓦，找椅子是什么意思") == nil)
for question in ["刚才我们经过了什么地方","左边是什么","右前方有没有障碍物","前面有没有台阶"] {
    precondition(Command("托瓦，" + question) == .ask(question))
}

precondition(Command("托瓦，帮我找钥匙") == .find("钥匙"))
precondition(Command("托瓦，请问斜对面的路口出口在哪里？") == .ask("请问斜对面的路口出口在哪里"))
precondition(Command("托瓦，再详细说一下") == .ask("再详细说一下"))
precondition(Command("托瓦，安静一点") == .narration(false))
precondition(Command("托瓦，恢复自动播报") == .narration(true))
precondition(Command("托瓦，暂停空间描述") == .pause)
precondition(Command("托瓦，恢复空间感知") == .resume)
precondition(Command("前方车辆是否占用盲道") == nil)
precondition(Command("TOVA，前方 1.5 米有障碍吗？") == .ask("前方 1.5 米有障碍吗"))
precondition(Command("托瓦，怎么用") == .help)
precondition(Command("托瓦，我在办公") == .narration(false))
precondition(Command("我在办公") == nil)
precondition(Command("托瓦，再说一遍") == .ask("重复上一条描述"))

// Exercise the phrases users actually say aloud, across Mandarin/English ASR spellings.
let spokenControls: [(String, Command)] = [
    ("恢复感知", .resume), ("开启感知", .start), ("开启空间理解", .start), ("恢复空间感知", .resume),
    ("请帮我开启空间理解", .start), ("请你帮我恢复一下空间感知", .resume), ("继续空间理解吧", .resume),
    ("打开在线空间理解", .cloudVision(true)), ("安静一点吧", .narration(false)),
    ("帮我找一下手机", .find("手机")), ("前面有什么", .ask("前面有什么")),
    ("帮我看看前面有什么", .ask("前面有什么")), ("重复一下", .ask("重复上一条描述"))
]
for (phrase, expected) in spokenControls {
    for name in ["托瓦", "嘿，托娃", "Tova", "Hey, To Va", "ＴＯＶＡ", "Ｔ・Ｏ・Ｖ・Ａ"] {
        precondition(Command(name + "，" + phrase) == expected)
    }
    precondition(Command(phrase) == nil)
    precondition(Command("他刚才说托瓦，" + phrase) == nil)
}
precondition(Command("Hey Tova, what's 1.5 meters ahead?") == .ask("what's 1.5 meters ahead"))
precondition(Command("Tova，帮我看一下 1.5 米处的 Blue Door？") == .ask("帮我看一下 1.5 米处的 Blue Door"))
for conversation in ["Tovarich says hello", "Hey Tovah called", "Tova’s camera", "TOVA2恢复感知",
                     "ＴＯＶＡＮＯ我想开启感知", "我们在讨论如何恢复感知", "头发，开启护理模式"] {
    precondition(Command(conversation) == nil)
}

print("Natural query, search, narration and session command checks passed")

precondition(Command.launchRequest("开启空间感知") == .start)
precondition(Command.launchRequest("刚刚说开启空间感知") == nil)
precondition(Command.launchRequest("不开启空间感知") == nil)
let directStart = "你给我开启空间感知吧"
precondition(Command("头脑，开启空间感知。") == .start && !Command.wakeWords.contains("头脑"))
precondition(Command("头脑，开启空间感知吧") == .start && Command("头脑，你给我打开空间感知吧") == .start)
precondition(Command(directStart) == nil && Command.followUp(directStart) == nil)
precondition(Command.launchRequest(directStart + "！") == .start && Command("托瓦，" + directStart) == .start)
for aside in ["头脑", "头脑风暴开启空间感知", "头脑开启在线空间理解", "他说头脑开启空间感知", "头脑不要开启空间感知",
              "头脑卫生间在哪里", "不要" + directStart, "有人说" + directStart, "“" + directStart + "”", "你给我开启在线空间理解吧"] {
    precondition(Command(aside) == nil && Command.launchRequest(aside) == nil)
}
let welcomeWithoutExample = "语音待命已开启。你可以向我提问。"
precondition(Command.preferredTranscript(["头脑开启空间感知"], playback: [welcomeWithoutExample]).flatMap(Command.init) == .start)
precondition(Command.preferredTranscript(["语音待命已开启", "头脑开启空间感知"], playback: [welcomeWithoutExample]).flatMap(Command.init) == .start)
precondition(Command.userUtterance("托瓦开启空间感知", playback: ["你可以说托瓦开启空间感知"]) == nil)
precondition(Command.preferredTranscript(["你可以说托瓦开启空间感知", "头脑请帮我开启空间感知吧"], playback: ["你可以说托瓦开启空间感知"]) == nil)
for question in ["我该往左走还是往右走", "我应该向左走，还是向右走", "我该左转还是右转", "那我现在应该往左走还是往右走啊", "我该往左走还是往右走呢"] {
    precondition(Command("托瓦，" + question) == .ask(Command.routeChoiceQuestion))
    precondition(Command.followUp(question) == .ask(Command.routeChoiceQuestion))
    precondition(Command.asksForDirections(question) && Command(question) == nil)
}
precondition(Command("托瓦我该往哪边走") == .ask("我该往哪里走"))
precondition(Command.followUp("我该怎么走？") == .ask("我该往哪里走"))
precondition(Command.followUp("我该往哪个方向走呢") == .ask("我该往哪里走"))
precondition(Command.followUp("要往哪里走") == .ask("我该往哪里走"))
precondition(Command.destinationReply("厕所吧") == .find("卫生间"))
precondition(Command("托瓦，我想去吸烟区") == .find("吸烟区") && Command.destinationReply("我想去抽烟区") == .find("吸烟区"))
for (question, destination) in [("厕所在哪边", "卫生间"), ("洗手间怎么走", "卫生间"), ("请问电梯在哪里", "电梯"),
                                ("怎么去安全出口", "安全出口"), ("去楼梯该往哪边走", "楼梯"), ("无障碍厕所的标志在哪边", "无障碍卫生间"), ("抽烟区在哪边", "吸烟区")] {
    precondition(Command("TOVA，" + question) == .ask(destination + "在哪里"))
    precondition(Command.followUp(question) == .ask(destination + "在哪里"))
    precondition(Command.wayfindingDestination(in: question) == destination && Command(question) == nil)
}
for phrase in ["我想去厕所", "帮我找一下洗手间", "去卫生间"] {
    precondition(Command("托瓦，" + phrase) == .find("卫生间") && Command.followUp(phrase) == nil)
    precondition(Command.destinationReply(phrase) == .find("卫生间"))
}
for (place, name) in [("厕所", "卫生间"), ("无障碍厕所", "无障碍卫生间"), ("安全出口", "安全出口"), ("服务台", "服务台")] {
    precondition(Command.destinationReply(place) == .find(name))
    precondition(Command(place) == nil && Command.followUp(place) == nil && Command.wayfindingDestination(in: place) == nil)
}
for aside in ["他们问厕所在哪里", "我不想去厕所", "厕所在哪里是什么意思", "“去厕所”", "我想去厕所买水", "进电梯后不要动", "开启在线空间理解"] {
    precondition(Command.destinationReply(aside) == nil && Command.followUp(aside) == nil && Command.wayfindingDestination(in: aside) == nil)
}
precondition(Command("臭宝厕所在哪里") == nil && Command("头发我该往左走还是往右走") == nil)
print("Startup-window, wake interruption, directions and contextual facility reply checks passed")

for greeting in ["托瓦", "TOVA", "头瓦", "嘿，头瓦", "嘿，TOVA", "嘿，托瓦"] {
    precondition(Command(greeting + "，我想上个厕所") == .find("卫生间"))
    precondition(Command(greeting + "，我想抽根烟") == .find("吸烟区"))
    precondition(Command(greeting + "，附近哪里可以抽烟？") == .ask("吸烟区在哪里"))
}
precondition(Command.destinationReply("上个厕所") == .find("卫生间"))
precondition(Command.destinationReply("抽根烟") == .find("吸烟区"))
precondition(Command.wayfindingDestination(in: "我想上个厕所，我应该往哪走？") == "卫生间")
precondition(Command.conversationalFollowUp("我想抽根烟，该怎么走？") == .ask("我想抽根烟，该怎么走？"))
precondition(Command("我在抽烟") == nil && Command.destinationReply("他现在想上厕所") == nil)
let greetingPlayback = ["你好，我在听，需要时可以直接提问。"]
for address in ["嘿，托瓦", "嘿，TOVA", "嘿，头瓦"] {
    let merged = "你好我再听，" + address + "，能陪我聊会儿吗？"
    precondition(Command.preferredTranscript([merged], playback: greetingPlayback).flatMap(Command.init) == .ask("能陪我聊会儿吗"))
    precondition(Command.userUtterance("你好我再听，" + address, playback: greetingPlayback).map(Command.normalize) == Command.normalize(address))
}
for address in ["TOVA", "托瓦", "头瓦"] {
    precondition(Command.userUtterance("你好我再听，" + address, playback: greetingPlayback).map(Command.normalize) == Command.normalize(address))
    precondition(Command.userUtterance("你好我再听，" + address + "，我想去上个厕所。", playback: greetingPlayback).flatMap(Command.init) == .find("卫生间"))
}
precondition(Command.preferredTranscript(["你好我再听嘿头瓦开启在线空间理解"], playback: greetingPlayback).flatMap(Command.init) == nil)
let quotedExample = ["打个比方，你可以说，嘿托瓦，前面有什么？"]
precondition(Command.preferredTranscript(["嘿头瓦，前面有什么？"], playback: quotedExample) == nil)
precondition(Command("“头瓦，开启在线空间理解”") == nil)
precondition(Command("头瓦，“开启在线空间理解”") == nil)
for question in ["我今天有点累，能陪我聊会儿吗？", "那你再给我讲个有趣的故事吧", "那它是什么颜色的", "那你还记得我刚才说我叫什么吗？",
                 "能不能帮我解释一下潮汐是怎么形成的？", "我想知道蝴蝶如何辨别方向", "刚才提到的 Blue Door 离我有 1.5 米吗？", "然后呢？"] {
    precondition(Command.conversationalFollowUp(question) == .ask(question))
    precondition(Command.preferredTranscript([question], playback: []) == question)
    precondition(Command(question) == nil)
}
for (utterance, expected) in [("暂停感知", Command.pause), ("恢复空间感知", .resume), ("帮我找一下钥匙", .find("钥匙")),
                              ("我想去抽根烟", .find("吸烟区")), ("再说一遍", .ask("重复上一条描述"))] {
    precondition(Command.conversationalFollowUp(utterance) == expected)
}
for aside in ["他们问厕所在哪里", "他说可以陪我聊会儿吗", "我不想去厕所", "“打开摄像头”", "请问你能上传摄像画面吗",
              "你们晚上吃什么", "小王你吃饭了吗", "我在工作", "我今天有点累", "刚才的椅子是蓝色的", "这条路挺长的", "找到手机的人回来了",
              "我不知道那是什么", "我去哪里都可以", "我打算听听他怎么想", "开启在线空间理解", "给我开启云端视觉", "我正在抽烟", "我刚上完厕所"] {
    precondition(Command.conversationalFollowUp(aside) == nil, aside)
}
precondition(Command.preferredTranscript(["我今天有点累，能陪我聊会儿吗？"], playback: ["我今天有点累，能陪我聊会儿吗？"]) == nil)
print("Voice names, overlapping welcomes, facility goals and original-wording conversation requests passed")

let forward = Command.ask("前面有什么")
let startCue = "好，主人，我来看看。"
for address in ["Tova", "Hey Tova", "嘿，Tova", "To Va", "头哇", "嘿托哇", "托瓦"] {
    precondition(Command(address + "，开启空间感知") == .start)
    for query in ["我前面有什么", "我的前面有什么", "我正前方有啥东西", "我眼前有什么呢"] {
        precondition(Command(address + "，" + query) == forward && Command.conversationalFollowUp(query) == forward)
        precondition(Command.followUp(query) == forward && Command(query) == nil)
    }
    precondition(Command(address + "，鲸鱼会用什么方式交流？") == .ask("鲸鱼会用什么方式交流"))
}
precondition(Command("Toward a better day") == nil && Command("Towa’s camera") == nil)
precondition(Command("偷啊，我前面有什么") == forward && Command.revisedAddress("偷哇我前面有什么").flatMap(Command.init) == forward)
precondition(Command("偷啊我前面有什么好吃的") == nil && Command("偷啊开启在线空间理解") == nil)
for actor in ["托瓦", "Tova", "头哇"] {
    for playback in [[], ["空间感知已开启。"]] {
        let accumulated = "Tova 开启空间感知。" + (playback.first ?? "") + actor + "，我前面有什么？"
        precondition(Command.preferredTranscript([accumulated], playback: playback).flatMap(Command.init) == forward)
    }
    precondition(Command.userUtterance("好，主人，" + actor + "，我来看看", playback: [startCue]).map(Command.normalize) == Command.normalize(actor))
    precondition(Command.userUtterance("好，主人，" + actor + "，我前面有什么，我来看看", playback: [startCue]).flatMap(Command.init) == forward)
    precondition(Command.preferredTranscript([startCue, "不相关", actor + "我的前面有什么"], playback: [startCue]).flatMap(Command.init) == forward)
}
precondition(Command.preferredTranscript([startCue, "Towa 开启云端视觉"], playback: [startCue]) == nil)
precondition(Command.preferredTranscript([startCue, "错啊前面有什么"], playback: [startCue]) == nil)
precondition(Command.preferredTranscript(["不要问我前面有什么", "Towa 我前面有什么"], playback: [startCue]).flatMap(Command.init) != forward)
precondition(Command.preferredTranscript(["可以问前面有什么", "Towa，我前面有什么"], playback: ["可以问前面有什么"]) == nil)
precondition(Command.userUtterance("我在请说开启空间感知", playback: ["我在，请说。"]) == "开启空间感知")
precondition(Command.userUtterance("诶我在开启空间感知", playback: ["诶，我在。"]) == "开启空间感知")
precondition(Command.userUtterance("诶我在开启在线空间理解", playback: ["诶，我在。"]) == nil)
let askItem = Command.ask(Command.unspecifiedItemQuestion)
precondition(Command("Tova，我想找一个什么东西，你能帮我带我找吗？") == askItem)
precondition(Command.conversationalFollowUp("我想找一样东西") == askItem)
precondition(Command("Tova，我想找一下我的钥匙，你能帮我找到吗？") == .find("钥匙"))
precondition(Command("头哇，能帮我找我的黑色卡包吗？") == .find("黑色卡包"))
precondition(Command("头哇，帮我找一部手机") == .find("手机"))
precondition(Command.itemReply("我的钥匙") == .find("钥匙") && Command.itemReply("就是那只红色的水杯") == .find("那只红色的水杯"))
precondition(Command.itemReply("暂停感知") == nil && Command.itemReply("开启在线空间理解") == nil && Command.itemReply("我今天有点累") == nil)
print("Repeated Tova addresses, front queries, overlapping playback, N-best safeguards and object clarification passed")

for phrase in ["前面有什么", "前方有什么", "左边有什么", "右边有什么", "左前方有什么", "右前方有什么", "再详细说一下"] {
    precondition(Command.followUp(" " + phrase + "？") == .ask(phrase))
    precondition(Command(phrase) == nil)
}
precondition(Command.followUp("前面 有什么？") == .ask("前面有什么"))
precondition(Command.followUp("再说一遍。") == .ask("重复上一条描述"))
for phrase in ["", "“前面有什么”", "开启感知", "开启在线空间理解", "帮我找手机", "不要再说一遍",
               "他说右边有什么", "天气怎么样", "你看前面有什么", "前面有什么？然后暂停感知", "我再说一遍"] {
    precondition(Command.followUp(phrase) == nil)
}
print("Only complete spatial follow-up questions and replay requests accepted")

// A request to hear the surroundings uses the same single fresh overview as
// the home button, including after a wake acknowledgement or during follow-up.
let overview = Command.ask("描述一下周围")
for request in ["给我播放周围环境", "给我播报一下周围的环境", "请帮我描述一下周围", "播报下周围环境吧", "说一下周围的情况", "我周围有什么"] {
    for wake in ["托瓦", "Hey TOVA", "嘿头发", "托娃", "臭宝"] {
        precondition(Command(wake + "，" + request + "。") == overview)
    }
    precondition(Command.followUp(request + "。") == overview)
    precondition(Command(request) == nil)
}
precondition(Command.preferredTranscript(["臭宝给我播放周围环境", "托瓦，给我播放周围环境"], playback: []).flatMap(Command.init) == overview)
precondition(Command.userUtterance("臭宝给我播放周围环境", playback: ["可以说托瓦，给我播放周围环境"]) == nil)
for request in ["给我播放周围环境的录音", "播放音乐", "他说给我播放周围环境", "不要播放周围环境", "请给我播放周围环境然后关闭摄像头"] {
    precondition(Command.followUp(request) == nil)
    precondition(Command("臭宝" + request) == nil)
    precondition(Command("托瓦，" + request) == .ask(request))
}
precondition(Command("错啊给我播放周围环境") == nil)
precondition(Command("托瓦开启播报") == .narration(true))
print("Spoken environment requests route to the home overview across wake variants and follow-up")

// Synthetic chest-camera trajectories sampled at the same cadence as Perception.
func pose(_ i: Int, x: Float = 0, y: Float = 1.3, z: Float = 0,
          yaw: Float = 0, pitch: Float = 0, tracked: Bool = true) -> CameraPose {
    let h = yaw * .pi / 180, v = pitch * .pi / 180
    return CameraPose(time: Double(i) * 0.5, position: SIMD3(x, y, z),
                      forward: SIMD3(sin(h)*cos(v), sin(v), -cos(h)*cos(v)), tracked: tracked)
}
func contact(_ name: String, _ range: Float, size: CGFloat, x: CGFloat = 0.5) -> PathObject {
    PathObject(name: name, rect: CGRect(x: x-size/2, y: 0.5-size/2, width: size, height: size), distance: range)
}
var deskAlert = ProximityAlert()
var deskNarration = SceneNarrationGate()
var deskDescriptions = 0
for i in 0..<240 {
    let wobble = sin(Float(i)*0.5)
    let seat = pose(i, x: 0.06*wobble, y: 1.25 + 0.05*wobble, z: 0.07*wobble,
                    yaw: 16*wobble, pitch: -14 + 8*wobble)
    let range: Float = i.isMultiple(of: 9) ? 1.9 : 0.38 + 0.12*wobble
    let object = contact(i.isMultiple(of: 3) ? "桌子" : "笔记本电脑", range, size: 0.45)
    precondition(deskAlert.update(pose: seat, depth: i.isMultiple(of: 17) ? nil : range,
                                  objects: [object], sensitivity: "高") == nil)
    let key = i < 10 || (i / 6).isMultiple(of: 2) ? "电脑和桌子" : "键盘和桌子"
    if deskNarration.permits(pose: seat, key: key, targetX: nil) {
        deskDescriptions += 1
        deskNarration.accepted(pose: seat, key: key, targetX: nil)
    }
}
precondition(deskDescriptions == 1)

let walking = (0...7).map { i in pose(i, z: -Float(i) * 0.25) }
func walkingCues(_ poses: [CameraPose], distances: [Float?], sensitivity: String = "标准") -> [Int] {
    var alert = ProximityAlert()
    return poses.indices.filter { alert.update(pose: poses[$0], depth: distances[$0], objects: [], sensitivity: sensitivity) == .obstacle }
}
let shrinking: [Float?] = walking.indices.map { 2.2 - Float($0) * 0.25 }
precondition(walkingCues(walking, distances: shrinking) == [4])
precondition(walkingCues(walking, distances: shrinking, sensitivity: "低") == [6])
precondition(walkingCues(walking, distances: shrinking, sensitivity: "高") == [3])
func obstacleNotice(_ objectName: String, shift: CGFloat = 0, distanceOffset: Float = 0, duplicate: Bool = false) -> String {
    var alert = ProximityAlert()
    for index in 0...4 {
        let meters = 2.2 - Float(index) * 0.25
        let item = contact(objectName, meters + distanceOffset, size: 0.20, x: 0.5 + shift)
        _ = alert.update(pose: walking[index], depth: meters, objects: duplicate ? [item, item] : [item], sensitivity: "标准")
    }
    return alert.descriptionAtAlert
}
precondition(obstacleNotice("椅子") == "镜头前方可能有椅子，约 1.2 米")
precondition(obstacleNotice("椅子", shift: 0.18) == "镜头前方可能有物体，约 1.2 米")
precondition(obstacleNotice("椅子", duplicate: true) == "镜头前方可能有物体，约 1.2 米")
precondition(obstacleNotice("椅子", distanceOffset: 0.8) == "镜头前方可能有物体，约 1.2 米")
let lean = walking.indices.map { pose($0, y: 1.3 - Float($0)*0.09, z: -Float($0)*0.25, pitch: -Float($0)*4) }
let pan = walking.indices.map { pose($0, yaw: Float($0)*9) }
let sideStep = walking.indices.map { pose($0, x: Float($0)*0.25) }
let drift = walking.indices.map { pose($0, z: -Float($0)*0.25, tracked: false) }
for trajectory in [lean, pan, sideStep, drift] { precondition(walkingCues(trajectory, distances: shrinking).isEmpty) }
precondition(walkingCues(walking, distances: [3, nil, 2.5, nil, 0.4, nil, 0.5, nil]).isEmpty)
precondition(walkingCues(walking, distances: [3, 3, 3, 3, 0.4, 0.4, 0.4, 0.4]).isEmpty)

func movingCues(_ name: String, x: CGFloat = 0.5, cameraMoves: Bool = false,
                duplicate: Bool = false, grows: Bool = true) -> [ApproachCue] {
    var alert = ProximityAlert()
    return (0..<6).compactMap { i in
        let object = contact(name, 2.25-Float(i)*0.32, size: grows ? 0.24+CGFloat(i)*0.045 : 0.24, x: x)
        return alert.update(pose: pose(i, z: cameraMoves ? -0.16*Float(i) : 0), depth: 2.5,
                            objects: duplicate ? [object, object] : [object], sensitivity: "标准")
    }
}
precondition(movingCues("人") == [.person])
precondition(movingCues("自行车") == [.vehicle])
precondition(movingCues("笔记本电脑").isEmpty && movingCues("人", grows: false).isEmpty)
precondition(movingCues("人", x: 0.82).isEmpty && movingCues("人", duplicate: true).isEmpty)
precondition(movingCues("人", cameraMoves: true).isEmpty)

precondition(deskNarration.permits(pose: pose(242, z: -3), key: "走廊", targetX: nil))
deskNarration.accepted(pose: pose(242, z: -3), key: "走廊", targetX: nil)
precondition(!deskNarration.permits(pose: pose(245, z: -6), key: "走廊", targetX: nil))
print("Desk: 240 samples, zero proximity alerts, one environment description.")
print("Walking approach, stationary moving target, pose/track quality, depth dropout and deduplication checks passed.")

var intersection = SceneNarrationGate()
intersection.accepted(pose: pose(0), key: "路面", targetX: nil)
for index in 8...9 {
    precondition(!intersection.permits(pose: pose(index), key: "路口", targetX: nil, seesTrafficSignal: true))
}
precondition(intersection.permits(pose: pose(10), key: "路口", targetX: nil, seesTrafficSignal: true))
intersection.accepted(pose: pose(10), key: "路口", targetX: nil)
for index in 11...40 {
    precondition(!intersection.permits(pose: pose(index), key: "路口", targetX: nil, seesTrafficSignal: true))
}

let ambient = "我们去门口托瓦前面有什么"
let segments: [(start: TimeInterval, duration: TimeInterval, range: NSRange)] = [
    (0, 1.2, NSRange(location: 0, length: 5)),
    (2.4, 0.5, NSRange(location: 5, length: 2)),
    (3.1, 0.8, NSRange(location: 7, length: 5))
]
precondition(Command(Command.latestUtterance(ambient, segments: segments)) == .ask("前面有什么"))
let continuous = [segments[0], (1.3, 0.5, segments[1].range), (1.9, 0.8, segments[2].range)]
precondition(Command(Command.latestUtterance(ambient, segments: continuous)) == nil)
precondition(Command.latestUtterance("托瓦", segments: []) == "托瓦")
let pausedAddress = "聊完了嘿Tova恢复空间感知"
let pieces = ["聊完了", "嘿Tova", "恢复空间感知"].map { (pausedAddress as NSString).range(of: $0) }
let pausedSegments = [(0.0, 1.0, pieces[0]), (2.0, 0.4, pieces[1]), (3.5, 0.5, pieces[2])]
precondition(Command(Command.latestUtterance(pausedAddress, segments: pausedSegments)) == .resume)
let unrelatedLater = [pausedSegments[0], pausedSegments[1], (8.0, 0.5, pieces[2])]
precondition(Command(Command.latestUtterance(pausedAddress, segments: unrelatedLater)) == nil)
for preface in ["她刚才说", "不要喊", "别叫", "比如"] {
    let suffix = "偷娃，开启在线空间理解"
    let text = preface + suffix
    let segments = [(0.0, 0.4, (text as NSString).range(of: preface)),
                    (1.8, 1.3, (text as NSString).range(of: suffix))]
    precondition(Command(Command.latestUtterance(text, segments: segments)) == nil)
}
print("Standby utterance boundary checks passed")

precondition(Command("托瓦，开始空间感知") == .start)
precondition(Command("TOVA，关闭摄像头") == .stop)
precondition(Command("托瓦，关闭空间播报") == .narration(false))

precondition(Command("嘿，头发，开启空间感知") == .start)
precondition(Command("Hey TOVA，前方 1.5 米有车吗？") == .ask("前方 1.5 米有车吗"))
precondition(Command("头发长了怎么办") == nil)
precondition(Command("嘿，托瓦，开启在线空间理解") == .cloudVision(true))
precondition(Command("嗨头发，关闭云端视觉") == .cloudVision(false))
let opening = "欢迎使用。你可以说托瓦，开启空间感知。"
precondition(Command.userUtterance("偷法，开启空间感知", playback: [opening]) == nil)
precondition(Command.userUtterance("托娃", playback: [opening]) == nil)
precondition(Command.userUtterance("嘿，头发", playback: [opening]) == "嘿，头发")
let interruption = Command.userUtterance("欢迎使用嘿，头发，暂停感知", playback: [opening])
precondition(interruption.flatMap(Command.init) == .pause)
let cue = "我在，请说。"
precondition(Command.userUtterance("请说", playback: [cue]) == nil)
precondition(Command.userUtterance("我在请说开启空间感知", playback: [cue]) == "开启空间感知")
precondition(Command.userUtterance("前面有什么", playback: [cue]) == "前面有什么")
print("Playback interruption, echo suppression and service command checks passed")

precondition(Command("嘿，哈哈，暂停感知") == .pause)
precondition(!Command.wakeWords.contains("嘿哈哈"))
for ambient in ["嘿哈哈", "嘿哈哈天气怎么样", "嘿哈哈帮我找手机", "嘿哈哈开启在线空间理解", "嘿哈哈暂停感知是什么意思", "刚才嘿哈哈暂停感知"] {
    precondition(Command(ambient) == nil)
}
precondition(Command("嘿头花，暂停感知") == .pause)
let expectedControl = "嘿，头发，暂停感知"
precondition(Command.preferredTranscript(["嘿哈哈暂停感知", expectedControl], playback: []) == expectedControl)
precondition(Command.preferredTranscript(["嘿托画暂停感知", expectedControl], playback: []) == expectedControl)
precondition(Command.preferredTranscript(["嘿哈哈", "嘿头发"], playback: []) == "嘿哈哈")
precondition(Command.preferredTranscript(["讨论了暂停感知", expectedControl], playback: []) == "讨论了暂停感知")
precondition(Command.preferredTranscript(["嘿头发暂停感知", "嘿托瓦开始感知"], playback: []) == "嘿头发暂停感知")
precondition(Command.preferredTranscript(["嘿哈哈暂停感知", expectedControl], playback: [expectedControl]) == nil)
precondition(Command.preferredTranscript(["嘿托瓦不要暂停感知", expectedControl], playback: []) == "嘿托瓦不要暂停感知")
precondition(Command.preferredTranscript(["嘿别给我暂停感知", expectedControl], playback: []) == "嘿别给我暂停感知")
print("Observed iPhone ASR confusion and N-best conservative control selection passed")

// Recorded iPhone Mandarin ASR hypotheses for five spoken English-name commands.
let recordedTova: [(String, Command)] = [
    ("丑吧恢复感知", .resume), ("偷吧开启感知", .start), ("抽吧开启感知", .start),
    ("头发开启空间理解", .start), ("秋吧恢复空间感知", .resume), ("臭吧恢复空间感知", .resume),
    ("抽吧恢复空间感知", .resume), ("臭宝前面有什么", .ask("前面有什么")), ("臭吧前面有什么", .ask("前面有什么")),
    ("错啊前面有什么", .ask("前面有什么"))
]
for (transcript, expected) in recordedTova {
    precondition(Command.preferredTranscript([transcript], playback: []).flatMap(Command.init) == expected)
}
for prefix in ["丑吧", "偷吧", "抽吧", "头发", "秋吧", "臭吧", "臭宝", "错啊"] {
    precondition(!Command.wakeWords.contains(prefix))
    for tail in ["", "怎么打理", "丑不丑", "我在工作", "帮我找手机", "开启在线空间理解", "关闭在线空间理解",
                 "打开云端视觉", "不要开启感知", "前面有什么好吃的", "开启空间理解是什么意思"] {
        precondition(Command(prefix + tail) == nil)
    }
    precondition(Command("他说" + prefix + "前面有什么") == nil)
    precondition(Command("不要" + prefix + "开启空间理解") == nil)
}
precondition(Command.preferredTranscript(["抽吧开启感知", "托瓦开启感知"], playback: []) == "托瓦开启感知")
precondition(Command("错啊开启感知") == nil)
precondition(Command("没错啊前面有什么") == nil)
precondition(Command.preferredTranscript(["臭宝前面有什么", "Tova，前面有什么"], playback: []) == "Tova，前面有什么")
precondition(Command.preferredTranscript(["臭宝前面有什么", "Tova，开启感知"], playback: []) == "臭宝前面有什么")
precondition(Command.preferredTranscript(["头发不要开启感知", "托瓦开启感知"], playback: []).flatMap(Command.init) == nil)
precondition(Command.preferredTranscript(["臭吧开启在线空间理解", "托瓦开启在线空间理解"], playback: []).flatMap(Command.init) == nil)
precondition(Command.userUtterance("臭吧前面有什么", playback: ["可以说托瓦，前面有什么"]) == nil)
precondition(Command.userUtterance("我在请说臭宝前面有什么", playback: [cue]).flatMap(Command.init) == .ask("前面有什么"))
print("All five spoken Tova commands recovered from iPhone ASR with ambient, consent, echo and N-best checks")

let mixed = "欢饮使用嘿，头发，暂停感知"
precondition(Command.userUtterance(mixed, playback: [opening]).flatMap(Command.init) == .pause)
precondition(Command.userUtterance("欢饮使用嘿，哈哈，暂停感知", playback: [opening]).flatMap(Command.init) == .pause)
precondition(Command.preferredTranscript(["欢迎使用", mixed], playback: [opening]).flatMap(Command.init) == .pause)
precondition(Command.preferredTranscript(["欢迎使用", "嘿，头发，开启空间感知"], playback: [opening]) == nil)
precondition(Command.preferredTranscript(["欢迎使用", "嘿头发帮我找手机"], playback: [opening]) == nil)
for nonCommand in ["他刚刚说嘿头发暂停感知", "不要喊嘿头发暂停感知", "欢饮使用嘿头发不要暂停感知", "天气很好嘿头发暂停感知"] {
    precondition(Command.userUtterance(nonCommand, playback: [opening]).flatMap(Command.init) != .pause)
}
print("Overlapping playback + distinct addressed action checks passed")

// Actual Mandarin transcripts of synthesized English Towa on a paired iPhone.
precondition(Command("抽啊开始感知") == .start)
precondition(Command("偷啊我前面有什么") == .ask("前面有什么"))
precondition(Command("托啊我想找一下我的钥匙你能帮我找到吗") == .find("钥匙"))
precondition(Command("抽啊我今天要出差") == nil)
precondition(Command("抽啊开启在线空间理解") == nil)
print("Observed Towa recognition and protected service controls passed")

for words in ["看看前面", "帮我看看前面", "帮我查看一下前面的东西", "查看前面的一些东西", "描述一下我前面的情况", "请帮我看一下眼前有什么"] {
    precondition(Command.quickOverview(words) && Command.followUp(words) == .ask("前面有什么"), words)
    precondition(Command("托瓦，" + words) == .ask("前面有什么"))
}
for words in ["他说帮我查看一下前面的东西", "前面有什么危险", "帮我看看前面有没有障碍物", "描述一下周围的台阶", "别看前面", "前面有什么好吃的", "查看前面的东西要怎么操作"] {
    precondition(!Command.quickOverview(words), words)
}
for words in ["从这里到那个门口要走多少步", "从这里到那个门口，大概要走多少步？", "到门口还有几步", "到门口还要走几步", "我离门还有多少步", "门口离我有多远", "帮我看一下到左边的门要走几步", "离那扇门还有几米", "到右前方的门口还有几步"] {
    precondition(Command.asksDoorDistance(words), words)
    guard case .ask(let q) = Command.followUp(words) else { fatalError(words) }
    precondition(Command.asksDoorDistance(q))
    guard case .ask(let named) = Command("托瓦，" + words) else { fatalError(words) }
    precondition(Command.asksDoorDistance(named) && Command.ask(q).recognitionDelay < 0.4)
}
for words in ["门口有什么", "从门口到厨房几步", "我到厕所门口要走几步", "从这里到门口再到车站几步", "门口还有几步台阶", "不要问门口离我多远", "他说到门几步", "到门口几步是什么意思", "到后门几步", "门口要怎么过马路"] {
    precondition(!Command.asksDoorDistance(words), words)
}
precondition(Command.doorReply("左边那扇") == .ask("到左边的门口还有几步"))
precondition(Command.doorReply("左边那扇门坏了") == nil)
precondition(Command.ask("前面有什么").recognitionDelay < 0.4 && Command.cloudVision(true).recognitionDelay >= 0.95)
print("Quick overview, natural door distance requests, scope and endpoint policies passed.")
var searchGate = SceneNarrationGate()
searchGate.accepted(pose: pose(0), key: "没有杯子", targetX: nil)
precondition(!searchGate.permits(pose: pose(1), key: "左杯子", targetX: 0.2))
precondition(searchGate.permits(pose: pose(2), key: "左杯子", targetX: 0.2))
searchGate.accepted(pose: pose(2), key: "左杯子", targetX: 0.2)
precondition(!searchGate.permits(pose: pose(3), key: "左杯子", targetX: 0.21))
for words in ["托啊在详细说一下", "托瓦再详细说说", "Tova，在详细说一下"] {
    precondition(Command(words) == .ask("再详细说一下"), words)
}
precondition(Command.followUp("在详细说一下") == .ask("再详细说一下"))
precondition(Command.asksDoorDistance("要走几步才能到那个门口"))
precondition(!Command.asksDoorDistance("要走几步才能到那个门口附近的路口"))

precondition(Command("托瓦，打开深度相机") == .depth(true))
precondition(Command("偷王，读出中心距离") == .readDepth)
precondition(Command("TOVA，请关闭深度相机") == .depth(false))
precondition(Command("托瓦，关闭摄像头") == .stop)
precondition(Command("托瓦，不要打开深度相机") != .depth(true))
precondition(Command("托瓦，打开深度相机是什么意思") != .depth(true))
print("Explicit depth controls and existing camera command passed")

for phrase in ["解除防误触", "解除锁屏", "关闭防误触", "解除锁定", "解锁", "解锁屏幕", "请帮我解除防误触模式", "退出防误触", "请解锁一下吧"] {
    for name in ["托瓦", "偷王", "TOVA", "嘿，头瓦"] {
        precondition(Command(name + "，" + phrase) == .unlockTouch)
    }
    precondition(Command(phrase) == nil)
    precondition(Command.launchRequest(phrase) == nil)
    precondition(Command.followUp(phrase) == nil)
    precondition(Command.conversationalFollowUp(phrase, chatting: true) == nil)
    precondition(Command.itemReply(phrase) == nil)
}
for phrase in ["托瓦不要解锁", "托瓦，别解除防误触", "托瓦解锁是什么意思", "托瓦，解锁后怎么办", "有人说托瓦，解锁",
               "托瓦帮我‘解锁’", "托瓦，帮我「关闭防误触」", "托瓦，我说的是解锁", "托瓦，你能解释一下防误触吗",
               "托瓦解锁车门", "托瓦开启防误触", "托瓦锁定屏幕", "头发解锁", "嘿哈哈解锁", "抽啊解锁"] {
    precondition(Command(phrase) != .unlockTouch)
}
let lockPrompt = ["防误触已开启。需要时，可以说托瓦，解除防误触。"]
precondition(Command.preferredTranscript(["偷王解除防误触"], playback: lockPrompt) == nil)
precondition(Command.preferredTranscript(["防误触已开启", "嘿，托瓦，解锁"], playback: lockPrompt) == nil)
precondition(Command.preferredTranscript(["嘿头法不要解锁", "嘿头瓦解锁"], playback: []).flatMap(Command.init) != .unlockTouch)
precondition(Command.preferredTranscript(["我在请说，‘解锁’"], playback: ["我在请说"]) == nil)
precondition(Command.revisedAddress("头啊解锁") == nil)
for (lead, tail) in [("不要", "解除防误触"), ("他说", "托瓦解锁"), ("比如", "解锁屏幕"), ("请勿", "解锁")] {
    let text = lead + tail
    let latest = Command.latestUtterance(text, segments: [
        (0, 0.2, NSRange(location: 0, length: lead.utf16.count)),
        (1.5, 0.3, NSRange(location: lead.utf16.count, length: tail.utf16.count))
    ])
    precondition(latest == text)
}
precondition(Command.unlockTouch.recognitionDelay >= 0.95)
print("Touch guard checks passed: deliberate names, natural commands, negation, quotations, ordinary follow-ups, playback and recognition alternatives.")

for phrase in ["隐私政策", "读一下隐私政策", "朗读隐私摘要", "隐私协议", "安全与隐私", "听听隐私政策",
               "我想听一听隐私政策摘要", "请帮我念一下隐私协议吧", "给我播放隐私说明", "麻烦你读一读安全和隐私"] {
    for name in ["托瓦", "偷王", "TOVA", "嘿，头瓦"] {
        precondition(Command(name + "，" + phrase) == .privacySummary, phrase)
    }
    precondition(Command(phrase) == nil && Command.launchRequest(phrase) == nil)
    precondition(Command.followUp(phrase) == nil && Command.conversationalFollowUp(phrase, chatting: true) == nil)
    precondition(Command.itemReply(phrase) == nil, phrase)
}
for phrase in ["托瓦，不要朗读隐私政策", "托瓦，别念隐私摘要", "她说托瓦，隐私政策", "托瓦，“隐私政策”",
               "托瓦，隐私政策是什么意思", "托瓦，听听隐私政策的录音文件", "嘿哈哈隐私政策"] {
    precondition(Command(phrase) != .privacySummary, phrase)
}
precondition(Command("托瓦，隐私政策里写了什么") == .ask("隐私政策里写了什么"))
precondition(Command("托瓦，请帮我找隐私政策文件") == .find("隐私政策文件"))
precondition(Command("托瓦，关闭在线空间理解") == .cloudVision(false))
precondition(Command("托瓦，帮助") == .help)
precondition(Command.preferredTranscript(["托瓦隐私政策"], playback: ["可以说托瓦，隐私政策。"]) == nil)
print("Local privacy summary checks passed for addressed playback, ordinary questions, negation and echo.")

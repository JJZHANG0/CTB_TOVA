import Foundation
import AVFoundation
import UIKit

// iPhone Simulator runner. Supply -D TOVA_VOICE_TEST and copy Prompts into
// the executable's bundle. Only the microphone/permission boundary is simulated.
let output = SpeechOutput()
let voice = Voice()
var commands = [Command]()
var wakes = 0
voice.bind(to: output)
voice.onWake = { wakes += 1 }
voice.execute = { commands.append($0) }
let defaults = UserDefaults.standard
defaults.set(true, forKey: "speech")
defaults.set(false, forKey: "cloudSpeech")
defaults.set(false, forKey: "cloudTTS")
defaults.set(0.01, forKey: "volume")

func flush(_ seconds: TimeInterval) {
    let end = Date().addingTimeInterval(seconds)
    while end.timeIntervalSinceNow > 0 {
        RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.03)))
    }
}

precondition(!voice.readyForTouchGuard)
// Automatic locking also works in tap-only mode. Neither mode may replace the
// other's escape mechanism, even if a pending countdown completes concurrently.
MainActor.assumeIsolated {
    let guardState = TouchGuard()
    let trailID = UUID()
    guardState.lockForSession(trailID)
    guardState.lock()
    precondition(guardState.mode == .timed(trailID) && !guardState.manual)
    guardState.unlock()
    precondition(!guardState.locked)
    guardState.lock()
    guardState.lockForSession(UUID())
    precondition(guardState.manual)
    guardState.unlock()
    precondition(!guardState.locked)
}

func wakeClip(_ name: String) -> [AVAudioPCMBuffer] {
    let url = Bundle.main.url(forResource: name, withExtension: "wav")!
    let file = try! AVAudioFile(forReading: url)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try! file.read(into: buffer)
    return [buffer]
}
let english = Voice()
var englishCommands = [Command]()
english.execute = { englishCommands.append($0) }
let callAudio = wakeClip("Tova")
var englishCalls = 0
english.onWake = { englishCalls += 1 }
english.start()
let stale = english.simulatedInput!
english.simulateEnglishCall(wakeClip("Towa"))
precondition(englishCalls == 0 && !english.commandWindow)
english.simulateEnglishCall(callAudio)
stale("托瓦", true)
english.simulateEnglishCall(callAudio)
precondition(englishCalls == 1 && english.commandWindow && english.acknowledgementPlaying)
english.waitingForItem = { true }
english.simulatedInput!("重读路牌", true)
precondition(englishCommands == [.replayBoard] && !english.commandWindow)
english.stop()
english.start()
english.expectAccessibilitySpeech("你可以叫 TOVA。")
english.simulateEnglishCall(callAudio)
precondition(!english.commandWindow && englishCalls == 1)
english.stop()
english.simulateEnglishCall(callAudio)
precondition(englishCalls == 1)
print("English audio match, near miss, echo guard and late callback checks passed.")
voice.start()
precondition(voice.readyForTouchGuard)
let firstInput = voice.simulatedInput!
output.offer(SpeechPrompt.welcome, priority: .requested)
precondition(output.speaking && voice.standbyEnabled)
firstInput(SpeechPrompt.welcome, false)  // the app's own greeting must not wake it
precondition(output.speaking && wakes == 0 && commands.isEmpty)
firstInput("嘿，头发", false)
precondition(!output.speaking && wakes == 1)
firstInput("嘿，头发，暂停感知", false)
firstInput("嘿，头发，暂停感知", true)
firstInput("嘿，头发，暂停感知", true)
flush(1)
precondition(commands == [.pause] && wakes == 1 && voice.standbyEnabled)

voice.simulatedInput!("嘿，头发", true)
precondition(voice.commandWindow && voice.acknowledgementPlaying)
let afterCue = voice.simulatedInput!
afterCue("我在请说", false)
precondition(voice.acknowledgementPlaying)
afterCue("开启空间感知", false)
precondition(!voice.acknowledgementPlaying)
afterCue("开启空间感知", true)
afterCue("开启空间感知", true)
precondition(commands == [.pause, .start] && !voice.commandWindow)

voice.stop()
output.offer(SpeechPrompt.welcome, priority: .requested)
precondition(output.speaking)
voice.listenOnce()
precondition(!output.speaking && voice.oneShot && !voice.standbyEnabled)
let oneShotInput = voice.simulatedInput!
oneShotInput("帮我找手机", false)
oneShotInput("帮我找手机", true)
precondition(commands == [.pause, .start, .find("手机")] && !voice.enabled && !voice.oneShot)

voice.start()
voice.simulatedInput!("嘿，头发", true)
let before = commands
voice.simulatedInput!("我在，请说", true)
flush(0.5)
voice.simulatedInput!("我在", true)
flush(11.8)
precondition(commands == before && !voice.commandWindow && voice.standbyEnabled)
output.stop()
output.offer(SpeechPrompt.welcome, priority: .requested)
let physicalFixtureInput = voice.simulatedInput!
physicalFixtureInput("嘿哈哈", false)
precondition(output.speaking && commands == before)
physicalFixtureInput("你好主人我在听嘿哈哈暂停感知", false)
precondition(!output.speaking)
physicalFixtureInput("你好主人我在听嘿哈哈暂停感知", true)
physicalFixtureInput("你好主人我在听嘿哈哈暂停感知", true)
precondition(commands == before + [.pause])
voice.stop()
output.stop()
voice.start()
let beforeAccessibilityAnswer = commands
voice.expectAccessibilitySpeech("你可以说，托瓦，开启空间感知。")
voice.simulatedInput!("托瓦，开启空间感知", true)
precondition(commands == beforeAccessibilityAnswer)
voice.simulatedInput!("嘿，头发，暂停感知", true)
precondition(commands == beforeAccessibilityAnswer + [.pause])
voice.stop()
// A streaming recognition request can report only the wake word first, pause
// long enough for the acknowledgement, then revise the SAME request to a sentence.
let spacedVoice = Voice()
spacedVoice.bind(to: output)
spacedVoice.execute = { commands.append($0) }
spacedVoice.start()
let beforeSpacedCommand = commands
let pausedDelivery = spacedVoice.simulatedInput!
pausedDelivery("托瓦", false)
flush(0.48)
precondition(spacedVoice.commandWindow)
pausedDelivery("托瓦，开启空间理解", true)
precondition(commands == beforeSpacedCommand + [.start])
spacedVoice.simulatedInput!("前面有什么？", true)
precondition(commands == beforeSpacedCommand + [.start, .ask("前面有什么")])
spacedVoice.simulatedInput!("刚才他说前面有什么", true)
precondition(commands.count == beforeSpacedCommand.count + 2)
spacedVoice.simulatedInput!("托瓦，暂停感知", true)
spacedVoice.simulatedInput!("前面有什么", true)
precondition(commands == beforeSpacedCommand + [.start, .ask("前面有什么"), .pause])
spacedVoice.stop()
// The user gets a full response window after audio finishes, even if playback
// was longer than the window. A bare place is meaningful only after a question.
let talk = Voice(followUpDuration: 0.6)
let speaker = SpeechOutput()
var turns = [Command]()
var waitingForGoal = false
var guiding = false
talk.waitingForDestination = { waitingForGoal }
talk.guiding = { guiding }
talk.bind(to: speaker)
talk.execute = { command in turns.append(command) }
talk.start()
speaker.offer(SpeechPrompt.welcome, priority: .requested)
talk.simulatedInput!("头脑，开启空间感知", true)
precondition(!speaker.speaking && turns == [.start])
talk.simulatedInput!("厕所", true)
precondition(turns.count == 1)
speaker.offer(SpeechPrompt.ready, priority: .requested)
talk.answerReady()
let spokenDeadline = Date().addingTimeInterval(5)
while speaker.speaking && Date() < spokenDeadline { flush(0.05) }
precondition(!speaker.speaking)
talk.simulatedInput!("我该往左走还是往右走？", true)
precondition(turns.last == .ask(Command.routeChoiceQuestion))
waitingForGoal = true
speaker.offer("主人，你想去哪儿？", priority: .requested)
talk.answerReady()
talk.simulatedInput!("主人，你想去哪儿", true)
precondition(turns.count == 2 && speaker.speaking)
talk.simulatedInput!("厕所", true)
precondition(!speaker.speaking && turns.last == .find("卫生间"))
waitingForGoal = false
talk.endConversation()
talk.simulatedInput!("我该往左走还是往右走", true)
precondition(turns.count == 3)
guiding = true
talk.simulatedInput!("我该往左走还是往右走", true)
precondition(turns.count == 4 && turns.last == .ask(Command.routeChoiceQuestion))
talk.stop()
talk.start()
talk.simulatedInput!("你给我开启空间感知吧", true)
precondition(turns.count == 5 && turns.last == .start)
talk.simulatedInput!("你给我开启空间感知吧", true)
precondition(turns.count == 5)
talk.stop()
let walking = Voice(followUpDuration: 0.6)
var direct = [Command]()
walking.guiding = { true }
walking.bind(to: speaker)
walking.execute = { direct.append($0) }
walking.start()
walking.endConversation()
walking.simulatedInput!("他说帮我看看前面", true)
precondition(direct.isEmpty)
walking.simulatedInput!("帮我查看一下前面的东西", false)
flush(0.42)
precondition(direct == [.ask("前面有什么")])
walking.endConversation()
walking.simulatedInput!("从这里到那个门口大概要走多少步", true)
precondition(direct.last == .ask("从这里到那个门口大概要走多少步"))
walking.waitingForDoor = { true }
walking.simulatedInput!("左边那扇", true)
precondition(direct.last == .ask("到左边的门口还有几步"))
walking.stop()
// A second address must work after a completed answer, while the answer
// is still playing, and across a brief echo-only revision of the question.
let repeatVoice = Voice()
let repeatSpeaker = SpeechOutput()
repeatVoice.bind(to: repeatSpeaker)
var repeats = [Command]()
var quickCues = [Bool]()
repeatVoice.execute = { command in
    repeats.append(command)
    quickCues.append(repeatVoice.acknowledgeThisTurn)
}
repeatVoice.start()
repeatVoice.simulatedInput!("托瓦，开始感知", true)
repeatSpeaker.offer(SpeechPrompt.welcome, priority: .requested)
repeatVoice.answerReady()
repeatVoice.simulatedInput!("托瓦，我前面有什么", false)
precondition(!repeatSpeaker.speaking)
repeatVoice.simulatedInput!("", false)
flush(0.44)
precondition(repeats == [.start, .ask("前面有什么")] && quickCues == [true,true])
repeatVoice.simulatedInput!("托瓦", true)
precondition(repeatVoice.commandWindow && repeatVoice.acknowledgementPlaying)
repeatVoice.simulatedInput!("诶我在", true)
repeatVoice.simulatedInput!("我前面有什么", true)
precondition(repeats.count == 3 && repeats.last == .ask("前面有什么") && !quickCues.last!)
repeatVoice.simulatedInput!("托瓦", true)
precondition(repeatVoice.acknowledgementPlaying)
repeatVoice.simulatedInput!("托瓦", true)
precondition(repeatVoice.acknowledgementPlaying)
repeatVoice.simulatedInput!("我想找个东西你能帮我吗", true)
precondition(repeats.last == .ask(Command.unspecifiedItemQuestion))
repeatVoice.waitingForItem = { true }
repeatVoice.simulatedInput!("我的钥匙", true)
precondition(repeats.last == .find("钥匙"))
repeatVoice.waitingForItem = nil
repeatVoice.simulatedInput!("托瓦我前面有什么", false)
repeatVoice.simulatedInput!("不要问了", true)
flush(0.75)
precondition(repeats.last == .find("钥匙"))
repeatVoice.stop()
repeatVoice.start()
for near in ["抽啊", "Towa", "Tava", "Toba", "Nova", "T. O. V. A.", "TOVA", "Towa，开启在线空间理解"] {
    repeatVoice.simulatedInput!(near, true)
    precondition(!repeatVoice.commandWindow && !repeatVoice.acknowledgementPlaying)
}
precondition(repeats.last == .find("钥匙"))
repeatVoice.stop()
print("Repeated Mandarin calls, mid-answer interruption, transient echo, cancellation, local cue and item clarification passed.")
let revision = Voice()
revision.bind(to: speaker)
var revised = [Command]()
revision.execute = { revised.append($0) }
revision.start()
let revise = revision.simulatedInput!
revise("托瓦", false)
revise("偷", false)
revise("偷啊", false)
revise("偷啊开启空间感知", true)
precondition(revised == [.start])
revision.simulatedInput!("头啊我今天有点累能陪我聊会儿吗", true)
precondition(revised.count == 1)
revision.simulatedInput!("托瓦", false)
revision.simulatedInput!("头啊我今天有点累能陪我聊会儿吗", true)
precondition(revised.last == .ask("我今天有点累能陪我聊会儿吗"))
revision.stop()
precondition(Command.revisedAddress("头啊开启在线空间理解") == nil)
precondition(Command.revisedAddress("头啊不要开启空间感知") == nil)
precondition(Command("偷啊") == nil)
let chat = Voice(followUpDuration: 0.55)
chat.bind(to: speaker)
var chatTurns = [Command]()
chat.execute = { chatTurns.append($0) }
chat.start()
speaker.offer(SpeechPrompt.welcome, priority: .requested)
chat.simulatedInput!("头瓦", true)
precondition(chat.commandWindow && !speaker.speaking)
chat.simulatedInput!("我今天有点累，能陪我聊会儿吗", true)
precondition(chatTurns == [.ask("我今天有点累，能陪我聊会儿吗")])
chat.answerReady()
chat.simulatedInput!("他刚才说你要吃什么吗", true)
chat.simulatedInput!("我把碗洗了", true)
chat.simulatedInput!("开启在线空间理解", true)
precondition(chatTurns.count == 1)
chat.simulatedInput!("那你再给我讲个有趣的故事吧", true)
precondition(chatTurns.last == .ask("那你再给我讲个有趣的故事吧") && chat.canContinue)
flush(0.75)
chat.simulatedInput!("那它是什么颜色的", true)
precondition(!chat.canContinue && chatTurns.count == 2)
chat.simulatedInput!("托瓦，帮我看看这边", true)
precondition(chatTurns.last == .ask("帮我看看这边"))
chat.stop()

// Real local audio, with streaming ASR partials and finals delivered at the mic boundary.
let barge = Voice()
let narration = SpeechOutput()
barge.bind(to: narration)
var interruptions = 0
var inFlight = false
var spokenCommands = [Command]()
barge.onWake = { interruptions += 1; inFlight = false }
barge.execute = { spokenCommands.append($0); inFlight = true }
barge.start()
let call = barge.simulatedInput!
narration.offer("前方有人靠近，请留意。", priority: .urgent)
precondition(narration.speaking)
call("前方有人靠近请留意", false)
precondition(narration.speaking && interruptions == 0)
call("偷王", false)
precondition(!narration.speaking && interruptions == 1)
flush(0.32)
precondition(barge.commandWindow && barge.acknowledgementPlaying)
let ack = PromptCatalog.guide(7)!.text
call("偷王" + ack, false)
precondition(interruptions == 1)
call("偷王" + ack + "偷瓦", false)
precondition(interruptions == 2)
flush(0.32)
precondition(barge.acknowledgementPlaying)
call("偷王" + ack + "偷瓦", true)
call("偷王" + ack + "偷瓦", true)
precondition(interruptions == 2 && spokenCommands.isEmpty && barge.commandWindow)
barge.simulatedInput!("我前面有什么", true)
precondition(spokenCommands == [.ask("前面有什么")] && inFlight && interruptions == 2)
barge.simulatedInput!("偷娃", true) // interrupt a request with no audio yet
precondition(!inFlight && interruptions == 3 && barge.acknowledgementPlaying)
barge.simulatedInput!(ack + "开启在线空间理解", true)
precondition(spokenCommands.count == 1)
barge.simulatedInput!("偷瓦", true)
precondition(interruptions == 4 && barge.acknowledgementPlaying)
barge.simulatedInput!("帮我找手机", true)
precondition(spokenCommands.last == .find("手机") && interruptions == 4)
barge.stop()
barge.listenOnce()
let afterPress = interruptions
precondition(barge.oneShot && !barge.standbyEnabled)
barge.simulatedInput!("偷娃", true)
precondition(interruptions == afterPress + 1 && barge.oneShot && barge.acknowledgementPlaying)
barge.simulatedInput!("左边有什么", true)
precondition(spokenCommands.last == .ask("左边有什么") && !barge.enabled && interruptions == afterPress + 1)
barge.stop()
print("Repeated 偷王 / 偷瓦, acoustic echo, urgent interruption, pending work, local cue, one-shot and privacy routing passed.")

// A visual question can still be pending when an automatic attention report
// arrives. Neither that report nor bystanders can replace the user's question.
let attentionVoice = Voice()
let attentionAudio = SpeechOutput()
attentionVoice.bind(to: attentionAudio)
var attentionWakes = 0
var attentionPending = false
var attentionCommands = [Command]()
attentionVoice.guiding = { true }
attentionVoice.onWake = { attentionWakes += 1; attentionPending = false }
attentionVoice.execute = { attentionCommands.append($0); attentionPending = true }
attentionVoice.start()
attentionVoice.simulatedInput!("偷娃，我前面有什么", true)
precondition(attentionWakes == 1 && attentionPending)
// The recorded standby instructions mention the assistant. A transcript in which Apple
// substitutes 偷王 for a spoken alias must not interrupt the current request.
let guide = PromptCatalog.guide(3)!.text
attentionAudio.offer(guide, priority: .requested)
let echo = guide.replacingOccurrences(of: "托瓦", with: "偷王")
precondition(echo.contains("偷王") && attentionAudio.speaking)
attentionVoice.simulatedInput!(echo, true)
attentionVoice.simulatedInput!("偷王", true)
precondition(attentionWakes == 1 && attentionPending && attentionAudio.speaking)
attentionAudio.stop()

let alert = "前方有人靠近，请留意。"
attentionAudio.offer(alert, priority: .attention)
precondition(attentionAudio.playingAttention)
for ambient in [alert, "他说，偷王", "前面有什么", "不要开启在线空间理解"] {
    attentionVoice.simulatedInput!(ambient, true)
}
precondition(attentionAudio.playingAttention && attentionPending && attentionWakes == 1 && attentionCommands == [.ask("前面有什么")])
let overlap = attentionVoice.simulatedInput!
overlap("前方有人偷王靠近请留意", false)
precondition(!attentionAudio.speaking && !attentionPending && attentionWakes == 2)
overlap("前方有人偷王靠近请留意", true)
precondition(attentionVoice.acknowledgementPlaying && attentionWakes == 2)
let repeatedCall = attentionVoice.simulatedInput!
repeatedCall("偷王", false)
precondition(!attentionVoice.acknowledgementPlaying && attentionWakes == 3)
repeatedCall("偷王", true)
repeatedCall("偷王", true)
precondition(attentionWakes == 3 && attentionVoice.commandWindow && attentionVoice.acknowledgementPlaying)
attentionVoice.simulatedInput!("帮我找钥匙", true)
precondition(attentionCommands == [.ask("前面有什么"), .find("钥匙")] && attentionPending)
attentionVoice.simulatedInput!("偷王", true)
precondition(!attentionPending && attentionWakes == 4 && attentionVoice.acknowledgementPlaying)
attentionVoice.simulatedInput!("左边有什么", true)
precondition(attentionCommands == [.ask("前面有什么"), .find("钥匙"), .ask("左边有什么")] && attentionWakes == 4)
attentionVoice.stop()
print("偷王: recorded wake example ignored, attention playback and pending search interrupted, repeated call acknowledged, next command delivered once.")

// Real phone recognition revised 嘿偷王 to 嘿头王. A clipped “我在”
// from the wake cue must not turn a search into a free-form question.
let clipped = Voice()
clipped.bind(to: attentionAudio)
var clippedCommands = [Command]()
clipped.execute = { clippedCommands.append($0) }
clipped.start()
attentionAudio.offer(SpeechPrompt.welcome, priority: .requested)
clipped.simulatedInput!("嘿头王", true)
precondition(!attentionAudio.speaking && clipped.commandWindow && clipped.acknowledgementPlaying)
clipped.simulatedInput!("我在帮我找钥匙", true)
precondition(clippedCommands == [.find("钥匙")])
let sameRequest = clipped.simulatedInput!
sameRequest("偷王", false)
flush(0.30)
sameRequest("头王，我在，前面有什么", true)
precondition(clippedCommands.last == .ask("前面有什么"))
clipped.simulatedInput!("偷王", true)
clipped.simulatedInput!("我在哪里", true)
precondition(clippedCommands.last == .ask("我在哪里"))
clipped.simulatedInput!("偷王", true)
clipped.simulatedInput!("我在开启在线空间理解", true)
precondition(clippedCommands.count == 3 && clipped.commandWindow)
clipped.stop()
print("嘿头王, revised wake spelling, clipped cue, original wording and protected settings passed.")

// Unlocking touch controls requires an intentional address or its command
// window. A conversation, a guessed wake or our own example is insufficient.
let touchVoice = Voice()
let touchOutput = SpeechOutput()
var touchCommands = [Command]()
touchVoice.bind(to: touchOutput)
touchVoice.execute = { touchCommands.append($0) }
touchVoice.start()
touchVoice.answerReady()
// A rejected English final must also cancel a pending Mandarin unlock timer.
touchVoice.simulatedInput!("托瓦，解锁", false)
touchVoice.simulatedInput!("Towa，解锁", true)
flush(1.05)
precondition(touchCommands.isEmpty && !touchVoice.commandWindow)
touchVoice.simulatedInput!("解锁", true)
touchVoice.simulatedInput!("他说托瓦解锁", true)
touchVoice.simulatedInput!("托瓦解锁", false)
touchVoice.simulatedInput!("托瓦解锁是什么意思", true)
precondition(touchCommands.isEmpty)
touchVoice.simulatedInput!("托瓦，解锁屏幕", true)
precondition(touchCommands == [.unlockTouch])
touchVoice.waitingForItem = { true }
touchVoice.simulatedInput!("偷王", true)
precondition(touchVoice.commandWindow)
touchVoice.simulatedInput!("解除防误触", true)
precondition(touchCommands == [.unlockTouch, .unlockTouch])
touchVoice.waitingForItem = nil
touchVoice.simulatedInput!("托瓦", true)
touchVoice.simulatedInput!("诶我在，‘解锁’", true)
precondition(touchVoice.commandWindow && touchCommands.count == 2)
touchVoice.simulatedInput!("诶我在，关闭防误触", true)
precondition(touchCommands == [.unlockTouch, .unlockTouch, .unlockTouch])
touchVoice.simulatedInput!("抽啊", true)
touchVoice.simulatedInput!("解锁", true)
precondition(touchCommands.count == 3 && !touchVoice.commandWindow)
touchOutput.stop()
touchVoice.expectAccessibilitySpeech("防误触已开启，可以说托瓦，解除防误触。")
touchVoice.simulatedInput!("偷王解除防误触", true)
precondition(touchCommands.count == 3)
touchVoice.stop()
print("Touch unlock: direct request, wake cue, pending item, revised wording, soft wake and VoiceOver echo passed.")

// A privacy request always selects the bundled summary, even if the assistant
// was waiting for an item name or the acknowledgement overlaps the request.
let privacyVoice = Voice()
let privacyOutput = SpeechOutput()
var privacyCommands = [Command]()
privacyVoice.bind(to: privacyOutput)
privacyVoice.execute = { privacyCommands.append($0) }
privacyVoice.start()
privacyVoice.answerReady()
privacyVoice.simulatedInput!("隐私政策", true)
precondition(privacyCommands.isEmpty)
privacyVoice.simulatedInput!("托瓦，隐私政策", true)
precondition(privacyCommands == [.privacySummary])
privacyVoice.waitingForItem = { true }
privacyVoice.simulatedInput!("偷王", true)
precondition(privacyVoice.commandWindow)
privacyVoice.simulatedInput!("读一下隐私政策", true)
precondition(privacyCommands == [.privacySummary, .privacySummary])
privacyVoice.waitingForItem = nil
privacyVoice.simulatedInput!("托瓦", true)
privacyVoice.simulatedInput!("我在，朗读隐私摘要", true)
precondition(privacyCommands == [.privacySummary, .privacySummary, .privacySummary])
privacyVoice.simulatedInput!("头瓦", true)
privacyVoice.simulatedInput!("诶我在，安全与隐私", true)
precondition(privacyCommands == Array(repeating: .privacySummary, count: 4))
privacyVoice.expectAccessibilitySpeech("可以说托瓦，隐私政策。")
privacyVoice.simulatedInput!("托瓦，隐私政策", true)
precondition(privacyCommands.count == 4)
privacyVoice.stop()
print("Privacy summary: direct and split calls, pending search, overlapping cue and VoiceOver echo passed.")

// A live microphone need not finalize the wake. The interrupted help
// recording contains the user's next question verbatim.
let continuous = Voice()
continuous.bind(to: attentionAudio)
var continuousCommands = [Command]()
continuous.execute = { continuousCommands.append($0) }
continuous.start()
attentionAudio.offer(SpeechPrompt.help, priority: .requested)
let oldListener = continuous.simulatedInput!
oldListener("偷王", false)
flush(1.75)
precondition(continuous.commandWindow && !continuous.acknowledgementPlaying && !attentionAudio.speaking)
oldListener("偷王，暂停感知", true)
precondition(continuousCommands.isEmpty)
continuous.simulatedInput!("前面有什么", true)
precondition(continuousCommands == [.ask("前面有什么")])
continuous.stop()
print("Live partial wake without a final, interrupted help, stale callback and next question passed.")

// The spelling can stay identical when Apple's transcript drops the earlier
// utterance. Use separated acoustic timestamps, never the arrival time of a revision.
let timed = Voice()
timed.bind(to: narration)
var timedWakes = 0
var timedCommands = [Command]()
timed.onWake = { timedWakes += 1 }
timed.execute = { timedCommands.append($0) }
timed.start()
let timedInput = timed.simulatedTimedInput!
timedInput("偷娃", false, 0.0..<0.38)
flush(0.28)
timedInput("偷瓦", false, 0.0..<0.42)
precondition(timedWakes == 1 && timed.acknowledgementPlaying)
timedInput("偷娃", false, 1.4..<1.79)
precondition(timedWakes == 2)
flush(0.28)
timedInput("偷娃", true, 1.4..<1.82)
precondition(timedWakes == 2 && timed.commandWindow)
timed.simulatedInput!("左边有什么", true)
precondition(timedWakes == 2 && timedCommands == [.ask("左边有什么")])
timed.stop()
print("Separate and overlapping acoustic spans resolve identical and revised wake transcripts.")

for block in [0.02, 1024.0 / 48000, 1024.0 / 16000] {
    var pause = SpeechPause()
    func feed(_ active: Bool, _ seconds: Double) -> Int {
        var count = 0
        for _ in 0..<Int(ceil(seconds / block)) {
            if pause.update(active: active, duration: block) { count += 1 }
        }
        return count
    }
    precondition(feed(false, 2) == 0 && feed(true, 0.035) == 0 && feed(false, 1) == 0)
    precondition(feed(true, 0.21) == 0 && feed(false, 0.25) == 0 && feed(true, 0.23) == 0)
    precondition(feed(false, 0.3) == 0 && feed(true, 1.1) == 0)
    precondition(feed(false, 1) == 1 && feed(false, 2) == 0)
    precondition(pause.stillQuiet)
    precondition(feed(true, 0.35) == 0 && !pause.stillQuiet)
    precondition(feed(false, 0.6) == 1 && pause.stillQuiet)
}
print("Speech pause: short noise, inter-syllable gaps, connected instructions and a single endpoint passed.")

func response(_ frequency: Double, amplitude: Double, sampleRate: Double) -> Double {
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    let conditioner = SpeechConditioner(format: format)
    let count = Int(sampleRate / 50)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
    buffer.frameLength = buffer.frameCapacity
    var before = 0.0, after = 0.0
    for frame in 0..<100 {
        for i in 0..<count {
            buffer.floatChannelData![0][i] = Float(amplitude * sin(2 * Double.pi * frequency * Double(i + frame * count) / sampleRate))
        }
        let processed = conditioner.process(buffer)
        precondition(processed.frameLength == buffer.frameLength)
        guard frame > 75 else { continue }
        for i in 0..<count {
            before += pow(Double(buffer.floatChannelData![0][i]), 2)
            after += pow(Double(processed.floatChannelData![0][i]), 2)
        }
    }
    return 10 * log10(after / before)
}
for rate in [16000.0, 48000.0] {
    let rumble = response(40, amplitude: 0.018, sampleRate: rate)
    let quiet = response(400, amplitude: 0.0015, sampleRate: rate)
    let speech = response(800, amplitude: 0.12, sampleRate: rate)
    precondition(rumble < -6 && quiet < -5 && speech > -1)
    print(String(format: "%.0f Hz, rumble %.1f dB, steady quiet tone %.1f dB, speech-band tone %.1f dB", rate, rumble, quiet, speech))
}
print("Voice/SpeechOutput integration passed: actual recorded playback interruption, cue barge-in, superseded finals, one-shot and command-window expiry.")

let local = "可能位于室内。镜头左侧可能有椅子，约 1.2 米。镜头右侧可能有手机"
let clips = ["可能位于室内", "左边可能有椅子", "约 1.2 米", "右边可能有手机"]
precondition(PromptCatalog.observationPhrases(for: local) == clips && clips.allSatisfy { PromptCatalog.recording(for: $0) != nil })
precondition(PromptCatalog.observationPhrases(for: "镜头前方可能有杯子。") == ["前方可能有杯子"])
precondition(PromptCatalog.observationPhrases(for: "当前场景为室外。暂未确认主要物体") == ["当前场景为室外", "暂未确认主要物体"])
precondition(PromptCatalog.observationPhrases(for: "当前画面暂未找到手机") == ["当前画面暂未找到", "手机"])
precondition(PromptCatalog.observationPhrases(for: "当前画面暂未找到钥匙") == ["当前画面暂未找到要寻找的物品。"])
precondition(PromptCatalog.observationPhrases(for: "没有证据表明镜头前方可能有台阶") == nil)
precondition(PromptCatalog.observationPhrases(for: "镜头前方可能有杯子。还不能确定。") == nil)
for n in 1...20 {
    let distance = String(format: "%.1f", Double(4 + n * 2) / 10)
    let sentence = "左前方的门口，水平直线距离约 \(distance) 米。暂按每步 65 厘米估算，约 \(n) 步。"
    let parts = PromptCatalog.observationPhrases(for: sentence)!
    precondition(parts.count == 4 && parts.last == "约 \(n) 步" && parts.allSatisfy { PromptCatalog.recording(for: $0) != nil })
    precondition(PromptCatalog.observationPhrases(for: "不能确认" + sentence) == nil)
    precondition(PromptCatalog.observationPhrases(for: sentence + "不能确认。") == nil)
}
let personal = "前方的门口，水平直线距离约 3.5 米。按你设置的每步 70 厘米估算，约 5 步。"
precondition(PromptCatalog.observationPhrases(for: personal) == ["前方的门口，水平直线距离", "约 3.5 米", "按你设置的步长估算", "约 5 步"])
for decimeters in 2...50 {
    let measure = String(format: "约 %.1f 米", Float(decimeters) / 10)
    let parts = PromptCatalog.observationPhrases(for: "镜头中心测距，" + measure)
    precondition(parts == ["镜头中心测距", measure])
    precondition(parts?.allSatisfy { PromptCatalog.recording(for: $0) != nil } == true)
}
for id in ["depthClosed", "depthUncertain", "depthUnsupported"] {
    precondition(PromptCatalog.recording(for: PromptCatalog.entries[id]!.text) != nil)
}
print("Offline depth prompts and all 49 center measurements passed.")
let expectedAudio = clips.joined(separator: "，")
defaults.removeObject(forKey: "backendURL") // deterministic TTS failure, without an outbound connection
defaults.set(true, forKey: "cloudTTS")
output.offer(local, priority: .routine)
precondition(output.speaking && output.spokenText == expectedAudio) // immediate local playback even when online is allowed
let answer = "窗边放着一把椅子。"
output.offer(answer, priority: .requested, offlineText: local)
flush(0.4)
precondition(output.speaking && output.spokenText.contains(expectedAudio)) // cloud failure used this request's observations
output.offer("前方有人靠近，请留意。", priority: .urgent)
precondition(output.spokenText == "前方有人靠近，请留意。")
defaults.set(false, forKey: "cloudTTS")
defaults.set(0.9, forKey: "rate")
output.offer(answer, priority: .requested, offlineText: "镜头右侧可能有手机") // queued behind the warning
let queueDeadline = Date().addingTimeInterval(7)
// The full model reply must survive the warning queue, even without cloud TTS.
while output.spokenText != answer && Date() < queueDeadline { flush(0.05) }
precondition(output.spokenText == answer)
let playbackDeadline = Date().addingTimeInterval(8)
while output.speaking && Date() < playbackDeadline { flush(0.05) }
precondition(!output.speaking) // every constituent recording finished
output.offer(local, priority: .requested, offlineText: local)
precondition(output.speaking && output.spokenText == expectedAudio)
output.stop()
flush(0.3)
precondition(!output.speaking)
let signal = "拍摄时前方行人灯显示红灯，倒计时为 17 秒。"
output.offer(signal, priority: .routine, expires: .distantPast)
precondition(!output.speaking)
output.offer(SpeechPrompt.ready, priority: .urgent)
output.offer(signal, priority: .requested, expires: Date().addingTimeInterval(0.05))
let signalDeadline = Date().addingTimeInterval(6)
while output.spokenText != BackendAccess.expiredSignal && Date() < signalDeadline { flush(0.05) }
precondition(output.spokenText == BackendAccess.expiredSignal)
output.stop()
output.playPrivacySummary()
precondition(output.speaking && output.playingReply && output.spokenText == SpeechPrompt.privacySummary)
output.stop()
output.offer(SpeechPrompt.ready, priority: .urgent)
output.playPrivacySummary()
precondition(output.playingUrgent && output.spokenText == SpeechPrompt.ready)
output.stop()
defaults.set(0.0, forKey: "volume")
output.playPrivacySummary()
precondition(!output.speaking)
output.offer(local, priority: .requested)
precondition(!output.speaking)
print("Offline speech passed: current-frame objects, directions and ranges, no detections, search, muted output, cloud failure, interruption and queued priority playback.")

MainActor.assumeIsolated {
    var pulses: [GuardHaptics.Pulse] = []
    var times: [TimeInterval] = []
    let haptics = GuardHaptics { event in
        pulses.append(event)
        times.append(ProcessInfo.processInfo.systemUptime)
    }
    haptics.begin()
    haptics.begin()
    precondition(pulses == [.tick])
    flush(3.01)
    precondition(pulses == [.tick, .tick, .tick])
    precondition((0.95...1.45).contains(times[1] - times[0]))
    precondition((1.95...2.45).contains(times[2] - times[0]))
    haptics.confirm()
    haptics.cancelHold() // Lifting the finger must not truncate the confirmation.
    haptics.confirm()
    haptics.begin()
    precondition(pulses == [.tick, .tick, .tick, .confirmation])
    precondition(times[3] - times[0] >= 2.99)
    haptics.cancelAll()
    pulses.removeAll()
    haptics.begin()
    flush(0.09)
    haptics.cancelHold()
    flush(1.05)
    precondition(pulses == [.tick])
    haptics.begin()
    haptics.cancelAll()
    flush(1.05)
    precondition(pulses == [.tick, .tick])
    for text in [SpeechPrompt.touchLocked, SpeechPrompt.touchUnlocked] {
        precondition(PromptCatalog.recording(for: text) != nil)
    }
}
print("Touch guard passed: immediate tick, 1/2 s cadence, distinct confirmation, cancellation and bundled prompts.")

let board = "左前方的标牌写着，卫生间，向右"
output.readLocal(board, requested: false)
precondition(!output.speaking)
defaults.set(0.01, forKey: "volume")
output.readLocal(board, requested: false)
precondition(output.playingAttention && output.spokenText == board)
output.offer("前方有人靠近，请留意。", priority: .urgent)
output.readLocal(board)
precondition(output.playingUrgent && output.spokenText != board)
output.stop()
output.readLocal(board)
precondition(output.playingReply && output.spokenText == board)
output.endPerception()
precondition(!output.speaking && output.spokenText.isEmpty)
print("Local board mute, automatic reading, urgent interruption, replay and cleanup passed.")

output.offer("画面中是一张蓝色的指示牌。", priority: .requested, offlineText: "镜头右侧可能有手机")
precondition(output.playingReply && output.spokenText == "画面中是一张蓝色的指示牌。")
output.stop()
print("New model answers use on-device speech without a cloud TTS subscription.")

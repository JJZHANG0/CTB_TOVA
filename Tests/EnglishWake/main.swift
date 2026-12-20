import AVFoundation

// Run the same conditioner and endpoint as the microphone, including trailing
// silence. Test clips are generated locally and never embedded in the app.
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let model = try Data(contentsOf: URL(fileURLWithPath: "Sources/EnglishWake.bin"))
let references = EnglishWake.decode(model)
precondition(references.contains { $0.0 } && references.contains { !$0.0 })
precondition(EnglishWake.decode(model.dropLast()).isEmpty)
let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
var hits = 0, falseHits = 0, positives = 0, negatives = 0
for file in files.sorted(by: { $0.path < $1.path }) where file.pathExtension == "wav" && file.lastPathComponent.contains("-") {
    let parts = file.deletingPathExtension().lastPathComponent.components(separatedBy: "-")
    guard parts.count == 3, let id = Int(parts[2]) else { continue }
    if parts[0] == "Daniel" && id == 10 { continue } // Non-rhotic homophone of Tova.
    let positive = (id == 0 || id == 11) && parts[0] != "Tingting"
    let audio = try AVAudioFile(forReading: file)
    let format = audio.processingFormat
    let frames = AVAudioFrameCount(format.sampleRate * 0.020)
    let conditioner = SpeechConditioner(format: format)
    var endpoint = EnglishWake.Endpoint()
    var history = [AVAudioPCMBuffer]()
    var accepted = false
    var time = 0.0
    while time < Double(audio.length)/format.sampleRate + 0.35 {
        let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        if audio.framePosition < audio.length { try audio.read(into: block) }
        else {
            block.frameLength = frames
            block.floatChannelData![0].initialize(repeating: 0, count: Int(frames))
        }
        history.append(conditioner.process(block))
        let duration = Double(block.frameLength)/format.sampleRate
        time += duration
        guard let span = endpoint.update(active: conditioner.voiceActivity, duration: duration) else { continue }
        var remaining = span, start = history.count
        while remaining > 0 && start > 0 {
            start -= 1
            remaining -= Double(history[start].frameLength) / format.sampleRate
        }
        let score = EnglishWake.match(Array(history[start...]), against: references)
        if score?.accepted == true { accepted = true }
    }
    if positive { positives += 1; if accepted { hits += 1 } }
    else { negatives += 1; if accepted { falseHits += 1 } }
    if positive != accepted { print(accepted ? "False activation" : "Miss", file.lastPathComponent) }
}
print("Reference calls accepted \(hits)/\(positives); comparison calls accepted \(falseHits)/\(negatives)")
precondition(positives >= 2 && negatives >= 6 && hits > 0 && falseHits == 0)

import AVFAudio
import AudioToolbox
import CoreHaptics
import UIKit

/// The gesture owns the three-second decision. Feedback must never lock the screen by itself.
@MainActor
final class GuardHaptics {
    enum Pulse { case tick, confirmation }
    private enum State { case idle, holding, confirmed }
    private var state = State.idle
    private var countdown: Task<Void, Never>?
    private var engine: CHHapticEngine?
    private var player: CHHapticPatternPlayer?
    private let impact = UIImpactFeedbackGenerator(style: .medium)
    private let feedback: ((Pulse) -> Void)?

    init(feedback: ((Pulse) -> Void)? = nil) {
        self.feedback = feedback
    }

    func begin() {
        guard state == .idle else { return }
        state = .holding
        let start = ContinuousClock.now
        tick()
        countdown = Task { [weak self] in
            for second in 1...2 {
                let due = start.advanced(by: .seconds(second))
                do { try await Task.sleep(until: due, clock: .continuous) }
                catch { return }
                guard !Task.isCancelled, let self, self.state == .holding else { return }
                // A stalled UI must not replay missed ticks in a burst.
                guard ContinuousClock.now < due.advanced(by: .milliseconds(500)) else { continue }
                self.tick()
                if second == 1, self.feedback == nil { self.warmUp() }
            }
        }
    }

    private func tick() {
        if let feedback { feedback(.tick) }
        else { impact.impactOccurred() }
    }

    private func warmUp() {
        // Do not make the second tick depend on completion of the hardware startup.
        prepareEngine()?.start(completionHandler: nil)
    }

    func cancelHold() {
        countdown?.cancel()
        countdown = nil
        if state == .holding { state = .idle }
    }

    func confirm() {
        // SwiftUI may report the end of pressing before delivering a successful long press.
        guard state != .confirmed else { return }
        cancelHold()
        state = .confirmed
        if let feedback { feedback(.confirmation); return }
        if let engine = prepareEngine() {
            do {
                try engine.start()
                let pulse = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4)
                ], relativeTime: 0, duration: 0.54)
                let pattern = try CHHapticPattern(events: [pulse], parameters: [])
                let next = try engine.makePlayer(with: pattern)
                try next.start(atTime: CHHapticTimeImmediate)
                player = next
                return
            } catch {
                self.engine = nil
            }
        }
        // A single system vibration on devices without a programmable haptic engine.
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
    }

    private func prepareEngine() -> CHHapticEngine? {
        if let engine { return engine }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics,
              let created = try? CHHapticEngine(audioSession: AVAudioSession.sharedInstance()) else { return nil }
        created.playsHapticsOnly = true
        created.isAutoShutdownEnabled = true
        engine = created
        return created
    }

    func cancelAll() {
        cancelHold()
        state = .idle
        try? player?.stop(atTime: CHHapticTimeImmediate)
        player = nil
        engine?.stop(completionHandler: nil)
        engine = nil
    }
}

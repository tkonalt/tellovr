import Foundation
import AVFoundation
import QuartzCore

/// Spoken callouts so you don't have to read the HUD inside the headset. Each message has a key
/// and a minimum repeat interval, so a flapping warning can't talk over everything.
final class VoiceAnnouncer {
    var enabled = true

    private let synth = AVSpeechSynthesizer()
    private var lastSpoken: [String: CFTimeInterval] = [:]
    private var sessionReady = false

    /// - Parameters:
    ///   - key: dedupe key (same key = same kind of message).
    ///   - every: minimum seconds before the same key may speak again.
    ///   - urgent: interrupts whatever is being said.
    func say(_ text: String, key: String, every: TimeInterval = 8, urgent: Bool = false) {
        guard enabled else { return }
        let now = CACurrentMediaTime()
        if let last = lastSpoken[key], now - last < every { return }
        lastSpoken[key] = now
        prepareSession()
        if urgent, synth.isSpeaking { synth.stopSpeaking(at: .word) }
        let u = AVSpeechUtterance(string: text)
        u.rate = 0.52
        u.volume = 1.0
        u.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first ?? "en-GB")
            ?? AVSpeechSynthesisVoice(language: "en-GB")
        synth.speak(u)
    }

    /// Forget the repeat timer for a key (e.g. so the next warning of that kind speaks at once).
    func reset(_ key: String) {
        lastSpoken[key] = nil
    }

    private func prepareSession() {
        guard !sessionReady else { return }
        sessionReady = true
        let session = AVAudioSession.sharedInstance()
        // Speak over other audio (ducking it) and keep working with the silent switch on.
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
        try? session.setActive(true)
    }
}

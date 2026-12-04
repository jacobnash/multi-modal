import AVFoundation
import BayTripNavigation
import os

/// Speaks navigation prompts with the system voice. Music and podcasts are turned down while a
/// prompt is spoken and come back afterwards; they are not stopped.
@MainActor
final class SystemSpeaker: NSObject, SpeechOutput, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    /// Everything that is spoken is also logged, so a replayed ride can be checked from the log:
    ///   log stream --predicate 'category == "guidance"'
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BayTrip", category: "guidance")

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        log.notice("speak: \(text, privacy: .public)")
        let session = AVAudioSession.sharedInstance()
        // A failure here only means the prompt is not heard; navigation goes on on screen.
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        releaseAudio()
    }

    /// Gives the audio back so that other apps return to full volume.
    private func releaseAudio() {
        guard !synthesizer.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.releaseAudio() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.releaseAudio() }
    }
}

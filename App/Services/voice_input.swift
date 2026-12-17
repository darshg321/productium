import AVFoundation
import Foundation
import Observation
import Speech

/// v2.1 §11.2: hold to talk. Transcribed on the phone (on-device when it can be); the audio is only streamed to the
/// recognizer, never written anywhere. What you said goes to the Box as one turn.
@MainActor @Observable
final class VoiceInput {
    static let shared = VoiceInput()

    private(set) var listening = false
    private(set) var transcript = ""
    private(set) var problem: String?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func start() async {
        guard !listening else { return }
        problem = nil
        transcript = ""
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard speech == .authorized, await AVAudioApplication.requestRecordPermission() else {
            problem = "Productium needs Speech Recognition and the Microphone in Settings."
            return
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            request.addsPunctuation = true
            let input = engine.inputNode
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in request.append(buffer) }
            engine.prepare()
            try engine.start()
            self.request = request
            task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
                guard let text = result?.bestTranscription.formattedString else { return }
                Task { @MainActor in self?.transcript = text }
            }
            listening = true
        } catch {
            problem = "Couldn't start listening."
            finish()
        }
    }

    /// Stops and returns what was said (empty when nothing was).
    func stop() async -> String {
        guard listening else { return "" }
        request?.endAudio()
        // A moment for the last words to come through.
        try? await Task.sleep(for: .milliseconds(600))
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        finish()
        return said
    }

    private func finish() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        task?.cancel()
        task = nil
        request = nil
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

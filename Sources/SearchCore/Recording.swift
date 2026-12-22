import Foundation
import Speech

public enum Recording {
    @MainActor public static func enable() async -> String? {
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else {
            return "Open the packaged CommonFind.app to enable speech recognition."
        }
        guard SFSpeechRecognizer()?.supportsOnDeviceRecognition == true else {
            return "On-device speech recognition is unavailable for the current language. CommonFind will keep using captions and tags."
        }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        return status == .authorized ? nil : "Speech access is off. You can change it in System Settings → Privacy & Security → Speech Recognition."
    }

    @MainActor static func transcript(_ url: URL) async -> String {
        guard !Task.isCancelled, SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else { return "" }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        let (stream, continuation) = AsyncStream<String>.makeStream()
        let job = recognizer.recognitionTask(with: request) { result, error in
            if let result, result.isFinal {
                continuation.yield(result.bestTranscription.formattedString)
                continuation.finish()
            } else if error != nil {
                continuation.finish()
            }
        }
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(90)) } catch { return }
            continuation.finish()
        }
        defer {
            timeout.cancel()
            job.cancel()
            continuation.finish()
        }
        for await value in stream { return value }
        return ""
    }
}

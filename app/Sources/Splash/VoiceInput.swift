// New file for the Splash 自在版 fork, 2026-12-18.
import AppKit
@preconcurrency import AVFoundation
import Observation
@preconcurrency import Speech

/// Native Chinese voice input for the composer. The old button only sent
/// `startDictation:` into the responder chain, which silently did nothing
/// when the text view was not first responder or Dictation was unavailable.
/// This owns the whole chain instead: microphone and speech-recognition
/// authorization, the audio engine, partial results into the draft, a
/// visible recording state, and a Chinese error with a way to Settings.
@MainActor @Observable
final class VoiceInput {
    enum Phase: Equatable {
        case idle
        case asking
        case recording
        case stopping
    }

    private(set) var phase: Phase = .idle
    private(set) var message: String?
    private(set) var needsSettings = false

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var baseText = ""
    private var apply: ((String) -> Void)?

    var isRecording: Bool { phase == .recording }

    func toggle(currentText: String, apply: @escaping (String) -> Void) {
        if phase == .recording {
            stop()
            return
        }
        guard phase == .idle else { return }
        baseText = currentText
        self.apply = apply
        message = "正在请求麦克风和语音识别权限…"
        needsSettings = false
        phase = .asking
        Task { await authorizeAndStart() }
    }

    func openSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition",
        ]
        for string in urls {
            if let url = URL(string: string) { NSWorkspace.shared.open(url) }
        }
    }

    private nonisolated static func requestMicrophone() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { continuation.resume(returning: $0) }
        }
    }

    private nonisolated static func requestSpeech() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }

    private func authorizeAndStart() async {
        let micGranted = await Self.requestMicrophone()
        guard micGranted else {
            fail("麦克风权限未开启。请在系统设置里允许 Splash自在版 使用麦克风，再点一次语音按钮。", settings: true)
            return
        }
        let speechStatus = await Self.requestSpeech()
        guard speechStatus == .authorized else {
            fail("语音识别权限未开启。请在系统设置里允许 Splash自在版 使用语音识别，再点一次语音按钮。", settings: true)
            return
        }
        start()
    }

    private func start() {
        guard let recognizer, recognizer.isAvailable else {
            fail("中文语音识别暂时不可用，请稍后再试。", settings: false)
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            fail("没有检测到可用的麦克风输入。", settings: false)
            return
        }
        input.removeTap(onBus: 0)
        let tap: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buffer, _ in
            request.append(buffer)
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: tap)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            fail("麦克风启动失败：\(error.localizedDescription)", settings: false)
            return
        }

        phase = .recording
        message = "录音中，正在识别中文…再点一次麦克风停止。"
        let handler: @Sendable (SFSpeechRecognitionResult?, Error?) -> Void = { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errorText = error?.localizedDescription
            Task { @MainActor in
                guard let self else { return }
                if let text, !text.isEmpty {
                    let joined = self.baseText.isEmpty || self.baseText.hasSuffix("\n")
                        ? self.baseText + text
                        : self.baseText + " " + text
                    self.apply?(joined)
                }
                if isFinal {
                    self.finish(message: "语音输入完成。")
                } else if let errorText, self.phase == .recording {
                    self.finish(message: "语音识别停止：\(errorText)")
                }
            }
        }
        task = recognizer.recognitionTask(with: request, resultHandler: handler)
    }

    private func stop() {
        phase = .stopping
        message = "正在完成识别…"
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        // Partial text is already in the draft; give the recognizer a brief
        // chance to deliver a final result, then settle back to idle.
        Task {
            try? await Task.sleep(for: .seconds(1))
            if phase == .stopping { finish(message: "语音输入完成。") }
        }
    }

    private func finish(message: String) {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        task?.cancel()
        task = nil
        request = nil
        phase = .idle
        self.message = message
        needsSettings = false
    }

    private func fail(_ text: String, settings: Bool) {
        phase = .idle
        message = text
        needsSettings = settings
    }
}

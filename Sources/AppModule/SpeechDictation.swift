@preconcurrency import AVFoundation
@preconcurrency import Speech
import SwiftUI

extension Notification.Name {
    /// يُرسل عندما يعدّل المستخدم النص يدويًا أثناء الإملاء، ليبدأ الإملاء مقطعًا جديدًا من موضع المؤشر.
    static let dictationInterrupted = Notification.Name("CivilBoard.dictationInterrupted")
}

/// يحمل طلب التعرّف الحالي بشكل آمن بين الخيوط، حتى نبدّل الطلب دون إيقاف الميكروفون.
private final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ value: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock(); request = value; lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); let current = request; lock.unlock()
        current?.append(buffer)
    }
}

@MainActor
final class SpeechDictation: ObservableObject {

    @Published private(set) var isListening = false
    @Published private(set) var transcript = ""

    private let engine = AVAudioEngine()
    private let box = RequestBox()
    private var recognizer: SFSpeechRecognizer?
    private var currentRequest: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var emptyRestarts = 0
    private var starting = false
    private var observers: [NSObjectProtocol] = []

    /// (النص، هل هو نهائي). غير النهائي يستبدل النص المؤقت السابق في السطر.
    private var onUpdate: ((String, Bool) -> Void)?

    // MARK: - Public

    func toggle(arabic: Bool, onUpdate: @escaping (String, Bool) -> Void) {
        if isListening || starting { stop(); return }
        self.onUpdate = onUpdate
        starting = true
        Task { await start(locale: arabic ? "ar-SA" : "en-US") }
    }

    func stop() {
        starting = false
        guard isListening else { return }
        isListening = false
        generation += 1
        removeObservers()
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        box.set(nil)
        currentRequest?.endAudio()
        currentRequest = nil
        task?.cancel()
        task = nil
        commit()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Start

    private func start(locale: String) async {
        defer { starting = false }
        guard await Self.authorized(), await AVAudioApplication.requestRecordPermission(), starting,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable else { return }
        self.recognizer = recognizer
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.mixWithOthers, .defaultToSpeaker])
            try session.setActive(true)
            installTap()
            engine.prepare()
            try engine.start()
            isListening = true
            emptyRestarts = 0
            addObservers()
            beginTask()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
        }
    }

    // MARK: - Recognition loop (لا يتوقف إلا بضغطة المايك)

    private func beginTask() {
        guard isListening, let recognizer else { return }
        generation += 1
        let id = generation
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        currentRequest = request
        box.set(request)
        task = Self.recognize(recognizer, request) { [weak self] text, segmentEnded, finished in
            Task { @MainActor in self?.handle(text, segmentEnded, finished, id) }
        }
    }

    private func handle(_ text: String, _ segmentEnded: Bool, _ finished: Bool, _ id: Int) {
        guard isListening, id == generation else { return }
        if !text.isEmpty {
            transcript = text
            emptyRestarts = 0
            onUpdate?(text, false)          // يُكتب مباشرة في السطر أثناء الكلام
        }
        guard segmentEnded || finished else { return }
        let hadText = !transcript.isEmpty
        commit()
        restartTask(hadText: hadText)
    }

    private func restartTask(hadText: Bool) {
        currentRequest?.endAudio()
        task?.cancel()
        task = nil
        currentRequest = nil
        box.set(nil)
        generation += 1                      // يُبطل أي نتيجة متأخرة من المهمة القديمة
        let id = generation
        if hadText { emptyRestarts = 0 } else { emptyRestarts += 1 }
        if emptyRestarts > 8 { stop(); return }
        let delay: Int = hadText ? 0 : 300
        Task { @MainActor in
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard self.isListening, id == self.generation else { return }
            self.beginTask()
        }
    }

    private func commit() {
        let value = transcript
        transcript = ""
        if !value.isEmpty { onUpdate?(value + " ", true) }
    }

    // MARK: - Audio engine recovery

    private func installTap() {
        let node = engine.inputNode
        node.removeTap(onBus: 0)
        Self.tap(node, into: box)
    }

    private func recoverEngine() {
        guard isListening else { return }
        installTap()
        engine.prepare()
        try? engine.start()
    }

    private func addObservers() {
        removeObservers()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.recoverEngine() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
            Task { @MainActor in self?.recoverEngine() }
        })
        observers.append(center.addObserver(forName: .dictationInterrupted, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isListening else { return }
                self.transcript = ""
                self.restartTask(hadText: true)
            }
        })
    }

    private func removeObservers() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    // MARK: - Helpers

    nonisolated private static func authorized() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    nonisolated private static func tap(_ node: AVAudioInputNode, into box: RequestBox) {
        node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { buffer, _ in
            box.append(buffer)
        }
    }

    nonisolated private static func recognize(_ recognizer: SFSpeechRecognizer, _ request: SFSpeechAudioBufferRecognitionRequest,
                                              handler: @escaping @Sendable (String, Bool, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text: String = result?.bestTranscription.formattedString ?? ""
            let segmentEnded: Bool = result?.speechRecognitionMetadata != nil
            let finished: Bool = error != nil || (result?.isFinal ?? false)
            handler(text, segmentEnded, finished)
        }
    }
}

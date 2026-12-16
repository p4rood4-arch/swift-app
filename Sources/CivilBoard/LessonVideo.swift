import SwiftUI
import UIKit
import AVFoundation
import CoreMedia
import Darwin
import Photos

// MARK: - Lesson video recorder (تصوير شرح Muse فيديو بصوته والمؤشر)

/// مقطع واحد من الشرح: نص التعليق الصوتي، وسطر يُشار إليه اختيارياً، ومدة اختيارية.
struct LessonSegment {
    var text: String
    var pointText: String?
    var seconds: Double?
}

struct LessonVideoResult {
    let fileName: String
    let fileURL: URL
    let duration: Double
    let savedToPhotos: Bool
    let hasVoice: Bool
}

/// مسجّل فيديو الشرح: يرسم الصفحة الحالية مع بطاقة اتصال Muse المتحركة في الزاوية،
/// ومؤشر يمشي على سطر كل مقطع مع شريط تظليل وترجمة أسفل الشاشة، وتعليق صوتي عربي
/// (AVSpeechSynthesizer يُرسم إلى PCM ويُمزج في مسار الصوت) مع نقرات انتقال خفيفة،
/// ومقدمة عنوان وخاتمة. يُحفظ MP4 في مجلد المستندات وداخل الصور، وتظهر مشاركة.
@MainActor
final class LessonVideoRecorder: ObservableObject {
    static let shared = LessonVideoRecorder()

    @Published private(set) var isRendering = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var statusMessage = ""
    @Published var showCompletion = false
    @Published var showShare = false
    @Published private(set) var lastFileURL: URL?
    @Published private(set) var lastSummary = ""

    private var cancelRequested = false
    private init() {}

    func cancel() { cancelRequested = true }

    private static let avatarImage: UIImage? = {
        if let url = Bundle.module.url(forResource: "claude-avatar", withExtension: "jpg"),
           let image = UIImage(contentsOfFile: url.path) { return image }
        guard let url = Bundle.module.url(forResource: "claude-avatar", withExtension: "b64"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let cleaned = text.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let data = Data(base64Encoded: cleaned) else { return nil }
        return UIImage(data: data)
    }()

    // MARK: Entry point

    func record(session: EditorSession, title: String, segments rawSegments: [LessonSegment]) async throws -> LessonVideoResult {
        guard !isRendering else { throw MCPToolError(message: "يوجد فيديو شرح قيد التصوير الآن؛ انتظر اكتماله أو ألغه.") }
        let segments = Array(rawSegments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.prefix(20))
        guard !segments.isEmpty else { throw MCPToolError(message: "segments مطلوبة: مصفوفة {text, point_text?, seconds?}.") }
        guard let docID = session.activeDocumentID ?? session.documents.first?.id,
              let doc = session.document(docID), !doc.pages.isEmpty else {
            throw MCPToolError(message: "لا يوجد ملف مفتوح لتصوير شرحه.")
        }
        let pageIndex = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        guard let pageImage = session.renderPageImage(documentID: doc.id, pageIndex: pageIndex, scale: 2) else {
            throw MCPToolError(message: "تعذّر رسم الصفحة للفيديو.")
        }

        isRendering = true
        cancelRequested = false
        progress = 0
        statusMessage = "جارٍ تجهيز الشرح…"
        defer {
            isRendering = false
        }

        // سطور OCR بصناديقها لمطابقة point_text مع مواضعها في الصفحة.
        var ocrLines: [MCPTools.OCRLineBox] = []
        if segments.contains(where: { ($0.pointText ?? "").isEmpty == false }),
           let cg = pageImage.cgImage {
            ocrLines = await MCPTools.recogniseLines(in: cg)
        }
        func rect(for pointText: String?, fallbackIndex: Int) -> CGRect {
            if let pointText, !pointText.isEmpty {
                let query = MCPTools.normalizeForMatch(pointText)
                let queryWords = Set(query.split(separator: " ").map(String.init))
                var matched = ocrLines.filter { MCPTools.normalizeForMatch($0.text).contains(query) }
                if matched.isEmpty, !queryWords.isEmpty {
                    let scored: [(MCPTools.OCRLineBox, Double)] = ocrLines.map { line in
                        let words = Set(MCPTools.normalizeForMatch(line.text).split(separator: " ").map(String.init))
                        return (line, Double(queryWords.intersection(words).count) / Double(queryWords.count))
                    }.filter { $0.1 >= 0.5 }
                    if let best = scored.map(\.1).max() { matched = scored.filter { $0.1 == best }.map(\.0) }
                }
                if let first = matched.first {
                    // صندوق Vision أصله أسفل-يسار؛ نحوّله إلى أعلى-يسار مطبّعاً.
                    let union = matched.prefix(4).reduce(first.box) { $0.union($1.box) }
                    return CGRect(x: max(union.minX - 0.01, 0), y: max(1 - union.maxY - 0.008, 0),
                                  width: min(union.width + 0.02, 1), height: min(union.height + 0.016, 1))
                }
            }
            // موضع متسلسل احتياطي إن لم يُوجد السطر.
            let y = 0.12 + 0.72 * CGFloat(fallbackIndex) / CGFloat(max(segments.count, 1))
            return CGRect(x: 0.06, y: min(y, 0.88), width: 0.88, height: 0.045)
        }

        // التعليق الصوتي لكل مقطع (عربي)، مع تقدير مدة احتياطي.
        statusMessage = "جارٍ توليد صوت الشرح…"
        var narrations: [[Float]] = []
        var hasVoice = false
        for segment in segments {
            if cancelRequested { throw MCPToolError(message: "أُلغي تصوير الفيديو.") }
            let pcm = await Self.synthesizePCM(text: segment.text)
            if !pcm.isEmpty { hasVoice = true }
            narrations.append(pcm)
            progress = Double(narrations.count) / Double(segments.count) * 0.25
        }

        // الخط الزمني: مقدمة 1.5ث + المقاطع + خاتمة 1.2ث.
        let intro: Double = 1.5
        let outro: Double = 1.2
        var durations: [Double] = []
        for (i, segment) in segments.enumerated() {
            let audioDuration = Double(narrations[i].count) / Self.sampleRate
            let estimate = max(Double(segment.text.count) / 13.0, 2.5)
            // seconds غير منتهية تسمّم المجموع كله (وInt(NaN) ينهار).
            let requested = segment.seconds.flatMap { $0.isFinite ? $0 : nil }
            let wanted = requested ?? max(audioDuration + 0.5, estimate)
            let duration = min(max(wanted, audioDuration + 0.3, 2.5), 45)
            durations.append(duration.isFinite ? duration : 2.5)
        }
        let total = intro + durations.reduce(0, +) + outro
        guard total.isFinite, total > 0, total <= 240 else {
            let shown = total.isFinite ? Int(min(max(total, 0), 86_400)) : 0
            throw MCPToolError(message: "الشرح طويل جداً (\(shown) ثانية)؛ قلّل المقاطع.")
        }

        // مسار الصوت الكامل: تعليق + نقرات انتقال + نغمة مقدمة/خاتمة خفيفة.
        var audio = [Float](repeating: 0, count: Int(total * Self.sampleRate) + 4410)
        Self.addTone(into: &audio, at: 0.15, frequency: 660, seconds: 0.14, amplitude: 0.10)
        Self.addTone(into: &audio, at: 0.38, frequency: 880, seconds: 0.18, amplitude: 0.10)
        var cursor = intro
        for i in segments.indices {
            Self.addTone(into: &audio, at: cursor, frequency: 1046, seconds: 0.07, amplitude: 0.07)
            Self.mix(narrations[i], into: &audio, at: cursor + 0.25)
            cursor += durations[i]
        }
        Self.addTone(into: &audio, at: cursor + 0.1, frequency: 880, seconds: 0.14, amplitude: 0.09)
        Self.addTone(into: &audio, at: cursor + 0.34, frequency: 660, seconds: 0.22, amplitude: 0.09)

        let rects = segments.enumerated().map { rect(for: $0.element.pointText, fallbackIndex: $0.offset) }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "شرح \(doc.name) — صفحة \(pageIndex + 1)" : title
        let fileURL = try Self.outputURL(title: cleanTitle)

        statusMessage = "جارٍ مونتاج الفيديو…"
        try await renderVideo(fileURL: fileURL, title: cleanTitle, pageImage: pageImage,
                              segments: segments, rects: rects, durations: durations,
                              intro: intro, outro: outro, total: total, audio: audio)
        if cancelRequested {
            try? FileManager.default.removeItem(at: fileURL)
            throw MCPToolError(message: "أُلغي تصوير الفيديو.")
        }

        statusMessage = "جارٍ الحفظ في الصور…"
        let savedToPhotos = await Self.saveToPhotos(fileURL)
        progress = 1
        statusMessage = "اكتمل فيديو الشرح"
        lastFileURL = fileURL
        lastSummary = "«\(cleanTitle)» — \(Int(total.rounded())) ثانية"
            + (savedToPhotos ? "، حُفظ في الصور والملفات." : "، حُفظ في ملفات التطبيق (لم يُحفظ في الصور).")
        showCompletion = true
        return LessonVideoResult(fileName: fileURL.lastPathComponent, fileURL: fileURL,
                                 duration: total, savedToPhotos: savedToPhotos, hasVoice: hasVoice)
    }

    private static func outputURL(title: String) throws -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = docs.appendingPathComponent("Lessons", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        return folder.appendingPathComponent("\(String(safe.prefix(60)))-\(stamp.string(from: Date())).mp4")
    }

    private static func saveToPhotos(_ url: URL) async -> Bool {
        // بلا وصف الصلاحية في Info.plist ينهار التطبيق عند طلبها.
        guard Bundle.main.object(
            forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") != nil,
              FileManager.default.fileExists(atPath: url.path) else { return false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            } completionHandler: { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}

// MARK: - Narration synthesis (صوت عربي يُرسم إلى PCM)

extension LessonVideoRecorder {
    static let sampleRate: Double = 44100

    private final class PCMCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []
        private var rate: Double = 44100
        private(set) var finished = false
        func append(_ buffer: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            if buffer.frameLength == 0 { finished = true; return }
            // بلا قنوات يكون channels[0] خارج الحدود؛ وسقف عينات يحمي الذاكرة
            // من نص تعليق طويل جداً.
            guard buffer.format.channelCount > 0,
                  buffer.format.sampleRate.isFinite, buffer.format.sampleRate > 0,
                  samples.count < 5_292_000 else { return }
            rate = buffer.format.sampleRate
            let frames = min(Int(buffer.frameLength), 5_292_000 - samples.count)
            if let channels = buffer.floatChannelData {
                samples.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: frames))
            } else if let channels = buffer.int16ChannelData {
                for i in 0..<frames { samples.append(Float(channels[0][i]) / 32768) }
            } else if let channels = buffer.int32ChannelData {
                for i in 0..<frames { samples.append(Float(channels[0][i]) / 2147483648) }
            }
        }
        func result() -> (samples: [Float], rate: Double) {
            lock.lock(); defer { lock.unlock() }
            return (samples, rate)
        }
        var isFinished: Bool { lock.lock(); defer { lock.unlock() }; return finished }
    }

    /// يرسم كلاماً عربياً إلى عينات PCM أحادية 44.1kHz دون تشغيله على السماعة.
    static func synthesizePCM(text: String) async -> [Float] {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.usesApplicationAudioSession = false // لا يلمس جلسة صوت المكالمة
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ar-SA")
            ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("ar") }
            ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.47
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        let collector = PCMCollector()
        synthesizer.write(utterance) { buffer in
            if let pcm = buffer as? AVAudioPCMBuffer { collector.append(pcm) }
        }
        // انتظار انتهاء الرسم مع مهلة، مع إبقاء المُركِّب حياً طوال الانتظار.
        var waited: Double = 0
        while !collector.isFinished && waited < 30 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 0.1
        }
        if !collector.isFinished { synthesizer.stopSpeaking(at: .immediate) }
        let (samples, rate) = collector.result()
        guard !samples.isEmpty, rate.isFinite, rate > 0 else { return [] }
        if abs(rate - sampleRate) < 1 { return samples }
        // إعادة معاينة خطية إلى 44.1kHz.
        let ratio = sampleRate / rate
        guard ratio.isFinite, ratio > 0 else { return [] }
        let rawCount = Double(samples.count) * ratio
        guard rawCount.isFinite, rawCount > 0 else { return [] }
        let count = Int(min(rawCount, 5_292_000))
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let pos = Double(i) / ratio
            guard pos.isFinite else { break }
            let lo = min(max(Int(min(pos, Double(samples.count - 1))), 0), samples.count - 1)
            let hi = min(lo + 1, samples.count - 1)
            let frac = Float(pos - Double(lo))
            out[i] = samples[lo] * (1 - frac) + samples[hi] * frac
        }
        return out
    }

    static func mix(_ source: [Float], into track: inout [Float], at seconds: Double) {
        guard seconds.isFinite, !track.isEmpty else { return }
        let start = Int(min(max(seconds, 0), 300) * sampleRate)
        for (i, value) in source.enumerated() {
            let index = start + i
            if index >= 0 && index < track.count, value.isFinite {
                track[index] = min(max(track[index] + value, -0.98), 0.98)
            }
        }
    }

    static func addTone(into track: inout [Float], at seconds: Double,
                        frequency: Double, seconds length: Double, amplitude: Float) {
        guard seconds.isFinite, length.isFinite, frequency.isFinite,
              length > 0, !track.isEmpty else { return }
        let start = Int(min(max(seconds, 0), 300) * sampleRate)
        let count = Int(min(length, 5) * sampleRate)
        for i in 0..<count {
            let index = start + i
            guard index >= 0 && index < track.count else { continue }
            let fade = Float(1 - Double(i) / Double(max(count, 1)))
            let value = Float(sin(2 * Double.pi * frequency * Double(i) / sampleRate)) * amplitude * fade
            track[index] = min(max(track[index] + value, -0.98), 0.98)
        }
    }
}

// MARK: - Video rendering (مونتاج الإطارات)

extension LessonVideoRecorder {
    private static let canvas = CGSize(width: 1280, height: 720)
    private static let fps: Double = 20

    private func renderVideo(fileURL: URL, title: String, pageImage: UIImage,
                             segments: [LessonSegment], rects: [CGRect], durations: [Double],
                             intro: Double, outro: Double, total: Double, audio: [Float]) async throws {
        guard total.isFinite, total > 0, total <= 300,
              intro.isFinite, outro.isFinite, intro >= 0, outro >= 0,
              segments.count == rects.count, segments.count == durations.count,
              durations.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw MCPToolError(message: "بيانات فيديو الشرح غير صالحة.")
        }
        try? FileManager.default.removeItem(at: fileURL)
        let writer = try AVAssetWriter(outputURL: fileURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(Self.canvas.width),
            AVVideoHeightKey: Int(Self.canvas.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 4_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: Int(Self.canvas.width),
                kCVPixelBufferHeightKey as String: Int(Self.canvas.height)
            ])

        var asbd = AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
            mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var formatDescription: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd,
                                       layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &formatDescription)
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Self.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 96000
        ]
        guard formatDescription != nil else {
            throw MCPToolError(message: "تعذّر تجهيز صوت الفيديو.")
        }
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings,
                                            sourceFormatHint: formatDescription)
        audioInput.expectsMediaDataInRealTime = false

        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            throw MCPToolError(message: "تعذّر تجهيز كاتب الفيديو.")
        }
        writer.add(videoInput)
        writer.add(audioInput)
        guard writer.startWriting() else {
            throw MCPToolError(message: "تعذّر بدء كتابة الفيديو: \(writer.error?.localizedDescription ?? "")")
        }
        writer.startSession(atSourceTime: .zero)

        // خلفيات ثابتة لكل مشهد تُرسم مرة واحدة؛ المتحرك فقط المؤشر والموجات والصورة.
        let introBG = Self.drawIntroBackground(title: title, avatar: Self.avatarImage)
        let outroBG = Self.drawOutroBackground(avatar: Self.avatarImage)
        let segmentBGs = segments.enumerated().map { i, segment in
            Self.drawSegmentBackground(pageImage: pageImage, rect: rects[i],
                                       subtitle: segment.text, index: i, count: segments.count)
        }
        let pageRect = Self.pageRect(for: pageImage)

        let frameCount = max(Int(min(total, 300) * Self.fps), 1)
        var audioCursor = 0 // عينات أُرسلت حتى الآن
        let chunkSamples = Int(Self.sampleRate / 2)

        // async حتى لا يحجب انتظار الكاتب الخيط الرئيسي (usleep كان
        // يجمّد الواجهة حتى ~٢٠ ثانية ويستدعي watchdog).
        func appendAudio(upTo seconds: Double) async {
            guard seconds.isFinite else { return }
            let target = min(Int(min(max(seconds, 0), 300) * Self.sampleRate), audio.count)
            while audioCursor < target {
                if cancelRequested { return }
                var spins = 0
                while !audioInput.isReadyForMoreMediaData {
                    spins += 1
                    if writer.status == .failed || writer.status == .cancelled
                        || cancelRequested || spins > 4000 { return }
                    try? await Task.sleep(nanoseconds: 5_000_000)
                }
                let count = min(chunkSamples, target - audioCursor)
                if count > 0, audioCursor >= 0, audioCursor + count <= audio.count,
                   let sample = Self.makeAudioSampleBuffer(
                    samples: Array(audio[audioCursor..<(audioCursor + count)]),
                    startSample: audioCursor, formatDescription: formatDescription) {
                    if !audioInput.append(sample), writer.status == .failed { return }
                }
                audioCursor += count
            }
        }

        for frame in 0...frameCount {
            if cancelRequested { if writer.status == .writing { writer.cancelWriting() }; return }
            let time = Double(frame) / Self.fps
            await appendAudio(upTo: time + 0.5)
            var spins = 0
            while !videoInput.isReadyForMoreMediaData {
                spins += 1
                if writer.status == .failed || writer.status == .cancelled || spins > 4000 {
                    if writer.status == .writing { writer.cancelWriting() }
                    throw MCPToolError(message: "فشلت كتابة الفيديو: \(writer.error?.localizedDescription ?? "")")
                }
                if cancelRequested { if writer.status == .writing { writer.cancelWriting() }; return }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            let image = Self.drawFrame(time: time, intro: intro, outro: outro, total: total,
                                       durations: durations, rects: rects, pageRect: pageRect,
                                       introBG: introBG, outroBG: outroBG, segmentBGs: segmentBGs,
                                       avatar: Self.avatarImage)
            if let buffer = Self.pixelBuffer(from: image, pool: adaptor.pixelBufferPool),
               time.isFinite, time >= 0 {
                if !adaptor.append(buffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600)),
                   writer.status == .failed {
                    throw MCPToolError(message: "فشلت كتابة الفيديو: \(writer.error?.localizedDescription ?? "")")
                }
            }
            if frame % 5 == 0 {
                progress = 0.25 + 0.7 * Double(frame) / Double(max(frameCount, 1))
                statusMessage = "جارٍ مونتاج الفيديو… \(Int(progress * 100))٪"
                await Task.yield()
            }
        }
        await appendAudio(upTo: total)
        guard writer.status == .writing else {
            throw MCPToolError(message: "لم يكتمل الفيديو: \(writer.error?.localizedDescription ?? "حالة \(writer.status.rawValue)")")
        }
        videoInput.markAsFinished()
        audioInput.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting { continuation.resume() }
        }
        if writer.status != .completed {
            throw MCPToolError(message: "لم يكتمل الفيديو: \(writer.error?.localizedDescription ?? "حالة \(writer.status.rawValue)")")
        }
    }

    private static func makeAudioSampleBuffer(samples: [Float], startSample: Int,
                                              formatDescription: CMAudioFormatDescription?) -> CMSampleBuffer? {
        guard let formatDescription, !samples.isEmpty, startSample >= 0 else { return nil }
        var int16 = samples.map { $0.isFinite ? Int16(min(max($0, -1), 1) * 32767) : Int16(0) }
        let byteCount = int16.count * 2
        var blockBuffer: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: byteCount, flags: 0,
            blockBufferOut: &blockBuffer) == kCMBlockBufferNoErr, let blockBuffer else { return nil }
        let copied: OSStatus = int16.withUnsafeMutableBytes { raw in
            guard let baseAddress = raw.baseAddress else { return kCMBlockBufferBadCustomBlockSourceErr }
            return CMBlockBufferReplaceDataBytes(with: baseAddress, blockBuffer: blockBuffer,
                                                 offsetIntoDestination: 0, dataLength: byteCount)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var sampleBuffer: CMSampleBuffer?
        let pts = CMTime(value: CMTimeValue(startSample), timescale: CMTimeScale(sampleRate))
        let status = CMAudioSampleBufferCreateWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: blockBuffer, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: formatDescription,
            sampleCount: samples.count, presentationTimeStamp: pts,
            packetDescriptions: nil, sampleBufferOut: &sampleBuffer)
        return status == noErr ? sampleBuffer : nil
    }

    private static func pixelBuffer(from image: UIImage, pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        }
        if buffer == nil {
            let attrs: [String: Any] = [
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            CVPixelBufferCreate(kCFAllocatorDefault, Int(canvas.width), Int(canvas.height),
                                kCVPixelFormatType_32ARGB, attrs as CFDictionary, &buffer)
        }
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer),
              CVPixelBufferGetBytesPerRow(buffer) > 0,
              let context = CGContext(
            data: baseAddress,
            width: Int(canvas.width), height: Int(canvas.height),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        UIGraphicsPushContext(context)
        image.draw(in: CGRect(origin: .zero, size: canvas))
        UIGraphicsPopContext()
        return buffer
    }
}

// MARK: - Frame drawing (رسم المشاهد: صفحة + مؤشر + بطاقة اتصال + ترجمة)

extension LessonVideoRecorder {
    private static func pageRect(for pageImage: UIImage) -> CGRect {
        let maxRect = CGRect(x: 36, y: 24, width: 820, height: 560)
        guard pageImage.size.width.isFinite, pageImage.size.height.isFinite,
              pageImage.size.width > 0, pageImage.size.height > 0 else { return maxRect }
        let aspect = pageImage.size.width / max(pageImage.size.height, 1)
        guard aspect.isFinite, aspect > 0 else { return maxRect }
        var size = CGSize(width: maxRect.height * aspect, height: maxRect.height)
        if size.width > maxRect.width {
            size = CGSize(width: maxRect.width, height: maxRect.width / aspect)
        }
        return CGRect(x: maxRect.minX + (maxRect.width - size.width) / 2,
                      y: maxRect.minY + (maxRect.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    private static func renderer() -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: canvas, format: format)
    }

    private static func drawBackgroundGradient() {
        let colors = [UIColor(red: 0.10, green: 0.12, blue: 0.22, alpha: 1).cgColor,
                      UIColor(red: 0.16, green: 0.10, blue: 0.28, alpha: 1).cgColor]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors as CFArray, locations: [0, 1]),
           let context = UIGraphicsGetCurrentContext() {
            context.drawLinearGradient(gradient, start: .zero,
                                       end: CGPoint(x: canvas.width, y: canvas.height), options: [])
        }
    }

    private static func drawAvatarCard(avatar: UIImage?, in rect: CGRect, time: Double, speaking: Bool) {
        let bob = CGFloat(sin(time * (speaking ? 7 : 1.6)) * (speaking ? 3 : 1.5))
        let card = rect.offsetBy(dx: 0, dy: bob)
        let path = UIBezierPath(roundedRect: card, cornerRadius: 36)
        UIColor.white.setFill()
        path.fill()
        if speaking {
            UIColor.systemBlue.withAlphaComponent(0.35 + 0.2 * sin(time * 4)).setStroke()
            path.lineWidth = 5
            path.stroke()
        }
        let imageRect = CGRect(x: card.minX + 10, y: card.minY + 10,
                               width: card.width - 20, height: card.height - 92)
        if let avatar, avatar.size.width.isFinite, avatar.size.height.isFinite,
           avatar.size.width > 0, avatar.size.height > 0 {
            let clip = UIBezierPath(roundedRect: imageRect, cornerRadius: 28)
            UIGraphicsGetCurrentContext()?.saveGState()
            clip.addClip()
            // ملء الصورة مع قصّ الحواف (aspect fill) ونبض خفيف عند التكلم.
            let scale = max(imageRect.width / avatar.size.width, imageRect.height / avatar.size.height)
                * (speaking ? 1 + 0.012 * sin(time * 3.5) : 1)
            let size = CGSize(width: avatar.size.width * scale, height: avatar.size.height * scale)
            avatar.draw(in: CGRect(x: imageRect.midX - size.width / 2,
                                   y: imageRect.midY - size.height / 2,
                                   width: size.width, height: size.height))
            UIGraphicsGetCurrentContext()?.restoreGState()
        } else {
            let symbol = UIImage(systemName: "sparkles",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 90))
            symbol?.withTintColor(.systemBlue, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: imageRect.midX - 60, y: imageRect.midY - 60, width: 120, height: 120))
        }
        // موجات الصوت أسفل البطاقة.
        let bars = 18
        let barArea = CGRect(x: card.minX + 36, y: card.maxY - 66, width: card.width - 72, height: 34)
        for i in 0..<bars {
            let phase = speaking ? sin(time * 11 + Double(i) * 0.9) : sin(time * 2 + Double(i) * 0.5) * 0.25
            let height = 6 + CGFloat(abs(phase)) * (speaking ? 26 : 8)
            let x = barArea.minX + CGFloat(i) * (barArea.width / CGFloat(bars))
            let bar = CGRect(x: x, y: barArea.midY - height / 2, width: 7, height: height)
            (speaking ? UIColor.systemBlue : UIColor.systemGray3).setFill()
            UIBezierPath(roundedRect: bar, cornerRadius: 3.5).fill()
        }
        // أزرار الاتصال: إنهاء أحمر، ميكروفون، سماعة.
        let centers: [(CGFloat, UIColor, String)] = [
            (card.midX - 84, .systemRed, "phone.down.fill"),
            (card.midX, .systemGray5, "mic.fill"),
            (card.midX + 84, .systemGray5, "speaker.wave.2.fill")
        ]
        for (cx, color, name) in centers {
            let circle = CGRect(x: cx - 24, y: card.maxY - 30, width: 48, height: 24)
            color.setFill()
            UIBezierPath(roundedRect: circle, cornerRadius: 12).fill()
            if let icon = UIImage(systemName: name,
                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)) {
                icon.withTintColor(color == .systemRed ? .white : .darkGray, renderingMode: .alwaysOriginal)
                    .draw(in: CGRect(x: cx - 10, y: card.maxY - 25, width: 20, height: 14))
            }
        }
    }

    private static func drawCenteredText(_ text: String, in rect: CGRect, font: UIFont, color: UIColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph
        ]
        let height = (text as NSString).boundingRect(
            with: CGSize(width: rect.width, height: rect.height),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil).height
        (text as NSString).draw(in: CGRect(x: rect.minX, y: rect.midY - height / 2,
                                           width: rect.width, height: height),
                                withAttributes: attrs)
    }

    private static func drawIntroBackground(title: String, avatar: UIImage?) -> UIImage {
        renderer().image { _ in
            drawBackgroundGradient()
            drawCenteredText("شرح Muse", in: CGRect(x: 60, y: 120, width: 760, height: 70),
                             font: .systemFont(ofSize: 40, weight: .semibold),
                             color: UIColor.white.withAlphaComponent(0.75))
            drawCenteredText(title, in: CGRect(x: 60, y: 220, width: 760, height: 260),
                             font: .systemFont(ofSize: 58, weight: .bold), color: .white)
            drawCenteredText("تابع المؤشر على الصفحة واستمع للشرح",
                             in: CGRect(x: 60, y: 540, width: 760, height: 60),
                             font: .systemFont(ofSize: 30), color: UIColor.white.withAlphaComponent(0.8))
        }
    }

    private static func drawOutroBackground(avatar: UIImage?) -> UIImage {
        renderer().image { _ in
            drawBackgroundGradient()
            drawCenteredText("أحسنت يا عمر", in: CGRect(x: 60, y: 220, width: 760, height: 110),
                             font: .systemFont(ofSize: 64, weight: .bold), color: .white)
            drawCenteredText("انتهى الشرح — راجع الصفحة وجرّب بنفسك، وأنا معك خطوة بخطوة",
                             in: CGRect(x: 60, y: 360, width: 760, height: 140),
                             font: .systemFont(ofSize: 32), color: UIColor.white.withAlphaComponent(0.85))
        }
    }

    private static func drawSegmentBackground(pageImage: UIImage, rect: CGRect,
                                              subtitle: String, index: Int, count: Int) -> UIImage {
        renderer().image { _ in
            drawBackgroundGradient()
            let page = pageRect(for: pageImage)
            // ظل الصفحة وإطارها.
            UIColor.black.withAlphaComponent(0.35).setFill()
            UIBezierPath(roundedRect: page.offsetBy(dx: 0, dy: 8), cornerRadius: 10).fill()
            pageImage.draw(in: page)
            // شريط التظليل على السطر المشروح.
            let band = CGRect(x: page.minX + rect.minX * page.width,
                              y: page.minY + rect.minY * page.height,
                              width: rect.width * page.width,
                              height: max(rect.height * page.height, 14))
            UIColor.systemYellow.withAlphaComponent(0.38).setFill()
            UIBezierPath(roundedRect: band.insetBy(dx: -4, dy: -3), cornerRadius: 6).fill()
            UIColor.systemOrange.withAlphaComponent(0.8).setStroke()
            let border = UIBezierPath(roundedRect: band.insetBy(dx: -4, dy: -3), cornerRadius: 6)
            border.lineWidth = 2.5
            border.stroke()
            // رقم المقطع.
            drawCenteredText("\(index + 1) / \(count)",
                             in: CGRect(x: page.minX, y: page.maxY + 6, width: 120, height: 34),
                             font: .systemFont(ofSize: 24, weight: .semibold),
                             color: UIColor.white.withAlphaComponent(0.8))
            // شريط الترجمة أسفل الشاشة.
            let bandRect = CGRect(x: 0, y: canvas.height - 108, width: canvas.width, height: 108)
            UIColor.black.withAlphaComponent(0.82).setFill()
            UIBezierPath(rect: bandRect).fill()
            drawCenteredText(subtitle, in: bandRect.insetBy(dx: 48, dy: 10),
                             font: .systemFont(ofSize: 31, weight: .semibold), color: .white)
        }
    }

    private static func drawCursor(at point: CGPoint) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        context.setShadow(offset: CGSize(width: 2, height: 3), blur: 5,
                          color: UIColor.black.withAlphaComponent(0.45).cgColor)
        let arrow = UIBezierPath()
        arrow.move(to: point)
        arrow.addLine(to: CGPoint(x: point.x, y: point.y + 40))
        arrow.addLine(to: CGPoint(x: point.x + 11, y: point.y + 30))
        arrow.addLine(to: CGPoint(x: point.x + 18, y: point.y + 46))
        arrow.addLine(to: CGPoint(x: point.x + 25, y: point.y + 42))
        arrow.addLine(to: CGPoint(x: point.x + 18, y: point.y + 27))
        arrow.addLine(to: CGPoint(x: point.x + 30, y: point.y + 27))
        arrow.close()
        UIColor.white.setFill()
        arrow.fill()
        UIColor.black.setStroke()
        arrow.lineWidth = 2.2
        arrow.stroke()
        context.restoreGState()
        // حلقة نبض حول رأس المؤشر.
        UIColor.systemBlue.withAlphaComponent(0.55).setStroke()
        let ring = UIBezierPath(ovalIn: CGRect(x: point.x - 13, y: point.y - 13, width: 26, height: 26))
        ring.lineWidth = 3
        ring.stroke()
    }

    private static func drawFrame(time: Double, intro: Double, outro: Double, total: Double,
                                  durations: [Double], rects: [CGRect], pageRect: CGRect,
                                  introBG: UIImage, outroBG: UIImage, segmentBGs: [UIImage],
                                  avatar: UIImage?) -> UIImage {
        renderer().image { _ in
            let cardRect = CGRect(x: 892, y: 36, width: 340, height: 452)
            if time < intro {
                introBG.draw(in: CGRect(origin: .zero, size: canvas))
                drawAvatarCard(avatar: avatar, in: cardRect, time: time, speaking: true)
                return
            }
            var start = intro
            for i in durations.indices {
                guard i < rects.count, i < segmentBGs.count,
                      durations[i].isFinite, durations[i] > 0 else { break }
                let end = start + durations[i]
                if time < end || i == durations.count - 1 && time < total - outro {
                    segmentBGs[i].draw(in: CGRect(origin: .zero, size: canvas))
                    drawAvatarCard(avatar: avatar, in: cardRect, time: time, speaking: true)
                    // المؤشر: ينزلق من نهاية السطر السابق ثم يتتبّع السطر يميناً→يساراً.
                    let rect = rects[i]
                    let band = CGRect(x: pageRect.minX + rect.minX * pageRect.width,
                                      y: pageRect.minY + rect.minY * pageRect.height,
                                      width: rect.width * pageRect.width,
                                      height: max(rect.height * pageRect.height, 14))
                    let local = min(max(time - start, 0), durations[i])
                    let traceStart = CGPoint(x: band.maxX - 6, y: band.midY)
                    let traceEnd = CGPoint(x: band.minX + 6, y: band.midY)
                    let previousEnd: CGPoint = i == 0
                        ? CGPoint(x: pageRect.maxX - 30, y: pageRect.minY + 30)
                        : {
                            let prev = rects[i - 1]
                            return CGPoint(x: pageRect.minX + prev.minX * pageRect.width + 6,
                                           y: pageRect.minY + (prev.minY + prev.height / 2) * pageRect.height)
                        }()
                    let point: CGPoint
                    if local < 0.6 {
                        let t = CGFloat(local / 0.6)
                        let eased = t * t * (3 - 2 * t)
                        point = CGPoint(x: previousEnd.x + (traceStart.x - previousEnd.x) * eased,
                                        y: previousEnd.y + (traceStart.y - previousEnd.y) * eased)
                    } else {
                        let span = max(durations[i] - 0.9, 0.5)
                        let t = CGFloat(min((local - 0.6) / span, 1))
                        point = CGPoint(x: traceStart.x + (traceEnd.x - traceStart.x) * t,
                                        y: band.midY + sin(Double(t) * .pi * 6) * 2.5)
                    }
                    drawCursor(at: point)
                    return
                }
                start = end
            }
            outroBG.draw(in: CGRect(origin: .zero, size: canvas))
            drawAvatarCard(avatar: avatar, in: cardRect, time: time, speaking: true)
        }
    }
}

// MARK: - Share sheet + settings section (مشاركة وقسم التسجيل اليدوي)

struct LessonShareSheet: UIViewControllerRepresentable {
    let fileURL: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// قسم «فيديو شرح Muse» في الإعدادات: تسجيل يدوي بسكريبت مكتوب، تقدّم وإلغاء ومشاركة.
/// كل سطر مقطع؛ الصيغة الاختيارية: نص التعليق | سطر يُشار إليه
struct LessonVideoSettingsSection: View {
    @ObservedObject private var recorder = LessonVideoRecorder.shared
    @State private var title = ""
    @State private var script = ""
    @State private var errorText: String?

    var body: some View {
        Section("فيديو شرح Muse") {
            TextField("عنوان الشرح", text: $title)
            TextEditor(text: $script)
                .frame(minHeight: 110)
                .overlay(alignment: .topLeading) {
                    if script.isEmpty {
                        Text("اكتب سكريبت الشرح: كل سطر مقطع تعليق صوتي، وبعد | سطر من الصفحة يُشار إليه بالمؤشر")
                            .font(.footnote).foregroundStyle(.secondary)
                            .padding(.top, 8).padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
            if recorder.isRendering {
                ProgressView(value: recorder.progress.isFinite ? min(max(recorder.progress, 0), 1) : 0) {
                    Text(recorder.statusMessage).font(.footnote)
                }
                Button(role: .destructive) { recorder.cancel() } label: {
                    Label("إلغاء التصوير", systemImage: "xmark.circle")
                }
            } else {
                Button {
                    startManual()
                } label: {
                    Label("تصوير شرح الصفحة الحالية فيديو بصوت Muse", systemImage: "video.fill")
                }
            }
            if let url = recorder.lastFileURL {
                Button {
                    recorder.showShare = true
                } label: {
                    Label("مشاركة / حفظ آخر فيديو: \(url.lastPathComponent)", systemImage: "square.and.arrow.up")
                }
                .sheet(isPresented: $recorder.showShare) { LessonShareSheet(fileURL: url) }
            }
            if let errorText {
                Text(errorText).font(.footnote).foregroundStyle(.red)
            }
            Text("يُحفظ الفيديو تلقائياً في الصور وفي ملفات التطبيق (مجلد Lessons). إن لم يُحفظ في الصور، فعّل صلاحية الصور ووصفها من إعدادات التطبيق في Swift Playgrounds (App Settings > Capabilities).")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func startManual() {
        errorText = nil
        let segments: [LessonSegment] = script
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { line in
                let parts = line.components(separatedBy: "|")
                return LessonSegment(text: parts[0].trimmingCharacters(in: .whitespaces),
                                     pointText: parts.count > 1
                                        ? parts[1].trimmingCharacters(in: .whitespaces) : nil,
                                     seconds: nil)
            }
        guard !segments.isEmpty else {
            errorText = "اكتب سطراً واحداً على الأقل في السكريبت."
            return
        }
        guard let session = MCPBridge.shared.session else {
            errorText = "افتح ملفاً أولاً."
            return
        }
        Task { @MainActor in
            do {
                _ = try await recorder.record(session: session, title: title, segments: segments)
            } catch let error as MCPToolError {
                errorText = error.message
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

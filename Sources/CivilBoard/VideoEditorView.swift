import SwiftUI
import UIKit
import AVFoundation
import Photos
import CoreImage

// MARK: - محرر فيديو مثل CapCut
// النافذة العائمة تبقى مشغَّلة أثناء التمرير في الصفحات، ولا تتوقف
// إلا إذا أوقفها المستخدم بنفسه.
//
// خط زمني سفلي بمصغرات المقاطع ومؤشر تشغيل قابل للسحب، معاينة فوقه،
// وكل الأدوات في الأسفل فقط (لا أي زر علوي). القص بمقابض على المقطع
// المحدد، تقسيم عند المؤشر، حذف، نسخ، إعادة ترتيب، إضافة فيديو/صورة
// من الصور أو الملفات (المنتقيات الموجودة في MediaSupport كما هي)،
// والصورة مقطع بمدة قابلة للضبط. التصدير AVMutableComposition إلى
// MP4 واحد في Documents/CivilBoard/Videos، ثم مشاركة/حفظ في الصور/
// إدراج في الصفحة الحالية/تشغيل في النافذة العائمة.

// MARK: نموذج المقطع

struct VideoEditorClip: Identifiable {
    var id = UUID()
    var title: String
    /// ملف الفيديو؛ nil يعني مقطع صورة ثابتة.
    var sourceURL: URL?
    /// الصورة نفسها لمقطع الصورة (مطبّعة الاتجاه ومصغّرة عند الإضافة).
    var image: UIImage?
    /// مدة المصدر الكاملة؛ للصورة هي الحد الأقصى لمدة المقطع.
    var sourceDuration: Double
    var trimStart: Double
    var trimEnd: Double
    var thumbnail: UIImage?

    var isImage: Bool { sourceURL == nil }
    var duration: Double { max(trimEnd - trimStart, 0) }
}

enum VideoEditorError: LocalizedError {
    case empty
    case unreadableClip(String)
    case imageClipFailed
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .empty:
            return "لا توجد مقاطع في الخط الزمني."
        case .unreadableClip(let title):
            return "تعذّرت قراءة المقطع «\(title)»."
        case .imageClipFailed:
            return "تعذّر تحويل الصورة إلى مقطع فيديو."
        case .exportFailed(let reason):
            return "فشل التصدير: \(reason)"
        }
    }
}

// MARK: عقل المحرر

@MainActor
final class VideoEditorModel: ObservableObject {

    @Published private(set) var clips: [VideoEditorClip] = []
    @Published var selectedID: UUID?
    /// موضع مؤشر التشغيل على الخط الزمني بالثواني.
    @Published private(set) var playhead: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isRebuilding = false
    /// 0...1 أثناء التصدير، nil في غيره.
    @Published private(set) var exportProgress: Double?
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published private(set) var exportedURL: URL?

    let player = AVPlayer()

    private var timeObserver: Any?
    private var isScrubbing = false
    private var rebuildTask: Task<Void, Never>?
    private var exportSession: AVAssetExportSession?
    /// يُضبط عند طلب إلغاء التصدير لتمييز الإلغاء عن الفشل.
    private var exportCancelRequested = false
    /// مقاطع الصور المؤقتة المولّدة، مفتاحها معرّف المقطع ومدته.
    private var imageVideoCache: [String: URL] = [:]

    /// أقصر مدة مقطع بعد القص/التقسيم.
    static let minimumClipDuration: Double = 0.2
    /// أطول مدة لمقطع صورة.
    static let maximumImageDuration: Double = 30

    init() {
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isScrubbing else { return }
                let seconds = time.seconds
                guard seconds.isFinite else { return }
                self.playhead = min(max(seconds, 0), self.totalDuration)
                if self.isPlaying, self.totalDuration > 0,
                   seconds >= self.totalDuration - 0.05 {
                    self.isPlaying = false
                    self.player.pause()
                }
            }
        }
    }

    // لا deinit لفكّ مراقب الوقت: المشغّل يموت مع النموذج فيُحرَّر معه.
    var totalDuration: Double { clips.reduce(0) { $0 + $1.duration } }
    var isExporting: Bool { exportProgress != nil }

    var selectedClip: VideoEditorClip? {
        clips.first { $0.id == selectedID }
    }

    /// بداية المقطع على الخط الزمني بالثواني.
    func startTime(ofClipID id: UUID) -> Double {
        var cursor: Double = 0
        for clip in clips {
            if clip.id == id { return cursor }
            cursor += clip.duration
        }
        return cursor
    }

    // MARK: إضافة مقاطع

    func addVideo(url: URL, title: String) async {
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration).seconds
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            guard duration.isFinite, duration > 0.1, !videoTracks.isEmpty else {
                errorMessage = VideoEditorError.unreadableClip(title).localizedDescription
                return
            }
            let thumbnail = await Self.thumbnail(for: asset, at: min(1, duration / 2))
            let clip = VideoEditorClip(
                title: title, sourceURL: url, image: nil,
                sourceDuration: duration, trimStart: 0, trimEnd: duration,
                thumbnail: thumbnail)
            clips.append(clip)
            selectedID = clip.id
            invalidateExport()
            scheduleRebuild()
        } catch {
            errorMessage = VideoEditorError.unreadableClip(title).localizedDescription
        }
    }

    func addImage(_ image: UIImage) {
        let normalized = Self.normalized(image, maxDimension: 1920)
        let clip = VideoEditorClip(
            title: "صورة", sourceURL: nil, image: normalized,
            sourceDuration: Self.maximumImageDuration,
            trimStart: 0, trimEnd: 3,
            thumbnail: normalized)
        clips.append(clip)
        selectedID = clip.id
        invalidateExport()
        scheduleRebuild()
    }

    /// مصغرة إطار من الفيديو بـAVAssetImageGenerator.
    private static func thumbnail(for asset: AVAsset, at seconds: Double) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        do {
            let result = try await generator.image(
                at: CMTime(seconds: max(seconds, 0), preferredTimescale: 600))
            return UIImage(cgImage: result.image)
        } catch {
            return nil
        }
    }

    /// يرسم الصورة باتجاهها الصحيح ويصغّرها، حتى لا تخرج مدوّرة في
    /// التصدير ولا تثقل الذاكرة.
    private static func normalized(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: max((size.width * scale).rounded(), 2),
                            height: max((size.height * scale).rounded(), 2))
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    // MARK: تحرير المقاطع

    func select(_ clip: VideoEditorClip) {
        selectedID = clip.id
        let start = startTime(ofClipID: clip.id)
        if playhead < start || playhead > start + clip.duration {
            seek(to: start)
        }
    }

    /// قص بمقابض المقطع: حدود صارمة داخل المصدر وبحد أدنى للمدة.
    /// rebuild=false أثناء السحب، وtrue عند إفلات المقبض.
    func updateTrim(id: UUID, start: Double, end: Double, rebuild: Bool) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        var clip = clips[index]
        if clip.isImage {
            clip.trimStart = 0
            clip.trimEnd = min(max(end, 0.5), Self.maximumImageDuration)
        } else {
            let clampedStart = min(max(start, 0),
                                   clip.sourceDuration - Self.minimumClipDuration)
            let clampedEnd = min(max(end, clampedStart + Self.minimumClipDuration),
                                 clip.sourceDuration)
            clip.trimStart = clampedStart
            clip.trimEnd = clampedEnd
        }
        clips[index] = clip
        if rebuild {
            invalidateExport()
            scheduleRebuild()
        }
    }

    func setImageDuration(id: UUID, seconds: Double) {
        updateTrim(id: id, start: 0, end: seconds, rebuild: false)
        invalidateExport()
        scheduleRebuild()
    }

    /// تقسيم المقطع الواقع تحت مؤشر التشغيل إلى مقطعين.
    func splitAtPlayhead() {
        var cursor: Double = 0
        for (index, clip) in clips.enumerated() {
            let offset = playhead - cursor
            if offset > Self.minimumClipDuration,
               offset < clip.duration - Self.minimumClipDuration {
                var left = clip
                left.trimEnd = clip.trimStart + offset
                var right = clip
                right.id = UUID()
                right.trimStart = clip.trimStart + offset
                clips[index] = left
                clips.insert(right, at: index + 1)
                selectedID = right.id
                invalidateExport()
                scheduleRebuild()
                statusMessage = "قُسّم المقطع عند المؤشر."
                return
            }
            cursor += clip.duration
        }
        errorMessage = "ضع مؤشر التشغيل داخل مقطع (لا عند حافته) ثم اضغط تقسيم."
    }

    func deleteSelected() {
        guard let index = clips.firstIndex(where: { $0.id == selectedID }) else { return }
        clips.remove(at: index)
        selectedID = clips.indices.contains(index)
            ? clips[index].id
            : clips.last?.id
        playhead = min(playhead, totalDuration)
        invalidateExport()
        scheduleRebuild()
    }

    func copySelected() {
        guard let index = clips.firstIndex(where: { $0.id == selectedID }) else { return }
        var copy = clips[index]
        copy.id = UUID()
        clips.insert(copy, at: index + 1)
        selectedID = copy.id
        invalidateExport()
        scheduleRebuild()
    }

    /// إعادة ترتيب المقطع المحدد خطوة للأمام/الخلف في الخط الزمني.
    func moveSelected(by delta: Int) {
        guard let index = clips.firstIndex(where: { $0.id == selectedID }) else { return }
        let target = index + delta
        guard clips.indices.contains(target) else { return }
        clips.swapAt(index, target)
        invalidateExport()
        scheduleRebuild()
    }

    /// قص بداية/نهاية المقطع المحدد عند مؤشر التشغيل (حذف الجزء المقطوع).
    func trimSelectedToPlayhead(keepAfter: Bool) {
        guard let index = clips.firstIndex(where: { $0.id == selectedID }) else { return }
        let clip = clips[index]
        let offset = playhead - startTime(ofClipID: clip.id)
        guard offset > Self.minimumClipDuration,
              offset < clip.duration - Self.minimumClipDuration else {
            errorMessage = "ضع مؤشر التشغيل داخل المقطع المحدد ثم اضغط القص."
            return
        }
        if clip.isImage {
            // الصورة لا مصدر لها يُقص منه؛ القص يغيّر مدتها فقط.
            updateTrim(id: clip.id, start: 0,
                       end: keepAfter ? clip.duration - offset : offset,
                       rebuild: true)
        } else if keepAfter {
            updateTrim(id: clip.id, start: clip.trimStart + offset,
                       end: clip.trimEnd, rebuild: true)
        } else {
            updateTrim(id: clip.id, start: clip.trimStart,
                       end: clip.trimStart + offset, rebuild: true)
        }
        seek(to: startTime(ofClipID: clip.id))
    }

    private func invalidateExport() {
        // أي تعديل يجعل الناتج السابق قديماً؛ لا يُدرج/يُشارك بالخطأ.
        exportedURL = nil
        statusMessage = nil
        errorMessage = nil
    }

    // MARK: تشغيل المعاينة

    func togglePlay() {
        guard !clips.isEmpty else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            return
        }
        if playhead >= totalDuration - 0.05 {
            seek(to: 0)
        }
        // تشغيل المعاينة بيد المستخدم يوقف صوت النافذة العائمة/المضمّن
        // حتى لا يتداخل صوتان؛ لا إيقاف تلقائي في أي وقت آخر.
        BoardVideoPlaybackCenter.shared.pause()
        player.play()
        isPlaying = true
    }

    func pausePreview() {
        player.pause()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        let target = min(max(seconds, 0), totalDuration)
        playhead = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: CMTime(seconds: 0.05, preferredTimescale: 600),
                    toleranceAfter: CMTime(seconds: 0.05, preferredTimescale: 600),
                    completionHandler: { _ in })
    }

    /// سحب مؤشر التشغيل على المسطرة.
    func scrub(to seconds: Double) {
        isScrubbing = true
        playhead = min(max(seconds, 0), totalDuration)
    }

    func endScrub() {
        isScrubbing = false
        seek(to: playhead)
    }

    // MARK: بناء التركيب (معاينة وتصدير بنفس الطريقة)

    private struct BuiltComposition {
        let composition: AVMutableComposition
        let videoComposition: AVMutableVideoComposition
        let renderSize: CGSize
    }

    private func scheduleRebuild() {
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            await self?.rebuildPreview()
        }
    }

    private func rebuildPreview() async {
        guard !clips.isEmpty else {
            player.replaceCurrentItem(with: nil)
            playhead = 0
            isPlaying = false
            return
        }
        isRebuilding = true
        defer { isRebuilding = false }
        do {
            let built = try await buildComposition()
            let item = AVPlayerItem(asset: built.composition)
            item.videoComposition = built.videoComposition
            let wasPlaying = isPlaying
            let target = min(playhead, totalDuration)
            player.replaceCurrentItem(with: item)
            playhead = target
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero,
                        completionHandler: { _ in })
            if wasPlaying {
                player.play()
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// يدمج المقاطع بترتيب الخط الزمني: فيديو وصوت كل مقطع بمجاله
    /// المقصوص، والصورة عبر مقطع مؤقت مولّد بـAVAssetWriter، مع
    /// تحجيم كل مقطع ليناسب حجم الإخراج (aspect fit على خلفية سوداء).
    private func buildComposition() async throws -> BuiltComposition {
        guard !clips.isEmpty else { throw VideoEditorError.empty }

        struct Source {
            let clip: VideoEditorClip
            let asset: AVURLAsset
            let videoTrack: AVAssetTrack
            let audioTrack: AVAssetTrack?
            let naturalSize: CGSize
            let preferredTransform: CGAffineTransform
        }

        var sources: [Source] = []
        for clip in clips {
            let url: URL
            if let sourceURL = clip.sourceURL {
                url = sourceURL
            } else {
                url = try await imageVideoURL(for: clip)
            }
            let asset = AVURLAsset(url: url)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            guard let videoTrack = videoTracks.first else {
                throw VideoEditorError.unreadableClip(clip.title)
            }
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let naturalSize = try await videoTrack.load(.naturalSize)
            let transform = try await videoTrack.load(.preferredTransform)
            sources.append(Source(clip: clip, asset: asset,
                                  videoTrack: videoTrack,
                                  audioTrack: audioTracks.first,
                                  naturalSize: naturalSize,
                                  preferredTransform: transform))
        }

        let renderSize = Self.renderSize(for: sources.map {
            (size: $0.naturalSize, transform: $0.preferredTransform, isImage: $0.clip.isImage)
        })

        let composition = AVMutableComposition()
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VideoEditorError.exportFailed("تعذّر إنشاء مسار الفيديو.")
        }
        let anyAudio = sources.contains { $0.audioTrack != nil }
        let compositionAudio = anyAudio
            ? composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            : nil

        let layerInstruction = AVMutableVideoCompositionLayerInstruction(
            assetTrack: compositionVideo)
        var cursor = CMTime.zero
        for source in sources {
            // المجال الفعلي داخل مسار الفيديو: مدة الأصل قد تختلف قليلاً
            // عن مدة المسار، وإدراج ما يتجاوزه يرمي خطأ.
            let trackRange = try await source.videoTrack.load(.timeRange)
            let startSeconds = max(source.clip.trimStart, trackRange.start.seconds)
            let endSeconds = min(source.clip.trimEnd,
                                 trackRange.start.seconds + trackRange.duration.seconds)
            guard endSeconds > startSeconds else {
                throw VideoEditorError.unreadableClip(source.clip.title)
            }
            let range = CMTimeRange(
                start: CMTime(seconds: startSeconds, preferredTimescale: 600),
                duration: CMTime(seconds: endSeconds - startSeconds,
                                 preferredTimescale: 600))
            try compositionVideo.insertTimeRange(range, of: source.videoTrack, at: cursor)
            if let compositionAudio {
                var insertedAudio = false
                if let audioTrack = source.audioTrack {
                    let audioRange = try await audioTrack.load(.timeRange)
                    let audioStart = max(startSeconds, audioRange.start.seconds)
                    let audioEnd = min(endSeconds,
                                       audioRange.start.seconds + audioRange.duration.seconds)
                    if audioEnd > audioStart {
                        let audioInsert = CMTimeRange(
                            start: CMTime(seconds: audioStart, preferredTimescale: 600),
                            duration: CMTime(seconds: audioEnd - audioStart,
                                             preferredTimescale: 600))
                        let audioCursor = CMTimeAdd(
                            cursor,
                            CMTime(seconds: audioStart - startSeconds,
                                   preferredTimescale: 600))
                        try compositionAudio.insertTimeRange(
                            audioInsert, of: audioTrack, at: audioCursor)
                        insertedAudio = true
                    }
                }
                if !insertedAudio {
                    // صمت صريح مكان الصورة/المقطع بلا صوت حتى لا ينزاح الصوت.
                    compositionAudio.insertEmptyTimeRange(
                        CMTimeRange(start: cursor, duration: range.duration))
                }
            }
            layerInstruction.setTransform(
                Self.fitTransform(naturalSize: source.naturalSize,
                                  preferredTransform: source.preferredTransform,
                                  into: renderSize),
                at: cursor)
            cursor = CMTimeAdd(cursor, range.duration)
        }

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: cursor)
        instruction.layerInstructions = [layerInstruction]

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.instructions = [instruction]
        return BuiltComposition(composition: composition,
                                videoComposition: videoComposition,
                                renderSize: renderSize)
    }

    /// حجم الإخراج من أول مقطع فيديو حقيقي (بعد التدوير)، بحد 1920
    /// وأبعاد زوجية كما يتطلب H.264؛ الصور وحدها تعطي 1280×720.
    private static func renderSize(
        for sources: [(size: CGSize, transform: CGAffineTransform, isImage: Bool)]
    ) -> CGSize {
        var size = CGSize(width: 1280, height: 720)
        if let first = sources.first(where: { !$0.isImage }) {
            let rect = CGRect(origin: .zero, size: first.size).applying(first.transform)
            if rect.width > 0, rect.height > 0 {
                size = CGSize(width: abs(rect.width), height: abs(rect.height))
            }
        }
        let longest = max(size.width, size.height)
        if longest > 1920 {
            let scale = 1920 / longest
            size = CGSize(width: size.width * scale, height: size.height * scale)
        }
        func even(_ value: CGFloat) -> CGFloat {
            max((value / 2).rounded() * 2, 2)
        }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    /// تحويل يضع إطار المصدر (بعد preferredTransform) كاملاً داخل حجم
    /// الإخراج موسّطاً دون قصّ أو تمديد.
    private static func fitTransform(naturalSize: CGSize,
                                     preferredTransform: CGAffineTransform,
                                     into renderSize: CGSize) -> CGAffineTransform {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        guard rect.width > 0, rect.height > 0 else { return preferredTransform }
        let scale = min(renderSize.width / abs(rect.width),
                        renderSize.height / abs(rect.height))
        let tx = (renderSize.width - abs(rect.width) * scale) / 2 - rect.minX * scale
        let ty = (renderSize.height - abs(rect.height) * scale) / 2 - rect.minY * scale
        return preferredTransform
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: tx, y: ty))
    }

    // MARK: مقطع صورة مؤقت

    private func imageVideoURL(for clip: VideoEditorClip) async throws -> URL {
        guard let image = clip.image else { throw VideoEditorError.imageClipFailed }
        let key = "\(clip.id.uuidString)-\(Int((clip.duration * 10).rounded()))"
        if let cached = imageVideoCache[key],
           FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("CivilBoardVideoEditor", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(key + ".mp4")
        try? FileManager.default.removeItem(at: url)
        let duration = clip.duration
        try await Task.detached(priority: .userInitiated) {
            try await Self.writeImageVideo(image: image, duration: duration, to: url)
        }.value
        imageVideoCache[key] = url
        return url
    }

    /// يولّد MP4 من صورة ثابتة بـAVAssetWriter (10 إطارات/ثانية،
    /// 1280×720، الصورة كاملة على خلفية سوداء).
    private nonisolated static func writeImageVideo(image: UIImage,
                                                    duration: Double,
                                                    to url: URL) async throws {
        let width = 1280
        let height = 720
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 2_500_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ])
        guard writer.canAdd(input) else { throw VideoEditorError.imageClipFailed }
        writer.add(input)
        guard let pixelBuffer = Self.pixelBuffer(from: image, width: width, height: height)
        else { throw VideoEditorError.imageClipFailed }

        guard writer.startWriting() else {
            throw writer.error ?? VideoEditorError.imageClipFailed
        }
        writer.startSession(atSourceTime: .zero)
        let frameCount = max(Int((duration * 10).rounded()), 1)
        for frame in 0..<frameCount {
            var spins = 0
            while !input.isReadyForMoreMediaData {
                spins += 1
                if spins > 2000 || writer.status == .failed {
                    throw writer.error ?? VideoEditorError.imageClipFailed
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            let time = CMTime(seconds: Double(frame) / 10, preferredTimescale: 600)
            if !adaptor.append(pixelBuffer, withPresentationTime: time) {
                throw writer.error ?? VideoEditorError.imageClipFailed
            }
        }
        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                continuation.resume()
            }
        }
        guard writer.status == .completed else {
            throw writer.error ?? VideoEditorError.imageClipFailed
        }
    }

    private nonisolated static func pixelBuffer(from image: UIImage,
                                                width: Int,
                                                height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(
            nil, width, height, kCVPixelFormatType_32BGRA,
            attributes as CFDictionary, &buffer)
        guard status == kCVReturnSuccess, let buffer,
              let cgImage = image.cgImage else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let background = CIImage(color: .black).cropped(to: bounds)
        let source = CIImage(cgImage: cgImage)
        let scale = min(CGFloat(width) / source.extent.width,
                        CGFloat(height) / source.extent.height)
        let scaledWidth = source.extent.width * scale
        let scaledHeight = source.extent.height * scale
        let foreground = source.transformed(by: CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: (CGFloat(width) - scaledWidth) / 2 - source.extent.minX * scale,
            ty: (CGFloat(height) - scaledHeight) / 2 - source.extent.minY * scale))
        let composed = foreground.composited(over: background)
        CIContext().render(composed, to: buffer, bounds: bounds,
                           colorSpace: CGColorSpaceCreateDeviceRGB())
        return buffer
    }

    /// حذف مقاطع الصور المؤقتة عند إغلاق المحرر (تُولّد من جديد عند الحاجة).
    func cleanupTempFiles() {
        for url in imageVideoCache.values {
            try? FileManager.default.removeItem(at: url)
        }
        imageVideoCache.removeAll()
    }

    // MARK: التصدير

    func export() {
        guard !clips.isEmpty, !isExporting else { return }
        pausePreview()
        errorMessage = nil
        statusMessage = "جارٍ تجهيز التصدير…"
        exportCancelRequested = false
        exportProgress = 0
        Task { [weak self] in
            guard let self else { return }
            do {
                let built = try await self.buildComposition()
                guard let session = AVAssetExportSession(
                    asset: built.composition,
                    presetName: AVAssetExportPresetHighestQuality) else {
                    throw VideoEditorError.exportFailed("تعذّر تجهيز جلسة التصدير.")
                }
                session.videoComposition = built.videoComposition
                session.shouldOptimizeForNetworkUse = true
                self.exportSession = session
                let output = Self.exportOutputURL()
                self.statusMessage = "جارٍ التصدير إلى MP4…"
                let polling = Task { [weak self] in
                    while !Task.isCancelled {
                        self?.exportProgress = Double(session.progress)
                        try? await Task.sleep(nanoseconds: 200_000_000)
                    }
                }
                do {
                    try await session.export(to: output, as: .mp4)
                } catch {
                    polling.cancel()
                    throw error
                }
                polling.cancel()
                self.exportProgress = nil
                self.exportSession = nil
                self.exportedURL = output
                self.statusMessage = "اكتمل التصدير: \(output.lastPathComponent) في ملفات التطبيق."
            } catch {
                self.exportProgress = nil
                let cancelled = self.exportCancelRequested
                self.exportSession = nil
                if cancelled {
                    self.statusMessage = "أُلغي التصدير."
                } else {
                    self.statusMessage = nil
                    self.errorMessage = (error as? LocalizedError)?.errorDescription
                        ?? "فشل التصدير: \(error.localizedDescription)"
                }
            }
        }
    }

    func cancelExport() {
        exportCancelRequested = true
        exportSession?.cancelExport()
    }

    /// ناتج التصدير في Documents/CivilBoard/Videos نفسه حتى يمكن
    /// إدراجه في الصفحة باسمه فقط مثل أي فيديو مضمّن.
    private static func exportOutputURL() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        var url = BoardVideoStore.folderURL
            .appendingPathComponent("CivilBoard-Edited-\(formatter.string(from: Date()))")
            .appendingPathExtension("mp4")
        var suffix = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = BoardVideoStore.folderURL
                .appendingPathComponent(
                    "CivilBoard-Edited-\(formatter.string(from: Date()))-\(suffix)")
                .appendingPathExtension("mp4")
            suffix += 1
        }
        return url
    }

    /// حفظ الناتج في مكتبة الصور. يتحقق أولاً من وجود وصف الصلاحية
    /// NSPhotoLibraryAddUsageDescription في Info.plist؛ بدونه ينهار
    /// التطبيق عند طلب الصلاحية، فنمتنع ونشرح بدل الانهيار.
    func saveExportedToPhotos() async {
        guard let exportedURL else { return }
        guard Bundle.main.object(
            forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") != nil else {
            errorMessage = "الحفظ في الصور غير مفعّل: ينقص NSPhotoLibraryAddUsageDescription في إعدادات المشروع. الناتج محفوظ في ملفات التطبيق ويمكن مشاركته."
            return
        }
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else {
            errorMessage = "إذن الحفظ في الصور مرفوض. فعّله من الإعدادات > الخصوصية > الصور."
            return
        }
        let saved = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: exportedURL)
            } completionHandler: { success, _ in
                continuation.resume(returning: success)
            }
        }
        if saved {
            statusMessage = "حُفظ الفيديو في مكتبة الصور."
            errorMessage = nil
        } else {
            errorMessage = "تعذّر الحفظ في مكتبة الصور؛ الناتج موجود في ملفات التطبيق."
        }
    }
}

// MARK: - واجهة المحرر

/// ورقة محرر الفيديو: معاينة أعلى الخط الزمني (ليست أزراراً)، خط زمني
/// سفلي بمصغرات ومؤشر سحب، وكل الأدوات والإغلاق والتصدير في الأسفل.
struct VideoEditorView: View {

    /// فيديو يُفتح به المحرر (مضمّن/تسجيل)؛ nil لبدء مشروع فارغ.
    var initialFileURL: URL? = nil
    var initialTitle: String = "فيديو"
    /// إدراج الناتج في الصفحة الحالية: اسم الملف داخل مخزن الفيديو
    /// ونسبة العرض/الارتفاع، مثل منتقيات الإدراج تماماً.
    var onInsertExported: (String, CGFloat) -> Void = { _, _ in }
    var onClose: () -> Void = {}

    @StateObject private var model = VideoEditorModel()
    @State private var showAddMenu = false
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var pixelsPerSecond: CGFloat = 28
    @State private var trimDragOrigin: (id: UUID, start: Double, end: Double)?
    @State private var didLoadInitial = false

    private let clipHeight: CGFloat = 64
    private let rulerHeight: CGFloat = 22
    private let timelineSpace = "videoEditorTimeline"

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 10) {
                header
                preview(maxHeight: min(380, max(geometry.size.height * 0.38, 140)))
                timeline
                selectedClipInfo
                toolsRow
                statusArea
                if model.exportedURL != nil {
                    exportedActions
                }
                bottomBar
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(PagesTheme.groupedBackground)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .environment(\.layoutDirection, .rightToLeft)
        .task {
            guard !didLoadInitial else { return }
            didLoadInitial = true
            if let initialFileURL {
                await model.addVideo(url: initialFileURL, title: initialTitle)
            }
        }
        .onDisappear {
            model.pausePreview()
            model.cleanupTempFiles()
        }
        .confirmationDialog("إضافة مقطع", isPresented: $showAddMenu,
                            titleVisibility: .visible) {
            Button("من الصور والفيديو") { presentPicker { showPhotoPicker = true } }
            Button("من ملفات الجهاز") { presentPicker { showFilePicker = true } }
            Button("إلغاء", role: .cancel) {}
        }
        .sheet(isPresented: $showPhotoPicker) {
            BoardPhotoVideoImporter(
                onPickImage: { image in
                    showPhotoPicker = false
                    model.addImage(image)
                },
                onPickVideo: { fileName, _ in
                    showPhotoPicker = false
                    Task {
                        await model.addVideo(
                            url: BoardVideoStore.fileURL(for: fileName),
                            title: "فيديو من الصور")
                    }
                },
                onReject: {
                    showPhotoPicker = false
                    model.errorMessage = "تعذّر تحميل العنصر المحدد."
                })
        }
        .sheet(isPresented: $showFilePicker) {
            BoardFileImporter(
                onPickImage: { image in
                    showFilePicker = false
                    model.addImage(image)
                },
                onPickVideo: { fileName, _ in
                    showFilePicker = false
                    Task {
                        await model.addVideo(
                            url: BoardVideoStore.fileURL(for: fileName),
                            title: "فيديو من الملفات")
                    }
                },
                onReject: {
                    showFilePicker = false
                    model.errorMessage = "تعذّر تحميل الملف المحدد."
                })
        }
    }

    /// تأجيل فتح المنتقي حتى يختفي حوار الاختيار، وإلا قد لا يظهر.
    private func presentPicker(_ open: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { open() }
    }

    // MARK: العنوان والمعاينة (بلا أزرار)

    private var header: some View {
        HStack(spacing: 8) {
            Text("تحرير فيديو")
                .font(.title3.bold())
                .foregroundStyle(Color.primary)
            Spacer(minLength: 0)
            Text("\(Self.formatTime(model.playhead)) / \(Self.formatTime(model.totalDuration))")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Color.secondary)
        }
    }

    private func preview(maxHeight: CGFloat) -> some View {
        ZStack {
            Color.black
            if model.clips.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 34))
                        .foregroundStyle(Color.white.opacity(0.7))
                    Text("أضف فيديو أو صورة من زر «إضافة مقطع» في الأسفل")
                        .font(.subheadline)
                        .foregroundStyle(Color.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }
            } else {
                BoardVideoPlayerLayerView(player: model.player,
                                          videoGravity: .resizeAspect)
            }
            if model.isRebuilding {
                ProgressView()
                    .tint(Color.white)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: maxHeight)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityLabel("معاينة الفيديو")
    }

    // MARK: الخط الزمني

    /// عرض كل مقطع بالنقاط حسب مدته ومقياس الخط الزمني.
    private func clipWidth(_ clip: VideoEditorClip) -> CGFloat {
        min(max(CGFloat(clip.duration) * pixelsPerSecond, 56), 420)
    }

    private var timelineContentWidth: CGFloat {
        model.clips.reduce(0) { $0 + clipWidth($1) }
            + CGFloat(max(model.clips.count - 1, 0)) * 4
    }

    /// موضع مؤشر التشغيل بالنقاط داخل محتوى الخط الزمني.
    private var playheadX: CGFloat {
        var x: CGFloat = 0
        var cursor: Double = 0
        for clip in model.clips {
            let width = clipWidth(clip)
            if model.playhead <= cursor + clip.duration {
                let fraction = clip.duration > 0
                    ? (model.playhead - cursor) / clip.duration : 0
                return x + width * CGFloat(min(max(fraction, 0), 1))
            }
            x += width + 4
            cursor += clip.duration
        }
        return max(timelineContentWidth, 0)
    }

    /// تحويل موضع أفقي على المسطرة إلى زمن على الخط الزمني.
    private func time(atX x: CGFloat) -> Double {
        var cursorX: CGFloat = 0
        var cursor: Double = 0
        for clip in model.clips {
            let width = clipWidth(clip)
            if x <= cursorX + width {
                let fraction = width > 0 ? Double((x - cursorX) / width) : 0
                return cursor + min(max(fraction, 0), 1) * clip.duration
            }
            cursorX += width + 4
            cursor += clip.duration
        }
        return model.totalDuration
    }

    private var timeline: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    ruler
                    HStack(spacing: 4) {
                        ForEach(model.clips) { clip in
                            clipView(clip)
                        }
                        if model.clips.isEmpty {
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(Color.secondary.opacity(0.4),
                                              style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                .frame(width: 220, height: clipHeight)
                        }
                    }
                }
                // مؤشر التشغيل فوق المسطرة والمقاطع.
                Rectangle()
                    .fill(PagesTheme.accent)
                    .frame(width: 2, height: rulerHeight + 4 + clipHeight)
                    .offset(x: playheadX - 1)
                    .allowsHitTesting(false)
                Circle()
                    .fill(PagesTheme.accent)
                    .frame(width: 12, height: 12)
                    .offset(x: playheadX - 6, y: -2)
                    .allowsHitTesting(false)
            }
            .frame(width: max(timelineContentWidth, 220),
                   alignment: .topLeading)
            .coordinateSpace(name: timelineSpace)
            .padding(.vertical, 4)
        }
        // الخط الزمني يسير يساراً لليمين مثل CapCut حتى مع واجهة عربية.
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .background(PagesTheme.card, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityLabel("الخط الزمني")
    }

    private var ruler: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(rulerMarks, id: \.self) { second in
                VStack(spacing: 1) {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.6))
                        .frame(width: 1, height: second % 5 == 0 ? 8 : 5)
                    if second % 5 == 0 || model.totalDuration > 30 {
                        Text(Self.formatTime(Double(second)))
                            .font(.system(size: 9).monospacedDigit())
                            .foregroundStyle(Color.secondary)
                            .fixedSize()
                    }
                }
                .offset(x: xPosition(forTime: Double(second)))
            }
        }
        .frame(width: max(timelineContentWidth, 220), height: rulerHeight,
               alignment: .topLeading)
        .contentShape(Rectangle())
        // سحب المسطرة يحرّك مؤشر التشغيل؛ تمرير المقاطع نفسها يمرّر الخط.
        .highPriorityGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(timelineSpace))
                .onChanged { value in
                    model.scrub(to: time(atX: value.location.x))
                }
                .onEnded { _ in model.endScrub() }
        )
        .accessibilityLabel("مسطرة الزمن، اسحب لتحريك مؤشر التشغيل")
    }

    private var rulerMarks: [Int] {
        let total = Int(model.totalDuration.rounded(.up))
        guard total > 0 else { return [0] }
        let step = total > 180 ? 30 : (total > 60 ? 10 : (total > 30 ? 5 : 1))
        return Array(stride(from: 0, through: total, by: step))
    }

    private func xPosition(forTime seconds: Double) -> CGFloat {
        var x: CGFloat = 0
        var cursor: Double = 0
        for clip in model.clips {
            let width = clipWidth(clip)
            if seconds <= cursor + clip.duration {
                let fraction = clip.duration > 0
                    ? (seconds - cursor) / clip.duration : 0
                return x + width * CGFloat(min(max(fraction, 0), 1))
            }
            x += width + 4
            cursor += clip.duration
        }
        return timelineContentWidth
    }

    private func clipView(_ clip: VideoEditorClip) -> some View {
        let width = clipWidth(clip)
        let selected = model.selectedID == clip.id
        return ZStack(alignment: .bottomLeading) {
            if let thumbnail = clip.thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: clipHeight)
                    .clipped()
            } else {
                Color(uiColor: .tertiarySystemFill)
                    .frame(width: width, height: clipHeight)
                Image(systemName: clip.isImage ? "photo" : "film")
                    .foregroundStyle(Color.secondary)
                    .frame(width: width, height: clipHeight)
            }
            HStack(spacing: 4) {
                Image(systemName: clip.isImage ? "photo" : "film")
                    .font(.system(size: 9, weight: .semibold))
                Text("\(clip.title) · \(Self.formatTime(clip.duration))")
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.55), in: Capsule())
            .padding(4)
        }
        .frame(width: width, height: clipHeight)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(selected ? PagesTheme.accent : Color.black.opacity(0.12),
                        lineWidth: selected ? 3 : 1)
        }
        .overlay(alignment: .leading) {
            if selected && !clip.isImage {
                trimHandle(clip: clip, isStart: true)
            }
        }
        .overlay(alignment: .trailing) {
            if selected {
                trimHandle(clip: clip, isStart: false)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture { model.select(clip) }
        .accessibilityLabel("مقطع \(clip.title)، مدته \(Self.formatTime(clip.duration))")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
    }

    /// مقبض قص على حافة المقطع المحدد؛ السحب يقص من تلك الجهة بحدود.
    private func trimHandle(clip: VideoEditorClip, isStart: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(PagesTheme.accent)
            Image(systemName: "chevron.compact.left")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.white)
                .rotationEffect(.degrees(isStart ? 0 : 180))
        }
        .frame(width: 20, height: clipHeight)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if trimDragOrigin?.id != clip.id {
                        trimDragOrigin = (clip.id, clip.trimStart, clip.trimEnd)
                    }
                    guard let origin = trimDragOrigin else { return }
                    // نقاط لكل ثانية داخل هذا المقطع بعرضه الحالي.
                    let pointsPerSecond = max(
                        clipWidth(clip) / CGFloat(max(clip.duration, 0.1)), 1)
                    let delta = Double(value.translation.width / pointsPerSecond)
                    if isStart {
                        model.updateTrim(id: clip.id,
                                         start: origin.start + delta,
                                         end: origin.end, rebuild: false)
                    } else {
                        model.updateTrim(id: clip.id,
                                         start: origin.start,
                                         end: origin.end + delta, rebuild: false)
                    }
                }
                .onEnded { _ in
                    trimDragOrigin = nil
                    if let updated = model.clips.first(where: { $0.id == clip.id }) {
                        model.updateTrim(id: clip.id, start: updated.trimStart,
                                         end: updated.trimEnd, rebuild: true)
                        model.seek(to: model.startTime(ofClipID: clip.id)
                                   + (isStart ? 0 : max(updated.duration - 0.1, 0)))
                    }
                }
        )
        .accessibilityLabel(isStart ? "مقبض قص بداية المقطع" : "مقبض قص نهاية المقطع")
    }

    // MARK: معلومات المقطع المحدد

    @ViewBuilder
    private var selectedClipInfo: some View {
        if let clip = model.selectedClip {
            HStack(spacing: 10) {
                Text(clip.isImage
                     ? "مقطع صورة"
                     : "قص: \(Self.formatTime(clip.trimStart)) – \(Self.formatTime(clip.trimEnd)) من \(Self.formatTime(clip.sourceDuration))")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                Spacer(minLength: 0)
                if clip.isImage {
                    Stepper(value: Binding(
                        get: { clip.duration },
                        set: { model.setImageDuration(id: clip.id, seconds: $0) }),
                            in: 0.5...VideoEditorModel.maximumImageDuration,
                            step: 0.5) {
                        Text("المدة \(Self.formatTime(clip.duration))")
                            .font(.footnote.weight(.semibold))
                    }
                    .fixedSize()
                }
            }
            .frame(minHeight: 28)
        } else {
            Text("اختر مقطعاً من الخط الزمني لقصّه أو تقسيمه أو حذفه")
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 28)
        }
    }

    // MARK: أدوات سفلية

    private var toolsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                toolButton(title: "تقسيم عند المؤشر", systemImage: "scissors",
                           enabled: !model.clips.isEmpty) {
                    model.splitAtPlayhead()
                }
                toolButton(title: "قص البداية عند المؤشر",
                           systemImage: "arrow.right.to.line",
                           enabled: model.selectedClip != nil) {
                    model.trimSelectedToPlayhead(keepAfter: true)
                }
                toolButton(title: "قص النهاية عند المؤشر",
                           systemImage: "arrow.left.to.line",
                           enabled: model.selectedClip != nil) {
                    model.trimSelectedToPlayhead(keepAfter: false)
                }
                toolButton(title: "نسخ المقطع", systemImage: "doc.on.doc",
                           enabled: model.selectedClip != nil) {
                    model.copySelected()
                }
                toolButton(title: "حذف المقطع", systemImage: "trash",
                           enabled: model.selectedClip != nil,
                           destructive: true) {
                    model.deleteSelected()
                }
                toolButton(title: "تقديم", systemImage: "chevron.left",
                           enabled: model.selectedClip != nil) {
                    model.moveSelected(by: -1)
                }
                toolButton(title: "تأخير", systemImage: "chevron.right",
                           enabled: model.selectedClip != nil) {
                    model.moveSelected(by: 1)
                }
                toolButton(title: "تكبير الخط الزمني",
                           systemImage: "plus.magnifyingglass",
                           enabled: pixelsPerSecond < 80) {
                    pixelsPerSecond = min(pixelsPerSecond * 1.4, 80)
                }
                toolButton(title: "تصغير الخط الزمني",
                           systemImage: "minus.magnifyingglass",
                           enabled: pixelsPerSecond > 8) {
                    pixelsPerSecond = max(pixelsPerSecond / 1.4, 8)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func toolButton(title: String,
                            systemImage: String,
                            enabled: Bool,
                            destructive: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(destructive ? Color.red : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(PagesTheme.card, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(title)
    }

    // MARK: الحالة والتقدم

    @ViewBuilder
    private var statusArea: some View {
        if let progress = model.exportProgress {
            HStack(spacing: 10) {
                ProgressView(value: progress)
                    .tint(PagesTheme.accent)
                Text("\(Int((progress * 100).rounded()))٪")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.secondary)
                Button("إلغاء التصدير", role: .destructive) {
                    model.cancelExport()
                }
                .font(.footnote.weight(.semibold))
            }
        }
        if let error = model.errorMessage {
            Text(error)
                .font(.footnote)
                .foregroundStyle(Color.red)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if let status = model.statusMessage {
            Text(status)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: إجراءات ما بعد التصدير (سفلية)

    private var exportedActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let exportedURL = model.exportedURL {
                    ShareLink(item: exportedURL) {
                        Label("مشاركة", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(PagesTheme.card, in: Capsule())
                    }
                    .accessibilityLabel("مشاركة الفيديو المصدَّر")
                }
                toolButton(title: "حفظ في الصور", systemImage: "photo.badge.plus",
                           enabled: true) {
                    Task { await model.saveExportedToPhotos() }
                }
                toolButton(title: "إدراج في الصفحة", systemImage: "plus.rectangle.on.rectangle",
                           enabled: true) {
                    insertExported()
                }
                toolButton(title: "نافذة عائمة", systemImage: "rectangle.on.rectangle",
                           enabled: true) {
                    if let exportedURL = model.exportedURL {
                        BoardVideoPlaybackCenter.shared.playFloating(
                            url: exportedURL, title: "فيديو محرَّر")
                        onClose()
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func insertExported() {
        guard let exportedURL = model.exportedURL else { return }
        Task {
            let ratio = await BoardVideoStore.aspectRatio(forFileAt: exportedURL)
            onInsertExported(exportedURL.lastPathComponent, ratio)
        }
    }

    // MARK: الشريط السفلي الرئيسي

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Text("إغلاق")
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(PagesTheme.card, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("إغلاق المحرر")

            Button {
                showAddMenu = true
            } label: {
                Label("إضافة مقطع", systemImage: "plus")
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                    .background(PagesTheme.card, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("إضافة مقطع فيديو أو صورة")

            Spacer(minLength: 0)

            Button {
                model.togglePlay()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 52, height: 52)
                    .background(PagesTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.clips.isEmpty)
            .opacity(model.clips.isEmpty ? 0.4 : 1)
            .accessibilityLabel(model.isPlaying ? "إيقاف مؤقت" : "تشغيل المعاينة")

            Spacer(minLength: 0)

            Button {
                model.export()
            } label: {
                Label("تصدير", systemImage: "square.and.arrow.down")
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(PagesTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(model.clips.isEmpty || model.isExporting)
            .opacity(model.clips.isEmpty || model.isExporting ? 0.4 : 1)
            .accessibilityLabel("تصدير الفيديو MP4")
        }
    }

    private static func formatTime(_ seconds: Double) -> String {
        let clamped = max(seconds, 0)
        let minutes = Int(clamped) / 60
        let rest = clamped - Double(minutes * 60)
        return String(format: "%d:%04.1f", minutes, rest)
    }
}

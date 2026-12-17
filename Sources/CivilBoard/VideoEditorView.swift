import SwiftUI
import UIKit
import AVFoundation
import MediaPlayer
import Photos
import CoreImage
import UniformTypeIdentifiers

// MARK: - محرر فيديو مطابق بصرياً لصورة VN
// النافذة العائمة تبقى مشغَّلة أثناء التمرير في الصفحات، ولا تتوقف
// إلا إذا أوقفها المستخدم بنفسه.
//
// مطابقة صورة VN: خلفية #111 في كل المحرر، معاينة كبيرة في النصف
// العلوي بإطار أسود حول الفيديو، شريط نقل رفيع تحتها (زمن حالي/كلي
// بأجزاء المئة يساراً، بداية/تشغيل/نهاية بالمنتصف، تراجع/إعادة
// يميناً)، ثلاث مسارات رمادية داكنة بعرض الشاشة (موسيقى/ترجمة/ملصق
// «انقر للإضافة» بأيقونة يسار كل مسار، وشرائح العناصر بمواضعها
// الزمنية الحقيقية عند وجودها)، مسار فيديو رئيسي بمصغرات
// filmstrip متصلة بلا فجوات وشارة مدة أسفل يسار كل مقطع وزر + أبيض
// صغير بين المقاطع وفي نهايتها، مسار صوت أصفر رفيع تحت الفيديو،
// ومسطرة ثوانٍ 00:00 00:02 أسفل الخط. المؤشر الأبيض الرفيع ثابت
// بالمنتصف ويمتد من شريط النقل حتى المسطرة، والخط ينزلق تحته
// بإيماءة مخصصة (لا ScrollView): سحب بقصور طبيعي والتصاق خفيف
// بحدود المقاطع، وقرص للتكبير حول المؤشر، والمعاينة تتبع الإطار
// عند المؤشر لحظياً. شريط أدوات سفلي أسود بأيقونات خطية بيضاء
// وعناوين صغيرة قابلة للتمرير أفقياً. بلا أي زر علوي أبداً رغم
// أزرار صورة VN العلوية؛ قاعدة Omar تسبق. القص بمقابض بيضاء،
// تقسيم عند المؤشر، حذف، نسخ، ترتيب بالضغط المطوّل، إضافة
// فيديو/صورة، صورة بمدة قابلة للضبط، وتصدير AVMutableComposition
// إلى MP4 ثم مشاركة/حفظ في الصور/إدراج في الصفحة/نافذة عائمة.
// مسارات VN تعمل فعلياً: موسيقى من مكتبة الموسيقى أو ملفات
// الجهاز أو صوت فيديو من المكتبة تُمزج بـAVMutableAudioMix مع
// تحكم بمستواها وبمستوى/كتم صوت الفيديو في المعاينة والتصدير،
// ترجمة بزمن بداية/نهاية تظهر
// تراكباً في المعاينة وتُحرق في التصدير بطبقات CoreAnimation
// موقوتة، ملصقات نص/صورة بموضع وحجم وزمن (سحب على المعاينة)
// تظهر وتُصدَّر، وموجة الصفراء قمم حقيقية من عينات صوت كل مقطع
// (AVAssetReader PCM) لا شكل مرسوم. لوحات تحرير المسارات تطفو
// فوق الشريط السفلي فقط، بلا أي زر علوي ولا تنبيه منبثق.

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
    /// إطارات موزعة على مدة المصدر لشريط المصغرات مثل CapCut؛
    /// تُملأ بعد الإضافة حتى لا تتأخر إضافة المقطع.
    var thumbnails: [UIImage] = []

    var isImage: Bool { sourceURL == nil }
    var duration: Double {
        let value = trimEnd - trimStart
        return value.isFinite ? max(value, 0) : 0
    }
}

/// مسارات VN الثلاثة القابلة للتحرير فعلياً.
enum VideoEditorTrackKind {
    case music
    case subtitle
    case sticker
}

/// مقطع موسيقى على الخط الزمني: ملف صوت (أو صوت فيديو من المكتبة)
/// يبدأ عند start ويمتد duration، ويُمزج في المعاينة والتصدير.
struct VideoEditorMusicItem: Identifiable {
    var id = UUID()
    var title: String
    var url: URL
    var sourceDuration: Double
    var start: Double
    var duration: Double
    /// 0...1
    var volume: Double = 0.8
    var end: Double { start + duration }
}

/// سطر ترجمة نصية بزمن بداية/نهاية؛ يظهر في المعاينة ويُحرق في التصدير.
struct VideoEditorSubtitleItem: Identifiable {
    var id = UUID()
    var text: String
    var start: Double
    var end: Double
    /// حجم الخط كنسبة من ارتفاع الإطار.
    var fontScale: Double = 0.045
}

/// ملصق نص أو صورة بموضع مركزي نسبي (0...1) وحجم نسبي من عرض
/// الإطار وزمن ظهور؛ يظهر في المعاينة ويُصدَّر.
struct VideoEditorStickerItem: Identifiable {
    var id = UUID()
    var text: String
    /// nil يعني ملصقاً نصياً.
    var image: UIImage?
    var start: Double
    var end: Double
    var centerX: Double = 0.5
    var centerY: Double = 0.4
    /// عرض الملصق كنسبة من عرض الإطار.
    var scale: Double = 0.35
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
    /// تراجع/إعادة لتعديلات الخط الزمني (مثل VN).
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    /// يزيد عند كل قفز صريح (أزرار النقل/نقر المسطرة/اختيار مقطع/
    /// تراجع) حتى تلغي الواجهة أي قصور جارٍ وتحرّك الخط للهدف.
    @Published private(set) var seekEpoch = 0
    /// مسارات VN الفعلية.
    @Published private(set) var musicItems: [VideoEditorMusicItem] = []
    @Published private(set) var subtitles: [VideoEditorSubtitleItem] = []
    @Published private(set) var stickers: [VideoEditorStickerItem] = []
    @Published var selectedMusicID: UUID?
    @Published var selectedSubtitleID: UUID?
    @Published var selectedStickerID: UUID?
    /// مستوى صوت مقاطع الفيديو 0...1 وكتمه، يطبقان في المعاينة والتصدير.
    @Published private(set) var videoVolume: Double = 1
    @Published private(set) var videoMuted = false
    /// قمم موجة صوت حقيقية لكل مقطع (240 قيمة 0...1 على مدة المصدر)،
    /// تُستخرج من عينات الصوت فعلياً في الخلفية.
    @Published private(set) var waveformPeaks: [UUID: [Float]] = [:]
    /// حجم إطار المعاينة الحالي لمواءمة تراكب الترجمة/الملصقات.
    @Published private(set) var previewRenderSize = CGSize(width: 1280, height: 720)

    let player = AVPlayer()

    private var timeObserver: Any?
    /// المستخدم يسحب الخط الزمني الآن (أو القصور ما يزال يحرّكه).
    private(set) var isScrubbing = false
    /// كان التشغيل يعمل قبل بدء سحب الخط الزمني فيُستأنف بعده.
    private var scrubWasPlaying = false
    /// بحث معاينة أثناء السحب جارٍ الآن؛ لا نراكم بحوثاً فوقه بل
    /// نحفظ أحدث هدف ونرسله عند اكتمال الجاري (coalescing) حتى
    /// تتبع المعاينة الإصبع دون اختناق أو قفزات قديمة.
    private var scrubSeekInFlight = false
    private var pendingScrubTarget: Double?
    /// لقطات التراجع/الإعادة: المقاطع والتحديد وموضع المؤشر.
    private struct HistoryEntry {
        var clips: [VideoEditorClip]
        var selectedID: UUID?
        var playhead: Double
        var musicItems: [VideoEditorMusicItem]
        var subtitles: [VideoEditorSubtitleItem]
        var stickers: [VideoEditorStickerItem]
        var videoVolume: Double
        var videoMuted: Bool
    }

    private func historySnapshot() -> HistoryEntry {
        HistoryEntry(clips: clips, selectedID: selectedID, playhead: playhead,
                     musicItems: musicItems, subtitles: subtitles,
                     stickers: stickers, videoVolume: videoVolume,
                     videoMuted: videoMuted)
    }
    private var undoStack: [HistoryEntry] = []
    private var redoStack: [HistoryEntry] = []
    private var rebuildTask: Task<Void, Never>?
    private var exportSession: AVAssetExportSession?
    /// يُضبط عند طلب إلغاء التصدير لتمييز الإلغاء عن الفشل.
    private var exportCancelRequested = false
    /// مقاطع الصور المؤقتة المولّدة، مفتاحها معرّف المقطع ومدته.
    private var imageVideoCache: [String: URL] = [:]
    /// مفاتيح صور تُولَّد الآن؛ كاتبان على نفس الملف المؤقت يُفسدانه.
    private var imageVideoInFlight: Set<String> = []
    /// جيل إعادة البناء: نتيجة بناء قديم لا تطغى على معاينة أحدث.
    private var rebuildGeneration = 0
    /// جيل التعديل: تصدير بدأ قبل تعديل لا يُقدَّم كناتج حالي.
    private var editGeneration = 0

    /// أقصر مدة مقطع بعد القص/التقسيم.
    static let minimumClipDuration: Double = 0.2
    /// أطول مدة لمقطع صورة.
    static let maximumImageDuration: Double = 30

    init() {
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.05, preferredTimescale: 600),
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

    // MARK: التراجع/الإعادة

    /// لقطة قبل أي تعديل على المقاطع. تُستدعى قبل التعديل نفسه؛
    /// سحب مقبض القص يستدعي beginTrimEdit مرة عند بدئه لأن تعديلاته
    /// الوسيطة لا تبني معاينة.
    private func pushHistory() {
        undoStack.append(historySnapshot())
        if undoStack.count > 60 {
            undoStack.removeFirst(undoStack.count - 60)
        }
        redoStack.removeAll()
        refreshHistoryFlags()
    }

    private func refreshHistoryFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    /// بداية سحب مقبض قص: لقطة واحدة لما قبل القص كله.
    func beginTrimEdit() {
        pushHistory()
    }

    func undo() {
        guard let entry = undoStack.popLast() else { return }
        redoStack.append(historySnapshot())
        applyHistory(entry, message: "تم التراجع.")
    }

    func redo() {
        guard let entry = redoStack.popLast() else { return }
        undoStack.append(historySnapshot())
        applyHistory(entry, message: "تمت الإعادة.")
    }

    private func applyHistory(_ entry: HistoryEntry, message: String) {
        if isScrubbing { cancelScrub() }
        clips = entry.clips
        musicItems = entry.musicItems
        subtitles = entry.subtitles
        stickers = entry.stickers
        videoVolume = entry.videoVolume
        videoMuted = entry.videoMuted
        if selectedMusicID.map({ id in !musicItems.contains { $0.id == id } }) == true {
            selectedMusicID = musicItems.first?.id
        }
        if selectedSubtitleID.map({ id in !subtitles.contains { $0.id == id } }) == true {
            selectedSubtitleID = subtitles.first?.id
        }
        if selectedStickerID.map({ id in !stickers.contains { $0.id == id } }) == true {
            selectedStickerID = stickers.first?.id
        }
        selectedID = entry.selectedID.flatMap { id in
            clips.contains { $0.id == id } ? id : clips.first?.id
        } ?? clips.first?.id
        playhead = entry.playhead.isFinite
            ? min(max(entry.playhead, 0), max(totalDuration, 0)) : 0
        seekEpoch += 1
        refreshHistoryFlags()
        invalidateExport()
        statusMessage = message
        scheduleRebuild()
    }

    // MARK: إضافة مقاطع

    func addVideo(url: URL, title: String) async {
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration).seconds
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            // حدّ أقصى معقول: مدة فاسدة ضخمة تُفجّر الخط الزمني والذاكرة.
            guard duration.isFinite, duration > 0.1, duration <= 86_400,
                  !videoTracks.isEmpty,
                  FileManager.default.fileExists(atPath: url.path) else {
                errorMessage = VideoEditorError.unreadableClip(title).localizedDescription
                return
            }
            let thumbnail = await Self.thumbnail(for: asset, at: min(1, duration / 2))
            pushHistory()
            let clip = VideoEditorClip(
                title: title, sourceURL: url, image: nil,
                sourceDuration: duration, trimStart: 0, trimEnd: duration,
                thumbnail: thumbnail)
            clips.append(clip)
            selectedID = clip.id
            invalidateExport()
            scheduleRebuild()
            loadThumbnails(forClipID: clip.id, url: url, duration: duration)
            loadWaveform(forClipID: clip.id, url: url, duration: duration)
        } catch {
            errorMessage = VideoEditorError.unreadableClip(title).localizedDescription
        }
    }

    /// يولّد إطارات الشريط الفيلمي في الخلفية ويحدّث المقطع عند جهوزها.
    private func loadThumbnails(forClipID id: UUID, url: URL, duration: Double) {
        guard duration.isFinite, duration > 0 else { return }
        Task { [weak self] in
            let asset = AVURLAsset(url: url)
            let count = 10
            var frames: [UIImage] = []
            for index in 0..<count {
                let at = duration * (Double(index) + 0.5) / Double(count)
                if let frame = await Self.thumbnail(for: asset, at: at) {
                    frames.append(frame)
                }
            }
            guard let self, !frames.isEmpty,
                  let clipIndex = self.clips.firstIndex(where: { $0.id == id })
            else { return }
            self.clips[clipIndex].thumbnails = frames
            if self.clips[clipIndex].thumbnail == nil {
                self.clips[clipIndex].thumbnail = frames.first
            }
        }
    }

    func addImage(_ image: UIImage) {
        pushHistory()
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
        guard seconds.isFinite else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        do {
            let result = try await generator.image(
                at: CMTime(seconds: min(max(seconds, 0), 86_400), preferredTimescale: 600))
            return UIImage(cgImage: result.image)
        } catch {
            return nil
        }
    }

    /// يرسم الصورة باتجاهها الصحيح ويصغّرها، حتى لا تخرج مدوّرة في
    /// التصدير ولا تثقل الذاكرة.
    private static func normalized(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              maxDimension.isFinite, maxDimension > 0 else { return image }
        let scale = min(1, maxDimension / max(size.width, size.height))
        guard scale.isFinite, scale > 0 else { return image }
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
        // سحب بمقدار غير منتهٍ لا يسمّم حدود القص أبداً.
        guard start.isFinite, end.isFinite,
              let index = clips.firstIndex(where: { $0.id == id }) else { return }
        var clip = clips[index]
        guard clip.sourceDuration.isFinite, clip.sourceDuration > 0 else { return }
        if clip.isImage {
            clip.trimStart = 0
            clip.trimEnd = min(max(end, 0.5), Self.maximumImageDuration)
        } else {
            let clampedStart = min(max(start, 0),
                                   max(clip.sourceDuration - Self.minimumClipDuration, 0))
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
        pushHistory()
        updateTrim(id: id, start: 0, end: seconds, rebuild: false)
        invalidateExport()
        scheduleRebuild()
    }

    /// تقسيم المقطع الواقع تحت مؤشر التشغيل إلى مقطعين.
    func splitAtPlayhead() {
        guard playhead.isFinite else {
            errorMessage = "ضع مؤشر التشغيل داخل مقطع (لا عند حافته) ثم اضغط تقسيم."
            return
        }
        var cursor: Double = 0
        for (index, clip) in clips.enumerated() {
            let offset = playhead - cursor
            if offset > Self.minimumClipDuration,
               offset < clip.duration - Self.minimumClipDuration {
                pushHistory()
                var left = clip
                left.trimEnd = clip.trimStart + offset
                var right = clip
                right.id = UUID()
                right.trimStart = clip.trimStart + offset
                clips[index] = left
                clips.insert(right, at: index + 1)
                if let peaks = waveformPeaks[clip.id] {
                    waveformPeaks[right.id] = peaks
                }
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
        pushHistory()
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
        pushHistory()
        var copy = clips[index]
        copy.id = UUID()
        clips.insert(copy, at: index + 1)
        if let peaks = waveformPeaks[clips[index].id] {
            waveformPeaks[copy.id] = peaks
        }
        selectedID = copy.id
        invalidateExport()
        scheduleRebuild()
    }

    /// إعادة ترتيب المقطع المحدد خطوة للأمام/الخلف في الخط الزمني.
    func moveSelected(by delta: Int) {
        guard let index = clips.firstIndex(where: { $0.id == selectedID }) else { return }
        let target = index + delta
        guard clips.indices.contains(target) else { return }
        pushHistory()
        clips.swapAt(index, target)
        invalidateExport()
        scheduleRebuild()
    }

    /// نقل مقطع إلى موضع نهائي جديد (سحب الترتيب على الخط الزمني).
    func moveClip(id: UUID, toIndex target: Int) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        let clamped = min(max(target, 0), clips.count - 1)
        guard clamped != index else { return }
        pushHistory()
        let clip = clips.remove(at: index)
        clips.insert(clip, at: clamped)
        selectedID = id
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
        pushHistory()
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


    // MARK: مسارات VN (موسيقى/ترجمة/ملصقات)

    static func clampedFinite(_ value: Double, _ low: Double,
                              _ high: Double, fallback: Double) -> Double {
        guard value.isFinite, low.isFinite, high.isFinite, high >= low else {
            return fallback
        }
        return min(max(value, low), high)
    }

    /// لقطة تراجع واحدة قبل تحرير مسار (بداية سحب منزلق/نص).
    func beginTrackEdit() {
        pushHistory()
    }

    var selectedMusic: VideoEditorMusicItem? {
        musicItems.first { $0.id == selectedMusicID }
    }
    var selectedSubtitle: VideoEditorSubtitleItem? {
        subtitles.first { $0.id == selectedSubtitleID }
    }
    var selectedSticker: VideoEditorStickerItem? {
        stickers.first { $0.id == selectedStickerID }
    }

    /// إضافة موسيقى من ملف صوت أو من صوت فيديو في مكتبة الصور.
    /// تبدأ عند مؤشر التشغيل وتمتد حتى نهاية الخط أو نهاية الملف.
    func addMusic(url: URL, title: String) async {
        guard totalDuration > 0.1 else {
            errorMessage = "أضف مقطع فيديو أولاً ثم أضف الموسيقى."
            return
        }
        guard musicItems.count < 8 else {
            errorMessage = "الحد الأقصى 8 مقاطع موسيقى."
            return
        }
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration).seconds
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard duration.isFinite, duration > 0.1, duration <= 86_400,
                  !audioTracks.isEmpty,
                  FileManager.default.fileExists(atPath: url.path) else {
                errorMessage = "تعذّرت قراءة الصوت من «\(title)»."
                return
            }
            pushHistory()
            let start = Self.clampedFinite(playhead, 0,
                                           max(totalDuration - 0.5, 0), fallback: 0)
            let item = VideoEditorMusicItem(
                title: title, url: url, sourceDuration: duration,
                start: start,
                duration: min(duration, max(totalDuration - start, 0.5)))
            musicItems.append(item)
            selectedMusicID = item.id
            invalidateExport()
            scheduleRebuild()
            statusMessage = "أُضيفت الموسيقى «\(title)» عند المؤشر."
        } catch {
            errorMessage = "تعذّرت قراءة الصوت من «\(title)»."
        }
    }

    func updateMusic(id: UUID, start: Double, duration: Double,
                     volume: Double, rebuild: Bool) {
        guard let index = musicItems.firstIndex(where: { $0.id == id }) else { return }
        var item = musicItems[index]
        let total = max(totalDuration, 0.5)
        item.start = Self.clampedFinite(start, 0, max(total - 0.1, 0),
                                        fallback: item.start)
        item.duration = Self.clampedFinite(
            duration, 0.2, max(min(item.sourceDuration, total), 0.2),
            fallback: item.duration)
        item.volume = Self.clampedFinite(volume, 0, 1, fallback: item.volume)
        musicItems[index] = item
        if rebuild {
            invalidateExport()
            scheduleRebuild()
        }
    }

    func deleteMusic(id: UUID) {
        guard musicItems.contains(where: { $0.id == id }) else { return }
        pushHistory()
        musicItems.removeAll { $0.id == id }
        if selectedMusicID == id { selectedMusicID = musicItems.first?.id }
        invalidateExport()
        scheduleRebuild()
    }

    func setVideoVolume(_ value: Double, rebuild: Bool) {
        videoVolume = Self.clampedFinite(value, 0, 1, fallback: videoVolume)
        if rebuild {
            invalidateExport()
            scheduleRebuild()
        }
    }

    func setVideoMuted(_ muted: Bool) {
        pushHistory()
        videoMuted = muted
        invalidateExport()
        scheduleRebuild()
    }

    /// مجال زمني صالح داخل الخط: نهاية بعد البداية بـ0.2 على الأقل.
    private func validRange(start: Double, end: Double)
        -> (start: Double, end: Double) {
        let total = max(totalDuration, 0.5)
        var safeStart = Self.clampedFinite(start, 0, max(total - 0.2, 0),
                                           fallback: 0)
        var safeEnd = Self.clampedFinite(end, 0.2, total, fallback: total)
        if safeEnd < safeStart + 0.2 {
            safeEnd = min(safeStart + 0.2, total)
            if safeEnd < safeStart + 0.2 {
                safeStart = max(safeEnd - 0.2, 0)
            }
        }
        return (safeStart, safeEnd)
    }

    func addSubtitle() {
        guard totalDuration > 0.1 else {
            errorMessage = "أضف مقطع فيديو أولاً ثم أضف الترجمة."
            return
        }
        guard subtitles.count < 100 else {
            errorMessage = "الحد الأقصى 100 سطر ترجمة."
            return
        }
        pushHistory()
        let range = validRange(start: playhead, end: playhead + 2)
        let item = VideoEditorSubtitleItem(text: "ترجمة جديدة",
                                           start: range.start, end: range.end)
        subtitles.append(item)
        subtitles.sort { $0.start < $1.start }
        selectedSubtitleID = item.id
        invalidateExport()
        statusMessage = "أُضيف سطر ترجمة عند المؤشر؛ عدّل نصه وزمنه بالأسفل."
    }

    func updateSubtitle(id: UUID, text: String, start: Double,
                        end: Double, fontScale: Double) {
        guard let index = subtitles.firstIndex(where: { $0.id == id }) else { return }
        var item = subtitles[index]
        item.text = String(text.prefix(500))
        let range = validRange(start: start, end: end)
        item.start = range.start
        item.end = range.end
        item.fontScale = Self.clampedFinite(fontScale, 0.02, 0.12,
                                            fallback: item.fontScale)
        subtitles[index] = item
        subtitles.sort { $0.start < $1.start }
        invalidateExport()
    }

    func deleteSubtitle(id: UUID) {
        guard subtitles.contains(where: { $0.id == id }) else { return }
        pushHistory()
        subtitles.removeAll { $0.id == id }
        if selectedSubtitleID == id { selectedSubtitleID = subtitles.first?.id }
        invalidateExport()
    }

    func addTextSticker() {
        addSticker(text: "ملصق", image: nil)
    }

    func addImageSticker(_ image: UIImage) {
        addSticker(text: "", image: Self.normalized(image, maxDimension: 1024))
    }

    private func addSticker(text: String, image: UIImage?) {
        guard totalDuration > 0.1 else {
            errorMessage = "أضف مقطع فيديو أولاً ثم أضف الملصق."
            return
        }
        guard stickers.count < 50 else {
            errorMessage = "الحد الأقصى 50 ملصقاً."
            return
        }
        pushHistory()
        let range = validRange(start: playhead, end: playhead + 3)
        let item = VideoEditorStickerItem(text: text, image: image,
                                          start: range.start, end: range.end)
        stickers.append(item)
        selectedStickerID = item.id
        invalidateExport()
        statusMessage = "أُضيف الملصق؛ اسحبه على المعاينة أو عدّله بالأسفل."
    }

    func updateSticker(id: UUID, text: String, start: Double, end: Double,
                       centerX: Double, centerY: Double, scale: Double) {
        guard let index = stickers.firstIndex(where: { $0.id == id }) else { return }
        var item = stickers[index]
        item.text = String(text.prefix(100))
        let range = validRange(start: start, end: end)
        item.start = range.start
        item.end = range.end
        item.centerX = Self.clampedFinite(centerX, 0.02, 0.98,
                                          fallback: item.centerX)
        item.centerY = Self.clampedFinite(centerY, 0.02, 0.98,
                                          fallback: item.centerY)
        item.scale = Self.clampedFinite(scale, 0.05, 0.9, fallback: item.scale)
        stickers[index] = item
        invalidateExport()
    }

    func deleteSticker(id: UUID) {
        guard stickers.contains(where: { $0.id == id }) else { return }
        pushHistory()
        stickers.removeAll { $0.id == id }
        if selectedStickerID == id { selectedStickerID = stickers.first?.id }
        invalidateExport()
    }

    // MARK: موجة صوت حقيقية من العينات

    private func loadWaveform(forClipID id: UUID, url: URL, duration: Double) {
        guard duration.isFinite, duration > 0, duration <= 7_200,
              waveformPeaks[id] == nil else { return }
        Task { [weak self] in
            let peaks = await Self.extractWaveformPeaks(url: url,
                                                        duration: duration)
            guard let self, let peaks, !peaks.isEmpty,
                  self.clips.contains(where: { $0.id == id }) else { return }
            self.waveformPeaks[id] = peaks
        }
    }

    /// يقرأ مسار الصوت بـAVAssetReader بصيغة PCM 16-bit ويحسب أعلى
    /// قيمة مطلقة في كل من 240 خانة زمنية على مدة المصدر. لا شكل
    /// مزيّف: الصمت يعطي أصفاراً، وغياب الصوت يعيد nil.
    private nonisolated static func extractWaveformPeaks(url: URL,
                                                         duration: Double) async -> [Float]? {
        guard duration.isFinite, duration > 0, duration <= 7_200 else { return nil }
        let asset = AVURLAsset(url: url)
        do {
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let track = tracks.first else { return nil }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            guard reader.startReading() else { return nil }
            let bucketCount = 240
            var peaks = [Float](repeating: 0, count: bucketCount)
            var channels = 0
            var framesPerBucket: Int64 = 1
            var frameIndex: Int64 = 0
            var sawSamples = false
            while let buffer = output.copyNextSampleBuffer() {
                if Task.isCancelled {
                    reader.cancelReading()
                    return nil
                }
                let sampleCount = CMSampleBufferGetNumSamples(buffer)
                guard sampleCount > 0,
                      let block = CMSampleBufferGetDataBuffer(buffer) else {
                    continue
                }
                if channels == 0 {
                    guard let description = CMSampleBufferGetFormatDescription(buffer),
                          let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)
                    else { continue }
                    channels = min(max(Int(asbd.pointee.mChannelsPerFrame), 1), 8)
                    let rate = asbd.pointee.mSampleRate
                    guard rate.isFinite, rate > 0, rate <= 384_000 else {
                        reader.cancelReading()
                        return nil
                    }
                    let totalFrames = duration * rate
                    framesPerBucket = max(Int64(totalFrames / Double(bucketCount)), 1)
                }
                let byteCount = CMBlockBufferGetDataLength(block)
                let bytesPerFrame = 2 * channels
                guard byteCount >= bytesPerFrame, byteCount <= 64 * 1024 * 1024
                else { continue }
                var bytes = [UInt8](repeating: 0, count: byteCount)
                let status = bytes.withUnsafeMutableBytes { raw -> OSStatus in
                    guard let base = raw.baseAddress else { return -1 }
                    return CMBlockBufferCopyDataBytes(
                        block, atOffset: 0, dataLength: byteCount,
                        destination: base)
                }
                guard status == noErr else { continue }
                sawSamples = true
                let framesInBuffer = min(sampleCount, byteCount / bytesPerFrame)
                // خطوة أخذ عينات محدودة: ملف طويل لا يجمّد الخلفية،
                // والقمم تبقى من عينات حقيقية موزعة على كل خانة.
                let step = max(Int(framesPerBucket / 2048), 1)
                var frame = 0
                while frame < framesInBuffer {
                    let bucket = Int(min(frameIndex + Int64(frame),
                                         framesPerBucket * Int64(bucketCount - 1))
                                     / framesPerBucket)
                    var peak: Float = 0
                    for channel in 0..<channels {
                        let offset = (frame * channels + channel) * 2
                        guard offset + 1 < byteCount else { break }
                        let raw = UInt16(bytes[offset])
                            | (UInt16(bytes[offset + 1]) << 8)
                        let value = abs(Float(Int16(bitPattern: raw))) / 32_768
                        if value > peak { peak = value }
                    }
                    if bucket >= 0, bucket < bucketCount, peak > peaks[bucket] {
                        peaks[bucket] = min(peak, 1)
                    }
                    frame += step
                }
                frameIndex += Int64(sampleCount)
            }
            if reader.status == .failed || !sawSamples { return nil }
            return peaks
        } catch {
            return nil
        }
    }

    private func invalidateExport() {
        // أي تعديل يجعل الناتج السابق قديماً؛ لا يُدرج/يُشارك بالخطأ.
        editGeneration += 1
        exportedURL = nil
        statusMessage = nil
        errorMessage = nil
    }

    // MARK: تشغيل المعاينة

    func togglePlay() {
        guard !clips.isEmpty else { return }
        if isScrubbing {
            // ضغط تشغيل أثناء سحب/قصور الخط: أنهِ السحب ببحث دقيق
            // ثم شغّل من الموضع الذي وصل إليه الخط.
            scrubWasPlaying = true
            endScrub()
            return
        }
        if isPlaying {
            syncPlayheadFromPlayer()
            player.pause()
            isPlaying = false
            return
        }
        guard totalDuration.isFinite, totalDuration > 0 else { return }
        if !playhead.isFinite || playhead >= totalDuration - 0.05 {
            seek(to: 0)
        }
        // تشغيل المعاينة بيد المستخدم يوقف صوت النافذة العائمة/المضمّن
        // حتى لا يتداخل صوتان؛ لا إيقاف تلقائي في أي وقت آخر.
        BoardVideoPlaybackCenter.shared.pause()
        player.play()
        isPlaying = true
    }

    func pausePreview() {
        syncPlayheadFromPlayer()
        player.pause()
        isPlaying = false
    }

    /// تثبيت موضع المؤشر على زمن المشغّل الفعلي عند الإيقاف، حتى لا
    /// يقفز الخط بمقدار فترة مراقب الوقت عند توقف الحركة.
    private func syncPlayheadFromPlayer() {
        let seconds = player.currentTime().seconds
        guard seconds.isFinite else { return }
        playhead = min(max(seconds, 0), max(totalDuration, 0))
    }

    /// قفز صريح لثانية محددة (بداية/نهاية/نقر مسطرة/اختيار مقطع):
    /// يلغي أي سحب جارٍ ويحرّك الخط للهدف بحركة ناعمة في الواجهة.
    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        if isScrubbing { cancelScrub() }
        seekEpoch += 1
        let total = totalDuration.isFinite ? max(totalDuration, 0) : 0
        let target = min(max(seconds, 0), total)
        playhead = target
        player.currentItem?.cancelPendingSeeks()
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: CMTime(seconds: 0.03, preferredTimescale: 600),
                    toleranceAfter: CMTime(seconds: 0.03, preferredTimescale: 600),
                    completionHandler: { _ in })
    }

    /// بدء سحب الخط الزمني تحت مؤشر ثابت في المنتصف: التشغيل يتوقف
    /// أثناء السحب ويُستأنف بعده إن كان يعمل.
    func beginScrub() {
        guard !isScrubbing else { return }
        isScrubbing = true
        scrubWasPlaying = isPlaying
        if isPlaying {
            syncPlayheadFromPlayer()
            player.pause()
            isPlaying = false
        }
    }

    /// أثناء السحب/القصور: المعاينة تعرض الإطار عند المؤشر لحظياً
    /// ببحث متسامح ومدمج (لا إعادة بناء تركيب ولا تراكم بحوث).
    func scrub(to seconds: Double) {
        guard seconds.isFinite else { return }
        if !isScrubbing { beginScrub() }
        playhead = min(max(seconds, 0), totalDuration.isFinite ? max(totalDuration, 0) : 0)
        requestScrubSeek(to: playhead)
    }

    private func requestScrubSeek(to target: Double) {
        if scrubSeekInFlight {
            pendingScrubTarget = target
            return
        }
        scrubSeekInFlight = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: CMTime(seconds: 0.12, preferredTimescale: 600),
                    toleranceAfter: CMTime(seconds: 0.12, preferredTimescale: 600)) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.scrubSeekInFlight = false
                if self.isScrubbing, let pending = self.pendingScrubTarget {
                    self.pendingScrubTarget = nil
                    if abs(pending - target) > 0.001 {
                        self.requestScrubSeek(to: pending)
                    }
                } else {
                    self.pendingScrubTarget = nil
                }
            }
        }
    }

    /// إفلات الخط وتوقف قصوره: بحث دقيق للإطار عند المؤشر، ثم
    /// استئناف التشغيل إن كان يعمل قبل السحب.
    func endScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        pendingScrubTarget = nil
        let resume = scrubWasPlaying
        scrubWasPlaying = false
        let target = playhead
        player.currentItem?.cancelPendingSeeks()
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, resume, !self.isScrubbing,
                      self.playhead < self.totalDuration - 0.05 else { return }
                BoardVideoPlaybackCenter.shared.pause()
                self.player.play()
                self.isPlaying = true
            }
        }
    }

    /// إلغاء سحب دون استئناف (قفز صريح/تراجع أثناء القصور).
    func cancelScrub() {
        isScrubbing = false
        pendingScrubTarget = nil
        scrubWasPlaying = false
    }

    /// تراجع/تقدم زمني من أزرار النقل قرب الخط الزمني.
    func skip(by seconds: Double) {
        guard seconds.isFinite, playhead.isFinite else { return }
        seek(to: playhead + seconds)
    }

    // MARK: بناء التركيب (معاينة وتصدير بنفس الطريقة)

    private struct BuiltComposition {
        let composition: AVMutableComposition
        let videoComposition: AVMutableVideoComposition
        let audioMix: AVMutableAudioMix?
        let renderSize: CGSize
    }

    private func scheduleRebuild() {
        rebuildGeneration += 1
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            await self?.rebuildPreview()
        }
    }

    private func rebuildPreview() async {
        let generation = rebuildGeneration
        guard !clips.isEmpty else {
            player.replaceCurrentItem(with: nil)
            playhead = 0
            isPlaying = false
            return
        }
        isRebuilding = true
        defer { isRebuilding = false }
        do {
            // المعاينة بلا حرق تراكب: الترجمة/الملصقات تظهر كتراكب
            // SwiftUI فوق المعاينة، والحرق الفعلي في التصدير فقط.
            let built = try await buildComposition(includeOverlays: false)
            // تعديل أحدث أثناء البناء: لا نركّب معاينة قديمة فوقه.
            guard generation == rebuildGeneration, !Task.isCancelled else { return }
            let item = AVPlayerItem(asset: built.composition)
            item.videoComposition = built.videoComposition
            item.audioMix = built.audioMix
            previewRenderSize = built.renderSize
            let wasPlaying = isPlaying
            let target = playhead.isFinite
                ? min(max(playhead, 0), max(totalDuration, 0)) : 0
            player.replaceCurrentItem(with: item)
            playhead = target
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero,
                        completionHandler: { _ in })
            if wasPlaying {
                player.play()
            }
        } catch {
            guard generation == rebuildGeneration else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// يدمج المقاطع بترتيب الخط الزمني: فيديو وصوت كل مقطع بمجاله
    /// المقصوص، والصورة عبر مقطع مؤقت مولّد بـAVAssetWriter، مع
    /// تحجيم كل مقطع ليناسب حجم الإخراج (aspect fit على خلفية سوداء).
    private func buildComposition(includeOverlays: Bool) async throws -> BuiltComposition {
        guard !clips.isEmpty else { throw VideoEditorError.empty }
        // لقطات ثابتة للمسارات: تعديل أثناء الانتظار لا يخلط حالات.
        let musicSnapshot = Array(musicItems.prefix(8))
        let subtitleSnapshot = subtitles
        let stickerSnapshot = stickers
        let clipVolume = videoMuted ? 0
            : Self.clampedFinite(videoVolume, 0, 1, fallback: 1)

        struct Source {
            let clip: VideoEditorClip
            let asset: AVURLAsset
            let videoTrack: AVAssetTrack
            let audioTrack: AVAssetTrack?
            let naturalSize: CGSize
            let preferredTransform: CGAffineTransform
        }

        // لقطة ثابتة: تعديل أثناء الانتظار لا يخلط مقاطع قديمة وجديدة.
        let snapshot = clips
        var sources: [Source] = []
        for clip in snapshot {
            guard clip.trimStart.isFinite, clip.trimEnd.isFinite,
                  clip.trimEnd > clip.trimStart, clip.duration > 0.01 else {
                throw VideoEditorError.unreadableClip(clip.title)
            }
            if let sourceURL = clip.sourceURL,
               !FileManager.default.fileExists(atPath: sourceURL.path) {
                throw VideoEditorError.unreadableClip(clip.title)
            }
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
            guard naturalSize.width.isFinite, naturalSize.height.isFinite,
                  naturalSize.width > 0, naturalSize.height > 0 else {
                throw VideoEditorError.unreadableClip(clip.title)
            }
            let loadedTransform = try await videoTrack.load(.preferredTransform)
            // تحويل غير منتهٍ في تركيب الفيديو قد يُسقط المعاينة/التصدير.
            let transform = [loadedTransform.a, loadedTransform.b, loadedTransform.c,
                             loadedTransform.d, loadedTransform.tx, loadedTransform.ty]
                .allSatisfy(\.isFinite) ? loadedTransform : .identity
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
            || !musicSnapshot.isEmpty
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
            let trackStart = trackRange.start.seconds
            let trackDuration = trackRange.duration.seconds
            guard trackStart.isFinite, trackDuration.isFinite, trackDuration > 0 else {
                throw VideoEditorError.unreadableClip(source.clip.title)
            }
            let startSeconds = max(source.clip.trimStart, trackStart, 0)
            let endSeconds = min(source.clip.trimEnd, trackStart + trackDuration)
            guard endSeconds > startSeconds + 0.01 else {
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
                    let audioTrackStart = audioRange.start.seconds
                    let audioTrackDuration = audioRange.duration.seconds
                    let audioStart = max(startSeconds, audioTrackStart)
                    let audioEnd = min(endSeconds, audioTrackStart + audioTrackDuration)
                    if audioTrackStart.isFinite, audioTrackDuration.isFinite,
                       audioTrackDuration > 0, audioEnd > audioStart + 0.01 {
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
            guard cursor.seconds.isFinite, cursor.seconds > 0 else {
                throw VideoEditorError.exportFailed("مدة التركيب غير صالحة.")
            }
        }
        guard cursor.seconds.isFinite, cursor.seconds > 0.01 else {
            throw VideoEditorError.exportFailed("مدة التركيب غير صالحة.")
        }
        let totalSeconds = cursor.seconds

        // مسارات الموسيقى: مسار مستقل لكل مقطع موسيقى حتى تتداخل
        // بحرية، ومستوى كل مسار في AudioMix واحد مع صوت الفيديو.
        var mixParameters: [AVMutableAudioMixInputParameters] = []
        if let compositionAudio {
            let parameters = AVMutableAudioMixInputParameters(track: compositionAudio)
            parameters.setVolume(Float(clipVolume), at: .zero)
            mixParameters.append(parameters)
        }
        for item in musicSnapshot {
            guard item.start.isFinite, item.duration.isFinite,
                  item.volume.isFinite else {
                throw VideoEditorError.unreadableClip(item.title)
            }
            let start = Self.clampedFinite(item.start, 0, totalSeconds,
                                           fallback: 0)
            // مقطع موسيقى صار كله بعد نهاية الخط (قُصّت المقاطع): يُتخطى.
            guard start < totalSeconds - 0.05 else { continue }
            guard FileManager.default.fileExists(atPath: item.url.path) else {
                throw VideoEditorError.unreadableClip(item.title)
            }
            let musicAsset = AVURLAsset(url: item.url)
            let musicTracks = try await musicAsset.loadTracks(withMediaType: .audio)
            guard let musicTrack = musicTracks.first else {
                throw VideoEditorError.unreadableClip(item.title)
            }
            let musicRange = try await musicTrack.load(.timeRange)
            let musicTrackStart = musicRange.start.seconds
            let musicTrackDuration = musicRange.duration.seconds
            guard musicTrackStart.isFinite, musicTrackDuration.isFinite,
                  musicTrackDuration > 0.05 else {
                throw VideoEditorError.unreadableClip(item.title)
            }
            let sourceStart = max(musicTrackStart, 0)
            let insertDuration = min(
                item.duration,
                musicTrackStart + musicTrackDuration - sourceStart,
                totalSeconds - start)
            guard insertDuration > 0.05 else { continue }
            guard let musicCompositionTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw VideoEditorError.exportFailed("تعذّر إنشاء مسار الموسيقى.")
            }
            try musicCompositionTrack.insertTimeRange(
                CMTimeRange(
                    start: CMTime(seconds: sourceStart,
                                  preferredTimescale: 600),
                    duration: CMTime(seconds: insertDuration,
                                     preferredTimescale: 600)),
                of: musicTrack,
                at: CMTime(seconds: start, preferredTimescale: 600))
            let parameters = AVMutableAudioMixInputParameters(
                track: musicCompositionTrack)
            parameters.setVolume(
                Float(Self.clampedFinite(item.volume, 0, 1, fallback: 0.8)),
                at: .zero)
            mixParameters.append(parameters)
        }
        let audioMix: AVMutableAudioMix?
        if mixParameters.isEmpty {
            audioMix = nil
        } else {
            let mix = AVMutableAudioMix()
            mix.inputParameters = mixParameters
            audioMix = mix
        }

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: cursor)
        instruction.layerInstructions = [layerInstruction]

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.instructions = [instruction]
        if includeOverlays {
            // حرق الترجمة والملصقات في إطارات التصدير بطبقات
            // CoreAnimation موقوتة بزمن كل عنصر.
            videoComposition.animationTool = Self.overlayAnimationTool(
                renderSize: renderSize, totalDuration: totalSeconds,
                subtitles: subtitleSnapshot, stickers: stickerSnapshot)
        }
        return BuiltComposition(composition: composition,
                                videoComposition: videoComposition,
                                audioMix: audioMix,
                                renderSize: renderSize)
    }


    // MARK: حرق الترجمة والملصقات (تصدير)

    /// طبقات CoreAnimation فوق إطار الفيديو: ترجمة أسفل الإطار
    /// وملصقات بمواضعها النسبية، وكل طبقة تظهر فقط داخل زمنها
    /// بحركة شفافية موقوتة على كامل مدة التركيب.
    private static func overlayAnimationTool(
        renderSize: CGSize, totalDuration: Double,
        subtitles: [VideoEditorSubtitleItem],
        stickers: [VideoEditorStickerItem]
    ) -> AVVideoCompositionCoreAnimationTool? {
        guard renderSize.width.isFinite, renderSize.height.isFinite,
              renderSize.width > 0, renderSize.height > 0,
              totalDuration.isFinite, totalDuration > 0.05 else { return nil }
        let bounds = CGRect(origin: .zero, size: renderSize)
        let parentLayer = CALayer()
        parentLayer.frame = bounds
        // إحداثيات من الأعلى-يساراً ونص غير مقلوب.
        parentLayer.isGeometryFlipped = true
        let videoLayer = CALayer()
        videoLayer.frame = bounds
        parentLayer.addSublayer(videoLayer)
        var added = false
        for sticker in stickers.prefix(50) {
            if let layer = stickerLayer(sticker, renderSize: renderSize,
                                        totalDuration: totalDuration) {
                parentLayer.addSublayer(layer)
                added = true
            }
        }
        for subtitle in subtitles.prefix(100) {
            if let layer = subtitleLayer(subtitle, renderSize: renderSize,
                                         totalDuration: totalDuration) {
                parentLayer.addSublayer(layer)
                added = true
            }
        }
        guard added else { return nil }
        return AVVideoCompositionCoreAnimationTool(
            postProcessingAsVideoLayer: videoLayer, in: parentLayer)
    }

    /// شفافية 0 خارج [start,end] و1 داخله، بحواف قصيرة جداً.
    private static func addVisibilityAnimation(to layer: CALayer,
                                               start: Double, end: Double,
                                               total: Double) {
        let safeStart = clampedFinite(start, 0, total, fallback: 0)
        let safeEnd = clampedFinite(end, safeStart, total, fallback: total)
        layer.opacity = 0
        guard safeEnd > safeStart else { return }
        let edge = min(0.02, total * 0.01)
        var fractions: [Double] = [
            0,
            safeStart / total,
            min((safeStart + edge) / total, 1),
            max((safeEnd - edge) / total, 0),
            safeEnd / total,
            1
        ]
        for index in fractions.indices {
            fractions[index] = clampedFinite(fractions[index], 0, 1, fallback: 0)
            if index > 0, fractions[index] < fractions[index - 1] {
                fractions[index] = fractions[index - 1]
            }
        }
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [0, 0, 1, 1, 0, 0].map { NSNumber(value: $0) }
        animation.keyTimes = fractions.map { NSNumber(value: $0) }
        animation.duration = total
        animation.beginTime = AVCoreAnimationBeginTimeAtZero
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        animation.calculationMode = .linear
        layer.add(animation, forKey: "vnVisibility")
    }

    private static func subtitleLayer(_ item: VideoEditorSubtitleItem,
                                      renderSize: CGSize,
                                      totalDuration: Double) -> CALayer? {
        let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, item.start < totalDuration,
              item.end > 0 else { return nil }
        let width = renderSize.width
        let height = renderSize.height
        let fontScale = clampedFinite(item.fontScale, 0.02, 0.12, fallback: 0.045)
        let fontSize = max(height * CGFloat(fontScale), 8)
        let layerHeight = fontSize * 2.7
        let layer = CATextLayer()
        layer.frame = CGRect(x: width * 0.05,
                             y: max(height - layerHeight - height * 0.055, 0),
                             width: width * 0.9, height: layerHeight)
        layer.string = text
        layer.font = UIFont.boldSystemFont(ofSize: fontSize)
        layer.fontSize = fontSize
        layer.foregroundColor = UIColor.white.cgColor
        layer.backgroundColor = UIColor.black.withAlphaComponent(0.45).cgColor
        layer.cornerRadius = fontSize * 0.35
        layer.alignmentMode = .center
        layer.truncationMode = .end
        layer.isWrapped = true
        layer.contentsScale = 2
        addVisibilityAnimation(to: layer, start: item.start, end: item.end,
                               total: totalDuration)
        return layer
    }

    private static func stickerLayer(_ item: VideoEditorStickerItem,
                                     renderSize: CGSize,
                                     totalDuration: Double) -> CALayer? {
        guard item.start < totalDuration, item.end > 0 else { return nil }
        let width = renderSize.width
        let height = renderSize.height
        let scale = CGFloat(clampedFinite(item.scale, 0.05, 0.9, fallback: 0.35))
        let centerX = width * CGFloat(clampedFinite(item.centerX, 0.02, 0.98,
                                                    fallback: 0.5))
        let centerY = height * CGFloat(clampedFinite(item.centerY, 0.02, 0.98,
                                                     fallback: 0.4))
        let layer: CALayer
        let layerSize: CGSize
        if let image = item.image, let cgImage = image.cgImage,
           image.size.width.isFinite, image.size.height.isFinite,
           image.size.width > 0, image.size.height > 0 {
            var layerWidth = width * scale
            var layerHeight = layerWidth * image.size.height / image.size.width
            if layerHeight > height * 0.9 {
                layerHeight = height * 0.9
                layerWidth = layerHeight * image.size.width / image.size.height
            }
            layerSize = CGSize(width: max(layerWidth, 2),
                               height: max(layerHeight, 2))
            let imageLayer = CALayer()
            imageLayer.contents = cgImage
            imageLayer.contentsGravity = .resizeAspect
            imageLayer.contentsScale = 2
            layer = imageLayer
        } else {
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let layerWidth = max(width * scale, 20)
            let characterCount = max(text.count, 1)
            let fontSize = min(layerWidth * 0.85,
                               layerWidth * 1.7 / CGFloat(characterCount))
            layerSize = CGSize(width: layerWidth,
                               height: max(fontSize * 1.5, 12))
            let textLayer = CATextLayer()
            textLayer.string = text
            textLayer.font = UIFont.boldSystemFont(ofSize: max(fontSize, 8))
            textLayer.fontSize = max(fontSize, 8)
            textLayer.foregroundColor = UIColor.white.cgColor
            textLayer.alignmentMode = .center
            textLayer.truncationMode = .end
            textLayer.isWrapped = true
            textLayer.contentsScale = 2
            textLayer.shadowColor = UIColor.black.cgColor
            textLayer.shadowOpacity = 0.7
            textLayer.shadowRadius = max(fontSize * 0.06, 1)
            textLayer.shadowOffset = .zero
            layer = textLayer
        }
        layer.frame = CGRect(
            x: min(max(centerX - layerSize.width / 2, 0),
                   max(width - layerSize.width, 0)),
            y: min(max(centerY - layerSize.height / 2, 0),
                   max(height - layerSize.height, 0)),
            width: layerSize.width, height: layerSize.height)
        addVisibilityAnimation(to: layer, start: item.start, end: item.end,
                               total: totalDuration)
        return layer
    }

    /// حجم الإخراج من أول مقطع فيديو حقيقي (بعد التدوير)، بحد 1920
    /// وأبعاد زوجية كما يتطلب H.264؛ الصور وحدها تعطي 1280×720.
    private static func renderSize(
        for sources: [(size: CGSize, transform: CGAffineTransform, isImage: Bool)]
    ) -> CGSize {
        var size = CGSize(width: 1280, height: 720)
        if let first = sources.first(where: { !$0.isImage }),
           first.size.width.isFinite, first.size.height.isFinite,
           first.size.width > 0, first.size.height > 0 {
            let rect = CGRect(origin: .zero, size: first.size).applying(first.transform)
            if rect.width.isFinite, rect.height.isFinite,
               rect.width > 0, rect.height > 0 {
                size = CGSize(width: abs(rect.width), height: abs(rect.height))
            }
        }
        let longest = max(size.width, size.height)
        if longest.isFinite, longest > 1920 {
            let scale = 1920 / longest
            size = CGSize(width: size.width * scale, height: size.height * scale)
        }
        func even(_ value: CGFloat) -> CGFloat {
            // أبعاد زوجية منتهية ومحصورة كما يتطلب H.264.
            guard value.isFinite else { return 2 }
            return min(max((value / 2).rounded() * 2, 2), 1920)
        }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    /// تحويل يضع إطار المصدر (بعد preferredTransform) كاملاً داخل حجم
    /// الإخراج موسّطاً دون قصّ أو تمديد.
    private static func fitTransform(naturalSize: CGSize,
                                     preferredTransform: CGAffineTransform,
                                     into renderSize: CGSize) -> CGAffineTransform {
        guard naturalSize.width.isFinite, naturalSize.height.isFinite,
              renderSize.width.isFinite, renderSize.height.isFinite,
              renderSize.width > 0, renderSize.height > 0 else { return .identity }
        let rect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        guard rect.width.isFinite, rect.height.isFinite,
              rect.minX.isFinite, rect.minY.isFinite,
              rect.width > 0, rect.height > 0 else { return .identity }
        let scale = min(renderSize.width / abs(rect.width),
                        renderSize.height / abs(rect.height))
        guard scale.isFinite, scale > 0 else { return .identity }
        let tx = (renderSize.width - abs(rect.width) * scale) / 2 - rect.minX * scale
        let ty = (renderSize.height - abs(rect.height) * scale) / 2 - rect.minY * scale
        return preferredTransform
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: tx, y: ty))
    }

    // MARK: مقطع صورة مؤقت

    private func imageVideoURL(for clip: VideoEditorClip) async throws -> URL {
        guard let image = clip.image, clip.duration.isFinite, clip.duration > 0 else {
            throw VideoEditorError.imageClipFailed
        }
        let safeDuration = min(max(clip.duration, 0.1), Self.maximumImageDuration)
        let key = "\(clip.id.uuidString)-\(Int((safeDuration * 10).rounded()))"
        if let cached = imageVideoCache[key],
           FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }
        // بناء معاينة وتصدير معاً قد يطلبان نفس الصورة: انتظر الكاتب الأول
        // بدل كتابة ملفين فوق نفس المسار.
        var waits = 0
        while imageVideoInFlight.contains(key) {
            waits += 1
            guard waits <= 600 else { throw VideoEditorError.imageClipFailed }
            try await Task.sleep(nanoseconds: 50_000_000)
            if let cached = imageVideoCache[key],
               FileManager.default.fileExists(atPath: cached.path) {
                return cached
            }
        }
        imageVideoInFlight.insert(key)
        defer { imageVideoInFlight.remove(key) }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("CivilBoardVideoEditor", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(key + ".mp4")
        try? FileManager.default.removeItem(at: url)
        let duration = safeDuration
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
        guard duration.isFinite, duration > 0,
              image.size.width.isFinite, image.size.height.isFinite,
              image.size.width > 0, image.size.height > 0 else {
            throw VideoEditorError.imageClipFailed
        }
        let safeDuration = min(max(duration, 0.1), 30)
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
        let frameCount = max(Int((safeDuration * 10).rounded()), 1)
        for frame in 0..<frameCount {
            var spins = 0
            while !input.isReadyForMoreMediaData {
                spins += 1
                if spins > 2000 || writer.status == .failed || writer.status == .cancelled {
                    if writer.status == .writing { writer.cancelWriting() }
                    throw writer.error ?? VideoEditorError.imageClipFailed
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            let time = CMTime(seconds: Double(frame) / 10, preferredTimescale: 600)
            if !adaptor.append(pixelBuffer, withPresentationTime: time) {
                if writer.status == .writing { writer.cancelWriting() }
                throw writer.error ?? VideoEditorError.imageClipFailed
            }
        }
        guard writer.status == .writing else {
            throw writer.error ?? VideoEditorError.imageClipFailed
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
        guard source.extent.width.isFinite, source.extent.height.isFinite,
              source.extent.width > 0, source.extent.height > 0,
              source.extent.minX.isFinite, source.extent.minY.isFinite else { return nil }
        let scale = min(CGFloat(width) / source.extent.width,
                        CGFloat(height) / source.extent.height)
        guard scale.isFinite, scale > 0 else { return nil }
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
        rebuildTask?.cancel()
        rebuildGeneration += 1
        // تصدير جارٍ يقرأ هذه الملفات؛ حذفها تحته يُسقطه. تبقى مؤقتة
        // وتُستبدل عند الحاجة التالية.
        guard !isExporting, imageVideoInFlight.isEmpty else { return }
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
        let generation = editGeneration
        Task { [weak self] in
            guard let self else { return }
            do {
                let built = try await self.buildComposition(includeOverlays: true)
                // إلغاء أثناء تجهيز التركيب (قبل وجود جلسة) يوقف فعلاً.
                guard !self.exportCancelRequested else {
                    self.exportProgress = nil
                    self.statusMessage = "أُلغي التصدير."
                    return
                }
                guard let session = AVAssetExportSession(
                    asset: built.composition,
                    presetName: AVAssetExportPresetHighestQuality) else {
                    throw VideoEditorError.exportFailed("تعذّر تجهيز جلسة التصدير.")
                }
                session.videoComposition = built.videoComposition
                session.audioMix = built.audioMix
                session.shouldOptimizeForNetworkUse = true
                self.exportSession = session
                let output = Self.exportOutputURL()
                try FileManager.default.createDirectory(
                    at: output.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                self.statusMessage = "جارٍ التصدير إلى MP4…"
                let polling = Task { [weak self] in
                    while !Task.isCancelled {
                        let value = Double(session.progress)
                        self?.exportProgress = value.isFinite ? min(max(value, 0), 1) : 0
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
                let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard FileManager.default.fileExists(atPath: output.path), size > 0 else {
                    try? FileManager.default.removeItem(at: output)
                    throw VideoEditorError.exportFailed("لم يُنشأ ملف الناتج.")
                }
                if generation != self.editGeneration {
                    // عُدّلت المقاطع أثناء التصدير: الناتج قديم لا يُعرض كحالي.
                    try? FileManager.default.removeItem(at: output)
                    self.statusMessage = "عُدّلت المقاطع أثناء التصدير؛ صدّر من جديد."
                    return
                }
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
        guard let exportedURL,
              FileManager.default.fileExists(atPath: exportedURL.path) else {
            if exportedURL != nil { errorMessage = "ملف الناتج لم يعد موجوداً؛ صدّر من جديد." }
            return
        }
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

// MARK: - واجهة المحرر (مطابقة صورة VN)

/// ألوان صورة VN: خلفية #111 موحدة، مسارات رمادية داكنة، شريط
/// أدوات أسود، وأصفر مسار الصوت.
private enum VideoEditorPalette {
    static let background = Color(red: 17 / 255, green: 17 / 255, blue: 17 / 255)
    static let toolbar = Color(red: 5 / 255, green: 5 / 255, blue: 5 / 255)
    static let track = Color(red: 46 / 255, green: 46 / 255, blue: 46 / 255)
    static let pill = Color(red: 38 / 255, green: 38 / 255, blue: 38 / 255)
    static let yellow = Color(red: 1.0, green: 0.80, blue: 0.08)
    static let hairline = Color.white.opacity(0.08)
}

/// نسب صورة VN محسوبة من ارتفاع الشاشة: المعاينة النصف العلوي،
/// وتحتَها شريط نقل رفيع ومسارات ومسار فيديو كبير ومسار صوت أصفر
/// رفيع ومسطرة، وشريط أدوات سفلي. ما يفيض من الارتفاع (شاشات
/// طويلة) يبقى فراغاً داكناً بين المسطرة وشريط الأدوات حتى لا
/// تنكسر النسب.
private struct VideoEditorMetrics {
    let previewHeight: CGFloat
    let transportHeight: CGFloat
    let trackHeight: CGFloat
    let clipHeight: CGFloat
    let audioHeight: CGFloat
    let rulerHeight: CGFloat
    let toolbarHeight: CGFloat

    var tracksHeight: CGFloat { trackHeight * 3 + 6 }
    var timelineHeight: CGFloat {
        tracksHeight + 6 + clipHeight + 2 + audioHeight + 2 + rulerHeight
    }
    init(size: CGSize) {
        let height: CGFloat = size.height.isFinite ? max(size.height, 320) : 800
        func clamped(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            min(max(value, low), high)
        }
        transportHeight = clamped(height * 0.052, 40, 54)
        trackHeight = clamped(height * 0.037, 24, 40)
        clipHeight = clamped(height * 0.096, 58, 104)
        audioHeight = clamped(height * 0.020, 11, 20)
        rulerHeight = clamped(height * 0.029, 19, 30)
        toolbarHeight = clamped(height * 0.070, 54, 72)
        let timeline: CGFloat = trackHeight * 3 + 6 + 6 + clipHeight
            + 2 + audioHeight + 2 + rulerHeight
        let bottom: CGFloat = transportHeight + timeline + toolbarHeight
        // المعاينة نصف الشاشة العلوي، وتتقلص فقط إن ضاق الارتفاع
        // عن استيعاب بقية النسب (شاشة قصيرة/أفقية صغيرة).
        previewHeight = max(min(height * 0.5, height - bottom), 150)
    }
}

/// ورقة محرر فيديو بمظهر صورة VN حرفياً في التوزيع: معاينة النصف
/// العلوي بإطار أسود، شريط نقل رفيع، مسارات رمادية بعرض الشاشة،
/// مسار فيديو بمصغرات متصلة ومسار صوت أصفر ومسطرة ثوانٍ، ومؤشر
/// أبيض ثابت بالمنتصف من شريط النقل حتى المسطرة، وشريط أدوات
/// سفلي أسود قابل للتمرير فيه كل شيء بما فيه التصدير والإغلاق.
/// لا أي زر علوي. رسائل الحالة وإجراءات ما بعد التصدير ولوحة مدة
/// الصورة عناصر عائمة فوق شريط الأدوات حتى لا تزحزح النسب.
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
    @State private var pixelsPerSecond: CGFloat = 30
    @State private var didLoadInitial = false
    @State private var showImageDuration = false
    @State private var imageDurationDraft: Double = 3
    /// لوحة تحرير المسار المفتوحة فوق الشريط السفلي.
    @State private var activePanel: VideoEditorTrackKind?
    @State private var showMusicFilePicker = false
    @State private var showMusicLibraryPicker = false
    @State private var showMusicSongPicker = false
    @State private var showStickerPhotoPicker = false
    @State private var showStickerFilePicker = false
    @State private var subtitleTextDraft = ""
    @State private var stickerTextDraft = ""
    @State private var draggingStickerID: UUID?

    var body: some View {
        GeometryReader { geometry in
            let metrics = VideoEditorMetrics(size: geometry.size)
            ZStack(alignment: .topLeading) {
                mainColumn(metrics: metrics, width: geometry.size.width)
                    .overlay(alignment: .bottom) {
                        floatingOverlays(metrics: metrics)
                    }
                playheadLine(metrics: metrics, width: geometry.size.width)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(VideoEditorPalette.background)
        .presentationDetents([.large])
        // لا مؤشر سحب علوي ولا أي زر علوي؛ الإغلاق من الشريط السفلي.
        .presentationDragIndicator(.hidden)
        .presentationBackground(VideoEditorPalette.background)
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .task {
            guard !didLoadInitial else { return }
            didLoadInitial = true
            if let initialFileURL {
                await model.addVideo(url: initialFileURL, title: initialTitle)
            }
        }
        .task(id: model.statusMessage) {
            // رسالة الحالة عائمة مؤقتة؛ لا تحجب المسطرة طويلاً.
            guard let message = model.statusMessage, !model.isExporting else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if model.statusMessage == message {
                model.statusMessage = nil
            }
        }
        .onDisappear {
            model.pausePreview()
            model.cleanupTempFiles()
        }
        .onChange(of: model.clips.count) { oldCount, newCount in
            // مقطع جديد/منسوخ/مقسوم: انتقل بالمؤشر إلى بدايته.
            if newCount > oldCount, let selected = model.selectedClip {
                model.seek(to: model.startTime(ofClipID: selected.id))
            }
        }
        .onChange(of: model.selectedID) { _, _ in
            if let clip = model.selectedClip, clip.isImage {
                imageDurationDraft = clip.duration
            } else {
                showImageDuration = false
            }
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
        .sheet(isPresented: $showMusicFilePicker) {
            VideoEditorAudioFileImporter(
                onPick: { url, title in
                    showMusicFilePicker = false
                    Task { await model.addMusic(url: url, title: title) }
                },
                onReject: {
                    showMusicFilePicker = false
                    model.errorMessage = "تعذّر تحميل ملف الصوت المحدد."
                },
                onCancel: { showMusicFilePicker = false })
        }
        .sheet(isPresented: $showMusicSongPicker) {
            // أغنية من مكتبة الموسيقى (MediaPlayer)؛ الإذن والمفتاح
            // يُفحصان قبل الفتح في presentMusicSongPicker.
            VideoEditorMusicLibraryImporter(
                onPick: { url, title in
                    showMusicSongPicker = false
                    Task { await model.addMusic(url: url, title: title) }
                },
                onReject: { message in
                    showMusicSongPicker = false
                    model.errorMessage = message
                },
                onCancel: { showMusicSongPicker = false })
        }
        .sheet(isPresented: $showMusicLibraryPicker) {
            // مكتبة الصور لا تعطي ملفات صوت؛ نأخذ صوت فيديو منها.
            BoardPhotoVideoImporter(
                onPickImage: { _ in
                    showMusicLibraryPicker = false
                    model.errorMessage = "اختر فيديو من المكتبة لأخذ صوته كموسيقى."
                },
                onPickVideo: { fileName, _ in
                    showMusicLibraryPicker = false
                    Task {
                        await model.addMusic(
                            url: BoardVideoStore.fileURL(for: fileName),
                            title: "موسيقى من المكتبة")
                    }
                },
                onReject: {
                    showMusicLibraryPicker = false
                    model.errorMessage = "تعذّر تحميل العنصر المحدد."
                })
        }
        .sheet(isPresented: $showStickerPhotoPicker) {
            BoardPhotoVideoImporter(
                onPickImage: { image in
                    showStickerPhotoPicker = false
                    model.addImageSticker(image)
                    syncStickerDraft()
                },
                onPickVideo: { _, _ in
                    showStickerPhotoPicker = false
                    model.errorMessage = "اختر صورة للملصق، لا فيديو."
                },
                onReject: {
                    showStickerPhotoPicker = false
                    model.errorMessage = "تعذّر تحميل الصورة المحددة."
                })
        }
        .sheet(isPresented: $showStickerFilePicker) {
            BoardFileImporter(
                onPickImage: { image in
                    showStickerFilePicker = false
                    model.addImageSticker(image)
                    syncStickerDraft()
                },
                onPickVideo: { _, _ in
                    showStickerFilePicker = false
                    model.errorMessage = "اختر صورة للملصق، لا فيديو."
                },
                onReject: {
                    showStickerFilePicker = false
                    model.errorMessage = "تعذّر تحميل الملف المحدد."
                })
        }
    }

    /// عمود المحرر بنسب الصورة: معاينة النصف العلوي، شريط نقل،
    /// خط زمني، فراغ داكن فائض إن وجد، شريط أدوات سفلي ملتصق
    /// بالأسفل.
    private func mainColumn(metrics: VideoEditorMetrics,
                            width: CGFloat) -> some View {
        VStack(spacing: 0) {
            preview(height: metrics.previewHeight)
            transportRow(height: metrics.transportHeight)
            VideoEditorTimeline(model: model,
                                pixelsPerSecond: $pixelsPerSecond,
                                width: width,
                                metrics: metrics,
                                onAdd: { showAddMenu = true },
                                onTrackTap: { kind in openPanel(kind) })
            Spacer(minLength: 0)
            toolsRow(height: metrics.toolbarHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VideoEditorPalette.background)
    }

    /// المؤشر الأبيض الرفيع الثابت بالمنتصف، يمتد من شريط النقل
    /// حتى مسطرة الثواني، والخط ينزلق تحته.
    private func playheadLine(metrics: VideoEditorMetrics,
                              width: CGFloat) -> some View {
        Rectangle()
            .fill(Color.white)
            .frame(width: 1.5,
                   height: metrics.transportHeight + metrics.timelineHeight)
            .shadow(color: Color.black.opacity(0.55), radius: 1.5)
            .offset(x: width / 2 - 0.75, y: metrics.previewHeight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// عناصر عائمة فوق شريط الأدوات (مدة صورة/ما بعد التصدير/
    /// حالة) حتى تبقى نسب الصورة ثابتة عند ظهورها واختفائها.
    private var hasFloatingContent: Bool {
        activePanel != nil
            || (showImageDuration && model.selectedClip?.isImage == true)
            || model.exportedURL != nil
            || model.exportProgress != nil
            || model.errorMessage != nil
            || model.statusMessage != nil
    }

    @ViewBuilder
    private func floatingOverlays(metrics: VideoEditorMetrics) -> some View {
        if hasFloatingContent {
            floatingStack(metrics: metrics)
        }
    }

    private func floatingStack(metrics: VideoEditorMetrics) -> some View {
        VStack(spacing: 8) {
            if let activePanel {
                trackPanel(activePanel)
            }
            if showImageDuration, let clip = model.selectedClip, clip.isImage {
                imageDurationPanel(clip: clip)
            }
            if model.exportedURL != nil {
                exportedRow
            }
            statusPill
        }
        .padding(.horizontal, 12)
        .padding(.bottom, metrics.toolbarHeight + 10)
        .frame(maxWidth: .infinity)
    }

    /// تأجيل فتح المنتقي حتى يختفي حوار الاختيار، وإلا قد لا يظهر.
    private func presentPicker(_ open: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { open() }
    }

    /// فتح منتقي أغنية من مكتبة الموسيقى بأمان: بلا مفتاح
    /// NSAppleMusicUsageDescription في Info.plist طلب الإذن
    /// ينهار، فلا يُفتح أصلاً ويبقى بديل الملفات؛ وبلا إذن
    /// رسالة واضحة بدل منتقٍ فارغ/منهار.
    private func presentMusicSongPicker() {
        guard Bundle.main.object(
            forInfoDictionaryKey: "NSAppleMusicUsageDescription") != nil
        else {
            model.errorMessage = "مكتبة الموسيقى غير مفعّلة: ينقص NSAppleMusicUsageDescription في إعدادات المشروع. أضف الموسيقى من ملفات الجهاز."
            return
        }
        switch MPMediaLibrary.authorizationStatus() {
        case .authorized:
            showMusicSongPicker = true
        case .notDetermined:
            MPMediaLibrary.requestAuthorization { status in
                DispatchQueue.main.async {
                    if status == .authorized {
                        showMusicSongPicker = true
                    } else {
                        model.errorMessage = "لا إذن لمكتبة الموسيقى؛ فعّله من إعدادات الجهاز أو أضف الموسيقى من ملفات الجهاز."
                    }
                }
            }
        default:
            model.errorMessage = "لا إذن لمكتبة الموسيقى؛ فعّله من إعدادات الجهاز أو أضف الموسيقى من ملفات الجهاز."
        }
    }

    // MARK: المعاينة (النصف العلوي، إطار أسود، بلا أزرار)

    private func preview(height: CGFloat) -> some View {
        ZStack {
            Color.black
            if model.clips.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.45))
                    Text("أضف فيديو أو صورة من زر + على الخط الزمني")
                        .font(.subheadline)
                        .foregroundStyle(Color.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            } else {
                BoardVideoPlayerLayerView(player: model.player,
                                          videoGravity: .resizeAspect)
            }
            if model.isRebuilding {
                ProgressView()
                    .tint(Color.white)
            }
            if !model.clips.isEmpty {
                GeometryReader { geometry in
                    previewOverlay(in: geometry.size)
                }
            }
        }
        .coordinateSpace(name: "videoPreview")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        // إطار أسود حول الفيديو داخل خلفية #111 كما في الصورة.
        .padding(6)
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(VideoEditorPalette.background)
        .accessibilityLabel("معاينة الفيديو")
    }


    // MARK: تراكب المعاينة (ترجمة/ملصقات عند المؤشر)

    private func isVisibleAtPlayhead(start: Double, end: Double) -> Bool {
        guard start.isFinite, end.isFinite, model.playhead.isFinite else {
            return false
        }
        if model.playhead >= model.totalDuration - 0.001 {
            return start <= model.totalDuration && end >= model.totalDuration - 0.001
        }
        return model.playhead >= start && model.playhead < end
    }

    /// مستطيل الفيديو الفعلي داخل المعاينة (aspect fit) حتى تطابق
    /// مواضع التراكب مواضع الحرق في التصدير.
    private func fittedVideoRect(in size: CGSize) -> CGRect {
        let render = model.previewRenderSize
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              render.width.isFinite, render.height.isFinite,
              render.width > 0, render.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let scale = min(size.width / render.width, size.height / render.height)
        guard scale.isFinite, scale > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let fitted = CGSize(width: render.width * scale,
                            height: render.height * scale)
        return CGRect(x: (size.width - fitted.width) / 2,
                      y: (size.height - fitted.height) / 2,
                      width: fitted.width, height: fitted.height)
    }

    private func previewOverlay(in size: CGSize) -> some View {
        let fitted = fittedVideoRect(in: size)
        let visibleStickers = model.stickers.filter {
            isVisibleAtPlayhead(start: $0.start, end: $0.end)
        }
        let visibleSubtitle = model.subtitles.last {
            isVisibleAtPlayhead(start: $0.start, end: $0.end)
                && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return ZStack {
            ForEach(visibleStickers) { sticker in
                stickerPreview(sticker, fitted: fitted)
            }
            if let visibleSubtitle {
                subtitlePreview(visibleSubtitle, fitted: fitted)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func subtitlePreview(_ item: VideoEditorSubtitleItem,
                                 fitted: CGRect) -> some View {
        let fontSize = max(fitted.height
                           * CGFloat(VideoEditorModel.clampedFinite(
                               item.fontScale, 0.02, 0.12, fallback: 0.045)), 8)
        return Text(item.text)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, fontSize * 0.5)
            .padding(.vertical, fontSize * 0.25)
            .frame(width: fitted.width * 0.9)
            .background(Color.black.opacity(0.45),
                        in: RoundedRectangle(cornerRadius: fontSize * 0.35,
                                             style: .continuous))
            .position(x: fitted.midX,
                      y: fitted.maxY - fitted.height * 0.055 - fontSize * 1.1)
            .allowsHitTesting(false)
            .accessibilityLabel("ترجمة: \(item.text)")
    }

    @ViewBuilder
    private func stickerPreview(_ item: VideoEditorStickerItem,
                                fitted: CGRect) -> some View {
        let layerWidth = max(fitted.width
                             * CGFloat(VideoEditorModel.clampedFinite(
                                 item.scale, 0.05, 0.9, fallback: 0.35)), 16)
        let center = CGPoint(
            x: fitted.minX + fitted.width
                * CGFloat(VideoEditorModel.clampedFinite(
                    item.centerX, 0.02, 0.98, fallback: 0.5)),
            y: fitted.minY + fitted.height
                * CGFloat(VideoEditorModel.clampedFinite(
                    item.centerY, 0.02, 0.98, fallback: 0.4)))
        Group {
            if let image = item.image {
                let aspect = (image.size.width.isFinite
                              && image.size.height.isFinite
                              && image.size.width > 0)
                    ? image.size.height / image.size.width : 1
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: layerWidth,
                           height: min(layerWidth * aspect,
                                       fitted.height * 0.9))
            } else {
                let characterCount = max(item.text.count, 1)
                let fontSize = max(min(layerWidth * 0.85,
                                       layerWidth * 1.7 / CGFloat(characterCount)), 8)
                Text(item.text)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(Color.white)
                    .shadow(color: Color.black.opacity(0.7),
                            radius: max(fontSize * 0.06, 1))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(width: layerWidth)
            }
        }
        .overlay {
            if activePanel == .sticker, model.selectedStickerID == item.id {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(VideoEditorPalette.yellow, lineWidth: 1.5)
                    .padding(-4)
            }
        }
        .contentShape(Rectangle())
        .position(center)
        .onTapGesture {
            commitDrafts()
            model.selectedStickerID = item.id
            openPanel(.sticker)
        }
        .gesture(
            DragGesture(minimumDistance: 3,
                        coordinateSpace: .named("videoPreview"))
                .onChanged { value in
                    guard fitted.width > 0, fitted.height > 0,
                          value.location.x.isFinite,
                          value.location.y.isFinite else { return }
                    if draggingStickerID != item.id {
                        draggingStickerID = item.id
                        model.selectedStickerID = item.id
                        model.beginTrackEdit()
                    }
                    guard let current = model.stickers.first(
                        where: { $0.id == item.id }) else { return }
                    model.updateSticker(
                        id: item.id, text: current.text,
                        start: current.start, end: current.end,
                        centerX: Double((value.location.x - fitted.minX)
                                        / fitted.width),
                        centerY: Double((value.location.y - fitted.minY)
                                        / fitted.height),
                        scale: current.scale)
                }
                .onEnded { _ in draggingStickerID = nil }
        )
        .accessibilityLabel(item.image == nil
                            ? "ملصق \(item.text)" : "ملصق صورة")
        .accessibilityHint("اسحبه لتحريكه على المعاينة")
    }

    // MARK: لوحات المسارات (فوق الشريط السفلي فقط)

    private func openPanel(_ kind: VideoEditorTrackKind) {
        guard !model.clips.isEmpty else {
            model.errorMessage = nil
            model.statusMessage = "أضف مقطع فيديو أولاً."
            return
        }
        commitDrafts()
        showImageDuration = false
        activePanel = kind
        switch kind {
        case .music:
            if model.selectedMusic == nil {
                model.selectedMusicID = model.musicItems.first?.id
            }
        case .subtitle:
            if model.selectedSubtitle == nil {
                model.selectedSubtitleID = model.subtitles.first?.id
            }
            subtitleTextDraft = model.selectedSubtitle?.text ?? ""
        case .sticker:
            if model.selectedSticker == nil {
                model.selectedStickerID = model.stickers.first?.id
            }
            syncStickerDraft()
        }
    }

    private func closePanel() {
        commitDrafts()
        activePanel = nil
    }

    private func syncStickerDraft() {
        stickerTextDraft = model.selectedSticker?.text ?? ""
    }

    /// تثبيت نص الترجمة/الملصق المعدّل في اللوحة قبل أي تبديل.
    private func commitDrafts() {
        if activePanel == .subtitle,
           let item = model.selectedSubtitle, item.text != subtitleTextDraft {
            model.beginTrackEdit()
            model.updateSubtitle(id: item.id, text: subtitleTextDraft,
                                 start: item.start, end: item.end,
                                 fontScale: item.fontScale)
        }
        if activePanel == .sticker,
           let item = model.selectedSticker, item.image == nil,
           item.text != stickerTextDraft {
            model.beginTrackEdit()
            model.updateSticker(id: item.id, text: stickerTextDraft,
                                start: item.start, end: item.end,
                                centerX: item.centerX, centerY: item.centerY,
                                scale: item.scale)
        }
    }

    @ViewBuilder
    private func trackPanel(_ kind: VideoEditorTrackKind) -> some View {
        switch kind {
        case .music: musicPanel
        case .subtitle: subtitlePanel
        case .sticker: stickerPanel
        }
    }

    private func panelContainer<Content: View>(
        title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.white)
                Spacer(minLength: 0)
                Button("تم") { closePanel() }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(VideoEditorPalette.yellow)
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 300)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(VideoEditorPalette.pill,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(VideoEditorPalette.hairline, lineWidth: 0.5)
        }
    }

    private func panelChip(_ title: String, selected: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(selected ? Color.black : Color.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(selected ? VideoEditorPalette.yellow
                                     : Color.white.opacity(0.10),
                            in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func panelSlider(label: String, value: Binding<Double>,
                             range: ClosedRange<Double>, valueText: String,
                             onEditing: @escaping (Bool) -> Void = { _ in })
        -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.85))
                .frame(width: 92, alignment: .leading)
            Slider(value: value, in: range) { editing in
                if editing { model.beginTrackEdit() }
                onEditing(editing)
            }
            .tint(VideoEditorPalette.yellow)
            Text(valueText)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.85))
                .frame(width: 58, alignment: .trailing)
        }
    }

    private static func percentText(_ value: Double) -> String {
        let clamped = VideoEditorModel.clampedFinite(value, 0, 1, fallback: 0)
        return "\(Int((clamped * 100).rounded()))٪"
    }

    private var musicPanel: some View {
        panelContainer(title: "الموسيقى") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.musicItems) { item in
                        panelChip(item.title,
                                  selected: model.selectedMusicID == item.id) {
                            model.selectedMusicID = item.id
                            model.seek(to: item.start)
                        }
                    }
                    panelChip("＋ من الملفات", selected: false) {
                        showMusicFilePicker = true
                    }
                    panelChip("＋ من مكتبة الفيديو", selected: false) {
                        showMusicLibraryPicker = true
                    }
                    panelChip("＋ من مكتبة الموسيقى", selected: false) {
                        presentMusicSongPicker()
                    }
                }
            }
            if model.musicItems.isEmpty {
                Text("أضف أغنية من مكتبة الموسيقى، أو ملف صوت من ملفات الجهاز، أو فيديو من المكتبة لأخذ صوته. تبدأ الموسيقى عند مؤشر التشغيل وتُمزج في المعاينة والتصدير.")
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            if let item = model.selectedMusic {
                panelSlider(
                    label: "بداية الموسيقى",
                    value: Binding(
                        get: { model.selectedMusic?.start ?? 0 },
                        set: { newValue in
                            if let current = model.selectedMusic {
                                model.updateMusic(id: current.id, start: newValue,
                                                  duration: current.duration,
                                                  volume: current.volume,
                                                  rebuild: false)
                            }
                        }),
                    range: 0...max(model.totalDuration - 0.1, 0.1),
                    valueText: Self.formatTime(item.start),
                    onEditing: { editing in
                        if !editing, let current = model.selectedMusic {
                            model.updateMusic(id: current.id, start: current.start,
                                              duration: current.duration,
                                              volume: current.volume,
                                              rebuild: true)
                        }
                    })
                panelSlider(
                    label: "مدة الموسيقى",
                    value: Binding(
                        get: { model.selectedMusic?.duration ?? 0.2 },
                        set: { newValue in
                            if let current = model.selectedMusic {
                                model.updateMusic(id: current.id,
                                                  start: current.start,
                                                  duration: newValue,
                                                  volume: current.volume,
                                                  rebuild: false)
                            }
                        }),
                    range: 0.2...max(min(item.sourceDuration,
                                         model.totalDuration), 0.3),
                    valueText: Self.formatTime(item.duration),
                    onEditing: { editing in
                        if !editing, let current = model.selectedMusic {
                            model.updateMusic(id: current.id, start: current.start,
                                              duration: current.duration,
                                              volume: current.volume,
                                              rebuild: true)
                        }
                    })
                panelSlider(
                    label: "مستوى الموسيقى",
                    value: Binding(
                        get: { model.selectedMusic?.volume ?? 0 },
                        set: { newValue in
                            if let current = model.selectedMusic {
                                model.updateMusic(id: current.id,
                                                  start: current.start,
                                                  duration: current.duration,
                                                  volume: newValue,
                                                  rebuild: false)
                            }
                        }),
                    range: 0...1,
                    valueText: Self.percentText(item.volume),
                    onEditing: { editing in
                        if !editing, let current = model.selectedMusic {
                            model.updateMusic(id: current.id, start: current.start,
                                              duration: current.duration,
                                              volume: current.volume,
                                              rebuild: true)
                        }
                    })
                Button(role: .destructive) {
                    model.deleteMusic(id: item.id)
                } label: {
                    Label("حذف الموسيقى", systemImage: "trash")
                        .font(.footnote.weight(.semibold))
                }
            }
            Divider().overlay(VideoEditorPalette.hairline)
            panelSlider(
                label: "صوت الفيديو",
                value: Binding(
                    get: { model.videoVolume },
                    set: { model.setVideoVolume($0, rebuild: false) }),
                range: 0...1,
                valueText: model.videoMuted
                    ? "مكتوم" : Self.percentText(model.videoVolume),
                onEditing: { editing in
                    if !editing {
                        model.setVideoVolume(model.videoVolume, rebuild: true)
                    }
                })
            Button {
                model.setVideoMuted(!model.videoMuted)
            } label: {
                Label(model.videoMuted ? "إلغاء كتم صوت الفيديو"
                                       : "كتم صوت الفيديو",
                      systemImage: model.videoMuted
                          ? "speaker.wave.2" : "speaker.slash")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(VideoEditorPalette.yellow)
            }
            .buttonStyle(.plain)
        }
    }

    private var subtitlePanel: some View {
        panelContainer(title: "الترجمة") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.subtitles) { item in
                        panelChip(Self.formatTime(item.start),
                                  selected: model.selectedSubtitleID == item.id) {
                            commitDrafts()
                            model.selectedSubtitleID = item.id
                            subtitleTextDraft = item.text
                            model.seek(to: item.start)
                        }
                    }
                    panelChip("＋ سطر عند المؤشر", selected: false) {
                        commitDrafts()
                        model.addSubtitle()
                        subtitleTextDraft = model.selectedSubtitle?.text ?? ""
                    }
                }
            }
            if model.subtitles.isEmpty {
                Text("أضف سطر ترجمة عند مؤشر التشغيل، وعدّل نصه وبدايته ونهايته. يظهر في المعاينة ويُحرق في التصدير.")
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            if let item = model.selectedSubtitle {
                TextField("نص الترجمة", text: $subtitleTextDraft,
                          axis: .vertical)
                    .font(.body)
                    .foregroundStyle(Color.white)
                    .lineLimit(1...3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 10,
                                                     style: .continuous))
                    .submitLabel(.done)
                    .onSubmit { commitDrafts() }
                panelSlider(
                    label: "البداية",
                    value: Binding(
                        get: { model.selectedSubtitle?.start ?? 0 },
                        set: { newValue in
                            if let current = model.selectedSubtitle {
                                model.updateSubtitle(id: current.id,
                                                     text: current.text,
                                                     start: newValue,
                                                     end: current.end,
                                                     fontScale: current.fontScale)
                            }
                        }),
                    range: 0...max(model.totalDuration - 0.2, 0.1),
                    valueText: Self.formatTime(item.start))
                panelSlider(
                    label: "النهاية",
                    value: Binding(
                        get: { model.selectedSubtitle?.end ?? 0.2 },
                        set: { newValue in
                            if let current = model.selectedSubtitle {
                                model.updateSubtitle(id: current.id,
                                                     text: current.text,
                                                     start: current.start,
                                                     end: newValue,
                                                     fontScale: current.fontScale)
                            }
                        }),
                    range: 0.2...max(model.totalDuration, 0.3),
                    valueText: Self.formatTime(item.end))
                panelSlider(
                    label: "حجم الخط",
                    value: Binding(
                        get: { model.selectedSubtitle?.fontScale ?? 0.045 },
                        set: { newValue in
                            if let current = model.selectedSubtitle {
                                model.updateSubtitle(id: current.id,
                                                     text: current.text,
                                                     start: current.start,
                                                     end: current.end,
                                                     fontScale: newValue)
                            }
                        }),
                    range: 0.02...0.12,
                    valueText: Self.percentText(item.fontScale / 0.12))
                Button(role: .destructive) {
                    subtitleTextDraft = ""
                    model.deleteSubtitle(id: item.id)
                    subtitleTextDraft = model.selectedSubtitle?.text ?? ""
                } label: {
                    Label("حذف السطر", systemImage: "trash")
                        .font(.footnote.weight(.semibold))
                }
            }
        }
    }

    private var stickerPanel: some View {
        panelContainer(title: "الملصقات") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.stickers) { item in
                        panelChip(item.image == nil
                                      ? (item.text.isEmpty ? "نص" : item.text)
                                      : "صورة",
                                  selected: model.selectedStickerID == item.id) {
                            commitDrafts()
                            model.selectedStickerID = item.id
                            syncStickerDraft()
                            model.seek(to: item.start)
                        }
                    }
                    panelChip("＋ نص", selected: false) {
                        commitDrafts()
                        model.addTextSticker()
                        syncStickerDraft()
                    }
                    panelChip("＋ صورة من المكتبة", selected: false) {
                        showStickerPhotoPicker = true
                    }
                    panelChip("＋ صورة من الملفات", selected: false) {
                        showStickerFilePicker = true
                    }
                }
            }
            if model.stickers.isEmpty {
                Text("أضف ملصق نص أو صورة عند مؤشر التشغيل. اسحبه على المعاينة لتحريكه، وعدّل حجمه وزمنه هنا. يُصدَّر مع الفيديو.")
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            if let item = model.selectedSticker {
                if item.image == nil {
                    TextField("نص الملصق أو رمز تعبيري",
                              text: $stickerTextDraft)
                        .font(.body)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 10,
                                                         style: .continuous))
                        .submitLabel(.done)
                        .onSubmit { commitDrafts() }
                }
                panelSlider(
                    label: "البداية",
                    value: Binding(
                        get: { model.selectedSticker?.start ?? 0 },
                        set: { newValue in
                            if let current = model.selectedSticker {
                                model.updateSticker(id: current.id,
                                                    text: current.text,
                                                    start: newValue,
                                                    end: current.end,
                                                    centerX: current.centerX,
                                                    centerY: current.centerY,
                                                    scale: current.scale)
                            }
                        }),
                    range: 0...max(model.totalDuration - 0.2, 0.1),
                    valueText: Self.formatTime(item.start))
                panelSlider(
                    label: "النهاية",
                    value: Binding(
                        get: { model.selectedSticker?.end ?? 0.2 },
                        set: { newValue in
                            if let current = model.selectedSticker {
                                model.updateSticker(id: current.id,
                                                    text: current.text,
                                                    start: current.start,
                                                    end: newValue,
                                                    centerX: current.centerX,
                                                    centerY: current.centerY,
                                                    scale: current.scale)
                            }
                        }),
                    range: 0.2...max(model.totalDuration, 0.3),
                    valueText: Self.formatTime(item.end))
                panelSlider(
                    label: "الموضع الأفقي",
                    value: Binding(
                        get: { model.selectedSticker?.centerX ?? 0.5 },
                        set: { newValue in
                            if let current = model.selectedSticker {
                                model.updateSticker(id: current.id,
                                                    text: current.text,
                                                    start: current.start,
                                                    end: current.end,
                                                    centerX: newValue,
                                                    centerY: current.centerY,
                                                    scale: current.scale)
                            }
                        }),
                    range: 0.02...0.98,
                    valueText: Self.percentText(item.centerX))
                panelSlider(
                    label: "الموضع العمودي",
                    value: Binding(
                        get: { model.selectedSticker?.centerY ?? 0.4 },
                        set: { newValue in
                            if let current = model.selectedSticker {
                                model.updateSticker(id: current.id,
                                                    text: current.text,
                                                    start: current.start,
                                                    end: current.end,
                                                    centerX: current.centerX,
                                                    centerY: newValue,
                                                    scale: current.scale)
                            }
                        }),
                    range: 0.02...0.98,
                    valueText: Self.percentText(item.centerY))
                panelSlider(
                    label: "الحجم",
                    value: Binding(
                        get: { model.selectedSticker?.scale ?? 0.35 },
                        set: { newValue in
                            if let current = model.selectedSticker {
                                model.updateSticker(id: current.id,
                                                    text: current.text,
                                                    start: current.start,
                                                    end: current.end,
                                                    centerX: current.centerX,
                                                    centerY: current.centerY,
                                                    scale: newValue)
                            }
                        }),
                    range: 0.05...0.9,
                    valueText: Self.percentText(item.scale))
                Button(role: .destructive) {
                    stickerTextDraft = ""
                    model.deleteSticker(id: item.id)
                    syncStickerDraft()
                } label: {
                    Label("حذف الملصق", systemImage: "trash")
                        .font(.footnote.weight(.semibold))
                }
            }
        }
    }

    // MARK: شريط النقل الرفيع تحت المعاينة

    /// مثل الصورة: الزمن الحالي/الكلي بأجزاء المئة يساراً،
    /// بداية/تشغيل/نهاية بالمنتصف تماماً، تراجع/إعادة يميناً.
    private func transportRow(height: CGFloat) -> some View {
        ZStack {
            HStack(spacing: 2) {
                transportTimeText
                Spacer(minLength: 0)
                VideoEditorTransportButton(systemImage: "arrow.uturn.backward",
                                           label: "تراجع",
                                           enabled: model.canUndo) {
                    model.undo()
                }
                VideoEditorTransportButton(systemImage: "arrow.uturn.forward",
                                           label: "إعادة",
                                           enabled: model.canRedo) {
                    model.redo()
                }
            }
            HStack(spacing: 16) {
                VideoEditorTransportButton(systemImage: "backward.end.fill",
                                           label: "إلى البداية",
                                           enabled: !model.clips.isEmpty) {
                    model.seek(to: 0)
                }
                playButton
                VideoEditorTransportButton(systemImage: "forward.end.fill",
                                           label: "إلى النهاية",
                                           enabled: !model.clips.isEmpty) {
                    model.seek(to: model.totalDuration)
                }
            }
        }
        // شريط نقل VN يساراً لليمين: الزمن يساراً والتراجع/الإعادة يميناً.
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 12)
        .frame(height: height)
        .background(VideoEditorPalette.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(VideoEditorPalette.hairline).frame(height: 0.5)
        }
    }

    private var transportTimeText: some View {
        HStack(spacing: 5) {
            Text(Self.formatTransportTime(model.playhead))
                .foregroundStyle(Color.white)
            Text("/ \(Self.formatTransportTime(model.totalDuration))")
                .foregroundStyle(Color.white.opacity(0.45))
        }
        .font(.system(size: 13, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .fixedSize()
        .accessibilityLabel("الزمن الحالي \(Self.formatTransportTime(model.playhead)) من \(Self.formatTransportTime(model.totalDuration))")
    }

    private var playButton: some View {
        Button {
            model.togglePlay()
        } label: {
            Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 44, height: 44)
                // خلفية بلون الشريط تحجب خط المؤشر خلف أيقونة التشغيل.
                .background(VideoEditorPalette.background)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.clips.isEmpty)
        .opacity(model.clips.isEmpty ? 0.3 : 1)
        .accessibilityLabel(model.isPlaying ? "إيقاف مؤقت" : "تشغيل المعاينة")
    }

    // MARK: مدة الصورة

    private func imageDurationPanel(clip: VideoEditorClip) -> some View {
        HStack(spacing: 12) {
            Text("مدة الصورة")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.white)
            Slider(value: $imageDurationDraft,
                   in: 0.5...VideoEditorModel.maximumImageDuration,
                   step: 0.5) { editing in
                if !editing {
                    model.setImageDuration(id: clip.id, seconds: imageDurationDraft)
                }
            }
            .tint(VideoEditorPalette.yellow)
            Text(Self.formatTime(imageDurationDraft))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.85))
                .frame(width: 56)
            Button("تم") { showImageDuration = false }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(VideoEditorPalette.yellow)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(VideoEditorPalette.pill,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(VideoEditorPalette.hairline, lineWidth: 0.5)
        }
    }

    // MARK: الحالة والتقدم (عائمة فوق شريط الأدوات)

    @ViewBuilder
    private var statusPill: some View {
        if let progress = model.exportProgress {
            HStack(spacing: 12) {
                ProgressView(value: progress.isFinite ? min(max(progress, 0), 1) : 0)
                    .tint(VideoEditorPalette.yellow)
                    .frame(width: 170)
                Text("\(Int((min(max(progress.isFinite ? progress : 0, 0), 1) * 100).rounded()))٪")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.white)
                Button("إلغاء التصدير", role: .destructive) {
                    model.cancelExport()
                }
                .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(VideoEditorPalette.pill, in: Capsule())
            .overlay {
                Capsule().strokeBorder(VideoEditorPalette.hairline, lineWidth: 0.5)
            }
        } else if let error = model.errorMessage {
            statusPillButton(error, color: Color.red.opacity(0.95))
        } else if let status = model.statusMessage {
            statusPillButton(status, color: Color.white.opacity(0.88))
        }
    }

    private func statusPillButton(_ text: String, color: Color) -> some View {
        Button {
            model.errorMessage = nil
            model.statusMessage = nil
        } label: {
            Text(text)
                .font(.footnote)
                .foregroundStyle(color)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(VideoEditorPalette.pill, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(VideoEditorPalette.hairline, lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityHint("انقر للإخفاء")
    }

    // MARK: إجراءات ما بعد التصدير

    private var exportedRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let exportedURL = model.exportedURL {
                    ShareLink(item: exportedURL) {
                        VideoEditorChipLabel(title: "مشاركة",
                                             systemImage: "square.and.arrow.up")
                    }
                    .accessibilityLabel("مشاركة الفيديو المصدَّر")
                }
                Button {
                    Task { await model.saveExportedToPhotos() }
                } label: {
                    VideoEditorChipLabel(title: "حفظ في الصور",
                                         systemImage: "photo.badge.plus")
                }
                .buttonStyle(.plain)
                Button {
                    insertExported()
                } label: {
                    VideoEditorChipLabel(title: "إدراج في الصفحة",
                                         systemImage: "plus.rectangle.on.rectangle")
                }
                .buttonStyle(.plain)
                Button {
                    if let exportedURL = model.exportedURL {
                        BoardVideoPlaybackCenter.shared.playFloating(
                            url: exportedURL, title: "فيديو محرَّر")
                        onClose()
                    }
                } label: {
                    VideoEditorChipLabel(title: "نافذة عائمة",
                                         systemImage: "rectangle.on.rectangle")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .background(VideoEditorPalette.pill,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(VideoEditorPalette.hairline, lineWidth: 0.5)
        }
    }

    private func insertExported() {
        guard let exportedURL = model.exportedURL else { return }
        Task {
            let ratio = await BoardVideoStore.aspectRatio(forFileAt: exportedURL)
            onInsertExported(exportedURL.lastPathComponent, ratio)
        }
    }

    // MARK: شريط الأدوات السفلي (أيقونة وعنوان صغير تحتها)

    private var selectedIndex: Int? {
        model.clips.firstIndex(where: { $0.id == model.selectedID })
    }

    /// شريط أدوات سفلي أسود مثل الصورة: أيقونات خطية بيضاء
    /// وعناوين صغيرة تحتها، مرتبة أفقياً قابلة للتمرير، وفيه
    /// التصدير والإغلاق (لا شريط إجراءات منفصل ولا أزرار علوية).
    private func toolsRow(height: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                VideoEditorToolButton(title: "إضافة", systemImage: "plus",
                                      height: height, enabled: true) {
                    showAddMenu = true
                }
                VideoEditorToolButton(title: "تقسيم", systemImage: "scissors",
                                      height: height,
                                      enabled: !model.clips.isEmpty) {
                    model.splitAtPlayhead()
                }
                VideoEditorToolButton(title: "قص بداية",
                                      systemImage: "arrow.right.to.line",
                                      height: height,
                                      enabled: model.selectedClip != nil) {
                    model.trimSelectedToPlayhead(keepAfter: true)
                }
                VideoEditorToolButton(title: "قص نهاية",
                                      systemImage: "arrow.left.to.line",
                                      height: height,
                                      enabled: model.selectedClip != nil) {
                    model.trimSelectedToPlayhead(keepAfter: false)
                }
                VideoEditorToolButton(title: "حذف", systemImage: "trash",
                                      height: height,
                                      enabled: model.selectedClip != nil) {
                    model.deleteSelected()
                }
                VideoEditorToolButton(title: "نسخ", systemImage: "doc.on.doc",
                                      height: height,
                                      enabled: model.selectedClip != nil) {
                    model.copySelected()
                }
                VideoEditorToolButton(title: "تقديم", systemImage: "arrow.left",
                                      height: height,
                                      enabled: (selectedIndex ?? 0) > 0) {
                    model.moveSelected(by: -1)
                }
                VideoEditorToolButton(title: "تأخير", systemImage: "arrow.right",
                                      height: height,
                                      enabled: selectedIndex != nil
                                          && (selectedIndex ?? 0) < model.clips.count - 1) {
                    model.moveSelected(by: 1)
                }
                VideoEditorToolButton(title: "مدة صورة", systemImage: "timer",
                                      height: height,
                                      enabled: model.selectedClip?.isImage == true) {
                    if let clip = model.selectedClip, clip.isImage {
                        imageDurationDraft = clip.duration
                        showImageDuration.toggle()
                    }
                }
                VideoEditorToolButton(title: "موسيقى", systemImage: "music.note",
                                      height: height,
                                      enabled: !model.clips.isEmpty) {
                    openPanel(.music)
                }
                VideoEditorToolButton(title: "ترجمة",
                                      systemImage: "captions.bubble",
                                      height: height,
                                      enabled: !model.clips.isEmpty) {
                    openPanel(.subtitle)
                }
                VideoEditorToolButton(title: "ملصق", systemImage: "face.smiling",
                                      height: height,
                                      enabled: !model.clips.isEmpty) {
                    openPanel(.sticker)
                }
                VideoEditorToolButton(title: "تصدير",
                                      systemImage: "square.and.arrow.up",
                                      height: height,
                                      enabled: !model.clips.isEmpty
                                          && !model.isExporting,
                                      showsDoneBadge: model.exportedURL != nil) {
                    model.export()
                }
                VideoEditorToolButton(title: "إغلاق", systemImage: "xmark",
                                      height: height, enabled: true) {
                    onClose()
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: height)
        .background(VideoEditorPalette.toolbar)
        .overlay(alignment: .top) {
            Rectangle().fill(VideoEditorPalette.hairline).frame(height: 0.5)
        }
        // ترتيب الأدوات يساراً لليمين كما في الصورة.
        .environment(\.layoutDirection, .leftToRight)
    }

    private static func formatTime(_ seconds: Double) -> String {
        // Int(قيمة غير منتهية/ضخمة) ينهار؛ نثبّت أولاً.
        let clamped = seconds.isFinite ? min(max(seconds, 0), 604_800) : 0
        let minutes = Int(clamped) / 60
        let rest = clamped - Double(minutes * 60)
        return String(format: "%d:%04.1f", minutes, rest)
    }

    /// زمن شريط النقل بصيغة الصورة: 0:11.49 (أجزاء المئة).
    private static func formatTransportTime(_ seconds: Double) -> String {
        let clamped = seconds.isFinite ? min(max(seconds, 0), 604_800) : 0
        let centiseconds = Int((clamped * 100).rounded())
        return String(format: "%d:%02d.%02d",
                      centiseconds / 6000,
                      (centiseconds % 6000) / 100,
                      centiseconds % 100)
    }
}

// MARK: - الخط الزمني (VN): مؤشر ثابت والخط ينزلق تحته

/// الخط الزمني السفلي مثل صورة VN، بإيماءة مخصصة لا ScrollView:
/// ثلاث مسارات رمادية داكنة بعرض الشاشة (موسيقى/ترجمة/ملصق
/// «انقر للإضافة» بأيقونة يسار كل مسار، وشرائح العناصر بمواضعها
// الزمنية الحقيقية عند وجودها)، مسار فيديو رئيسي بمصغرات
/// متصلة بلا فجوات وزر + أبيض صغير بين المقاطع وفي نهايتها،
/// مسار صوت أصفر رفيع تحت الفيديو، ومسطرة ثوانٍ 00:00 00:02
/// أسفل الخط تُنقر للقفز لأي ثانية. المؤشر الأبيض ثابت بالمنتصف
/// (ترسمه الواجهة الأم من شريط النقل حتى المسطرة) والمحتوى ينزلق
/// تحته بإزاحة محسوبة من زمن العرض: سحب من أي مكان بقصور طبيعي
/// والتصاق خفيف بحدود المقاطع، وقرص للتكبير حول المؤشر، وأثناء
/// التشغيل يتحرك الخط تحت المؤشر بإطار-بإطار من زمن المشغّل.
private struct VideoEditorTimeline: View {
    @ObservedObject var model: VideoEditorModel
    @Binding var pixelsPerSecond: CGFloat
    let width: CGFloat
    let metrics: VideoEditorMetrics
    let onAdd: () -> Void
    let onTrackTap: (VideoEditorTrackKind) -> Void

    /// زمن المؤشر المعروض بصرياً؛ إزاحة المحتوى مشتقة منه، فأي تغيير
    /// في مقياس الزمن أو عرض المقاطع يُبقي المؤشر في المنتصف تماماً.
    @State private var displayTime: Double = 0
    /// تجاوز بصري مرن عند حدّي البداية/النهاية (rubber-band) بالنقاط.
    @State private var overscroll: CGFloat = 0
    /// إزاحة المحتوى (نقاط من بداية أول مقطع) عند بدء السحب الحالي.
    @State private var dragStartShift: CGFloat?
    @State private var dragSamples: [(date: Date, translation: CGFloat)] = []
    @State private var inertiaTask: Task<Void, Never>?
    @State private var inertiaGeneration = 0
    @State private var isInertia = false
    @State private var snappedBoundary: CGFloat?
    @State private var trimDragOrigin: (id: UUID, start: Double, end: Double)?
    @State private var trimActive = false
    @State private var draggingClipID: UUID?
    @State private var dragTranslationX: CGFloat = 0
    @State private var dropTargetIndex: Int?
    @State private var zoomStartPPS: CGFloat?
    @State private var isZooming = false

    /// المصغرات متصلة بلا أي فجوة بين المقاطع كما في الصورة.
    private let clipSpacing: CGFloat = 0
    private var clipHeight: CGFloat { metrics.clipHeight }
    private var trackRowHeight: CGFloat { metrics.trackHeight }
    private var audioHeight: CGFloat { metrics.audioHeight }
    private var rulerHeight: CGFloat { metrics.rulerHeight }
    /// مسافة الالتصاق بحدود المقاطع بالنقاط.
    private let snapThreshold: CGFloat = 9

    private var totalHeight: CGFloat { metrics.timelineHeight }

    var body: some View {
        VStack(spacing: 6) {
            trackRows
            movingContent
        }
        .frame(height: totalHeight)
        .background(VideoEditorPalette.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(VideoEditorPalette.hairline).frame(height: 0.5)
        }
        .clipped()
        // الخط الزمني يسير يساراً لليمين مثل VN حتى مع واجهة عربية.
        .environment(\.layoutDirection, .leftToRight)
        .coordinateSpace(name: "videoTimelineViewport")
        .contentShape(Rectangle())
        .gesture(timelineDragGesture)
        .simultaneousGesture(timelineZoomGesture)
        .onAppear { displayTime = clampedTime(model.playhead) }
        .onChange(of: model.seekEpoch) { _, _ in
            // قفز صريح: ألغِ القصور/السحب وحرّك الخط للهدف بنعومة.
            cancelInertia()
            dragStartShift = nil
            withAnimation(.easeOut(duration: 0.22)) {
                displayTime = clampedTime(model.playhead)
                overscroll = 0
            }
        }
        .onChange(of: model.playhead) { _, newValue in
            // تغيّر خارجي (حذف/تراجع بلا قفز صريح) والمستخدم لا يسحب.
            guard !model.isScrubbing, !isInertia, !model.isPlaying,
                  dragStartShift == nil else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                displayTime = clampedTime(newValue)
                overscroll = 0
            }
        }
        .onChange(of: model.isPlaying) { _, playing in
            if !playing, !model.isScrubbing, !isInertia {
                displayTime = clampedTime(model.playhead)
                overscroll = 0
            }
        }
        .onChange(of: model.totalDuration) { _, total in
            if displayTime > total {
                displayTime = max(total, 0)
            }
        }
        .task(id: model.isPlaying) {
            // أثناء التشغيل: الخط يتحرك تحت المؤشر الثابت بإطار-بإطار
            // من زمن المشغّل الفعلي، لا بخطوات مراقب الوقت (٢٠/ث).
            guard model.isPlaying else { return }
            while !Task.isCancelled {
                let seconds = model.player.currentTime().seconds
                if seconds.isFinite {
                    displayTime = clampedTime(seconds)
                    if overscroll != 0 { overscroll = 0 }
                }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
        .onDisappear {
            cancelInertia()
            if model.isScrubbing { model.endScrub() }
        }
        .accessibilityLabel("الخط الزمني، اسحبه للتنقل تحت المؤشر الأبيض")
        .accessibilityAdjustableAction { direction in
            model.skip(by: direction == .increment ? 1 : -1)
        }
    }

    private func clampedTime(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        return min(max(seconds, 0), max(model.totalDuration, 0))
    }

    // MARK: المحتوى المتحرك والمؤشر الثابت

    /// إزاحة المحتوى الحالية بالنقاط: موضع زمن العرض + التجاوز المرن.
    private var currentShift: CGFloat {
        xPosition(forTime: displayTime) + overscroll
    }

    private var movingContent: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 2) {
                clipsRow
                audioTrack
                ruler
            }
            .offset(x: width / 2 - currentShift)
        }
        .frame(width: width,
               height: clipHeight + 2 + audioHeight + 2 + rulerHeight,
               alignment: .topLeading)
    }

    /// مسار الصوت الأصفر الرفيع تحت مسار الفيديو، ينزلق معه.
    private var audioTrack: some View {
        VideoEditorAudioTrack(segments: audioSegments,
                              width: timelineContentWidth,
                              height: audioHeight)
            .equatable()
    }

    private var audioSegments: [VideoEditorAudioSegment] {
        if model.clips.isEmpty {
            return [VideoEditorAudioSegment(x: 0, width: 200, isImage: true,
                                            peaks: [], peakStart: 0, peakEnd: 1)]
        }
        let frames = clipFrames
        return model.clips.enumerated().map { index, clip in
            let frame = frames.indices.contains(index)
                ? frames[index] : (id: clip.id, x: 0, width: 0)
            // شريحة القمم المقابلة للمجال المقصوص من المصدر.
            var peakStart = 0.0
            var peakEnd = 1.0
            if !clip.isImage, clip.sourceDuration.isFinite,
               clip.sourceDuration > 0 {
                peakStart = VideoEditorModel.clampedFinite(
                    clip.trimStart / clip.sourceDuration, 0, 1, fallback: 0)
                peakEnd = VideoEditorModel.clampedFinite(
                    clip.trimEnd / clip.sourceDuration, peakStart, 1,
                    fallback: 1)
            }
            return VideoEditorAudioSegment(
                x: frame.x, width: frame.width, isImage: clip.isImage,
                peaks: clip.isImage ? [] : (model.waveformPeaks[clip.id] ?? []),
                peakStart: peakStart, peakEnd: peakEnd)
        }
    }

    // MARK: مسارات VN (موسيقى/ترجمة/ملصق)

    private var trackRows: some View {
        VStack(spacing: 3) {
            trackRow(kind: .music, title: "موسيقى", systemImage: "music.note",
                     color: Color(red: 0.10, green: 0.52, blue: 0.42),
                     segments: model.musicItems.map {
                         VideoEditorTrackSegment(
                             id: $0.id, start: $0.start, end: $0.end,
                             label: $0.title,
                             selected: model.selectedMusicID == $0.id)
                     })
            trackRow(kind: .subtitle, title: "ترجمة",
                     systemImage: "captions.bubble",
                     color: Color(red: 0.72, green: 0.42, blue: 0.08),
                     segments: model.subtitles.map {
                         VideoEditorTrackSegment(
                             id: $0.id, start: $0.start, end: $0.end,
                             label: $0.text,
                             selected: model.selectedSubtitleID == $0.id)
                     })
            trackRow(kind: .sticker, title: "ملصق",
                     systemImage: "face.smiling",
                     color: Color(red: 0.42, green: 0.28, blue: 0.68),
                     segments: model.stickers.map {
                         VideoEditorTrackSegment(
                             id: $0.id, start: $0.start, end: $0.end,
                             label: $0.image == nil ? $0.text : "صورة",
                             selected: model.selectedStickerID == $0.id)
                     })
        }
    }

    /// مسار رمادي داكن بعرض الشاشة: أيقونة ثابتة يساراً، وشرائح
    /// العناصر الفعلية تنزلق مع الخط الزمني تحت المؤشر بمواضعها
    /// الزمنية الحقيقية. نقر المسار أو شريحة يفتح لوحة تحريره
    /// فوق الشريط السفلي.
    private func trackRow(kind: VideoEditorTrackKind, title: String,
                          systemImage: String, color: Color,
                          segments: [VideoEditorTrackSegment]) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(VideoEditorPalette.track)
            if segments.isEmpty {
                Text("انقر للإضافة \(title)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ZStack(alignment: .topLeading) {
                    ForEach(segments) { segment in
                        trackSegment(segment, kind: kind, color: color)
                    }
                }
                .frame(width: timelineContentWidth, height: trackRowHeight,
                       alignment: .topLeading)
                .offset(x: width / 2 - currentShift)
            }
            HStack(spacing: 0) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .frame(width: 38, height: trackRowHeight)
                    .background(VideoEditorPalette.track)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: trackRowHeight)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            stopMotionForTap()
            onTrackTap(kind)
        }
        .accessibilityLabel(segments.isEmpty
                            ? "مسار \(title)، انقر لللإضافة"
                            : "مسار \(title)، \(segments.count) عنصر، انقر للتحرير")
        .accessibilityAddTraits(.isButton)
    }

    private func trackSegment(_ segment: VideoEditorTrackSegment,
                              kind: VideoEditorTrackKind,
                              color: Color) -> some View {
        let startX = min(max(xPosition(forTime: segment.start), 0),
                         timelineContentWidth)
        let endX = min(max(xPosition(forTime: segment.end), startX),
                       timelineContentWidth)
        let segmentWidth = max(endX - startX, 26)
        return Text(segment.label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.white)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(width: segmentWidth, height: max(trackRowHeight - 6, 12),
                   alignment: .leading)
            .background(color,
                        in: RoundedRectangle(cornerRadius: 4,
                                             style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(segment.selected
                                  ? Color.white : Color.black.opacity(0.35),
                                  lineWidth: segment.selected ? 1.5 : 0.5)
            }
            .offset(x: startX, y: 3)
            .contentShape(Rectangle())
            .onTapGesture {
                stopMotionForTap()
                switch kind {
                case .music: model.selectedMusicID = segment.id
                case .subtitle: model.selectedSubtitleID = segment.id
                case .sticker: model.selectedStickerID = segment.id
                }
                onTrackTap(kind)
            }
    }

    /// نقرة على عنصر ثابت أثناء قصور الخط توقف الحركة أولاً.
    private func stopMotionForTap() {
        cancelInertia()
        if model.isScrubbing { model.endScrub() }
    }

    // MARK: هندسة الخط الزمني

    /// عرض كل مقطع بالنقاط حسب مدته ومقياس الخط الزمني.
    private func clipWidth(_ clip: VideoEditorClip) -> CGFloat {
        let pps = pixelsPerSecond.isFinite ? min(max(pixelsPerSecond, 1), 240) : 30
        let width = CGFloat(clip.duration) * pps
        return width.isFinite ? max(width, 44) : 44
    }

    private var timelineContentWidth: CGFloat {
        guard !model.clips.isEmpty else { return 200 }
        return model.clips.reduce(0) { $0 + clipWidth($1) }
            + CGFloat(model.clips.count - 1) * clipSpacing
    }

    /// مواضع المقاطع داخل محتوى الخط (0 = بداية أول مقطع).
    private var clipFrames: [(id: UUID, x: CGFloat, width: CGFloat)] {
        var frames: [(id: UUID, x: CGFloat, width: CGFloat)] = []
        var x: CGFloat = 0
        for clip in model.clips {
            let width = clipWidth(clip)
            frames.append((id: clip.id, x: x, width: width))
            x += width + clipSpacing
        }
        return frames
    }

    /// حدود المقاطع بالنقاط (بداية كل مقطع ونهاية الخط) للالتصاق.
    private var boundaryShifts: [CGFloat] {
        clipFrames.map { $0.x } + [timelineContentWidth]
    }

    private func nearestBoundary(to shift: CGFloat) -> CGFloat? {
        boundaryShifts.min { abs($0 - shift) < abs($1 - shift) }
    }

    /// موضع زمن ما بالنقاط من بداية أول مقطع.
    private func xPosition(forTime seconds: Double) -> CGFloat {
        guard seconds.isFinite else { return 0 }
        var x: CGFloat = 0
        var cursor: Double = 0
        for clip in model.clips {
            let width = clipWidth(clip)
            if seconds <= cursor + clip.duration {
                let fraction = clip.duration > 0
                    ? (seconds - cursor) / clip.duration : 0
                return x + width * CGFloat(min(max(fraction, 0), 1))
            }
            x += width + clipSpacing
            cursor += clip.duration
        }
        return model.clips.isEmpty ? 0 : timelineContentWidth
    }

    /// تحويل إزاحة أفقية بالنقاط إلى زمن على الخط الزمني.
    private func time(atX x: CGFloat) -> Double {
        guard x.isFinite else { return 0 }
        var cursorX: CGFloat = 0
        var cursor: Double = 0
        for clip in model.clips {
            let width = clipWidth(clip)
            if x <= cursorX + width {
                let fraction = width > 0 ? Double((x - cursorX) / width) : 0
                return cursor + min(max(fraction, 0), 1) * clip.duration
            }
            cursorX += width + clipSpacing
            cursor += clip.duration
        }
        return model.totalDuration
    }

    // MARK: السحب والقصور والالتصاق

    /// سحب من أي مكان على الشريط: الخط يتبع الإصبع ١:١ بالنقاط.
    /// مقابض القص ونقر المقطع/المسطرة إيماءات أبناء تتقدم على هذه،
    /// والترتيب بالضغط المطوّل والقرص يُحرسان بالأعلام أدناه.
    private var timelineDragGesture: some Gesture {
        DragGesture(minimumDistance: 4,
                    coordinateSpace: .named("videoTimelineViewport"))
            .onChanged { value in
                guard draggingClipID == nil, !trimActive, !isZooming,
                      !model.clips.isEmpty else { return }
                if dragStartShift == nil { beginDrag() }
                updateDrag(translation: value.translation.width)
            }
            .onEnded { value in
                guard dragStartShift != nil else { return }
                endDrag(translation: value.translation.width)
            }
    }

    private func beginDrag() {
        cancelInertia()
        dragStartShift = currentShift
        dragSamples = []
        snappedBoundary = nil
        model.beginScrub()
    }

    private func updateDrag(translation: CGFloat) {
        guard let start = dragStartShift, translation.isFinite else { return }
        dragSamples.append((date: Date(), translation: translation))
        if dragSamples.count > 24 {
            dragSamples.removeFirst(dragSamples.count - 24)
        }
        applyShift(start - translation, snap: true)
        model.scrub(to: displayTime)
    }

    private func endDrag(translation: CGFloat) {
        guard let start = dragStartShift else { return }
        dragStartShift = nil
        let rawShift = start - translation
        let shiftVelocity = -fingerVelocity()
        dragSamples = []
        snappedBoundary = nil
        if abs(shiftVelocity) > 60, !model.clips.isEmpty {
            startInertia(fromRawShift: rawShift, velocity: shiftVelocity)
        } else {
            settle()
        }
    }

    /// سرعة الإصبع الأفقية (نقاط/ثانية) من عينات آخر ~٠٫١٢ ثانية.
    private func fingerVelocity() -> CGFloat {
        guard let last = dragSamples.last else { return 0 }
        let cutoff = last.date.addingTimeInterval(-0.12)
        guard let first = dragSamples.first(where: { $0.date >= cutoff }),
              last.date.timeIntervalSince(first.date) > 0.02 else { return 0 }
        let velocity = (last.translation - first.translation)
            / CGFloat(last.date.timeIntervalSince(first.date))
        return velocity.isFinite ? min(max(velocity, -4000), 4000) : 0
    }

    /// تطبيق إزاحة خام (غير مقيدة) على العرض: التصاق خفيف بحدود
    /// المقاطع داخل المجال، وتجاوز مرن خارجه.
    private func applyShift(_ rawShift: CGFloat, snap: Bool) {
        guard rawShift.isFinite else { return }
        var shift = rawShift
        let contentWidth = timelineContentWidth
        if snap, shift >= 0, shift <= contentWidth,
           let boundary = nearestBoundary(to: shift),
           abs(boundary - shift) <= snapThreshold {
            if snappedBoundary != boundary {
                snappedBoundary = boundary
                UISelectionFeedbackGenerator().selectionChanged()
            }
            // مغناطيس خفيف: الخط يقاوم قرب الحد ولا يلتصق بجمود.
            shift = boundary + (shift - boundary) * 0.25
        } else if snap {
            snappedBoundary = nil
        }
        if shift < 0 {
            displayTime = 0
            overscroll = shift * 0.35
        } else if shift > contentWidth {
            displayTime = model.totalDuration
            overscroll = (shift - contentWidth) * 0.35
        } else {
            displayTime = time(atX: shift)
            overscroll = 0
        }
    }

    /// قصور طبيعي بعد إفلات سريع: تباطؤ أسي بمعدل UIScrollView
    /// العادي (0.998/مللي ثانية)، والمعاينة تتبع أثناء الانزلاق.
    private func startInertia(fromRawShift rawShift: CGFloat,
                              velocity: CGFloat) {
        cancelInertia()
        inertiaGeneration += 1
        let generation = inertiaGeneration
        isInertia = true
        inertiaTask = Task {
            var raw = rawShift
            var velocity = velocity
            var lastTick = Date()
            while !Task.isCancelled, generation == inertiaGeneration {
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard !Task.isCancelled, generation == inertiaGeneration
                else { return }
                let now = Date()
                let dt = min(max(now.timeIntervalSince(lastTick), 0.001), 0.05)
                lastTick = now
                raw += velocity * CGFloat(dt)
                velocity *= CGFloat(pow(0.998, dt * 1000))
                let contentWidth = timelineContentWidth
                if raw < 0 || raw > contentWidth {
                    // خارج الحد: تباطؤ أقوى حتى يقف التجاوز المرن.
                    velocity *= CGFloat(pow(0.90, dt * 60))
                }
                applyShift(raw, snap: false)
                model.scrub(to: displayTime)
                if abs(velocity) < 14 {
                    break
                }
            }
            guard !Task.isCancelled, generation == inertiaGeneration else {
                return
            }
            isInertia = false
            inertiaTask = nil
            settle()
        }
    }

    private func cancelInertia() {
        inertiaGeneration += 1
        inertiaTask?.cancel()
        inertiaTask = nil
        isInertia = false
    }

    /// استقرار الخط: ارتداد من التجاوز المرن أو التصاق تام بأقرب حد
    /// مقطع، ثم بحث دقيق واستئناف التشغيل إن كان يعمل (endScrub).
    private func settle() {
        if overscroll != 0 {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                overscroll = 0
            }
            model.scrub(to: displayTime)
            model.endScrub()
            return
        }
        let shift = xPosition(forTime: displayTime)
        if let boundary = nearestBoundary(to: shift),
           abs(boundary - shift) <= snapThreshold + 3 {
            let target = time(atX: boundary)
            if abs(target - displayTime) > 0.001 {
                withAnimation(.easeOut(duration: 0.18)) {
                    displayTime = target
                }
                model.scrub(to: target)
            }
        }
        model.endScrub()
    }

    // MARK: القرص للتكبير حول المؤشر

    private var timelineZoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard !trimActive, draggingClipID == nil else { return }
                if zoomStartPPS == nil {
                    zoomStartPPS = pixelsPerSecond
                    isZooming = true
                    cancelInertia()
                    if dragStartShift != nil {
                        dragStartShift = nil
                        dragSamples = []
                        model.endScrub()
                    }
                }
                guard let start = zoomStartPPS, start.isFinite,
                      value.magnification.isFinite else { return }
                // زمن العرض ثابت والإزاحة مشتقة منه، فالتكبير يحدث
                // حول المؤشر الثابت في المنتصف تلقائياً.
                pixelsPerSecond = min(max(start * value.magnification, 5), 120)
            }
            .onEnded { _ in
                zoomStartPPS = nil
                isZooming = false
            }
    }

    // MARK: مسطرة الثواني أسفل الخط (نقرها يقفز لتلك الثانية)

    private var rulerStep: Int {
        for step in [1, 2, 5, 10, 15, 30, 60, 120, 300]
        where CGFloat(step) * pixelsPerSecond >= 30 {
            return step
        }
        return 300
    }

    private var rulerLabelStep: Int {
        for multiplier in [1, 2, 3, 5, 10, 20]
        where CGFloat(rulerStep * multiplier) * pixelsPerSecond >= 54 {
            return rulerStep * multiplier
        }
        return rulerStep * 20
    }

    private var rulerMarks: [Int] {
        guard model.totalDuration.isFinite, model.totalDuration > 0 else { return [0] }
        let total = Int(min(model.totalDuration, 86_400).rounded(.up))
        guard total > 0 else { return [0] }
        // مقطع طويل جداً لا يولّد آلاف العلامات في الواجهة.
        var step = max(rulerStep, 1)
        while total / step > 600 { step *= 2 }
        return Array(stride(from: 0, through: total, by: step))
    }

    private var ruler: some View {
        let marks = rulerMarks
        return VideoEditorRuler(
            seconds: marks,
            positions: marks.map { xPosition(forTime: Double($0)) },
            labelStep: rulerLabelStep,
            width: timelineContentWidth,
            height: rulerHeight)
            .equatable()
            .contentShape(Rectangle())
            .gesture(rulerGesture)
            .accessibilityLabel("مسطرة الثواني، انقرها للقفز لتلك الثانية")
    }

    /// نقرة على المسطرة تقفز للثانية تحت الإصبع، وسحبها يحرّك الخط
    /// مثل السحب من أي مكان آخر على الشريط.
    private var rulerGesture: some Gesture {
        DragGesture(minimumDistance: 0,
                    coordinateSpace: .named("videoTimelineViewport"))
            .onChanged { value in
                guard abs(value.translation.width) > 6,
                      draggingClipID == nil, !trimActive, !isZooming,
                      !model.clips.isEmpty else { return }
                if dragStartShift == nil { beginDrag() }
                updateDrag(translation: value.translation.width)
            }
            .onEnded { value in
                if dragStartShift != nil {
                    endDrag(translation: value.translation.width)
                } else if abs(value.translation.width) <= 6,
                          abs(value.translation.height) <= 10,
                          !isZooming, !trimActive, draggingClipID == nil,
                          !model.clips.isEmpty {
                    let tappedShift = xPosition(forTime: displayTime)
                        + (value.startLocation.x - width / 2)
                    let clamped = min(max(tappedShift, 0), timelineContentWidth)
                    model.seek(to: time(atX: clamped))
                }
            }
    }

    // MARK: صف المقاطع

    private var clipsRow: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: clipSpacing) {
                if model.clips.isEmpty {
                    emptyTimelineStrip
                } else {
                    ForEach(model.clips) { clip in
                        clipView(clip)
                    }
                }
                // مساحة لزر + في نهاية الخط حتى يبقى داخل حدود الصف.
                Color.clear.frame(width: 11, height: clipHeight)
            }
            if let dropTargetIndex, draggingClipID != nil {
                Rectangle()
                    .fill(VideoEditorPalette.yellow)
                    .frame(width: 3, height: clipHeight + 6)
                    .offset(x: dropBoundaryX(index: dropTargetIndex) - 1.5, y: -3)
                    .allowsHitTesting(false)
            }
            plusButtons
        }
        .frame(height: clipHeight)
    }

    /// مواضع أزرار + البيضاء الصغيرة: عند كل حد بين مقطعين وفي
    /// نهاية الخط، كما في الصورة.
    private var plusButtonPositions: [CGFloat] {
        if model.clips.isEmpty { return [200] }
        return Array(clipFrames.dropFirst().map { $0.x })
            + [timelineContentWidth]
    }

    private var plusButtons: some View {
        ForEach(Array(plusButtonPositions.enumerated()), id: \.offset) { _, x in
            plusButton
                .offset(x: x - 11, y: clipHeight / 2 - 11)
        }
    }

    /// زر + أبيض صغير على حد المقطع. نقرة لا Button حتى يبدأ سحب
    /// الخط أيضاً من فوقه.
    private var plusButton: some View {
        ZStack {
            Circle()
                .fill(Color.white)
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.black)
        }
        .frame(width: 22, height: 22)
        .shadow(color: Color.black.opacity(0.5), radius: 2)
        .contentShape(Circle())
        .onTapGesture {
            stopMotionForTap()
            onAdd()
        }
        .accessibilityLabel("إضافة فيديو أو صورة")
        .accessibilityAddTraits(.isButton)
    }

    private var emptyTimelineStrip: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .strokeBorder(Color.white.opacity(0.25),
                          style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            .background(Color.white.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .frame(width: 200, height: clipHeight)
    }

    /// موضع خط الإفلات عند ترتيب المقاطع بالسحب.
    private func dropBoundaryX(index: Int) -> CGFloat {
        let frames = clipFrames
        if index <= 0 { return 0 }
        if index >= frames.count { return timelineContentWidth }
        return frames[index].x - clipSpacing / 2
    }

    // MARK: المقطع الواحد

    private func clipView(_ clip: VideoEditorClip) -> some View {
        let width = clipWidth(clip)
        let selected = model.selectedID == clip.id
        let isDragging = draggingClipID == clip.id
        return VideoEditorClipStrip(clip: clip, width: width,
                                    height: clipHeight,
                                    selected: selected,
                                    isDragging: isDragging)
            .equatable()
            .overlay(alignment: .leading) {
                if selected {
                    trimHandle(clip: clip, isStart: true)
                }
            }
            .overlay(alignment: .trailing) {
                if selected {
                    trimHandle(clip: clip, isStart: false)
                }
            }
            .scaleEffect(isDragging ? 1.06 : 1)
            .shadow(color: Color.black.opacity(isDragging ? 0.55 : 0),
                    radius: isDragging ? 8 : 0, y: isDragging ? 4 : 0)
            .offset(x: isDragging ? dragTranslationX : 0)
            .zIndex(isDragging ? 2 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .onTapGesture {
                stopMotionForTap()
                model.select(clip)
            }
            .simultaneousGesture(reorderGesture(clip: clip))
            .accessibilityLabel("مقطع \(clip.title)، مدته \(Self.formatTime(clip.duration))")
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
    }

    /// مقبض قص أبيض على حافة المقطع المحدد؛ السحب يقص من تلك الجهة.
    /// منطقة لمس أوسع من الشكل المرئي، وإيماءته تتقدم على سحب الخط.
    private func trimHandle(clip: VideoEditorClip, isStart: Bool) -> some View {
        ZStack(alignment: isStart ? .leading : .trailing) {
            Color.clear
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white)
                .frame(width: 16, height: clipHeight)
                .overlay {
                    Image(systemName: isStart ? "chevron.left" : "chevron.right")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(Color.black)
                }
        }
        .frame(width: 28, height: clipHeight)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    guard !isZooming, draggingClipID == nil else { return }
                    if trimDragOrigin?.id != clip.id {
                        trimDragOrigin = (clip.id, clip.trimStart, clip.trimEnd)
                        trimActive = true
                        cancelInertia()
                        dragStartShift = nil
                        dragSamples = []
                        if model.isScrubbing { model.endScrub() }
                        model.beginTrimEdit()
                    }
                    guard let origin = trimDragOrigin else { return }
                    let pointsPerSecond = max(
                        clipWidth(clip) / CGFloat(max(clip.duration, 0.1)), 1)
                    guard value.translation.width.isFinite,
                          pointsPerSecond.isFinite, pointsPerSecond > 0 else { return }
                    let delta = Double(value.translation.width / pointsPerSecond)
                    guard delta.isFinite else { return }
                    if clip.isImage {
                        // الصورة: المقبضان يغيّران المدة.
                        model.updateTrim(id: clip.id, start: 0,
                                         end: isStart ? origin.end - delta
                                                      : origin.end + delta,
                                         rebuild: false)
                    } else if isStart {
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
                    trimActive = false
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

    /// ضغط مطوّل ثم سحب لترتيب المقطع على الخط الزمني.
    private func reorderGesture(clip: VideoEditorClip) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                switch value {
                case .first(true):
                    beginReorder(clip: clip)
                case .second(true, let drag):
                    beginReorder(clip: clip)
                    if let drag, drag.translation.width.isFinite {
                        dragTranslationX = drag.translation.width
                        dropTargetIndex = reorderTargetIndex(
                            clip: clip, translationX: drag.translation.width)
                    }
                default:
                    break
                }
            }
            .onEnded { _ in
                guard draggingClipID == clip.id else { return }
                if let dropTargetIndex {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        model.moveClip(id: clip.id, toIndex: dropTargetIndex)
                    }
                }
                draggingClipID = nil
                dragTranslationX = 0
                dropTargetIndex = nil
            }
    }

    private func beginReorder(clip: VideoEditorClip) {
        guard draggingClipID != clip.id, !trimActive, !isZooming else { return }
        cancelInertia()
        if model.isScrubbing { model.endScrub() }
        draggingClipID = clip.id
        dragTranslationX = 0
        dropTargetIndex = model.clips.firstIndex(where: { $0.id == clip.id })
        model.selectedID = clip.id
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// الموضع النهائي للمقطع المسحوب حسب مركزِه أثناء السحب.
    private func reorderTargetIndex(clip: VideoEditorClip,
                                    translationX: CGFloat) -> Int {
        let frames = clipFrames
        guard let own = frames.first(where: { $0.id == clip.id }) else { return 0 }
        let draggedCenter = own.x + own.width / 2 + translationX
        var target = 0
        for frame in frames where frame.id != clip.id {
            if frame.x + frame.width / 2 < draggedCenter {
                target += 1
            }
        }
        return target
    }

    private static func formatTime(_ seconds: Double) -> String {
        let clamped = seconds.isFinite ? min(max(seconds, 0), 604_800) : 0
        let minutes = Int(clamped) / 60
        let rest = clamped - Double(minutes * 60)
        return String(format: "%d:%04.1f", minutes, rest)
    }
}

/// شريط مصغرات مقطع واحد وشارة مدته. Equatable حتى لا يعاد بناؤه مع
/// كل إطار حركة للخط (سحب/قصور/تشغيل) ما لم يتغير المقطع نفسه.
private struct VideoEditorClipStrip: View, Equatable {
    let clipID: UUID
    let title: String
    let isImage: Bool
    let duration: Double
    let trimStart: Double
    let sourceDuration: Double
    let thumbnail: UIImage?
    let thumbnails: [UIImage]
    let width: CGFloat
    let height: CGFloat
    let selected: Bool
    let isDragging: Bool

    init(clip: VideoEditorClip, width: CGFloat, height: CGFloat,
         selected: Bool, isDragging: Bool) {
        clipID = clip.id
        title = clip.title
        isImage = clip.isImage
        duration = clip.duration
        trimStart = clip.trimStart
        sourceDuration = clip.sourceDuration
        thumbnail = clip.thumbnail
        thumbnails = clip.thumbnails
        self.width = width
        self.height = height
        self.selected = selected
        self.isDragging = isDragging
    }

    static func == (lhs: VideoEditorClipStrip,
                    rhs: VideoEditorClipStrip) -> Bool {
        lhs.clipID == rhs.clipID && lhs.title == rhs.title
            && lhs.isImage == rhs.isImage && lhs.duration == rhs.duration
            && lhs.trimStart == rhs.trimStart
            && lhs.sourceDuration == rhs.sourceDuration
            && lhs.thumbnail === rhs.thumbnail
            && lhs.thumbnails.count == rhs.thumbnails.count
            && zip(lhs.thumbnails, rhs.thumbnails).allSatisfy { $0 === $1 }
            && lhs.width == rhs.width && lhs.height == rhs.height
            && lhs.selected == rhs.selected && lhs.isDragging == rhs.isDragging
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            filmstrip
            durationChip
                .padding(.leading, 5)
                .padding(.bottom, 5)
        }
        .frame(width: width, height: height)
        // حواف شبه حادة حتى تتصل المصغرات بلا فجوات كما في الصورة.
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .stroke(selected || isDragging ? Color.white : Color.black.opacity(0.45),
                        lineWidth: selected || isDragging ? 2.5 : 1)
        }
    }

    /// شريط مصغرات متصلة على طول المقطع مثل VN.
    private var filmstrip: some View {
        let baseTileWidth = max(height * 0.92, 1)
        // مقطع طويل/مكبّر لا يولّد آلاف البلاطات؛ البلاطة تتسع بدلاً من ذلك.
        let tileWidth = width.isFinite
            ? max(baseTileWidth, width / 120) : baseTileWidth
        let rawCount = width.isFinite ? (width / tileWidth).rounded(.up) : 1
        let tileCount = min(max(1, Int(min(max(rawCount, 1), 120))), 120)
        return HStack(spacing: 0) {
            ForEach(0..<tileCount, id: \.self) { index in
                tile(fraction: (Double(index) + 0.5) / Double(tileCount),
                     tileWidth: tileWidth)
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .clipped()
        .background(Color.white.opacity(0.08))
    }

    @ViewBuilder
    private func tile(fraction: Double, tileWidth: CGFloat) -> some View {
        if let image = tileImage(fraction: fraction) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: tileWidth, height: height)
                .clipped()
        } else {
            ZStack {
                Color.white.opacity(0.10)
                Image(systemName: isImage ? "photo" : "film")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.white.opacity(0.5))
            }
            .frame(width: tileWidth, height: height)
        }
    }

    /// إطار المصغرة المناسب لموضع البلاطة داخل المجال المقصوص.
    private func tileImage(fraction: Double) -> UIImage? {
        if isImage {
            return thumbnail
        }
        if !thumbnails.isEmpty, sourceDuration.isFinite,
           sourceDuration > 0, fraction.isFinite {
            let sourceTime = trimStart + min(max(fraction, 0), 1) * duration
            guard sourceTime.isFinite else { return thumbnail }
            let ratio = min(max(sourceTime / sourceDuration, 0), 1)
            let index = Int(ratio * Double(thumbnails.count))
            return thumbnails[min(max(index, 0), thumbnails.count - 1)]
        }
        return thumbnail
    }

    private var durationChip: some View {
        HStack(spacing: 3) {
            if isImage {
                Image(systemName: "photo")
                    .font(.system(size: 8, weight: .semibold))
            }
            Text(Self.formatTime(duration))
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Color.black.opacity(0.6),
                    in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .environment(\.layoutDirection, .leftToRight)
    }

    private static func formatTime(_ seconds: Double) -> String {
        let clamped = seconds.isFinite ? min(max(seconds, 0), 604_800) : 0
        let minutes = Int(clamped) / 60
        let rest = clamped - Double(minutes * 60)
        return String(format: "%d:%04.1f", minutes, rest)
    }
}

/// شريحة عنصر على مسار موسيقى/ترجمة/ملصق بزمنها الحقيقي.
private struct VideoEditorTrackSegment: Identifiable {
    let id: UUID
    let start: Double
    let end: Double
    let label: String
    let selected: Bool
}

/// مقطع من مسار الصوت الأصفر أسفل مسار الفيديو، مع قمم موجته
/// الحقيقية المستخرجة من عينات صوت المصدر.
private struct VideoEditorAudioSegment: Equatable {
    let x: CGFloat
    let width: CGFloat
    /// مقطع صورة: لا صوت له فيظهر رمادياً داكناً بلا موجة.
    let isImage: Bool
    /// قمم 0...1 على مدة المصدر كاملة؛ فارغة أثناء الاستخراج أو
    /// عند غياب مسار صوت.
    let peaks: [Float]
    /// شريحة القمم المقابلة للمجال المقصوص (نسبتان 0...1).
    let peakStart: Double
    let peakEnd: Double
}

/// مسار صوت أصفر رفيع بموجة صوتية تحت مسار الفيديو كما في
/// الصورة. Equatable حتى لا يعاد رسم موجته مع كل إطار حركة.
private struct VideoEditorAudioTrack: View, Equatable {
    let segments: [VideoEditorAudioSegment]
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                Rectangle()
                    .fill(segment.isImage
                          ? Color(red: 0.16, green: 0.16, blue: 0.16)
                          : VideoEditorPalette.yellow)
                    .frame(width: max(segment.width, 0), height: height)
                    .offset(x: segment.x)
            }
            waveform
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                if segment.x > 0 {
                    Rectangle()
                        .fill(Color.black.opacity(0.35))
                        .frame(width: 1, height: height)
                        .offset(x: segment.x - 0.5)
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
    }

    /// أعمدة موجة من قمم العينات الحقيقية فوق الأصفر: ارتفاع كل
    /// عمود من أعلى قيمة صوت في خانته الزمنية. أثناء الاستخراج أو
    /// بلا مسار صوت يظهر خط وسطي رفيع فقط، لا شكل مزيّف.
    private var waveform: some View {
        let barStep: CGFloat = 3
        let rawCount: CGFloat = width.isFinite ? width / barStep : 0
        let barCount: Int = min(max(Int(min(max(rawCount, 0), 600)), 0), 600)
        return ZStack(alignment: .topLeading) {
            ForEach(0..<barCount, id: \.self) { index in
                bar(index: index, step: barStep)
            }
        }
    }

    @ViewBuilder
    private func bar(index: Int, step: CGFloat) -> some View {
        let x: CGFloat = CGFloat(index) * step + 0.7
        if let segment = segments.first(where: {
            !$0.isImage && x >= $0.x && x < $0.x + $0.width
        }) {
            let fraction: CGFloat = Self.barFraction(segment: segment, atX: x)
            let barHeight: CGFloat = min(max(height * fraction, 1.5), height)
            Rectangle()
                .fill(Color(red: 0.52, green: 0.36, blue: 0.02).opacity(0.85))
                .frame(width: 1.6, height: barHeight)
                .offset(x: x, y: (height - barHeight) / 2)
        }
    }

    private static func barFraction(segment: VideoEditorAudioSegment,
                                    atX x: CGFloat) -> CGFloat {
        guard !segment.peaks.isEmpty, segment.width > 0,
              x.isFinite, segment.x.isFinite else {
            // لا قمم بعد: خط وسطي رفيع.
            return 0.08
        }
        let within = Double((x - segment.x) / segment.width)
        guard within.isFinite else { return 0.08 }
        let peakPosition = segment.peakStart
            + min(max(within, 0), 1) * (segment.peakEnd - segment.peakStart)
        guard peakPosition.isFinite else { return 0.08 }
        let peakIndex = Int(min(max(peakPosition, 0), 1)
                            * Double(segment.peaks.count - 1))
        let peak = segment.peaks[min(max(peakIndex, 0),
                                     segment.peaks.count - 1)]
        guard peak.isFinite else { return 0.08 }
        // جذر تربيعي يبرز الأصوات الخافتة دون اختراع قمم.
        return CGFloat(sqrt(min(max(Double(peak), 0), 1)))
    }
}

/// مسطرة ثوانٍ أسفل الخط الزمني بصيغة 00:00 00:02. Equatable حتى
/// لا يعاد رسم علاماتها مع كل إطار حركة للخط.
private struct VideoEditorRuler: View, Equatable {
    let seconds: [Int]
    let positions: [CGFloat]
    let labelStep: Int
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(seconds.enumerated()), id: \.offset) { index, second in
                mark(second: second,
                     x: positions.indices.contains(index) ? positions[index] : 0)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    private func mark(second: Int, x: CGFloat) -> some View {
        let isLabel = labelStep > 0 && second % labelStep == 0
        return VStack(spacing: 1) {
            Rectangle()
                .fill(Color.white.opacity(isLabel ? 0.55 : 0.3))
                .frame(width: 1, height: isLabel ? 7 : 5)
            if isLabel {
                Text(Self.formatRulerTime(second))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.6))
                    .fixedSize()
            } else {
                Color.clear.frame(height: 11)
            }
        }
        .frame(width: 44, alignment: .center)
        .offset(x: x - 22)
    }

    private static func formatRulerTime(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}


/// منتقي أغنية من مكتبة الموسيقى (Apple Music/المكتبة المحلية)
/// عبر MediaPlayer. العناصر السحابية والمحمية (DRM) مخفية لأنها
/// بلا assetURL قابل للمزج والتصدير؛ وإن ظهرت رغم ذلك تُرفض
/// برسالة واضحة. الأغنية تُنسخ لملف مؤقت (بسقف حجم) حتى تبقى
/// صالحة طوال جلسة التحرير والتصدير، وإن تعذّر النسخ يُمرَّر
/// assetURL نفسه وaddMusic يتحقق من قراءته.
private struct VideoEditorMusicLibraryImporter: UIViewControllerRepresentable {
    let onPick: (URL, String) -> Void
    var onReject: (String) -> Void = { _ in }
    var onCancel: () -> Void = {}

    func makeUIViewController(context: Context) -> MPMediaPickerController {
        let picker = MPMediaPickerController(mediaTypes: .music)
        picker.allowsPickingMultipleItems = false
        picker.showsCloudItems = false
        picker.showsItemsWithProtectedAssets = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: MPMediaPickerController,
                                context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onReject: onReject, onCancel: onCancel)
    }

    final class Coordinator: NSObject, MPMediaPickerControllerDelegate {
        private let onPick: (URL, String) -> Void
        private let onReject: (String) -> Void
        private let onCancel: () -> Void

        init(onPick: @escaping (URL, String) -> Void,
             onReject: @escaping (String) -> Void,
             onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onReject = onReject
            self.onCancel = onCancel
        }

        func mediaPicker(_ mediaPicker: MPMediaPickerController,
                         didPickMediaItems collection: MPMediaItemCollection) {
            guard let item = collection.items.first else {
                onCancel()
                return
            }
            let rawTitle = (item.title ?? "").trimmingCharacters(
                in: .whitespacesAndNewlines)
            let title = String((rawTitle.isEmpty ? "أغنية" : rawTitle)
                .prefix(80))
            guard let assetURL = item.assetURL,
                  !item.hasProtectedAsset, !item.isCloudItem else {
                onReject("«\(title)» محمية أو سحابية فلا يمكن مزجها وتصديرها؛ نزّلها إلى الجهاز أولاً أو أضفها من ملفات الجهاز.")
                return
            }
            let pick = onPick
            DispatchQueue.global(qos: .userInitiated).async {
                let size = (try? assetURL.resourceValues(
                    forKeys: [.fileSizeKey]).fileSize) ?? 0
                var ext = assetURL.pathExtension.lowercased()
                if ext.isEmpty || ext.count > 10
                    || !ext.allSatisfy({ $0.isLetter || $0.isNumber }) {
                    ext = "m4a"
                }
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent("CivilBoardVideoEditor",
                                            isDirectory: true)
                let destination = folder
                    .appendingPathComponent("music-" + UUID().uuidString)
                    .appendingPathExtension(ext)
                var copied = false
                if size <= 300 * 1024 * 1024 {
                    do {
                        try FileManager.default.createDirectory(
                            at: folder, withIntermediateDirectories: true)
                        try FileManager.default.copyItem(
                            at: assetURL, to: destination)
                        copied = true
                    } catch {
                        copied = false
                    }
                }
                let url = copied ? destination : assetURL
                DispatchQueue.main.async { pick(url, title) }
            }
        }

        func mediaPickerDidCancel(_ mediaPicker: MPMediaPickerController) {
            onCancel()
        }
    }
}

/// منتقي ملف صوت من ملفات الجهاز للموسيقى: ينسخ الملف المحدد
/// (بـsecurity scope، بسقف حجم) إلى مجلد مؤقت حتى يبقى صالحاً
/// طوال جلسة التحرير والتصدير.
private struct VideoEditorAudioFileImporter: UIViewControllerRepresentable {
    let onPick: (URL, String) -> Void
    var onReject: () -> Void = {}
    var onCancel: () -> Void = {}

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.audio], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController,
                                context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onReject: onReject, onCancel: onCancel)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL, String) -> Void
        private let onReject: () -> Void
        private let onCancel: () -> Void

        init(onPick: @escaping (URL, String) -> Void,
             onReject: @escaping () -> Void,
             onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onReject = onReject
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else {
                onReject()
                return
            }
            let pick = onPick
            let reject = onReject
            let title = String(url.deletingPathExtension()
                .lastPathComponent.prefix(80))
            DispatchQueue.global(qos: .userInitiated).async {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey])
                    .fileSize) ?? 0
                guard size > 0, size <= 300 * 1024 * 1024 else {
                    DispatchQueue.main.async { reject() }
                    return
                }
                var ext = url.pathExtension.lowercased()
                if ext.isEmpty || ext.count > 10
                    || !ext.allSatisfy({ $0.isLetter || $0.isNumber }) {
                    ext = "m4a"
                }
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent("CivilBoardVideoEditor",
                                            isDirectory: true)
                let destination = folder
                    .appendingPathComponent("music-" + UUID().uuidString)
                    .appendingPathExtension(ext)
                do {
                    try FileManager.default.createDirectory(
                        at: folder, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: destination)
                } catch {
                    DispatchQueue.main.async { reject() }
                    return
                }
                DispatchQueue.main.async {
                    pick(destination, title.isEmpty ? "موسيقى" : title)
                }
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}

// MARK: - عناصر صغيرة

/// زر أداة سفلي: أيقونة خطية بيضاء وعنوان صغير تحتها مثل الصورة.
private struct VideoEditorToolButton: View {
    let title: String
    let systemImage: String
    let height: CGFloat
    let enabled: Bool
    var showsDoneBadge: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 21, weight: .regular))
                    .frame(height: 25)
                    .overlay(alignment: .topTrailing) {
                        if showsDoneBadge {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.green)
                                .offset(x: 9, y: -4)
                        }
                    }
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white.opacity(enabled ? 0.94 : 0.28))
            .frame(width: 62, height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
    }
}

/// زر نقل أيقوني قرب الخط الزمني.
private struct VideoEditorTransportButton: View {
    let systemImage: String
    let label: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.white.opacity(enabled ? 0.92 : 0.28))
                .frame(width: 38, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// عنوان شريحة داكنة لإجراءات ما بعد التصدير.
private struct VideoEditorChipLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
            Text(title)
                .font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.10), in: Capsule())
    }
}

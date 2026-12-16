import SwiftUI
import UIKit
import AVFoundation
import Photos
import CoreImage

// MARK: - محرر فيديو مطابق بصرياً لصورة VN
// النافذة العائمة تبقى مشغَّلة أثناء التمرير في الصفحات، ولا تتوقف
// إلا إذا أوقفها المستخدم بنفسه.
//
// مطابقة صورة VN: خلفية #111 في كل المحرر، معاينة كبيرة في النصف
// العلوي بإطار أسود حول الفيديو، شريط نقل رفيع تحتها (زمن حالي/كلي
// بأجزاء المئة يساراً، بداية/تشغيل/نهاية بالمنتصف، تراجع/إعادة
// يميناً)، ثلاث مسارات رمادية داكنة بعرض الشاشة (موسيقى/ترجمة/ملصق
// «انقر للإضافة» بأيقونة يسار كل مسار)، مسار فيديو رئيسي بمصغرات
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
        undoStack.append(HistoryEntry(clips: clips, selectedID: selectedID,
                                      playhead: playhead))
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
        redoStack.append(HistoryEntry(clips: clips, selectedID: selectedID,
                                      playhead: playhead))
        applyHistory(entry, message: "تم التراجع.")
    }

    func redo() {
        guard let entry = redoStack.popLast() else { return }
        undoStack.append(HistoryEntry(clips: clips, selectedID: selectedID,
                                      playhead: playhead))
        applyHistory(entry, message: "تمت الإعادة.")
    }

    private func applyHistory(_ entry: HistoryEntry, message: String) {
        if isScrubbing { cancelScrub() }
        clips = entry.clips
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
            let built = try await buildComposition()
            // تعديل أحدث أثناء البناء: لا نركّب معاينة قديمة فوقه.
            guard generation == rebuildGeneration, !Task.isCancelled else { return }
            let item = AVPlayerItem(asset: built.composition)
            item.videoComposition = built.videoComposition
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
                                metrics: metrics) {
                showAddMenu = true
            }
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
        (showImageDuration && model.selectedClip?.isImage == true)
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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        // إطار أسود حول الفيديو داخل خلفية #111 كما في الصورة.
        .padding(6)
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(VideoEditorPalette.background)
        .accessibilityLabel("معاينة الفيديو")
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
/// «انقر للإضافة» بأيقونة يسار كل مسار)، مسار فيديو رئيسي بمصغرات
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
            return [VideoEditorAudioSegment(x: 0, width: 200, isImage: true)]
        }
        let frames = clipFrames
        return model.clips.enumerated().map { index, clip in
            let frame = frames.indices.contains(index)
                ? frames[index] : (id: clip.id, x: 0, width: 0)
            return VideoEditorAudioSegment(x: frame.x, width: frame.width,
                                           isImage: clip.isImage)
        }
    }

    // MARK: مسارات VN (موسيقى/ترجمة/ملصق)

    private var trackRows: some View {
        VStack(spacing: 3) {
            trackRow(title: "موسيقى", systemImage: "music.note",
                     message: "مسار الموسيقى غير مفعّل بعد؛ أضف مقاطع الفيديو والصورة من زر +.")
            trackRow(title: "ترجمة", systemImage: "captions.bubble",
                     message: "مسار الترجمة غير مفعّل بعد.")
            trackRow(title: "ملصق", systemImage: "face.smiling",
                     message: "مسار الملصقات غير مفعّل بعد.")
        }
    }

    /// مسار رمادي داكن بعرض الشاشة كاملاً: أيقونة يساراً ونص
    /// «انقر لإضافة …» بالمنتصف، بلا حدود منقّطة ولا حواف مدوّرة.
    private func trackRow(title: String, systemImage: String,
                          message: String) -> some View {
        ZStack {
            Text("انقر لإضافة \(title)")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.5))
            HStack(spacing: 0) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .frame(width: 38)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: trackRowHeight)
        .background(VideoEditorPalette.track)
        .contentShape(Rectangle())
        .onTapGesture {
            stopMotionForTap()
            model.errorMessage = nil
            model.statusMessage = message
        }
        .accessibilityLabel("مسار \(title)، انقر للإضافة")
        .accessibilityAddTraits(.isButton)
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

/// مقطع من مسار الصوت الأصفر أسفل مسار الفيديو.
private struct VideoEditorAudioSegment: Equatable {
    let x: CGFloat
    let width: CGFloat
    /// مقطع صورة: لا صوت له فيظهر رمادياً داكناً بلا موجة.
    let isImage: Bool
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

    /// أعمدة موجة ثابتة الشكل (حتمية من موضعها) فوق الأصفر.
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
        if isAudible(atX: x) {
            let fraction: CGFloat = Self.barFraction(index: index)
            let barHeight: CGFloat = max(height * fraction, 2)
            Rectangle()
                .fill(Color(red: 0.52, green: 0.36, blue: 0.02).opacity(0.8))
                .frame(width: 1.6, height: barHeight)
                .offset(x: x, y: (height - barHeight) / 2)
        }
    }

    private func isAudible(atX x: CGFloat) -> Bool {
        segments.contains { segment in
            !segment.isImage && x >= segment.x && x < segment.x + segment.width
        }
    }

    private static func barFraction(index: Int) -> CGFloat {
        let wave = abs(sin(Double(index) * 0.55) * 0.6
                       + sin(Double(index) * 0.13 + 1.7) * 0.4)
        return CGFloat(0.3 + 0.62 * min(max(wave, 0), 1))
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

import SwiftUI
import UIKit
import AVFoundation

extension Notification.Name {
    /// عقد فتح محرر الفيديو من فيديو مضمّن أو تسجيل: userInfo فيه
    /// "fileName" (اسم داخل مخزن الفيديو) أو "urlPath" (مسار ملف كامل،
    /// للتسجيلات) و"title" اختياري. يستقبله BoardEditorView ويفتح المحرر.
    static let civilBoardEditVideo = Notification.Name("CivilBoard.EditVideo")
}

// MARK: - مخزن ملفات الفيديو
// ملاحظة: الفيديو المضمّن يستمر بالتشغيل عند التمرير، ولا يتوقف إلا بإيقاف المستخدم نفسه.

/// ملفات الفيديو المدرجة في الصفحات تعيش في Documents/CivilBoard/Videos،
/// والنموذج (BoardVideo) يحفظ اسم الملف فقط.
enum BoardVideoStore {

    /// مجلد الفيديوهات؛ يُنشأ عند كل وصول إن لم يكن موجوداً.
    static var folderURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = documents
            .appendingPathComponent("CivilBoard", isDirectory: true)
            .appendingPathComponent("Videos", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func fileURL(for fileName: String) -> URL {
        // اسم ملف فقط، بلا أي مكوّنات مسار.
        folderURL.appendingPathComponent(URL(fileURLWithPath: fileName).lastPathComponent)
    }

    /// ينسخ ملفاً خارجياً (من المنتقي/الكاميرا/الملفات) إلى المخزن باسم فريد
    /// مع الحفاظ على الامتداد، ويعيد اسم الملف الجديد أو nil عند الفشل.
    /// النسخ متزامن على الخيط الحالي: مهم لمنتقي الصور حيث يختفي الملف
    /// المؤقت فور عودة completion.
    static func importCopy(from url: URL) -> String? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        var ext = url.pathExtension.lowercased()
        if ext.isEmpty || ext.count > 10 || !ext.allSatisfy({ $0.isLetter || $0.isNumber }) {
            ext = "mov"
        }
        let fileName = UUID().uuidString + "." + ext
        let destination = folderURL.appendingPathComponent(fileName)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            return fileName
        } catch {
            return nil
        }
    }

    static func deleteFile(_ fileName: String) {
        try? FileManager.default.removeItem(at: fileURL(for: fileName))
    }

    /// نسبة العرض إلى الارتفاع بعد تطبيق preferredTransform (فيديو عمودي
    /// من الكاميرا مثلاً)، و16/9 عند أي فشل.
    static func aspectRatio(forFileAt url: URL) async -> CGFloat {
        let fallback: CGFloat = 16.0 / 9.0
        let asset = AVURLAsset(url: url)
        do {
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard let track = tracks.first else { return fallback }
            let naturalSize = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
            let width = abs(rect.width)
            let height = abs(rect.height)
            guard width.isFinite, height.isFinite, width > 0, height > 0 else { return fallback }
            // حدّ معقول حتى لا يفسد ملف غريب تخطيط الصفحة.
            return min(max(width / height, 0.2), 5)
        } catch {
            return fallback
        }
    }
}

// MARK: - مركز التشغيل

/// قلب طلب عمر: المشغّلات تعيش هنا مفتاحها معرّف الفيديو، لا داخل العروض.
/// تمرير الصفحة أو اختفاؤها من LazyVStack يهدم العرض وطبقته فقط، والمشغّل
/// هنا يكمل كما هو؛ لا يتوقف الفيديو إلا إذا أوقفه المستخدم أو حُذف.
@MainActor
final class BoardVideoPlaybackCenter: ObservableObject {

    static let shared = BoardVideoPlaybackCenter()

    @Published private(set) var activeVideoID: UUID?
    @Published private(set) var isPlaying = false
    @Published private(set) var activeFileName: String?
    /// عنوان الفيديو النشط للنافذة العائمة (مضمّن/تسجيل/مصدَّر).
    @Published private(set) var activeTitle: String?
    /// رابط ملف الفيديو النشط أياً كان مصدره.
    @Published private(set) var activeURL: URL?
    /// المستخدم فتح النافذة العائمة بنفسه: تظهر حتى لو الفيديو المضمّن
    /// ظاهر على الشاشة (مثل يوتيوب)، ولا تُغلق إلا بيده.
    @Published private(set) var floatingForced = false
    /// مركز النافذة العائمة بإحداثيات الشاشة الفيزيائية؛ nil = الموضع
    /// الافتراضي أسفل الشاشة فوق الشريط السفلي.
    @Published var floatingCenter: CGPoint?
    /// عرض النافذة العائمة؛ يُغيَّر بالسحب من زاويتها أو بزر التكبير/التصغير.
    @Published var floatingWidth: CGFloat = 320
    /// الفيديوهات الظاهرة حالياً على الشاشة (بعدّاد، فقد يظهر نفس الفيديو
    /// في قسمين معاً).
    @Published private(set) var visibleVideoIDs: Set<UUID> = []

    private var players: [UUID: AVPlayer] = [:]
    /// ترتيب آخر استعمال للمشغّلات (الأقدم أولاً) لإخلاء غير النشط.
    private var playerOrder: [UUID] = []
    private var playerFileNames: [UUID: String] = [:]
    private var playerURLs: [UUID: URL] = [:]
    /// معرّف ثابت لكل مسار ملف خارجي (تسجيل/مصدَّر) حتى يعاد استعمال
    /// نفس المشغّل بدل إنشاء واحد جديد كل مرة.
    private var urlVideoIDs: [String: UUID] = [:]
    private var endObservers: [UUID: NSObjectProtocol] = [:]
    private var statusObservations: [UUID: NSKeyValueObservation] = [:]
    private var visibilityCounts: [UUID: Int] = [:]

    private init() {}

    /// النافذة العائمة تظهر إذا فتحها المستخدم بنفسه، أو إذا خرج الفيديو
    /// النشط من الشاشة بالتمرير (السلوك الأصلي). التشغيل لا يتوقف في
    /// الحالتين إلا بيد المستخدم.
    var shouldShowMiniPlayer: Bool {
        guard let activeVideoID else { return false }
        return floatingForced || !visibleVideoIDs.contains(activeVideoID)
    }

    /// مشغّل الفيديو النشط (للمصغّر العائم، نفس المشغّل تماماً).
    var activePlayer: AVPlayer? {
        guard let activeVideoID else { return nil }
        return players[activeVideoID]
    }

    func player(forVideoID id: UUID) -> AVPlayer? {
        players[id]
    }

    /// ينشئ المشغّل مرة واحدة ويعيد نفسه دائماً، فلا يبدأ من الصفر عند
    /// إعادة بناء SwiftUI للعرض. إن تغيّر اسم الملف لنفس المعرّف يُستبدل.
    func player(for video: BoardVideo) -> AVPlayer {
        if let existing = players[video.id], playerFileNames[video.id] == video.fileName {
            touchPlayer(video.id)
            return existing
        }
        if players[video.id] != nil {
            teardownPlayer(videoID: video.id)
            if activeVideoID == video.id {
                activeFileName = video.fileName
                isPlaying = false
            }
        }

        let url = BoardVideoStore.fileURL(for: video.fileName)
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        players[video.id] = player
        playerFileNames[video.id] = video.fileName
        playerURLs[video.id] = url
        observeEnd(of: item, videoID: video.id)
        observeStatus(of: player, videoID: video.id)
        touchPlayer(video.id)
        return player
    }

    /// سقف المشغّلات المحتفظ بها: كل فيديو ظهر مرة كان يبقى بمشغّله
    /// وbuffers للأبد، فالتمرير عبر صفحات كثيرة يراكم ذاكرة حتى
    /// قتل النظام. يُخلى الأقدم غير النشط وغير الظاهر فقط؛ النشط
    /// لا يُمسّ أبداً فلا يتوقف الفيديو عند التمرير، والظاهر لا
    /// يُخلى فلا يومض. ثمنه الوحيد: فيديو قديم أُخلي يبدأ من الصفر
    /// عند عودة عمر إليه بعد أكثر من ٨ فيديوهات أخرى.
    private var evictionScheduled = false

    private func touchPlayer(_ id: UUID) {
        playerOrder.removeAll { $0 == id }
        playerOrder.append(id)
        // player(for:) يُستدعى أثناء بناء الواجهة؛ الإخلاء الفعلي
        // مؤجل لما بعد اكتمال التحديث حتى لا نهدم مشغّلاً أثناءه.
        guard players.count > 8, !evictionScheduled else { return }
        evictionScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.evictionScheduled = false
            while self.players.count > 8 {
                guard let victim = self.playerOrder.first(where: {
                    $0 != self.activeVideoID
                        && !self.visibleVideoIDs.contains($0)
                        && self.players[$0] != nil
                }) else { break }
                self.teardownPlayer(videoID: victim)
                self.urlVideoIDs = self.urlVideoIDs.filter { $0.value != victim }
            }
        }
    }

    /// نقرة على الفيديو: تشغيل، ونقرة أخرى إيقاف مؤقت، وتشغيل فيديو آخر
    /// يوقف النشط الحالي مؤقتاً (يبقى في مكانه إن عاد إليه).
    func toggle(video: BoardVideo) {
        if activeVideoID == video.id {
            if isPlaying {
                pause()
            } else {
                _ = player(for: video)
                resume()
            }
        } else {
            play(video: video)
        }
    }

    func pause() {
        guard let activeVideoID else { return }
        players[activeVideoID]?.pause()
        isPlaying = false
    }

    func resume() {
        guard let activeVideoID, let player = players[activeVideoID] else { return }
        activateAudioSession()
        seekToStartIfEnded(player)
        player.play()
        isPlaying = true
    }

    /// إيقاف نهائي: تصفير وإزالة من القاموس. يُستدعى عند حذف الفيديو.
    func stop(videoID: UUID) {
        teardownPlayer(videoID: videoID)
        if activeVideoID == videoID {
            activeVideoID = nil
            activeFileName = nil
            activeTitle = nil
            activeURL = nil
            floatingForced = false
            isPlaying = false
        }
    }

    // MARK: النافذة العائمة (مثل يوتيوب)

    /// فتح النافذة العائمة للفيديو المضمّن وتشغيله فيها بنفس المشغّل،
    /// فلا ينقطع ولا يبدأ من الصفر. تبقى ظاهرة أثناء التمرير والدراسة.
    func playFloating(video: BoardVideo) {
        floatingForced = true
        if activeVideoID == video.id {
            _ = player(for: video)
            activeFileName = video.fileName
            activeTitle = "فيديو داخل الصفحة"
            activeURL = BoardVideoStore.fileURL(for: video.fileName)
            resume()
        } else {
            play(video: video)
        }
    }

    /// تشغيل أي ملف فيديو (تسجيل شاشة، ناتج محرر...) في النافذة العائمة.
    /// هذا هو العقد الذي تستعمله التسجيلات والمحرر بدل نظام منافس.
    func playFloating(url: URL, title: String) {
        // ملف محذوف/منقول: لا مشغّل ميت يصبح «النشط» ويعلّق النافذة.
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let id = urlVideoIDs[url.path] ?? UUID()
        urlVideoIDs[url.path] = id
        floatingForced = true
        if activeVideoID == id, players[id] != nil {
            activeTitle = title
            activeURL = url
            resume()
            return
        }
        if let activeVideoID, activeVideoID != id {
            players[activeVideoID]?.pause()
        }
        if players[id] == nil {
            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            player.actionAtItemEnd = .pause
            players[id] = player
            playerURLs[id] = url
            observeEnd(of: item, videoID: id)
            observeStatus(of: player, videoID: id)
            touchPlayer(id)
        }
        guard let player = players[id] else { return }
        activeVideoID = id
        activeFileName = nil
        activeTitle = title
        activeURL = url
        activateAudioSession()
        seekToStartIfEnded(player)
        player.play()
        isPlaying = true
    }

    /// إظهار النافذة العائمة للنشط الحالي دون تغيير التشغيل.
    func openFloatingForActive() {
        guard activeVideoID != nil else { return }
        floatingForced = true
    }

    /// طلب تحرير الفيديو المضمّن في محرر الفيديو (عبر إشعار يستقبله
    /// BoardEditorView). لا يوقف التشغيل؛ المحرر يوقف الصوت عند تشغيل
    /// معاينته بيد المستخدم فقط.
    func requestEdit(video: BoardVideo) {
        NotificationCenter.default.post(
            name: .civilBoardEditVideo, object: nil,
            userInfo: ["fileName": video.fileName, "title": "فيديو داخل الصفحة"])
    }

    /// طلب تحرير ملف فيديو (تسجيل/مصدَّر) في المحرر.
    func requestEdit(url: URL, title: String) {
        NotificationCenter.default.post(
            name: .civilBoardEditVideo, object: nil,
            userInfo: ["urlPath": url.path, "title": title])
    }

    /// زر إغلاق المصغّر العائم.
    func stopActive() {
        guard let activeVideoID else { return }
        stop(videoID: activeVideoID)
    }

    /// رؤية بعدّاد: كل نسخة عرض ظاهرة تزيد، واختفاؤها ينقص. لا علاقة لها
    /// بالتشغيل إطلاقاً؛ تحدد فقط ظهور المصغّر العائم.
    func setVisible(_ id: UUID, _ visible: Bool) {
        let count = max((visibilityCounts[id] ?? 0) + (visible ? 1 : -1), 0)
        if count == 0 {
            visibilityCounts.removeValue(forKey: id)
            visibleVideoIDs.remove(id)
        } else {
            visibilityCounts[id] = count
            visibleVideoIDs.insert(id)
        }
    }

    // MARK: داخلي

    private func play(video: BoardVideo) {
        let player = player(for: video)
        if let activeVideoID, activeVideoID != video.id {
            players[activeVideoID]?.pause()
        }
        activeVideoID = video.id
        activeFileName = video.fileName
        activeTitle = "فيديو داخل الصفحة"
        activeURL = BoardVideoStore.fileURL(for: video.fileName)
        activateAudioSession()
        seekToStartIfEnded(player)
        player.play()
        isPlaying = true
    }

    private func teardownPlayer(videoID: UUID) {
        if let observer = endObservers.removeValue(forKey: videoID) {
            NotificationCenter.default.removeObserver(observer)
        }
        statusObservations.removeValue(forKey: videoID)?.invalidate()
        if let player = players.removeValue(forKey: videoID) {
            // إيقاف فقط: بحثٌ على مشغّل يُحرَّر كان مصدر سباقات،
            // وإعادة التشغيل لاحقاً تبحث للبداية عند الحاجة.
            player.pause()
            player.currentItem?.cancelPendingSeeks()
        }
        playerFileNames.removeValue(forKey: videoID)
        playerURLs.removeValue(forKey: videoID)
        playerOrder.removeAll { $0 == videoID }
    }

    private func observeEnd(of item: AVPlayerItem, videoID: UUID) {
        let observer = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // يبقى نشطاً عند النهاية؛ إعادة التشغيل تبحث للصفر.
                // (بحث فوري هنا كان يقفز بمقطع الثانية الواحدة ويهزّه.)
                if self.activeVideoID == videoID {
                    self.isPlaying = false
                }
            }
        }
        endObservers[videoID] = observer
    }

    /// يزامن isPlaying مع حالة المشغّل الفعلية (إيقاف من النظام، مقاطعة
    /// مكالمة، فشل تحميل...) حتى لا تكذب الأيقونات.
    private func observeStatus(of player: AVPlayer, videoID: UUID) {
        statusObservations[videoID] = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let playing = player.timeControlStatus == .playing
                || player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            Task { @MainActor in
                guard let self, self.activeVideoID == videoID,
                      self.players[videoID] === player else { return }
                self.isPlaying = playing
            }
        }
    }

    private func seekToStartIfEnded(_ player: AVPlayer) {
        guard let item = player.currentItem else { return }
        let duration = item.duration
        let current = player.currentTime().seconds
        guard duration.isNumeric, duration.seconds.isFinite, duration.seconds > 0,
              current.isFinite else { return }
        // عتبة متناسبة: ٠٫١ث ثابتة كانت تعيد مقطع الثانية من أوله
        // عند أي استئناف قرب نهايته فيبدو عالقاً.
        let threshold = min(0.1, duration.seconds * 0.05)
        if current >= duration.seconds - threshold {
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero,
                        completionHandler: { _ in })
        }
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }
}

// MARK: - طبقة العرض

/// يعرض AVPlayerLayer للمشغّل المعطى فقط؛ لا يملكه ولا يوقفه أبداً.
/// هدم العرض (تمرير/اختفاء صفحة) يزيل الطبقة وحدها والتشغيل يكمل في المركز.
struct BoardVideoPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var videoGravity: AVLayerVideoGravity = .resizeAspectFill

    func makeUIView(context: Context) -> BoardVideoPlayerUIView {
        let view = BoardVideoPlayerUIView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        return view
    }

    func updateUIView(_ uiView: BoardVideoPlayerUIView, context: Context) {
        // لا تستبدل المشغّل إن كان نفسه، حتى لا تومض الطبقة أو يعاد الربط.
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        if uiView.playerLayer.videoGravity != videoGravity {
            uiView.playerLayer.videoGravity = videoGravity
        }
    }

    static func dismantleUIView(_ uiView: BoardVideoPlayerUIView, coordinator: ()) {
        // عمداً لا شيء: لا إيقاف ولا تصفير ولا فكّ ارتباط بالمشغّل.
        // المشغّل ملك BoardVideoPlaybackCenter ويكمل تشغيله.
    }
}

final class BoardVideoPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    // بلا force cast: layerClass يضمن النوع، والبديل الآمن طبقة فارغة
    // بدل انهيار لو تغيّر شيء في UIKit.
    var playerLayer: AVPlayerLayer {
        (layer as? AVPlayerLayer) ?? AVPlayerLayer()
    }
}

// MARK: - فيديو تفاعلي داخل الصفحة

/// حالة رؤية/سحب لكل نسخة عرض، خارج @State حتى لا يعيد كل تمرير بناء
/// العرض؛ القيم تتغير مع كل إطار تمرير.
private final class BoardVideoViewTracker {
    var videoID: UUID?
    var lastFrame: CGRect = .zero
    var isVisible = false
    var isDragging = false
    var suppressTapUntil: Date = .distantPast
}

struct InteractiveBoardVideoView: View {

    let video: BoardVideo
    let selected: Bool
    let editable: Bool

    let onSelect: () -> Void
    let onCommit: (CGRect, Bool) -> Void
    let onDelete: () -> Void

    @ObservedObject private var center = BoardVideoPlaybackCenter.shared
    @State private var dragStartRect: CGRect?
    @State private var resizeStartRect: CGRect?
    @State private var fileExists: Bool
    @State private var tracker = BoardVideoViewTracker()

    private let minimumSide: CGFloat = 48
    private let handleSize: CGFloat = 26
    private let cornerRadius: CGFloat = 12

    init(video: BoardVideo,
         selected: Bool,
         editable: Bool,
         onSelect: @escaping () -> Void,
         onCommit: @escaping (CGRect, Bool) -> Void,
         onDelete: @escaping () -> Void) {
        self.video = video
        self.selected = selected
        self.editable = editable
        self.onSelect = onSelect
        self.onCommit = onCommit
        self.onDelete = onDelete
        _fileExists = State(initialValue: FileManager.default.fileExists(
            atPath: BoardVideoStore.fileURL(for: video.fileName).path))
    }

    private var isPlayingThis: Bool {
        center.activeVideoID == video.id && center.isPlaying
    }

    var body: some View {
        if editable {
            positionedContent.gesture(moveGesture)
        } else {
            positionedContent
        }
    }

    private var borderColor: Color {
        if editable && selected { return PagesTheme.selection }
        return Color.black.opacity(0.10)
    }

    private var borderWidth: CGFloat {
        editable && selected ? 2.5 : 1
    }

    private var contentWidth: CGFloat { BoardSafe.extent(video.w, fallback: 320) }
    private var contentHeight: CGFloat { BoardSafe.extent(video.h, fallback: 180) }

    @ViewBuilder
    private var videoSurface: some View {
        if fileExists {
            BoardVideoPlayerLayerView(player: center.player(for: video))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            placeholder
        }
    }

    private var videoStack: some View {
        ZStack {
            videoSurface
            if fileExists && !isPlayingThis {
                playIcon
            }
        }
    }

    private var borderOverlay: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .stroke(borderColor, lineWidth: borderWidth)
    }

    @ViewBuilder
    private var controlsOverlay: some View {
        if editable && selected {
            selectionControls
        }
    }

    private var framedContent: some View {
        videoStack
            .frame(width: contentWidth, height: contentHeight)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay { borderOverlay }
            .overlay { controlsOverlay }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var positionedContent: some View {
        framedContent
            // الإطار global يعكس الموضع المرئي فعلاً، بما فيه scaleEffect الصفحة
            // والتمرير؛ به نعرف إن كان الفيديو على الشاشة أم خرج منها.
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                updateVisibility(frame: frame)
            }
            .position(x: BoardSafe.coord(video.x) + contentWidth / 2,
                      y: BoardSafe.coord(video.y) + contentHeight / 2)
            .onTapGesture { handleTap() }
            .onAppear {
                recheckFile()
                if tracker.lastFrame != .zero {
                    updateVisibility(frame: tracker.lastFrame)
                }
            }
            .onDisappear {
                // اختفاء العرض يخفيه عن عدّاد الرؤية فقط؛ التشغيل لا يُمسّ إطلاقاً.
                markInvisible()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("فيديو داخل الصفحة")
            .accessibilityHint(isPlayingThis ? "انقر للإيقاف المؤقت" : "انقر للتشغيل")
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
    }

    private var placeholder: some View {
        ZStack {
            Color(uiColor: .secondarySystemBackground)
            Image(systemName: "film.badge.exclamationmark")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var playIcon: some View {
        let size = min(max(min(video.w, video.h) * 0.3, 30), 58)
        return ZStack {
            Circle().fill(Color.black.opacity(0.45))
            Image(systemName: "play.fill")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(Color.white)
                .offset(x: size * 0.04)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }

    private var selectionControls: some View {
        ZStack {
            deleteHandle.position(x: handleSize / 2, y: handleSize / 2)
            // مقابض على الفيديو المحدد نفسه (كالحذف والتحجيم)، لا شريط علوي:
            // تحرير في محرر الفيديو، وفتح النافذة العائمة مثل يوتيوب.
            if fileExists && video.w >= 120 {
                editHandle.position(x: handleSize * 1.5 + 6, y: handleSize / 2)
                floatingHandle.position(x: handleSize * 2.5 + 12, y: handleSize / 2)
            }
            resizeHandle.position(x: max(video.w - handleSize / 2, handleSize / 2),
                                  y: max(video.h - handleSize / 2, handleSize / 2))
        }
    }

    private func handleCircle(systemName: String,
                              fontSize: CGFloat,
                              weight: Font.Weight,
                              tint: Color) -> some View {
        ZStack {
            Circle().fill(Color.white)
            Circle().stroke(PagesTheme.selection, lineWidth: 2)
            Image(systemName: systemName)
                .font(.system(size: fontSize, weight: weight))
                .foregroundStyle(tint)
        }
        .frame(width: handleSize, height: handleSize)
        .contentShape(Circle())
        .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
    }

    private var editHandle: some View {
        handleCircle(systemName: "scissors", fontSize: 10,
                     weight: .semibold, tint: PagesTheme.selection)
        .highPriorityGesture(TapGesture().onEnded {
            tracker.suppressTapUntil = Date().addingTimeInterval(0.5)
            center.requestEdit(video: video)
        })
        .accessibilityLabel("تحرير الفيديو")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { center.requestEdit(video: video) }
    }

    private var floatingHandle: some View {
        handleCircle(systemName: "rectangle.on.rectangle", fontSize: 10,
                     weight: .semibold, tint: PagesTheme.selection)
        .highPriorityGesture(TapGesture().onEnded {
            tracker.suppressTapUntil = Date().addingTimeInterval(0.5)
            center.playFloating(video: video)
        })
        .accessibilityLabel("تشغيل في نافذة عائمة")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { center.playFloating(video: video) }
    }

    private var deleteHandle: some View {
        handleCircle(systemName: "xmark", fontSize: 11,
                     weight: .bold, tint: Color.red)
        // أولوية عالية حتى لا تصل النقرة لمعالج تشغيل/إيقاف الفيديو نفسه.
        .highPriorityGesture(TapGesture().onEnded {
            tracker.suppressTapUntil = Date().addingTimeInterval(0.5)
            center.stop(videoID: video.id)
            onDelete()
        })
        .accessibilityLabel("حذف الفيديو")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) {
            center.stop(videoID: video.id)
            onDelete()
        }
    }

    private var resizeHandle: some View {
        handleCircle(systemName: "arrow.up.left.and.arrow.down.right",
                     fontSize: 10, weight: .semibold,
                     tint: PagesTheme.selection)
        .highPriorityGesture(resizeGesture)
        .accessibilityLabel("تغيير حجم الفيديو")
    }

    // MARK: تفاعل

    private func handleTap() {
        guard !tracker.isDragging, Date() >= tracker.suppressTapUntil else { return }
        if editable { onSelect() }
        if fileExists { center.toggle(video: video) }
    }

    private var pageSpace: CoordinateSpace { .named(BoardPageSpace.name) }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: pageSpace)
            .onChanged { value in
                guard editable else { return }
                tracker.isDragging = true
                if dragStartRect == nil {
                    dragStartRect = video.rect
                    if !selected { onSelect() }
                }
                let start = dragStartRect ?? video.rect
                onCommit(start.offsetBy(dx: value.translation.width, dy: value.translation.height), false)
            }
            .onEnded { value in
                // امنع نقرة التشغيل/الإيقاف التي قد تصل بعد انتهاء السحب.
                tracker.suppressTapUntil = Date().addingTimeInterval(0.35)
                tracker.isDragging = false
                guard editable else { dragStartRect = nil; return }
                let start = dragStartRect ?? video.rect
                dragStartRect = nil
                onCommit(start.offsetBy(dx: value.translation.width, dy: value.translation.height), true)
            }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: pageSpace)
            .onChanged { value in
                guard editable, selected else { return }
                tracker.isDragging = true
                if resizeStartRect == nil { resizeStartRect = video.rect }
                let start = resizeStartRect ?? video.rect
                onCommit(resizedRect(from: start, pageTranslation: value.translation), false)
            }
            .onEnded { value in
                tracker.suppressTapUntil = Date().addingTimeInterval(0.35)
                tracker.isDragging = false
                guard editable, selected else { resizeStartRect = nil; return }
                let start = resizeStartRect ?? video.rect
                resizeStartRect = nil
                onCommit(resizedRect(from: start, pageTranslation: value.translation), true)
            }
    }

    /// تحجيم من المقبض السفلي مع الحفاظ على نسبة العرض/الارتفاع وتثبيت
    /// الزاوية العلوية المقابلة.
    private func resizedRect(from startRect: CGRect, pageTranslation t: CGSize) -> CGRect {
        let ratio = startRect.width / max(startRect.height, 1)
        let proposedWidth = startRect.width + t.width
        let proposedHeight = startRect.height + t.height
        let useWidth = abs(t.width) >= abs(t.height)
        var width = max(useWidth ? proposedWidth : proposedHeight * ratio, minimumSide)
        var height = width / max(ratio, 0.01)
        if height < 36 {
            height = 36
            width = height * ratio
        }
        return CGRect(x: startRect.minX, y: startRect.minY, width: width, height: height)
    }

    // MARK: رؤية

    private func updateVisibility(frame: CGRect) {
        tracker.lastFrame = frame
        if tracker.videoID != video.id {
            // أُعيد استعمال نفس العرض لفيديو آخر: صفِّر مساهمة القديم أولاً.
            if tracker.isVisible, let oldID = tracker.videoID {
                center.setVisible(oldID, false)
            }
            tracker.videoID = video.id
            tracker.isVisible = false
        }
        let visible = frame.width > 0 && frame.height > 0 && frame.intersects(windowBounds)
        if visible != tracker.isVisible {
            tracker.isVisible = visible
            center.setVisible(video.id, visible)
        }
    }

    private func markInvisible() {
        guard tracker.isVisible else { return }
        tracker.isVisible = false
        center.setVisible(tracker.videoID ?? video.id, false)
    }

    /// حدود النافذة الحالية؛ إحداثيات .global نسبية لها.
    private var windowBounds: CGRect {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return active?.keyWindow?.bounds ?? UIScreen.main.bounds
    }

    private func recheckFile() {
        let exists = FileManager.default.fileExists(
            atPath: BoardVideoStore.fileURL(for: video.fileName).path)
        if exists != fileExists { fileExists = exists }
    }
}

// MARK: - النافذة العائمة (مثل يوتيوب)

/// نافذة تشغيل عائمة بنفس مشغّل المركز تماماً فلا ينقطع التشغيل ولا
/// يبدأ من الصفر: تُسحب لأي مكان، تُصغَّر وتُكبَّر (زر أو سحب الزاوية)،
/// وتستمر عند تمرير الصفحات والدراسة، ولا تتوقف ولا تُغلق إلا بيد
/// المستخدم. تظهر إذا فتحها بنفسه أو خرج الفيديو النشط من الشاشة.
/// يضعها المستدعي في overlay يغطي الشاشة؛ هي لا تحجب اللمس إلا على
/// بطاقتها نفسها.
struct BoardVideoMiniPlayerView: View {

    @ObservedObject private var center = BoardVideoPlaybackCenter.shared
    @GestureState private var dragTranslation: CGSize = .zero
    @State private var resizeStartWidth: CGFloat?
    @State private var scrubSeconds: Double?

    var body: some View {
        GeometryReader { geometry in
            if center.shouldShowMiniPlayer, let player = center.activePlayer {
                card(player: player, in: geometry.size)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // إحداثيات فيزيائية دائماً (x=0 الحافة اليسرى) حتى مع RTL؛
        // محتوى البطاقة يعيد RTL داخلياً.
        .environment(\.layoutDirection, .leftToRight)
        .animation(.easeInOut(duration: 0.25), value: center.shouldShowMiniPlayer)
    }

    private func cardWidth(in size: CGSize) -> CGFloat {
        let available = size.width.isFinite ? max(size.width - 16, 220) : 320
        return min(BoardSafe.finite(center.floatingWidth, fallback: 320, min: 220, max: 2000),
                   available)
    }

    private func cardHeight(width: CGFloat) -> CGFloat {
        // فيديو 16:9 + شريط تحكم سفلي داخل البطاقة.
        width * 9 / 16 + 58
    }

    private func clampedCenter(in size: CGSize, width: CGFloat) -> CGPoint {
        let height: CGFloat = cardHeight(width: width)
        let fallback: CGPoint = fallbackCenter(in: size, width: width, height: height)
        let base: CGPoint = center.floatingCenter ?? fallback
        let moved = CGPoint(x: base.x + dragTranslation.width,
                            y: base.y + dragTranslation.height)
        return clampedPoint(moved, in: size, width: width, height: height)
    }

    private func clampedPoint(_ point: CGPoint, in size: CGSize,
                              width: CGFloat, height: CGFloat) -> CGPoint {
        let minX: CGFloat = width / 2 + 8
        let maxX: CGFloat = max(size.width - width / 2 - 8, minX)
        let minY: CGFloat = height / 2 + 8
        let maxY: CGFloat = max(size.height - height / 2 - 8, minY)
        return CGPoint(x: min(max(BoardSafe.coord(point.x, fallback: minX), minX), maxX),
                       y: min(max(BoardSafe.coord(point.y, fallback: minY), minY), maxY))
    }

    private func fallbackCenter(in size: CGSize,
                                width: CGFloat, height: CGFloat) -> CGPoint {
        CGPoint(x: size.width - width / 2 - 12,
                y: size.height - height / 2 - 76)
    }

    private func videoArea(player: AVPlayer, width: CGFloat) -> some View {
        BoardVideoPlayerLayerView(player: player, videoGravity: .resizeAspect)
            .frame(width: width, height: width * 9 / 16)
            .background(Color.black)
            .contentShape(Rectangle())
            .onTapGesture { togglePlayback() }
            .accessibilityLabel(center.activeTitle ?? "مشغّل الفيديو")
            .accessibilityHint(center.isPlaying ? "انقر للإيقاف المؤقت" : "انقر للتشغيل")
    }

    private func cardDragGesture(in size: CGSize,
                                 width: CGFloat,
                                 height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($dragTranslation) { value, state, _ in
                state = value.translation
            }
            .onEnded { value in
                let base: CGPoint = center.floatingCenter
                    ?? fallbackCenter(in: size, width: width, height: height)
                let moved = CGPoint(x: base.x + value.translation.width,
                                    y: base.y + value.translation.height)
                center.floatingCenter = clampedPoint(moved, in: size,
                                                     width: width, height: height)
            }
    }

    private func card(player: AVPlayer, in size: CGSize) -> some View {
        let width: CGFloat = cardWidth(in: size)
        let height: CGFloat = cardHeight(width: width)
        let position: CGPoint = clampedCenter(in: size, width: width)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(spacing: 0) {
            videoArea(player: player, width: width)
            controlRow(player: player)
                .frame(width: width, height: 58)
        }
        .frame(width: width, height: height)
        .background(.regularMaterial, in: shape)
        .clipShape(shape)
        .overlay {
            shape.stroke(Color.black.opacity(0.10), lineWidth: 1)
        }
        .overlay(alignment: .bottomTrailing) {
            resizeHandle(in: size)
        }
        .shadow(color: Color.black.opacity(0.22), radius: 14, y: 5)
        // سحب البطاقة كلها؛ الأزرار تعمل لأن السحب يحتاج ٨ نقاط حركة.
        .gesture(cardDragGesture(in: size, width: width, height: height))
        .position(position)
        .environment(\.layoutDirection, .rightToLeft)
    }

    /// كل أزرار النافذة في شريطها السفلي فقط: تشغيل/إيقاف، شريط تقدّم،
    /// تصغير/تكبير، تحرير، إغلاق (بيده فقط).
    private func circleButton(systemName: String,
                              fontSize: CGFloat,
                              foreground: Color,
                              background: Color,
                              label: String,
                              weight: Font.Weight = .semibold,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: fontSize, weight: weight))
                .foregroundStyle(foreground)
                .frame(width: 40, height: 40)
                .background(background, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var playPauseButton: some View {
        circleButton(systemName: center.isPlaying ? "pause.fill" : "play.fill",
                     fontSize: 15,
                     foreground: Color.white,
                     background: PagesTheme.accent,
                     label: center.isPlaying ? "إيقاف مؤقت" : "تشغيل") {
            togglePlayback()
        }
    }

    private var isLargeWindow: Bool { center.floatingWidth > 300 }

    private var sizeButton: some View {
        circleButton(systemName: isLargeWindow
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right",
                     fontSize: 13,
                     foreground: Color.primary,
                     background: Color(uiColor: .tertiarySystemFill),
                     label: isLargeWindow ? "تصغير النافذة" : "تكبير النافذة") {
            toggleSize()
        }
    }

    @ViewBuilder
    private var editButton: some View {
        if let url = center.activeURL {
            circleButton(systemName: "scissors",
                         fontSize: 13,
                         foreground: Color.primary,
                         background: Color(uiColor: .tertiarySystemFill),
                         label: "تحرير الفيديو") {
                center.requestEdit(url: url, title: center.activeTitle ?? "فيديو")
            }
        }
    }

    private var closeButton: some View {
        circleButton(systemName: "xmark",
                     fontSize: 13,
                     foreground: Color.primary,
                     background: Color(uiColor: .tertiarySystemFill),
                     label: "إيقاف الفيديو وإغلاق النافذة العائمة",
                     weight: .bold) {
            center.stopActive()
        }
    }

    private func controlRow(player: AVPlayer) -> some View {
        HStack(spacing: 8) {
            playPauseButton
            progressSlider(player: player)
            sizeButton
            editButton
            closeButton
        }
        .padding(.horizontal, 10)
    }

    private func scrubSlider(player: AVPlayer,
                             current: Double,
                             duration: Double) -> some View {
        // current قد يكون NaN (مدة غير محددة/ملف تالف) حتى لو كانت
        // duration منتهية؛ Slider بقيمة NaN ينهار في UIKit.
        let realDuration = duration.isFinite && duration > 0 ? duration : 0
        // مدى منزلق لا ينهار لمقطع متناهي القصر، لكن البحث مثبّت
        // داخل المدة الحقيقية وقبل نهايتها بشعرة.
        let sliderUpper = max(realDuration, 0.1)
        let safeCurrent = current.isFinite ? min(max(current, 0), sliderUpper) : 0
        let value = Binding<Double>(
            get: { scrubSeconds.map { $0.isFinite ? min(max($0, 0), sliderUpper) : safeCurrent } ?? safeCurrent },
            set: { scrubSeconds = $0.isFinite ? min(max($0, 0), sliderUpper) : safeCurrent })
        return Slider(value: value, in: 0...sliderUpper) { editing in
            if !editing, let target = scrubSeconds, target.isFinite {
                let seekTarget = min(max(target, 0), max(realDuration - 0.01, 0))
                player.currentItem?.cancelPendingSeeks()
                player.seek(to: CMTime(seconds: seekTarget,
                                       preferredTimescale: 600),
                            toleranceBefore: .zero, toleranceAfter: .zero,
                            completionHandler: { _ in })
                scrubSeconds = nil
            }
        }
        .tint(PagesTheme.accent)
        .accessibilityLabel("موضع التشغيل")
    }

    private var playingLabel: some View {
        Text(center.isPlaying ? "يعمل الآن" : "متوقف مؤقتاً")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func progressSlider(player: AVPlayer) -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let duration: Double = player.currentItem?.duration.seconds ?? 0
            let current: Double = scrubSeconds ?? player.currentTime().seconds
            if duration.isFinite && duration > 0 {
                scrubSlider(player: player, current: current, duration: duration)
            } else {
                playingLabel
            }
        }
    }

    /// مقبض زاوية سفلية لتحجيم النافذة بالسحب.
    private func resizeHandle(in size: CGSize) -> some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: 22, height: 22)
            .background(Color.black.opacity(0.35), in: Circle())
            .padding(4)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if resizeStartWidth == nil {
                            resizeStartWidth = center.floatingWidth
                        }
                        let start = resizeStartWidth ?? center.floatingWidth
                        // المقبض أسفل يسار البطاقة فيزيائياً (trailing في RTL):
                        // السحب لليسار يكبّر، ولليمين يصغّر.
                        center.floatingWidth = min(
                            max(start - value.translation.width, 220),
                            max(size.width - 16, 220))
                    }
                    .onEnded { _ in resizeStartWidth = nil }
            )
            .accessibilityLabel("تحجيم النافذة العائمة بالسحب")
    }

    private func toggleSize() {
        withAnimation(.easeInOut(duration: 0.22)) {
            center.floatingWidth = center.floatingWidth > 300 ? 240 : 520
        }
    }

    private func togglePlayback() {
        if center.isPlaying {
            center.pause()
        } else {
            center.resume()
        }
    }
}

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
            guard width > 0, height > 0 else { return fallback }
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
        return player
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
            player.pause()
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        playerFileNames.removeValue(forKey: videoID)
        playerURLs.removeValue(forKey: videoID)
    }

    private func observeEnd(of item: AVPlayerItem, videoID: UUID) {
        let observer = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // يبقى نشطاً قابلاً لإعادة التشغيل من الصفر.
                self.players[videoID]?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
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
                guard let self, self.activeVideoID == videoID else { return }
                self.isPlaying = playing
            }
        }
    }

    private func seekToStartIfEnded(_ player: AVPlayer) {
        guard let item = player.currentItem else { return }
        let duration = item.duration
        guard duration.isNumeric, duration.seconds > 0 else { return }
        if player.currentTime().seconds >= duration.seconds - 0.1 {
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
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
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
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

    private var positionedContent: some View {
        ZStack {
            if fileExists {
                BoardVideoPlayerLayerView(player: center.player(for: video))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                placeholder
            }
            if fileExists && !isPlayingThis {
                playIcon
            }
        }
        .frame(width: max(video.w, 1), height: max(video.h, 1))
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(editable && selected ? PagesTheme.selection : Color.black.opacity(0.10),
                        lineWidth: editable && selected ? 2.5 : 1)
        }
        .overlay {
            if editable && selected {
                selectionControls
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        // الإطار global يعكس الموضع المرئي فعلاً، بما فيه scaleEffect الصفحة
        // والتمرير؛ به نعرف إن كان الفيديو على الشاشة أم خرج منها.
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
            updateVisibility(frame: frame)
        }
        .position(x: video.x + video.w / 2, y: video.y + video.h / 2)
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

    private var editHandle: some View {
        ZStack {
            Circle().fill(Color.white)
            Circle().stroke(PagesTheme.selection, lineWidth: 2)
            Image(systemName: "scissors")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(PagesTheme.selection)
        }
        .frame(width: handleSize, height: handleSize)
        .contentShape(Circle())
        .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
        .highPriorityGesture(TapGesture().onEnded {
            tracker.suppressTapUntil = Date().addingTimeInterval(0.5)
            center.requestEdit(video: video)
        })
        .accessibilityLabel("تحرير الفيديو")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { center.requestEdit(video: video) }
    }

    private var floatingHandle: some View {
        ZStack {
            Circle().fill(Color.white)
            Circle().stroke(PagesTheme.selection, lineWidth: 2)
            Image(systemName: "rectangle.on.rectangle")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(PagesTheme.selection)
        }
        .frame(width: handleSize, height: handleSize)
        .contentShape(Circle())
        .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
        .highPriorityGesture(TapGesture().onEnded {
            tracker.suppressTapUntil = Date().addingTimeInterval(0.5)
            center.playFloating(video: video)
        })
        .accessibilityLabel("تشغيل في نافذة عائمة")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { center.playFloating(video: video) }
    }

    private var deleteHandle: some View {
        ZStack {
            Circle().fill(Color.white)
            Circle().stroke(PagesTheme.selection, lineWidth: 2)
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.red)
        }
        .frame(width: handleSize, height: handleSize)
        .contentShape(Circle())
        .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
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
        ZStack {
            Circle().fill(Color.white)
            Circle().stroke(PagesTheme.selection, lineWidth: 2)
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(PagesTheme.selection)
        }
        .frame(width: handleSize, height: handleSize)
        .contentShape(Circle())
        .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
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
        min(max(center.floatingWidth, 220), max(size.width - 16, 220))
    }

    private func cardHeight(width: CGFloat) -> CGFloat {
        // فيديو 16:9 + شريط تحكم سفلي داخل البطاقة.
        width * 9 / 16 + 58
    }

    private func clampedCenter(in size: CGSize, width: CGFloat) -> CGPoint {
        let height = cardHeight(width: width)
        let fallback = CGPoint(x: size.width - width / 2 - 12,
                               y: size.height - height / 2 - 76)
        let base = center.floatingCenter ?? fallback
        let moved = CGPoint(x: base.x + dragTranslation.width,
                            y: base.y + dragTranslation.height)
        return CGPoint(
            x: min(max(moved.x, width / 2 + 8), max(size.width - width / 2 - 8, width / 2 + 8)),
            y: min(max(moved.y, height / 2 + 8), max(size.height - height / 2 - 8, height / 2 + 8)))
    }

    private func card(player: AVPlayer, in size: CGSize) -> some View {
        let width = cardWidth(in: size)
        let height = cardHeight(width: width)
        let position = clampedCenter(in: size, width: width)
        return VStack(spacing: 0) {
            BoardVideoPlayerLayerView(player: player, videoGravity: .resizeAspect)
                .frame(width: width, height: width * 9 / 16)
                .background(Color.black)
                .contentShape(Rectangle())
                .onTapGesture { togglePlayback() }
                .accessibilityLabel(center.activeTitle ?? "مشغّل الفيديو")
                .accessibilityHint(center.isPlaying ? "انقر للإيقاف المؤقت" : "انقر للتشغيل")

            controlRow(player: player)
                .frame(width: width, height: 58)
        }
        .frame(width: width, height: height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.black.opacity(0.10), lineWidth: 1)
        }
        .overlay(alignment: .bottomTrailing) {
            resizeHandle(in: size)
        }
        .shadow(color: Color.black.opacity(0.22), radius: 14, y: 5)
        // سحب البطاقة كلها؛ الأزرار تعمل لأن السحب يحتاج ٨ نقاط حركة.
        .gesture(
            DragGesture(minimumDistance: 8)
                .updating($dragTranslation) { value, state, _ in
                    state = value.translation
                }
                .onEnded { value in
                    let base = center.floatingCenter
                        ?? CGPoint(x: size.width - width / 2 - 12,
                                   y: size.height - height / 2 - 76)
                    center.floatingCenter = CGPoint(
                        x: min(max(base.x + value.translation.width, width / 2 + 8),
                               max(size.width - width / 2 - 8, width / 2 + 8)),
                        y: min(max(base.y + value.translation.height, height / 2 + 8),
                               max(size.height - height / 2 - 8, height / 2 + 8)))
                }
        )
        .position(position)
        .environment(\.layoutDirection, .rightToLeft)
    }

    /// كل أزرار النافذة في شريطها السفلي فقط: تشغيل/إيقاف، شريط تقدّم،
    /// تصغير/تكبير، تحرير، إغلاق (بيده فقط).
    private func controlRow(player: AVPlayer) -> some View {
        HStack(spacing: 8) {
            Button {
                togglePlayback()
            } label: {
                Image(systemName: center.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 40, height: 40)
                    .background(PagesTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(center.isPlaying ? "إيقاف مؤقت" : "تشغيل")

            progressSlider(player: player)

            Button {
                toggleSize()
            } label: {
                Image(systemName: center.floatingWidth > 300
                      ? "arrow.down.right.and.arrow.up.left"
                      : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(Color(uiColor: .tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(center.floatingWidth > 300 ? "تصغير النافذة" : "تكبير النافذة")

            if let url = center.activeURL {
                Button {
                    center.requestEdit(url: url, title: center.activeTitle ?? "فيديو")
                } label: {
                    Image(systemName: "scissors")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                        .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("تحرير الفيديو")
            }

            Button {
                center.stopActive()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(Color(uiColor: .tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("إيقاف الفيديو وإغلاق النافذة العائمة")
        }
        .padding(.horizontal, 10)
    }

    private func progressSlider(player: AVPlayer) -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let duration = player.currentItem?.duration.seconds ?? 0
            let current = scrubSeconds ?? player.currentTime().seconds
            if duration.isFinite && duration > 0 {
                Slider(
                    value: Binding(
                        get: { min(max(current, 0), duration) },
                        set: { scrubSeconds = $0 }),
                    in: 0...duration,
                    onEditingChanged: { editing in
                        if !editing, let target = scrubSeconds {
                            player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                        toleranceBefore: .zero, toleranceAfter: .zero)
                            scrubSeconds = nil
                        }
                    })
                .tint(PagesTheme.accent)
                .accessibilityLabel("موضع التشغيل")
            } else {
                Text(center.isPlaying ? "يعمل الآن" : "متوقف مؤقتاً")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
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

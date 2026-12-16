import SwiftUI
import UIKit
import AVFoundation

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
    /// الفيديوهات الظاهرة حالياً على الشاشة (بعدّاد، فقد يظهر نفس الفيديو
    /// في قسمين معاً).
    @Published private(set) var visibleVideoIDs: Set<UUID> = []

    private var players: [UUID: AVPlayer] = [:]
    private var playerFileNames: [UUID: String] = [:]
    private var endObservers: [UUID: NSObjectProtocol] = [:]
    private var statusObservations: [UUID: NSKeyValueObservation] = [:]
    private var visibilityCounts: [UUID: Int] = [:]

    private init() {}

    /// يظهر المصغّر العائم فقط عندما الفيديو النشط خارج الشاشة.
    var shouldShowMiniPlayer: Bool {
        guard let activeVideoID else { return false }
        return !visibleVideoIDs.contains(activeVideoID)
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

        let item = AVPlayerItem(url: BoardVideoStore.fileURL(for: video.fileName))
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        players[video.id] = player
        playerFileNames[video.id] = video.fileName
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
            isPlaying = false
        }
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
            resizeHandle.position(x: max(video.w - handleSize / 2, handleSize / 2),
                                  y: max(video.h - handleSize / 2, handleSize / 2))
        }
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

// MARK: - المصغّر العائم

/// بطاقة عائمة تظهر عندما الفيديو النشط خارج الشاشة، بنفس المشغّل تماماً
/// فلا ينقطع التشغيل ولا يبدأ من الصفر. يضعها المستدعي فوق الشريط السفلي.
struct BoardVideoMiniPlayerView: View {

    @ObservedObject private var center = BoardVideoPlaybackCenter.shared

    var body: some View {
        Group {
            if center.shouldShowMiniPlayer, let player = center.activePlayer {
                card(player: player)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: center.shouldShowMiniPlayer)
    }

    private func card(player: AVPlayer) -> some View {
        HStack(spacing: 12) {
            BoardVideoPlayerLayerView(player: player, videoGravity: .resizeAspect)
                .frame(width: 128, height: 72)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { togglePlayback() }

            VStack(alignment: .leading, spacing: 2) {
                Text("مشغّل الفيديو")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(center.isPlaying ? "يعمل الآن" : "متوقف مؤقتاً")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Button {
                togglePlayback()
            } label: {
                Image(systemName: center.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 44, height: 44)
                    .background(PagesTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(center.isPlaying ? "إيقاف مؤقت" : "تشغيل")

            Button {
                center.stopActive()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(Color(uiColor: .tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("إيقاف الفيديو وإغلاق المصغّر")
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.black.opacity(0.08), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.18), radius: 12, y: 4)
        .frame(maxWidth: 520)
    }

    private func togglePlayback() {
        if center.isPlaying {
            center.pause()
        } else {
            center.resume()
        }
    }
}

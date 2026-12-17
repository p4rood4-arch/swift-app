import SwiftUI
import UniformTypeIdentifiers
import UIKit
import WebKit
import PhotosUI
import ReplayKit
import AVKit
import AVFoundation
import VisionKit

// MARK: - YouTube

/// Media helpers: YouTube links and embedded playback, video and image
/// import, and document picking for lesson media.
enum YouTubeLink {
    static var homeURL: URL? { URL(string: "https://m.youtube.com") }
    static func searchURL(for query: String) -> URL? {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "https://m.youtube.com/results?search_query=\(encoded)")
    }
}

struct YouTubeContainerView: UIViewRepresentable {
    let url: URL?
    static let inWindowFullscreenJS = #"""
    (function () {
      if (window.__cbFS) return; window.__cbFS = true;
      var cur = null;
      var st = document.createElement('style');
      st.textContent =
        '.__cb_fs{position:fixed!important;top:0!important;left:0!important;right:0!important;bottom:0!important;' +
        'width:100%!important;height:100%!important;max-width:none!important;max-height:none!important;' +
        'margin:0!important;z-index:2147483647!important;background:#000!important;}' +
        '.__cb_fs video,.__cb_fs .html5-video-container{position:absolute!important;top:0!important;left:0!important;' +
        'width:100%!important;height:100%!important;max-width:none!important;max-height:none!important;margin:0!important;' +
        'transform:none!important;object-fit:cover!important;}' +
        '.__cb_anc{transform:none!important;contain:none!important;filter:none!important;overflow:visible!important;' +
        'perspective:none!important;will-change:auto!important;}' +
        'html.__cb_root,html.__cb_root body{overflow:hidden!important;}' +
        'html.__cb_watch,html.__cb_watch body{overflow:hidden!important;background:#000!important;margin:0!important;}' +
        'html.__cb_watch #movie_player,html.__cb_watch .html5-video-player,html.__cb_watch ytm-player,html.__cb_watch #player-container-id{' +
        'position:fixed!important;top:0!important;left:0!important;right:0!important;bottom:0!important;' +
        'width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;margin:0!important;z-index:2147483646!important;background:#000!important;}' +
        'html.__cb_watch video,html.__cb_watch .html5-video-container{position:absolute!important;top:0!important;left:0!important;' +
        'width:100%!important;height:100%!important;max-width:none!important;max-height:none!important;margin:0!important;transform:none!important;object-fit:cover!important;}';
      (document.head || document.documentElement).appendChild(st);
      function fire(el) { ['fullscreenchange', 'webkitfullscreenchange'].forEach(function (n) { document.dispatchEvent(new Event(n, { bubbles: true })); if (el) el.dispatchEvent(new Event(n, { bubbles: true })); }); window.dispatchEvent(new Event('resize')); }
      var touched = []; var fitTimer = null;
      function force(n) { if (!n || !n.style) return; var s = n.style; ['position:absolute', 'top:0', 'left:0', 'right:auto', 'bottom:auto', 'width:100%', 'height:100%', 'max-width:none', 'max-height:none', 'min-width:0', 'min-height:0', 'margin:0', 'transform:none', 'object-fit:cover'].forEach(function (d) { var p = d.split(':'); s.setProperty(p[0], p[1], 'important'); }); if (touched.indexOf(n) < 0) touched.push(n); }
      function fit() { if (!cur) return; var list = cur.querySelectorAll('video, .html5-video-container'); for (var i = 0; i < list.length; i++) force(list[i]); }
      function unfit() { for (var i = 0; i < touched.length; i++) { var s = touched[i].style; ['position', 'top', 'left', 'right', 'bottom', 'width', 'height', 'max-width', 'max-height', 'min-width', 'min-height', 'margin', 'transform', 'object-fit'].forEach(function (p) { s.removeProperty(p); }); } touched = []; if (fitTimer) { clearInterval(fitTimer); fitTimer = null; } }
      window.__cbFit = function () { fit(); var isWatch = !window.__cbBrowse && window.innerWidth > window.innerHeight && /\/(watch|shorts|live)/.test(location.pathname) && !!document.querySelector('video'); document.documentElement.classList.toggle('__cb_watch', isWatch); var v = document.querySelector('video'); if (v && !cur) { v.style.setProperty('width', '100%', 'important'); v.style.setProperty('height', '100%', 'important'); v.style.setProperty('object-fit', 'cover', 'important'); } };
      setInterval(function () { window.__cbFit(); }, 600);
      window.addEventListener('resize', function () { window.__cbFit(); });
      if (window.visualViewport) window.visualViewport.addEventListener('resize', function () { window.__cbFit(); });
      function enter(el) { if (cur) exit(); cur = el; el.classList.add('__cb_fs'); fit(); if (!fitTimer) fitTimer = setInterval(fit, 250); for (var a = el.parentElement; a; a = a.parentElement) a.classList.add('__cb_anc'); document.documentElement.classList.add('__cb_root'); fire(el); return Promise.resolve(); }
      function exit() { if (!cur) return Promise.resolve(); var el = cur; cur = null; unfit(); el.classList.remove('__cb_fs'); var anc = document.querySelectorAll('.__cb_anc'); for (var i = 0; i < anc.length; i++) anc[i].classList.remove('__cb_anc'); document.documentElement.classList.remove('__cb_root'); fire(el); return Promise.resolve(); }
      function def(obj, name, getter) { try { Object.defineProperty(obj, name, { get: getter, configurable: true }); } catch (e) {} }
      Element.prototype.requestFullscreen = function () { return enter(this); };
      Element.prototype.webkitRequestFullscreen = Element.prototype.requestFullscreen;
      Element.prototype.webkitRequestFullScreen = Element.prototype.requestFullscreen;
      document.exitFullscreen = exit; document.webkitExitFullscreen = exit; document.webkitCancelFullScreen = exit;
      def(document, 'fullscreenEnabled', function () { return true; }); def(document, 'webkitFullscreenEnabled', function () { return true; });
      def(document, 'fullscreenElement', function () { return cur; }); def(document, 'webkitFullscreenElement', function () { return cur; }); def(document, 'webkitCurrentFullScreenElement', function () { return cur; });
      def(document, 'webkitIsFullScreen', function () { return !!cur; });
      HTMLVideoElement.prototype.webkitEnterFullscreen = function () { var box = this.closest('#movie_player, .html5-video-player') || this.parentElement || this; return enter(box); };
      HTMLVideoElement.prototype.webkitExitFullscreen = exit;
    })();
    """#
    func makeUIView(context: Context) -> WKWebView { YouTubeSession.shared.webView }
    func updateUIView(_ webView: WKWebView, context: Context) {
        // الفيديو يملأ النافذة دائماً: نثبّت حجم الـ WebView على حجم الحاوية الحالي.
        if let superview = webView.superview, superview.bounds.size != .zero, webView.frame != superview.bounds {
            webView.frame = superview.bounds
        }
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: WKWebView, context: Context) -> CGSize? {
        let size = CGSize(width: proposal.width ?? 350, height: proposal.height ?? 197)
        if uiView.frame.size != size { uiView.frame = CGRect(origin: .zero, size: size) }
        return size
    }
}

@MainActor
final class YouTubeSession: NSObject, WKScriptMessageHandler {
    static let shared = YouTubeSession()
    private enum Key { static let url = "CivilBoard.YT.URL"; static let time = "CivilBoard.YT.Time"; static let offX = "CivilBoard.YT.OffsetX"; static let offY = "CivilBoard.YT.OffsetY"; static let scale = "CivilBoard.YT.Scale" }
    private static let stateJS = #"""
    (function () {
      if (window.__cbState) return; window.__cbState = true;
      function report() { try { var v = document.querySelector('video'); window.webkit.messageHandlers.ytstate.postMessage({ url: location.href, t: v ? v.currentTime : 0, hasVideo: !!v }); } catch (e) {} }
      function maxQuality() { try { var p = document.getElementById('movie_player'); if (!p || !p.getAvailableQualityLevels) return; var levels = p.getAvailableQualityLevels() || []; var best = null; for (var i = 0; i < levels.length; i++) { if (levels[i] !== 'auto') { best = levels[i]; break; } } if (!best) return; if (p.getPlaybackQuality && p.getPlaybackQuality() === best) return; if (p.setPlaybackQualityRange) p.setPlaybackQualityRange(best, best); if (p.setPlaybackQuality) p.setPlaybackQuality(best); } catch (e) {} }
      setInterval(report, 2000); setInterval(maxQuality, 1500); document.addEventListener('visibilitychange', report); window.addEventListener('pagehide', report);
    })();
    """#
    lazy var webView: WKWebView = {
        // مخزن بيانات افتراضي دائم ومشترك: كوكيز تسجيل دخول يوتيوب تبقى بعد إغلاق التطبيق،
        // ولا يوجد في التطبيق أي مسح للكوكيز/البيانات. نفس الـ WebView الوحيد يُعاد استخدامه دائماً.
        let config = WKWebViewConfiguration(); config.websiteDataStore = .default(); config.allowsInlineMediaPlayback = true; config.mediaTypesRequiringUserActionForPlayback = []; config.allowsPictureInPictureMediaPlayback = true; config.preferences.isElementFullscreenEnabled = false; config.applicationNameForUserAgent = "Version/17.4 Mobile/15E148 Safari/604.1"
        let ucc = config.userContentController; ucc.add(WeakScriptHandler(self), name: "ytstate")
        ucc.addUserScript(WKUserScript(source: YouTubeContainerView.inWindowFullscreenJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.addUserScript(WKUserScript(source: Self.stateJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let wv = WKWebView(frame: .zero, configuration: config); wv.isOpaque = true; wv.backgroundColor = .black; wv.scrollView.backgroundColor = .black; wv.scrollView.bounces = false; wv.scrollView.contentInsetAdjustmentBehavior = .never; wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]; wv.allowsBackForwardNavigationGestures = true
        if let url = startURL() { wv.load(URLRequest(url: url)) }; return wv
    }()
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let urlString = body["url"] as? String else { return }
        let t = (body["t"] as? Double) ?? 0; let hasVideo = (body["hasVideo"] as? Bool) ?? false
        Task { @MainActor in let d = UserDefaults.standard; d.set(urlString, forKey: Key.url); if hasVideo, urlString.contains("/watch") || urlString.contains("/shorts") { d.set(t, forKey: Key.time) } else { d.set(0.0, forKey: Key.time) } }
    }
    func startURL() -> URL? {
        let d = UserDefaults.standard; guard let saved = d.string(forKey: Key.url), var comps = URLComponents(string: saved), (comps.host ?? "").contains("youtube.com") else { return YouTubeLink.homeURL }
        let savedTime = d.double(forKey: Key.time); let t = savedTime.isFinite ? Int(min(max(savedTime, 0), 86_400)) : 0; if t > 2, (comps.path.hasPrefix("/watch")) { var items = (comps.queryItems ?? []).filter { $0.name != "t" && $0.name != "start" }; items.append(URLQueryItem(name: "t", value: "\(t)s")); comps.queryItems = items }
        return comps.url ?? YouTubeLink.homeURL
    }
    func refreshLayout() { webView.setNeedsLayout(); webView.layoutIfNeeded(); webView.evaluateJavaScript("window.dispatchEvent(new Event('resize')); if (window.__cbFit) window.__cbFit();", completionHandler: nil) }
    func pause() { webView.evaluateJavaScript("var v=document.querySelector('video'); if(v){v.pause();}", completionHandler: nil) }
    func search(query: String) { if let url = YouTubeLink.searchURL(for: query) { webView.load(URLRequest(url: url)) } }
    /// وضع التصفح: صفحة يوتيوب الرئيسية للتصفح والبحث (تسجيل الدخول محفوظ)،
    /// دون إجبار الفيديو على ملء النافذة. النقر على مقطع يشغّله داخل النافذة.
    func browseHome() {
        webView.evaluateJavaScript("window.__cbBrowse = true; if (window.__cbFit) window.__cbFit();", completionHandler: nil)
        if let url = YouTubeLink.homeURL { webView.load(URLRequest(url: url)) }
    }
    func setBrowseMode(_ browse: Bool) {
        webView.evaluateJavaScript("window.__cbBrowse = \(browse ? "true" : "false"); if (window.__cbFit) window.__cbFit(); window.dispatchEvent(new Event('resize'));", completionHandler: nil)
    }
    nonisolated static func loadOffset() -> CGSize { let d = UserDefaults.standard; let x = d.double(forKey: Key.offX); let y = d.double(forKey: Key.offY); return CGSize(width: x.isFinite ? x : 0, height: y.isFinite ? y : 0) }
    nonisolated static func loadScale() -> CGFloat { let v = UserDefaults.standard.double(forKey: Key.scale); return v.isFinite && v > 0 ? CGFloat(min(v, 10)) : 1.0 }
    nonisolated static func saveWindow(offset: CGSize, scale: CGFloat) { let d = UserDefaults.standard; d.set(Double(offset.width), forKey: Key.offX); d.set(Double(offset.height), forKey: Key.offY); d.set(Double(scale), forKey: Key.scale) }
}

@MainActor
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.userContentController(c, didReceive: m) }
}

struct FloatingYouTubeView: View {
    @Binding var isPresented: Bool
    @State private var offset = YouTubeSession.loadOffset()
    @GestureState private var dragTranslation: CGSize = .zero
    @State private var scale: CGFloat = YouTubeSession.loadScale()
    @GestureState private var resizeTranslation: CGFloat = 0
    @State private var showSearch = false
    @State private var searchQuery = ""
    @State private var minimized = false
    @State private var browseMode = false
    @State private var savedOffset: CGSize?
    @State private var savedScale: CGFloat?
    private let baseWidth: CGFloat = 350
    private let topBarHeight: CGFloat = 32

    var body: some View {
        if isPresented {
            GeometryReader { geo in
                // العرض محصور داخل الشاشة، والفيديو يملأ هذا العرض بالكامل دائماً.
                let maxScale = max(min(geo.size.width / baseWidth, (geo.size.height - topBarHeight) / (baseWidth * 9 / 16)), 0.5)
                // الإطار من المقياس المثبّت فقط؛ أثناء سحب تغيير الحجم لا يتغير الإطار
                // (فلا يُعاد تحجيم WKWebView لكل إطار) بل scaleEffect حي فقط.
                let committedScale = min(max(scale, 0.5), maxScale)
                let liveScale = min(max(scale + resizeTranslation, 0.5), maxScale)
                let liveVisualScale: CGFloat = (minimized || browseMode || resizeTranslation == 0) ? 1 : liveScale / committedScale
                // مصغّرة: مشغّل صغير في الزاوية والفيديو يعمل. تصفح: نافذة طويلة لتصفح يوتيوب.
                let width = max(minimized ? min(230, geo.size.width - 16) : (browseMode ? min(max(baseWidth * committedScale, 520), geo.size.width - 16) : baseWidth * committedScale), 1)
                let contentHeight = max(browseMode ? min(geo.size.height - topBarHeight - 16, 760) : width * 9 / 16, 1)
                let height = contentHeight + topBarHeight
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.gray).padding(.leading, 8).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                .updating($resizeTranslation) { value, state, transaction in
                                    transaction.animation = nil
                                    state = -value.translation.width / 200
                                }
                                .onEnded { value in
                                    scale = min(max(scale + (-value.translation.width / 200), 0.5), maxScale)
                                    let newW = baseWidth * scale
                                    let newH = newW * 9 / 16 + topBarHeight
                                    // تثبيت الزاوية السفلية اليمنى (مرساة scaleEffect الحي)
                                    // حتى لا تقفز النافذة عند انتهاء السحب.
                                    var proposed = offset
                                    if !minimized && !browseMode {
                                        proposed = CGSize(width: offset.width + (width - newW) / 2,
                                                          height: offset.height + (height - newH) / 2)
                                    }
                                    offset = clamped(proposed, containerSize: geo.size, windowSize: CGSize(width: newW, height: newH))
                                    YouTubeSession.saveWindow(offset: offset, scale: scale)
                                    YouTubeSession.shared.refreshLayout()
                                })
                        Spacer()
                        Button {
                            // تصفح يوتيوب: النافذة تكبر طولياً وتفتح الرئيسية، والنقر على مقطع يشغّله.
                            minimized = false
                            browseMode = true
                            offset = .zero
                            YouTubeSession.shared.browseHome()
                            YouTubeSession.shared.refreshLayout()
                        } label: { Image(systemName: "safari").font(.system(size: 14)).foregroundStyle(browseMode ? Color.accentColor : Color.gray) }
                        .accessibilityLabel("تصفح يوتيوب")
                        Button {
                            if minimized {
                                minimized = false
                                if let savedScale { scale = savedScale }
                                if let savedOffset { offset = savedOffset }
                                YouTubeSession.shared.setBrowseMode(browseMode)
                            } else {
                                savedScale = scale; savedOffset = offset
                                browseMode = false
                                minimized = true
                                YouTubeSession.shared.setBrowseMode(false)
                                // إلى الزاوية السفلية: الفيديو يبقى يعمل صغيراً.
                                let miniW = max(min(230, geo.size.width - 16), 1)
                                let miniH = miniW * 9 / 16 + topBarHeight
                                offset = CGSize(width: max(0, (geo.size.width - miniW) / 2 - 10), height: max(0, (geo.size.height - miniH) / 2 - 10))
                            }
                            YouTubeSession.shared.refreshLayout()
                        } label: { Image(systemName: minimized ? "arrow.up.left.and.arrow.down.right" : "minus.rectangle").font(.system(size: 14)).foregroundStyle(.gray) }
                        .accessibilityLabel(minimized ? "تكبير الفيديو" : "تصغير الفيديو")
                        Button { showSearch = true } label: { Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(.gray) }
                        Capsule().fill(Color.gray.opacity(0.5)).frame(width: 40, height: 4)
                        Spacer()
                        Button { YouTubeSession.shared.pause(); isPresented = false } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.gray) }.padding(.trailing, 8)
                    }
                    .frame(height: topBarHeight).background(Color(uiColor: .secondarySystemBackground)).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1)
                        .updating($dragTranslation) { value, state, transaction in
                            // GestureState + إلغاء الأنيميشن: تتبّع 1:1 بلا اهتزاز ولا إعادة بناء ثقيلة.
                            transaction.animation = nil
                            state = value.translation
                        }
                        .onEnded { value in
                            offset = clamped(CGSize(width: offset.width + value.translation.width, height: offset.height + value.translation.height), containerSize: geo.size, windowSize: CGSize(width: width, height: height))
                            YouTubeSession.saveWindow(offset: offset, scale: scale)
                        })
                    YouTubeContainerView(url: YouTubeLink.homeURL)
                        .frame(width: width, height: contentHeight)
                        .clipped()
                        .background(Color.black)
                }
                .frame(width: width, height: height).clipShape(RoundedRectangle(cornerRadius: 12))
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.black).shadow(color: .black.opacity(0.3), radius: 10, y: 5))
                // مقبض تغيير الحجم أعلى اليسار: المرساة أسفل اليمين فيتبع المقبض الإصبع.
                .scaleEffect(liveVisualScale, anchor: UnitPoint(x: 1, y: 1))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                .offset(x: offset.width + dragTranslation.width, y: offset.height + dragTranslation.height)
                .transaction { $0.animation = nil }
                .onAppear {
                    offset = clamped(offset, containerSize: geo.size, windowSize: CGSize(width: width, height: height))
                    YouTubeSession.shared.refreshLayout()
                }
            }
            .environment(\.layoutDirection, .leftToRight).transition(.opacity)
            .onReceive(NotificationCenter.default.publisher(for: .civilBoardYouTubeControl)) { note in
                let action = note.userInfo?["action"] as? String ?? ""
                switch action {
                case "minimize": minimized = true; browseMode = false; YouTubeSession.shared.setBrowseMode(false)
                case "restore", "open": minimized = false
                case "browse": minimized = false; browseMode = true; YouTubeSession.shared.setBrowseMode(true); YouTubeSession.shared.browseHome()
                case "search":
                    minimized = false; browseMode = true; YouTubeSession.shared.setBrowseMode(true)
                    if let q = note.userInfo?["query"] as? String, !q.isEmpty { YouTubeSession.shared.search(query: q) }
                case "pause": YouTubeSession.shared.pause()
                case "close": YouTubeSession.shared.pause(); isPresented = false
                default: break
                }
                YouTubeSession.shared.refreshLayout()
            }
            .overlay {
                if showSearch {
                    VStack(spacing: 0) {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.gray)
                            Text(searchQuery.isEmpty ? "اكتب كلمة البحث" : searchQuery).font(.system(size: 20)).foregroundStyle(searchQuery.isEmpty ? Color.gray : Color.black).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12).background(Color.white)
                        GlobalKeyboardView(text: $searchQuery, title: "البحث في يوتيوب") { if !searchQuery.isEmpty { minimized = false; browseMode = true; YouTubeSession.shared.setBrowseMode(true); YouTubeSession.shared.search(query: searchQuery) }; showSearch = false; searchQuery = "" } }.zIndex(200)
                }
            }
        }
    }
    private func clamped(_ proposed: CGSize, containerSize: CGSize, windowSize: CGSize) -> CGSize {
        let maxX = max(0, (containerSize.width - windowSize.width) / 2)
        let maxY = max(0, (containerSize.height - windowSize.height) / 2)
        return CGSize(width: min(max(proposed.width, -maxX), maxX), height: min(max(proposed.height, -maxY), maxY))
    }
}

// MARK: - Camera & Photos
struct BoardDocumentScanner: UIViewControllerRepresentable {
    let onScan: ([UIImage]) -> Void; let onCancel: () -> Void
    func makeUIViewController(context: Context) -> UIViewController {
        // تقديم الماسح على جهاز لا يدعمه ينهار/يفشل بشدة؛ إلغاء آمن.
        guard VNDocumentCameraViewController.isSupported else {
            let cancel = onCancel
            DispatchQueue.main.async { cancel() }
            return UIViewController()
        }
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = context.coordinator
        return scanner
    }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan, onCancel: onCancel) }
    class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onScan: ([UIImage]) -> Void; let onCancel: () -> Void
        init(onScan: @escaping ([UIImage]) -> Void, onCancel: @escaping () -> Void) { self.onScan = onScan; self.onCancel = onCancel }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) { var images: [UIImage] = []; for i in 0..<min(scan.pageCount, 200) { images.append(scan.imageOfPage(at: i).boardCappedForStorage()) }; onScan(images); controller.dismiss(animated: true) }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onCancel(); controller.dismiss(animated: true) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { onCancel(); controller.dismiss(animated: true) }
    }
}

struct BoardPhotoImporter: UIViewControllerRepresentable {
    let onPick: (UIImage) -> Void; var onReject: () -> Void = {}
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared()); configuration.filter = .images; configuration.selectionLimit = 1; configuration.preferredAssetRepresentationMode = .current
        let controller = PHPickerViewController(configuration: configuration); controller.delegate = context.coordinator; return controller
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onReject: onReject) }
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onPick: (UIImage) -> Void; private let onReject: () -> Void
        init(onPick: @escaping (UIImage) -> Void, onReject: @escaping () -> Void) { self.onPick = onPick; self.onReject = onReject }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true); guard let provider = results.first?.itemProvider else { return }
            let pngType = UTType.png.identifier
            let handler = onPick; let reject = onReject
            guard provider.hasItemConformingToTypeIdentifier(pngType) else {
                guard provider.canLoadObject(ofClass: UIImage.self) else { DispatchQueue.main.async { reject() }; return }
                provider.loadObject(ofClass: UIImage.self) { object, _ in DispatchQueue.main.async { guard let image = object as? UIImage else { reject(); return }; handler(image) } }
                return
            }
            provider.loadDataRepresentation(forTypeIdentifier: pngType) { data, _ in DispatchQueue.main.async { guard let data, let image = UIImage(data: data) else { reject(); return }; handler(image) } }
        }
    }
}

struct BoardCameraCapture: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void
    
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        // بلا كاميرا متاحة (جهاز مقيّد) تقديم منتقي الكاميرا ينهار؛
        // البديل الآمن مكتبة الصور بنفس callback.
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            picker.sourceType = .camera
            picker.cameraCaptureMode = .photo
            picker.cameraDevice = .rear
        } else {
            picker.sourceType = .photoLibrary
        }
        picker.mediaTypes = [UTType.image.identifier]
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onCapture: onCapture, onCancel: onCancel) }
    
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onCapture: (UIImage) -> Void
        private let onCancel: () -> Void
        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) { self.onCapture = onCapture; self.onCancel = onCancel }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { onCapture(image) } else { onCancel() }
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onCancel() }
    }
}

// MARK: - Screen Recording
struct ScreenRecording: Identifiable, Equatable {
    let url: URL; let createdAt: Date; let fileSize: Int64
    var id: URL { url }
    var displayName: String { url.deletingPathExtension().lastPathComponent }
    var sizeDescription: String { ByteCountFormatter.string(fromByteCount: max(fileSize, 0), countStyle: .file) }
    // منسّق واحد مشترك: إنشاء DateFormatter عند كل رسم صف كان يكلّف
    // ويعيد بناء النصوص أثناء التمرير فيبدو الصف مهتزاً.
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ar")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
    var dateDescription: String { Self.dateFormatter.string(from: createdAt) }
}

/// مقبض إلغاء جلسة تصدير القص. onCancel في withTaskCancellationHandler
/// ‏@Sendable ويُستدعى من خيط الإلغاء، بينما AVAssetExportSession غير
/// Sendable فالتقاطها مباشرة تحذير. هذا الصندوق هو الواجهة الوحيدة
/// العابرة للخيوط: الحالة كلها تحت قفل، والجلسة لا تُعدَّل بعد إنشاء
/// الصندوق، والعملية الوحيدة من خارج عزل الخيط الرئيسي هي
/// cancelExport مرة واحدة بعد بدء التصدير فعلاً؛ إلغاء يصل قبل البدء
/// يُسجَّل ويمنع البدء بدل إلغاء جلسة لم تعمل بعد.
private final class BoardExportCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private let session: AVAssetExportSession
    private var started = false
    private var cancelRequested = false

    init(session: AVAssetExportSession) { self.session = session }

    /// يعيد false إن وصل الإلغاء قبل بدء التصدير فلا يبدأ أصلاً.
    func begin() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelRequested { return false }
        started = true
        return true
    }

    func cancel() {
        lock.lock()
        let shouldCancelSession = started && !cancelRequested
        cancelRequested = true
        lock.unlock()
        if shouldCancelSession { session.cancelExport() }
    }
}

@MainActor
final class ScreenRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isBusy = false
    @Published private(set) var recordings: [ScreenRecording] = []
    @Published var microphoneEnabled = true
    @Published var errorMessage: String?
    /// تصدير قص واحد فقط في كل مرة: إغلاق الورقة وإعادة فتحها أثناء
    /// التصدير كان يطلق تصديراً ثانياً على نفس الملف/الاسم فيتصادمان.
    @Published private(set) var isExportingClip = false
    private(set) var exportingSourcePath: String?
    private let folderName = "CivilBoard/Recordings"
    
    init() { createFolderIfNeeded(); reload(); isRecording = RPScreenRecorder.shared().isRecording }
    private var folderURL: URL { (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory).appendingPathComponent(folderName, isDirectory: true) }
    private func createFolderIfNeeded() { try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true) }
    private func newRecordingURL() -> URL { let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd-HHmmss"; let name = "CivilBoard-\(formatter.string(from: Date()))"; return folderURL.appendingPathComponent(name).appendingPathExtension("mp4") }
    
    func reload() {
        createFolderIfNeeded()
        let manager = FileManager.default
        let urls = (try? manager.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles])) ?? []
        let fresh = urls
            .filter { ["mp4", "mov"].contains($0.pathExtension.lowercased()) }
            .map { url -> ScreenRecording in
                let values = try? url.resourceValues(
                    forKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey])
                // لا Date() احتياطياً: تاريخ يتغير عند كل تحديث كان
                // يعيد ترتيب الصفوف ويهزّ القائمة. تاريخ ثابت دائماً.
                let date = values?.creationDate ?? values?.contentModificationDate ?? .distantPast
                return ScreenRecording(url: url, createdAt: date,
                                       fileSize: Int64(max(values?.fileSize ?? 0, 0)))
            }
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                return $0.url.path < $1.url.path
            }
        // لا نستبدل المصفوفة إن لم يتغير شيء، فلا إعادة بناء/اهتزاز.
        if fresh != recordings { recordings = fresh }
    }
    
    func deleteRecording(_ recording: ScreenRecording) {
        // لا حذف لملف يُصدَّر منه الآن، ولا ترك مشغّل عائم على ملف محذوف.
        guard exportingSourcePath != recording.url.path else {
            errorMessage = "انتظر انتهاء قص هذا المقطع قبل حذفه."
            return
        }
        if BoardVideoPlaybackCenter.shared.activeURL?.path == recording.url.path {
            BoardVideoPlaybackCenter.shared.stopActive()
        }
        try? FileManager.default.removeItem(at: recording.url)
        reload()
    }
    
    func startRecording() {
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else { errorMessage = "تسجيل الشاشة غير متاح الآن على هذا الجهاز."; return }
        guard !recorder.isRecording, !isBusy else { return }
        isBusy = true
        if microphoneEnabled {
            Task { @MainActor in
                let granted = await Self.requestMicrophonePermission()
                if !granted { self.isBusy = false; self.errorMessage = "إذن المايكروفون مرفوض. فعّله من الإعدادات > الخصوصية > المايكروفون."; return }
                self.configureAudioSession(); self.beginScreenRecording()
            }
            return
        }
        beginScreenRecording()
    }
    
    private static func requestMicrophonePermission() async -> Bool { await withCheckedContinuation { cont in AVAudioApplication.requestRecordPermission { cont.resume(returning: $0) } } }
    private func configureAudioSession() { do { let session = AVAudioSession.sharedInstance(); try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers]); try session.setActive(true); if let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) { try session.setPreferredInput(builtIn); if let front = builtIn.dataSources?.first(where: { $0.orientation == .front }) ?? builtIn.dataSources?.first { try? front.setPreferredPolarPattern(.omnidirectional); try builtIn.setPreferredDataSource(front) } } } catch { print("Failed to set audio session: \(error)") } }
    func showMicrophoneModes() { AVCaptureDevice.showSystemUserInterface(.microphoneModes) }
    private func beginScreenRecording() {
        let recorder = RPScreenRecorder.shared(); recorder.isMicrophoneEnabled = microphoneEnabled
        recorder.startRecording { [weak self] error in
            Task { @MainActor in guard let self else { return }; self.isBusy = false; if let error { self.isRecording = false; self.errorMessage = error.localizedDescription } else { self.isRecording = true } }
        }
    }
    func stopRecording() {
        let recorder = RPScreenRecorder.shared(); guard recorder.isRecording, !isBusy else { return }
        isBusy = true; createFolderIfNeeded(); let outputURL = newRecordingURL()
        recorder.stopRecording(withOutput: outputURL) { [weak self] error in
            Task { @MainActor in guard let self else { return }; self.isBusy = false; self.isRecording = false; try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation); if let error { self.errorMessage = error.localizedDescription } else if self.microphoneEnabled { let asset = AVURLAsset(url: outputURL); if let tracks = try? await asset.loadTracks(withMediaType: .audio), tracks.isEmpty { self.errorMessage = "تم الحفظ لكن المقطع لا يحتوي مسار صوت." } }; self.reload() }
        }
    }
    func toggleRecording() { if isRecording { stopRecording() } else { startRecording() } }
}

/// عنصر ورقة بهوية ثابتة: تقديم الورقة بـ item بدل Bool+URL منفصلين
/// يمنع ورقة فارغة/مهتزة عند إعادة الفتح لنفس الملف.
private struct RecordingSheetItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

struct RecordingLibraryView: View {
    @ObservedObject var recorder: ScreenRecorder
    @Environment(\.dismiss) private var dismiss
    @State private var playerItem: RecordingSheetItem?
    @State private var shareItem: RecordingSheetItem?

    var body: some View {
        NavigationStack {
            List {
                if let error = recorder.errorMessage {
                    Section {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                                .frame(width: 24, height: 24)
                            Text(error)
                                .font(.footnote)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button {
                                recorder.errorMessage = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 32, height: 32)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("إخفاء الرسالة")
                        }
                        .frame(minHeight: 44)
                    }
                }
                Section {
                    recordButton
                    Toggle("تسجيل صوت المايكروفون", isOn: $recorder.microphoneEnabled)
                        .lineLimit(1)
                        .frame(height: 44)
                        .disabled(recorder.isRecording)
                    Button {
                        recorder.showMicrophoneModes()
                    } label: {
                        Text("وضع المايكروفون (إلغاء الضوضاء)")
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 44)
                } footer: {
                    Text("يسجّل الشاشة كاملة. أوقف التسجيل ليُحفظ المقطع هنا. انقر أي تسجيل لتشغيله وقصّه.")
                        .lineLimit(2)
                }
                LessonVideosSection()
                Section("التسجيلات") {
                    if recorder.recordings.isEmpty {
                        Text("لا توجد تسجيلات بعد.")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(height: 44)
                    } else {
                        ForEach(recorder.recordings) { recording in
                            recordingRow(recording)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            // لا أنيميشن ضمني عند تحديث القائمة/الصفوف: سبب مباشر للاهتزاز.
            .transaction { $0.animation = nil }
            .navigationTitle("التسجيل")
            .navigationBarTitleDisplayMode(.inline)
            // الأزرار في الأسفل فقط، بشريط ثابت الارتفاع لا يزاحم الصفوف.
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button {
                        recorder.reload()
                    } label: {
                        Label("تحديث", systemImage: "arrow.clockwise")
                            .lineLimit(1)
                            .frame(height: 44)
                    }
                    Spacer(minLength: 0)
                    Button("تم") { dismiss() }
                        .font(.headline)
                        .lineLimit(1)
                        // لا توجد frame(minWidth:height:) في SwiftUI:
                        // عائلة min/max منفصلة عن عائلة width/height،
                        // فالدمج بينهما خطأ «Extra argument 'height'».
                        // التسلسل يعطي النتيجة المقصودة نفسها تماماً.
                        .frame(minWidth: 72)
                        .frame(height: 44)
                }
                .padding(.horizontal, 20)
                .frame(height: 60)
                .background(.ultraThinMaterial)
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear { recorder.reload() }
        .sheet(item: $playerItem) { item in
            RecordingPlayerView(url: item.url, recorder: recorder)
        }
        .sheet(item: $shareItem) { item in
            PageListShareSheet(items: [item.url])
        }
        // بلا .alert: تنبيه منبثق فوق ورقة القص كان يتصارع مع تقديمها
        // ويجمّد/يهزّ الواجهة. الخطأ يظهر سطراً ثابتاً داخل القائمة.
    }

    private var recordButton: some View {
        Button {
            recorder.toggleRecording()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: recorder.isRecording ? "stop.circle.fill" : "record.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(recorder.isRecording ? Color.red : Color.accentColor)
                    .frame(width: 28, height: 28)
                Text(recorder.isRecording ? "إيقاف التسجيل" : "بدء التسجيل")
                    .lineLimit(1)
                Spacer(minLength: 0)
                // خانة ثابتة للمؤشر حتى لا يقفز النص عند ظهوره/اختفائه.
                ZStack {
                    if recorder.isBusy { ProgressView() }
                }
                .frame(width: 24, height: 24)
            }
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .disabled(recorder.isBusy)
    }

    private func recordingRow(_ recording: ScreenRecording) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "film")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(recording.displayName)
                    .font(.subheadline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(recording.dateDescription) · \(recording.sizeDescription)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "scissors")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
        }
        // ارتفاع ثابت لكل صف مهما طال الاسم/التاريخ: لا تداخل ولا اهتزاز.
        .frame(height: 56)
        .contentShape(Rectangle())
        .onTapGesture { playerItem = RecordingSheetItem(url: recording.url) }
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                shareItem = RecordingSheetItem(url: recording.url)
            } label: {
                Label("مشاركة", systemImage: "square.and.arrow.up")
            }
            .tint(.blue)
            Button {
                BoardVideoPlaybackCenter.shared.playFloating(
                    url: recording.url, title: recording.displayName)
                dismiss()
            } label: {
                Label("نافذة عائمة", systemImage: "rectangle.on.rectangle")
            }
            .tint(.orange)
            Button {
                BoardVideoPlaybackCenter.shared.requestEdit(
                    url: recording.url, title: recording.displayName)
                dismiss()
            } label: {
                Label("تحرير", systemImage: "scissors")
            }
            .tint(.purple)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                recorder.deleteRecording(recording)
            } label: {
                Label("حذف", systemImage: "trash")
            }
        }
    }
}

extension ScreenRecorder {
    /// ينشئ مقطعاً جديداً من مجالات زمنية للمقطع الأصلي (قص / تقطيع / حذف جزء).
    ///
    /// حواجز الكراش (السبب المرجح: insertTimeRange يرمي استثناء ObjC لا
    /// يمسكه do/catch عند أي مجال خارج حدود مساره):
    /// - كل زمن منتهٍ ومثبّت داخل حدود مساره الفعلية (فيديو وصوت منفصلين)،
    ///   فالصوت الأقصر/المتأخر في تسجيلات الشاشة لا يخرج عن نهايته أبداً.
    /// - الصمت يُملأ حتى نهاية كل مجال، فلا يُدرج صوت المجال التالي بعد
    ///   نهاية مسار الصوت في التركيب (فجوة كانت ترمي الاستثناء نفسه).
    /// - مسار بحدود/أبعاد غير صالحة يُسقَط وحده بدل إسقاط التصدير كله،
    ///   ولا يُضاف مسار فارغ إلى التركيب أبداً.
    /// - تصدير واحد في كل مرة، واسم ناتج فريد بـ UUID، وإلغاء المهمة
    ///   (إغلاق الورقة) يلغي جلسة التصدير ويمسح الملف الجزئي.
    @discardableResult
    func exportClip(from url: URL, ranges: [CMTimeRange], suffix: String) async -> URL? {
        guard !isExportingClip else {
            errorMessage = "يوجد قص جارٍ الآن؛ انتظر انتهاءه."
            return nil
        }
        // تنقية المجالات: أزمنة منتهية فقط، بداية غير سالبة، ومدة حقيقية
        // ولو قصيرة (مقطع ثانية واحدة ومجال ٠٫١ ثانية يعملان).
        let requested: [(start: Double, end: Double)] = ranges.prefix(32).compactMap { range in
            let start = range.start.seconds
            let end = range.end.seconds
            guard start.isFinite, end.isFinite else { return nil }
            let clampedStart = max(start, 0)
            guard end > clampedStart + 0.01 else { return nil }
            return (clampedStart, end)
        }
        guard !requested.isEmpty else {
            errorMessage = "المجال المحدد فارغ."
            return nil
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "الملف الأصلي لم يعد موجوداً."
            return nil
        }

        errorMessage = nil
        isExportingClip = true
        exportingSourcePath = url.path
        defer {
            isExportingClip = false
            exportingSourcePath = nil
        }

        let asset = AVURLAsset(url: url)
        var output: URL?
        do {
            try Task.checkCancellation()
            let containerDuration = (try? await asset.load(.duration).seconds) ?? 0
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            try Task.checkCancellation()

            func trackBounds(_ track: AVAssetTrack?) async -> (start: Double, end: Double)? {
                guard let track,
                      let range = try? await track.load(.timeRange) else { return nil }
                let start = range.start.seconds
                let duration = range.duration.seconds
                guard start.isFinite, duration.isFinite, duration > 0.01 else { return nil }
                let clampedStart = max(start, 0)
                let end = start + duration
                guard end.isFinite, end > clampedStart + 0.01 else { return nil }
                return (clampedStart, end)
            }

            var videoSource = videoTracks.first
            var videoBounds = await trackBounds(videoSource)
            if let source = videoSource, videoBounds != nil {
                // مسار فيديو بأبعاد صفرية/غير منتهية يُسقط التصدير؛
                // نصدّر الصوت وحده بدل المخاطرة.
                let size = (try? await source.load(.naturalSize)) ?? .zero
                if !size.width.isFinite || !size.height.isFinite
                    || size.width <= 0 || size.height <= 0 {
                    videoSource = nil
                    videoBounds = nil
                }
            } else {
                videoSource = nil
                videoBounds = nil
            }
            var audioSource = audioTracks.first
            var audioBounds = await trackBounds(audioSource)
            if audioBounds == nil {
                audioSource = nil
                audioBounds = nil
            }
            guard videoBounds != nil || audioBounds != nil else {
                errorMessage = "المقطع لا يحتوي مساراً قابلاً للقص."
                return nil
            }
            let assetDuration = containerDuration.isFinite && containerDuration > 0.01
                ? containerDuration
                : max(videoBounds?.end ?? 0, audioBounds?.end ?? 0)
            guard assetDuration.isFinite, assetDuration > 0.01 else {
                errorMessage = "تعذّرت قراءة مدة المقطع."
                return nil
            }
            try Task.checkCancellation()

            let composition = AVMutableComposition()
            var videoTrack: AVMutableCompositionTrack?
            if videoSource != nil {
                videoTrack = composition.addMutableTrack(
                    withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                guard videoTrack != nil else {
                    errorMessage = "تعذّر تجهيز مسار الفيديو."
                    return nil
                }
            }
            var audioTrack: AVMutableCompositionTrack?
            if audioSource != nil {
                audioTrack = composition.addMutableTrack(
                    withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                guard audioTrack != nil else {
                    errorMessage = "تعذّر تجهيز مسار الصوت."
                    return nil
                }
            }
            if let source = videoSource, let videoTrack,
               let transform = try? await source.load(.preferredTransform),
               transform.a.isFinite, transform.b.isFinite, transform.c.isFinite,
               transform.d.isFinite, transform.tx.isFinite, transform.ty.isFinite {
                videoTrack.preferredTransform = transform
            }

            /// يملأ صمتاً حتى الزمن المطلوب إن كان بعد نهاية المسار الحالية،
            /// ويعيد زمن إدراج آمناً لا يتجاوز نهاية المسار أبداً.
            func alignedInsertTime(_ track: AVMutableCompositionTrack,
                                   desiredSeconds: Double) -> CMTime {
                let actualEnd = track.timeRange.end
                let actualSeconds = actualEnd.seconds
                guard desiredSeconds.isFinite, actualSeconds.isFinite else {
                    return actualEnd.isNumeric ? actualEnd : .zero
                }
                if desiredSeconds > actualSeconds + 0.002 {
                    let gap = desiredSeconds - actualSeconds
                    if gap.isFinite, gap > 0.002 {
                        track.insertEmptyTimeRange(CMTimeRange(
                            start: actualEnd,
                            duration: CMTime(seconds: gap, preferredTimescale: 600)))
                    }
                    return CMTime(seconds: desiredSeconds, preferredTimescale: 600)
                }
                // عند النهاية أو قبلها بقليل (تقريب): الإدراج عند النهاية
                // الفعلية تماماً، لا قبلها فيتداخل ولا بعدها فيرمي.
                return actualEnd.isNumeric ? actualEnd : .zero
            }

            var cursorSeconds = 0.0
            var insertedAny = false
            for item in requested {
                try Task.checkCancellation()
                // المجال داخل حدود الفيديو إن وجد، وإلا داخل حدود الصوت.
                guard let primary = videoBounds ?? audioBounds else { continue }
                let start = max(item.start, primary.start)
                let end = min(item.end, primary.end)
                guard end > start + 0.01 else { continue }
                let duration = end - start
                var insertedRange = false

                if let source = videoSource, let videoTrack {
                    let insertAt = alignedInsertTime(videoTrack, desiredSeconds: cursorSeconds)
                    try videoTrack.insertTimeRange(
                        CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                    duration: CMTime(seconds: duration, preferredTimescale: 600)),
                        of: source, at: insertAt)
                    insertedRange = true
                }

                if let source = audioSource, let audioTrack, let audioBounds {
                    // الصوت مثبّت داخل حدوده هو، مع حفظ تزامنه مع الفيديو.
                    var audioStart = max(start, audioBounds.start)
                    let audioEnd = min(end, audioBounds.end)
                    var targetSeconds = cursorSeconds + max(audioStart - start, 0)
                    // إن سبق صوتٌ سابقٌ هذا الموضع (تقريب/تداخل) نتقدّم
                    // في المصدر بدل الإدراج فوق صوت موجود.
                    let existingEnd = audioTrack.timeRange.end.seconds
                    if existingEnd.isFinite, targetSeconds < existingEnd - 0.002 {
                        let shift = existingEnd - targetSeconds
                        audioStart += shift
                        targetSeconds = existingEnd
                    }
                    if audioEnd > audioStart + 0.01 {
                        let insertAt = alignedInsertTime(audioTrack, desiredSeconds: targetSeconds)
                        try audioTrack.insertTimeRange(
                            CMTimeRange(
                                start: CMTime(seconds: audioStart, preferredTimescale: 600),
                                duration: CMTime(seconds: audioEnd - audioStart,
                                                 preferredTimescale: 600)),
                            of: source, at: insertAt)
                        insertedRange = true
                    }
                    // ملء الصمت حتى نهاية المجال دائماً: صوت أقصر من
                    // الفيديو لا يترك فجوة يرمي عندها إدراج المجال التالي.
                    if videoTrack != nil {
                        _ = alignedInsertTime(audioTrack,
                                              desiredSeconds: cursorSeconds + duration)
                        insertedRange = true
                    }
                }

                guard insertedRange else { continue }
                cursorSeconds += duration
                insertedAny = true
            }
            guard insertedAny, cursorSeconds.isFinite, cursorSeconds > 0.01,
                  composition.duration.seconds.isFinite,
                  composition.duration.seconds > 0.01 else {
                errorMessage = "المجال المحدد خارج مدة المقطع."
                return nil
            }
            try Task.checkCancellation()

            // إعداد متوافق مع التركيب فعلاً (صوت وحده/أبعاد غريبة):
            // HighestQuality غير المتوافق كان يفشل أو ينهار بالجلسة.
            // exportPresets(compatibleWith:) مهملة منذ iOS 16 ولا بديل
            // async يعيد قائمة؛ البديل الرسمي فحص كل إعداد على حدة بـ
            // compatibility(ofExportPreset:with:outputFileType:) async.
            // نوع الإخراج nil عمداً كما كان الفحص القديم بلا نوع، فيبقى
            // اختيار mp4/mov من supportedFileTypes بعده كما هو.
            var preset: String?
            for candidate in [AVAssetExportPresetHighestQuality,
                              AVAssetExportPresetMediumQuality,
                              AVAssetExportPresetLowQuality,
                              AVAssetExportPresetPassthrough] {
                try Task.checkCancellation()
                let isCompatible: Bool
                if #available(iOS 18, *) {
                    isCompatible = await AVAssetExportSession.compatibility(
                        ofExportPreset: candidate, with: composition,
                        outputFileType: nil)
                } else {
                    // قبل iOS 18: نفس الفحص بصيغة completion handler
                    // (غير مهملة) بدل إبقاء الاستدعاء المهمل.
                    isCompatible = await withCheckedContinuation { continuation in
                        AVAssetExportSession.determineCompatibility(
                            ofExportPreset: candidate, with: composition,
                            outputFileType: nil) { compatible in
                            continuation.resume(returning: compatible)
                        }
                    }
                }
                if isCompatible {
                    preset = candidate
                    break
                }
            }
            // إلغاء أثناء الفحص لا يظهر رسالة «تعذّر تجهيز التصدير».
            try Task.checkCancellation()
            guard let preset,
                  let session = AVAssetExportSession(asset: composition, presetName: preset) else {
                errorMessage = "تعذّر تجهيز التصدير لهذا المقطع."
                return nil
            }
            let fileType: AVFileType
            if session.supportedFileTypes.contains(.mp4) {
                fileType = .mp4
            } else if session.supportedFileTypes.contains(.mov) {
                fileType = .mov
            } else {
                errorMessage = "صيغة إخراج المقطع غير مدعومة."
                return nil
            }
            session.shouldOptimizeForNetworkUse = true

            let folder = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let cleanSuffix = String(suffix.filter {
                $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_"
            }.prefix(24))
            let safeSuffix = cleanSuffix.isEmpty ? "cut" : cleanSuffix
            let baseName = String(url.deletingPathExtension().lastPathComponent.prefix(80))
            // اسم فريد دائماً: قصّتان متتاليتان/متزامنتان لا تتصادمان أبداً.
            let candidate = folder
                .appendingPathComponent(
                    "\(baseName)-\(safeSuffix)-\(UUID().uuidString.prefix(8))")
                .appendingPathExtension(fileType == .mp4 ? "mp4" : "mov")
            guard candidate.path != url.path else {
                errorMessage = "تعذّر تجهيز اسم المقطع الجديد."
                return nil
            }
            output = candidate
            try Task.checkCancellation()
            // إغلاق الورقة أثناء التصدير يلغي الجلسة فوراً بدل تركها
            // تعمل على حالة محرَّرة أو تكتب ملفاً جزئياً يظهر تالفاً.
            // onCancel ‏@Sendable: يلتقط مقبض الإلغاء المقفل فقط، لا
            // الجلسة غير الـSendable نفسها.
            let cancellation = BoardExportCancellation(session: session)
            try await withTaskCancellationHandler {
                guard cancellation.begin() else { throw CancellationError() }
                try await session.export(to: candidate, as: fileType)
            } onCancel: {
                cancellation.cancel()
            }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: candidate)
                return nil
            }
            let size = (try? candidate.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard FileManager.default.fileExists(atPath: candidate.path), size > 0 else {
                try? FileManager.default.removeItem(at: candidate)
                errorMessage = "لم يُنشأ ملف المقطع الجديد."
                return nil
            }
            errorMessage = nil
            reload()
            return candidate
        } catch is CancellationError {
            if let output { try? FileManager.default.removeItem(at: output) }
            return nil
        } catch {
            // لا نترك ملفاً جزئياً يظهر في القائمة كمقطع تالف،
            // ولا رسالة خطأ عند إلغاء المستخدم بالإغلاق.
            if let output { try? FileManager.default.removeItem(at: output) }
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
            return nil
        }
    }
}

/// ورقة تشغيل وقص تسجيل واحد.
///
/// منطق التفعيل واضح ومعروض دائماً في سطر التلميح:
/// - «قص» يعمل متى كان المجال المحدد ≥ الحد الأدنى (٠٫١ث، أو نصف مدة
///   مقطع أقصر من ٠٫٢ث)، والمجال الافتراضي هو المقطع كله فيعمل فوراً
///   حتى لمقطع ثانية واحدة.
/// - «تقطيع» يعمل متى كان المؤشر داخل المقطع بحدّ أدنى من الطرفين.
/// - «حذف الجزء» يعمل متى بقي بعد الحذف حدّ أدنى على الأقل (لا حذف للكل).
/// منزلقا البداية/النهاية مستقلان ومداهما مقصوص بحيث لا يلتقيان أبداً
/// (بداية = نهاية مستحيلة)، وكل الأزرار في الشريط السفلي فقط.
struct RecordingPlayerView: View {
    let url: URL
    var recorder: ScreenRecorder? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer?
    @State private var duration: Double = 0
    @State private var current: Double = 0
    @State private var selectionStart: Double = 0
    @State private var selectionEnd: Double = 0
    @State private var isPlaying = false
    @State private var isScrubbing = false
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?
    @State private var busy = false
    @State private var status: String?
    /// جيل العرض الحالي: يزيد عند الإغلاق، فأي نتيجة async متأخرة
    /// (مدة/تصدير/مراقب) تُهمَل بدل تحديث حالة بعد تحرير الورقة.
    @State private var generation = 0
    @State private var exportTask: Task<Void, Never>?

    // MARK: قيم آمنة مشتقة

    private var hasDuration: Bool { duration.isFinite && duration > 0.02 }
    private var safeDuration: Double { hasDuration ? duration : 0 }
    /// مدى منزلق صالح دائماً حتى قبل تحميل المدة (لا 0...0 ولا NaN).
    private var sliderUpper: Double { max(safeDuration, 0.1) }
    /// أصغر مجال قص: ٠٫١ث، وأصغر لمقطع متناهي القصر حتى يبقى قابلاً.
    private var minimumRange: Double {
        hasDuration ? min(0.1, safeDuration / 2) : 0.1
    }
    private var selectionLength: Double {
        max(selectionEnd - selectionStart, 0)
    }
    private var remainingAfterRemoval: Double {
        max(selectionStart, 0) + max(safeDuration - selectionEnd, 0)
    }
    private var exportInFlight: Bool { recorder?.isExportingClip == true }
    private var canTrim: Bool {
        recorder != nil && hasDuration && !busy && !exportInFlight
            && selectionLength >= minimumRange - 0.001
    }
    private var canSplit: Bool {
        recorder != nil && hasDuration && !busy && !exportInFlight
            && current >= minimumRange - 0.001
            && current <= safeDuration - minimumRange + 0.001
    }
    private var canRemove: Bool {
        recorder != nil && hasDuration && !busy && !exportInFlight
            && selectionLength >= minimumRange - 0.001
            && remainingAfterRemoval >= minimumRange - 0.001
    }
    private var hint: String {
        if let status { return status }
        if !hasDuration { return "جارٍ تحميل مدة المقطع…" }
        if busy || exportInFlight { return "جارٍ إنشاء المقطع الجديد…" }
        if recorder == nil { return "المقطع \(format(safeDuration))" }
        if !canRemove {
            return "المحدد \(format(selectionLength)) من \(format(safeDuration)). «حذف الجزء» يحتاج بقاء جزء خارج التحديد؛ حرّك البداية أو النهاية."
        }
        if !canSplit {
            return "المحدد \(format(selectionLength)) من \(format(safeDuration)). «تقطيع» يحتاج المؤشر داخل المقطع بعيداً عن الطرفين قليلاً."
        }
        return "المحدد \(format(selectionLength)) من \(format(safeDuration)) — القص والتقطيع وحذف الجزء جاهزة."
    }

    var body: some View {
        VStack(spacing: 12) {
            // عنوان نصي فقط، بلا شريط علوي ولا أزرار علوية.
            Text(url.deletingPathExtension().lastPathComponent)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 28)

            videoArea
            sliders
            // سطر ثابت الارتفاع: ظهور الحالة/التلميح لا يزحزح شيئاً.
            Text(hint)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 36)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .environment(\.layoutDirection, .rightToLeft)
        // كل الأزرار هنا في الأسفل فقط، بشريط ثابت الارتفاع.
        .safeAreaInset(edge: .bottom) { bottomBar }
        .onAppear { setUpPlayer() }
        .onDisappear { tearDown() }
        .task(id: url.path) { await loadDuration() }
    }

    private var videoArea: some View {
        ZStack {
            Color.black
            if let player {
                BoardVideoPlayerLayerView(player: player, videoGravity: .resizeAspect)
            } else {
                ProgressView().tint(.white)
            }
            if !isPlaying {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .allowsHitTesting(false)
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .frame(maxHeight: 420)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { togglePlayback() }
        .accessibilityLabel("معاينة المقطع")
        .accessibilityHint(isPlaying ? "انقر للإيقاف المؤقت" : "انقر للتشغيل")
    }

    private var sliders: some View {
        VStack(spacing: 10) {
            sliderRow(label: "المؤشر", valueText: format(current)) {
                Slider(
                    value: Binding(
                        get: { clampedTime(current) },
                        set: { newValue in
                            current = clampedTime(newValue)
                            seek(to: current, tolerant: true)
                        }),
                    in: 0...sliderUpper,
                    onEditingChanged: { editing in
                        isScrubbing = editing
                        if !editing { seek(to: current, tolerant: false) }
                    })
            }
            if recorder != nil {
                sliderRow(label: "البداية", valueText: format(selectionStart)) {
                    Slider(
                        value: Binding(
                            get: { min(max(selectionStart, 0),
                                       max(safeDuration - minimumRange, 0.01)) },
                            set: { setSelectionStart($0) }),
                        // مدى البداية ينتهي قبل النهاية بالحد الأدنى:
                        // لا التقاء ولا تجاوز ولا منزلق عالق عند الطرف.
                        in: 0...max(safeDuration - minimumRange, 0.01),
                        onEditingChanged: { editing in
                            isScrubbing = editing
                            if !editing { seek(to: selectionStart, tolerant: false) }
                        })
                }
                sliderRow(label: "النهاية", valueText: format(selectionEnd)) {
                    Slider(
                        value: Binding(
                            get: { min(max(selectionEnd, min(minimumRange, sliderUpper)),
                                       sliderUpper) },
                            set: { setSelectionEnd($0) }),
                        in: min(minimumRange, sliderUpper)...sliderUpper,
                        onEditingChanged: { editing in
                            isScrubbing = editing
                            if !editing { seek(to: selectionEnd, tolerant: false) }
                        })
                }
            }
        }
        .disabled(!hasDuration)
        .opacity(hasDuration ? 1 : 0.45)
    }

    private func sliderRow<Content: View>(
        label: String, valueText: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.footnote)
                .lineLimit(1)
                .frame(width: 52, alignment: .leading)
            content()
                .frame(maxWidth: .infinity)
            Text(valueText)
                .font(.footnote)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 64, alignment: .trailing)
        }
        .frame(height: 36)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if recorder != nil {
                HStack(spacing: 8) {
                    bottomButton(
                        isPlaying ? "إيقاف مؤقت" : "تشغيل",
                        systemImage: isPlaying ? "pause.fill" : "play.fill",
                        enabled: player != nil
                    ) { togglePlayback() }
                    bottomButton("بداية هنا", systemImage: "arrow.right.to.line",
                                 enabled: hasDuration && !busy) {
                        setSelectionStart(current)
                    }
                    bottomButton("نهاية هنا", systemImage: "arrow.left.to.line",
                                 enabled: hasDuration && !busy) {
                        setSelectionEnd(current)
                    }
                    bottomButton("إعادة التحديد", systemImage: "arrow.counterclockwise",
                                 enabled: hasDuration && !busy) {
                        selectionStart = 0
                        selectionEnd = safeDuration
                        status = nil
                    }
                }
                HStack(spacing: 8) {
                    bottomButton("قص", systemImage: "scissors",
                                 enabled: canTrim, prominent: true) {
                        trimSelection()
                    }
                    bottomButton("تقطيع", systemImage: "rectangle.split.2x1",
                                 enabled: canSplit, prominent: true) {
                        splitAtPlayhead()
                    }
                    bottomButton("حذف الجزء", systemImage: "trash",
                                 enabled: canRemove, prominent: true,
                                 destructive: true) {
                        removeSelection()
                    }
                    bottomButton("إغلاق", systemImage: "xmark",
                                 enabled: true) { dismiss() }
                }
            } else {
                HStack(spacing: 8) {
                    bottomButton(
                        isPlaying ? "إيقاف مؤقت" : "تشغيل",
                        systemImage: isPlaying ? "pause.fill" : "play.fill",
                        enabled: player != nil
                    ) { togglePlayback() }
                    bottomButton("إغلاق", systemImage: "xmark",
                                 enabled: true) { dismiss() }
                }
            }
            // خانة ثابتة لمؤشر التصدير حتى لا يقفز الشريط.
            ZStack {
                if busy { ProgressView() }
            }
            .frame(height: 20)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func bottomButton(
        _ title: String, systemImage: String, enabled: Bool,
        prominent: Bool = false, destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: destructive ? .destructive : nil, action: action) {
            Label(title, systemImage: systemImage)
                .font(.footnote)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(destructive ? Color.red : (prominent ? Color.accentColor : Color.gray))
        .disabled(!enabled)
    }

    // MARK: دورة الحياة

    private func setUpPlayer() {
        try? AVAudioSession.sharedInstance().setCategory(
            .ambient, mode: .default, options: [.mixWithOthers])
        // onAppear قد يتكرر؛ مشغّل ثانٍ يترك مراقبين يتامى.
        guard player == nil else { return }
        let newPlayer = AVPlayer(url: url)
        newPlayer.actionAtItemEnd = .pause
        player = newPlayer
        let setupGeneration = generation
        timeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
            queue: .main
        ) { time in
            // لا تحديث بعد الإغلاق/الاستبدال، ولا زمن غير منتهٍ أبداً.
            guard generation == setupGeneration, player === newPlayer,
                  time.seconds.isFinite else { return }
            let playing = newPlayer.rate != 0
            if playing != isPlaying { isPlaying = playing }
            guard !isScrubbing else { return }
            current = clampedTime(time.seconds)
        }
        if let item = newPlayer.currentItem {
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
            ) { _ in
                guard generation == setupGeneration, player === newPlayer else { return }
                isPlaying = false
                if hasDuration { current = safeDuration }
            }
        }
        newPlayer.play()
        isPlaying = true
    }

    private func tearDown() {
        // إبطال أي نتيجة متأخرة وإلغاء التصدير الجاري فوراً؛
        // إعادة الفتح تبدأ نظيفة بلا مراقبين/مهام من الجولة السابقة.
        generation += 1
        exportTask?.cancel()
        exportTask = nil
        if let observer = timeObserver {
            player?.removeTimeObserver(observer)
            timeObserver = nil
        }
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
            endObserver = nil
        }
        player?.pause()
        player = nil
        isPlaying = false
        isScrubbing = false
        busy = false
    }

    private func loadDuration() async {
        let loadGeneration = generation
        let asset = AVURLAsset(url: url)
        var value = (try? await asset.load(.duration).seconds) ?? 0
        if !value.isFinite || value <= 0.02 {
            // مدة الحاوية قد تكون غير محددة في مقطع قصير/ناتج قص؛
            // نهاية أطول مسار هي المدة الحقيقية القابلة للقص.
            var longest = 0.0
            for mediaType in [AVMediaType.video, .audio] {
                let tracks = (try? await asset.loadTracks(withMediaType: mediaType)) ?? []
                for track in tracks {
                    if let range = try? await track.load(.timeRange) {
                        let end = range.end.seconds
                        if end.isFinite { longest = max(longest, end) }
                    }
                }
            }
            value = longest
        }
        guard !Task.isCancelled, generation == loadGeneration else { return }
        guard value.isFinite, value > 0.02 else {
            status = "تعذّرت قراءة مدة هذا المقطع، فلا يمكن قصّه."
            return
        }
        let firstLoad = !hasDuration
        duration = value
        current = clampedTime(current)
        if firstLoad {
            selectionStart = 0
            selectionEnd = value
        } else {
            selectionStart = min(max(selectionStart, 0),
                                 max(value - minimumRange, 0))
            selectionEnd = min(max(selectionEnd, selectionStart + minimumRange), value)
        }
    }

    // MARK: تحديد وبحث وتشغيل

    /// زمن آمن دائماً: منتهٍ، غير سالب، وداخل المدة إن عُرفت.
    private func clampedTime(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        let lower = max(seconds, 0)
        return hasDuration ? min(lower, safeDuration) : lower
    }

    private func setSelectionStart(_ seconds: Double) {
        guard hasDuration, seconds.isFinite else { return }
        let upper = max(selectionEnd - minimumRange, 0)
        selectionStart = min(max(seconds, 0), upper)
        current = selectionStart
        seek(to: selectionStart, tolerant: true)
        status = nil
    }

    private func setSelectionEnd(_ seconds: Double) {
        guard hasDuration, seconds.isFinite else { return }
        let lower = min(selectionStart + minimumRange, safeDuration)
        selectionEnd = min(max(seconds, lower), safeDuration)
        current = selectionEnd
        seek(to: selectionEnd, tolerant: true)
        status = nil
    }

    private func seek(to seconds: Double, tolerant: Bool) {
        guard let player, seconds.isFinite, hasDuration else { return }
        // البحث إلى النهاية تماماً يطلق حدث الانتهاء؛ نقف قبلها بشعرة.
        let target = min(max(seconds, 0), max(safeDuration - 0.01, 0))
        player.currentItem?.cancelPendingSeeks()
        let tolerance = tolerant
            ? CMTime(seconds: 0.1, preferredTimescale: 600) : .zero
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: tolerance, toleranceAfter: tolerance,
            completionHandler: { _ in })
    }

    private func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if hasDuration, current >= safeDuration - 0.05 {
                current = 0
                seek(to: 0, tolerant: false)
            }
            player.play()
            isPlaying = true
        }
    }

    /// زمن بعُشر الثانية: مقطع ٠٫٦ث لا يظهر «0:01» مضلّلاً، ولا NaN أبداً.
    private func format(_ seconds: Double) -> String {
        let safe = seconds.isFinite ? min(max(seconds, 0), 604_800) : 0
        let tenths = Int((safe * 10).rounded())
        return String(format: "%d:%02d.%d",
                      tenths / 600, (tenths / 10) % 60, tenths % 10)
    }

    private func range(_ start: Double, _ end: Double) -> CMTimeRange {
        let safeStart = clampedTime(min(start, end))
        let safeEnd = max(clampedTime(max(start, end)), safeStart)
        return CMTimeRange(
            start: CMTime(seconds: safeStart, preferredTimescale: 600),
            end: CMTime(seconds: safeEnd, preferredTimescale: 600))
    }

    // MARK: تنفيذ القص

    private func run(_ message: String,
                     _ job: @escaping (ScreenRecorder) async -> Bool) {
        guard let recorder, !busy, hasDuration else { return }
        busy = true
        status = nil
        let runGeneration = generation
        exportTask?.cancel()
        exportTask = Task { @MainActor in
            let ok = await job(recorder)
            // أُغلقت الورقة أثناء التصدير: لا تحديث حالة بعد التحرير.
            guard generation == runGeneration, !Task.isCancelled else { return }
            busy = false
            status = ok ? message : "لم يتم إنشاء مقطع جديد."
        }
    }

    /// قص: يحتفظ بالمجال المحدد فقط في مقطع جديد.
    private func trimSelection() {
        guard canTrim else {
            status = "حرّك منزلقي البداية والنهاية حتى يتكوّن مجال صالح."
            return
        }
        let ranges = [range(selectionStart, selectionEnd)]
        run("تم حفظ المقطع المقصوص في قائمة التسجيلات.") { recorder in
            await recorder.exportClip(from: url, ranges: ranges, suffix: "cut") != nil
        }
    }

    /// تقطيع: يقسم المقطع عند المؤشر إلى مقطعين، ولو كان طوله ثانية.
    private func splitAtPlayhead() {
        guard canSplit else {
            status = "ضع المؤشر داخل المقطع بعيداً عن الطرفين قليلاً ثم اضغط تقطيع."
            return
        }
        let firstRange = range(0, clampedTime(current))
        let secondRange = range(clampedTime(current), safeDuration)
        run("تم تقطيع المقطع إلى جزئين في قائمة التسجيلات.") { recorder in
            let first = await recorder.exportClip(
                from: url, ranges: [firstRange], suffix: "part1")
            guard let first, !Task.isCancelled else {
                if let first {
                    try? FileManager.default.removeItem(at: first)
                    recorder.reload()
                }
                return false
            }
            let second = await recorder.exportClip(
                from: url, ranges: [secondRange], suffix: "part2")
            guard second != nil else {
                // لا نترك نصف تقطيع يتيماً في القائمة.
                try? FileManager.default.removeItem(at: first)
                recorder.reload()
                return false
            }
            return true
        }
    }

    /// حذف المجال المحدد وإبقاء الباقي في مقطع جديد.
    private func removeSelection() {
        guard canRemove else {
            status = "لا يمكن حذف المقطع كله؛ اترك جزءاً خارج التحديد."
            return
        }
        let start = selectionStart
        let end = selectionEnd
        let total = safeDuration
        var ranges: [CMTimeRange] = []
        if start > 0.02 { ranges.append(range(0, start)) }
        if total - end > 0.02 { ranges.append(range(end, total)) }
        run("تم حفظ المقطع بعد حذف الجزء المحدد.") { recorder in
            await recorder.exportClip(
                from: url, ranges: ranges, suffix: "edit") != nil
        }
    }
}

// MARK: - Audio anchors (تسجيل صوتي على سطر)

/// أيقونة التسجيل الصوتي في الشريط هي نفسها أيقونة المرساة على السطر.
enum AudioAnchorIcon {
    static let systemName = "mic.circle.fill"
}

@MainActor
final class AudioAnchorRecorder: ObservableObject {
    static let shared = AudioAnchorRecorder()
    @Published private(set) var isRecording = false
    @Published private(set) var playingFileName: String?
    @Published var errorMessage: String?

    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var pendingFileName: String?

    private var folderURL: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("CivilBoard/AudioAnchors", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func fileURL(for fileName: String) -> URL {
        // اسم من نموذج محفوظ قد يحمل ../ فيخرج من مجلد المراسي.
        folderURL.appendingPathComponent(URL(fileURLWithPath: fileName).lastPathComponent)
    }

    /// يبدأ التسجيل أو يوقفه؛ عند الإيقاف يعيد اسم الملف لوضعه مرساةً على سطر.
    /// إصلاح الصوت على iPad: وضع .default (لا قياس خام هادئ)، إيقاف إلغاء الصدى/المعالجة،
    /// مايك مدمج أمامي شامل الاتجاه، WAV PCM أحادي، وتطبيع مستوى الصوت عند الإيقاف.
    func toggleRecording(onFinished: @escaping (String) -> Void) {
        if isRecording {
            if let active = recorder {
                active.updateMeters()
                let peak = active.peakPower(forChannel: 0)
                active.stop()
                if peak < -55 {
                    errorMessage = "التسجيل منخفض جداً؛ قرّب الجهاز وتكلّم بصوت واضح ثم أعد التسجيل."
                }
            }
            recorder = nil
            isRecording = false
            if let pendingFileName {
                // التطبيع يقرأ الملف كله ويعدّل كل عيّنة: كان على
                // الخيط الرئيسي فيجمّد الواجهة مع تسجيل طويل.
                let url = fileURL(for: pendingFileName)
                let name = pendingFileName
                DispatchQueue.global(qos: .userInitiated).async {
                    Self.normalizeWAV(at: url)
                    DispatchQueue.main.async { onFinished(name) }
                }
            }
            pendingFileName = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        Task { @MainActor in
            let granted = await withCheckedContinuation { cont in
                AVAudioApplication.requestRecordPermission { cont.resume(returning: $0) }
            }
            guard granted else {
                errorMessage = "إذن المايكروفون مرفوض. فعّله من الإعدادات > الخصوصية > المايكروفون، وأضف صلاحية المايكروفون في App Settings داخل Swift Playgrounds."
                return
            }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers])
                if #available(iOS 18.2, *) {
                    try? session.setPrefersEchoCancelledInput(false)
                }
                try? session.setPreferredSampleRate(48000)
                try? session.setPreferredIOBufferDuration(0.005)
                try session.setActive(true)
                if let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                    try? session.setPreferredInput(builtIn)
                    let source = builtIn.dataSources?.first(where: { $0.orientation == .front })
                        ?? builtIn.dataSources?.first(where: { $0.orientation == .bottom })
                        ?? builtIn.dataSources?.first
                    if let source {
                        if source.supportedPolarPatterns?.contains(.omnidirectional) == true {
                            try? source.setPreferredPolarPattern(.omnidirectional)
                        }
                        try? builtIn.setPreferredDataSource(source)
                    }
                }
                if session.isInputGainSettable { try? session.setInputGain(1.0) }
                let fileName = "anchor-\(UUID().uuidString).wav"
                let settings: [String: Any] = [
                    AVFormatIDKey: Int(kAudioFormatLinearPCM),
                    AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
                let newRecorder = try AVAudioRecorder(url: fileURL(for: fileName), settings: settings)
                newRecorder.isMeteringEnabled = true
                newRecorder.prepareToRecord()
                guard newRecorder.record() else {
                    errorMessage = "تعذّر بدء التسجيل الصوتي."
                    return
                }
                recorder = newRecorder
                pendingFileName = fileName
                isRecording = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// يرفع مستوى WAV PCM16 إلى ذروة 0.9 حتى يُسمع الصوت بوضوح حتى لو كان التسجيل هادئاً.
    /// nonisolated صراحة: تُستدعى من DispatchQueue.global، والكلاس
    /// @MainActor فبدونها ترث عزل الخيط الرئيسي (تحذير، وربما تجميد).
    /// لا تلمس أي حالة للكلاس: ملف فقط.
    private nonisolated static func normalizeWAV(at url: URL) {
        // تسجيل ضخم: تخطّي التطبيع بدل قراءة/نسخ مئات الميغابايت
        // في الذاكرة (الصوت نفسه يبقى كما هو صالحاً للتشغيل).
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize > 44, fileSize <= 64 * 1024 * 1024,
              var data = try? Data(contentsOf: url), data.count > 44 else { return }
        // إيجاد مقطع data داخل ملف WAV
        var offset = 12
        var dataStart: Int?
        var dataLength = 0
        while offset + 8 <= data.count {
            let chunkID = String(bytes: data[offset..<(offset + 4)], encoding: .ascii) ?? ""
            let chunkSize = Int(data[offset + 4]) | (Int(data[offset + 5]) << 8) | (Int(data[offset + 6]) << 16) | (Int(data[offset + 7]) << 24)
            if chunkID == "data" {
                dataStart = offset + 8
                dataLength = min(chunkSize, data.count - (offset + 8))
                break
            }
            offset += 8 + chunkSize + (chunkSize % 2)
        }
        guard let start = dataStart, dataLength >= 2 else { return }
        var peak = 0
        var index = start
        while index + 1 < start + dataLength {
            let sample = Int(Int16(bitPattern: UInt16(data[index]) | (UInt16(data[index + 1]) << 8)))
            peak = max(peak, abs(sample))
            index += 2
        }
        guard peak > 200, peak < 29000 else { return }
        let gain = 29000.0 / Double(peak)
        index = start
        while index + 1 < start + dataLength {
            let sample = Double(Int(Int16(bitPattern: UInt16(data[index]) | (UInt16(data[index + 1]) << 8))))
            let boosted = Int16(max(-32767.0, min(32767.0, sample * gain)))
            let bits = UInt16(bitPattern: boosted)
            data[index] = UInt8(bits & 0xFF)
            data[index + 1] = UInt8(bits >> 8)
            index += 2
        }
        try? data.write(to: url, options: .atomic)
    }

    /// النقر على المرساة: تشغيل، والنقر مرة أخرى: إيقاف.
    func togglePlayback(fileName: String) {
        if playingFileName == fileName {
            player?.stop()
            player = nil
            playingFileName = nil
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            let newPlayer = try AVAudioPlayer(contentsOf: fileURL(for: fileName))
            newPlayer.volume = 1.0
            newPlayer.prepareToPlay()
            guard newPlayer.play() else {
                errorMessage = "تعذّر تشغيل التسجيل."
                playingFileName = nil
                return
            }
            player = newPlayer
            playingFileName = fileName
            let duration = newPlayer.duration
            Task { @MainActor in
                let safeDuration = duration.isFinite ? min(max(duration, 0.1), 86_400) : 0.1
                try? await Task.sleep(nanoseconds: UInt64(safeDuration * 1_000_000_000))
                if playingFileName == fileName { playingFileName = nil; player = nil }
            }
        } catch {
            errorMessage = "تعذّر تشغيل التسجيل."
            playingFileName = nil
        }
    }

    func deleteFile(_ fileName: String) {
        if playingFileName == fileName { player?.stop(); player = nil; playingFileName = nil }
        try? FileManager.default.removeItem(at: fileURL(for: fileName))
    }
}

// MARK: - منتقيات صورة/فيديو (إدراج داخل الصفحة)

/// تحميل صورة من PHPicker بنفس منطق BoardPhotoImporter الحالي تماماً.
/// completion قد يُستدعى على خيط خلفي؛ المستدعي مسؤول عن الرجوع للرئيسي.
private func boardLoadPickedImage(from provider: NSItemProvider,
                                  completion: @escaping (UIImage?) -> Void) {
    let pngType = UTType.png.identifier
    guard provider.hasItemConformingToTypeIdentifier(pngType) else {
        guard provider.canLoadObject(ofClass: UIImage.self) else { completion(nil); return }
        provider.loadObject(ofClass: UIImage.self) { object, _ in
            completion(object as? UIImage)
        }
        return
    }
    provider.loadDataRepresentation(forTypeIdentifier: pngType) { data, _ in
        guard let data, let image = UIImage(data: data) else { completion(nil); return }
        completion(image)
    }
}

/// نسخ فيديو إلى BoardVideoStore متزامناً على الخيط الحالي، ثم حساب النسبة
/// واستدعاء callback على الرئيسي. يجب أن يُستدعى والملف المصدر ما زال
/// صالحاً (داخل completion منتقي الصور مثلاً، قبل اختفاء المؤقت).
private func boardImportVideoFile(from url: URL,
                                  onPickVideo: @escaping (String, CGFloat) -> Void,
                                  onReject: @escaping () -> Void) {
    guard let fileName = BoardVideoStore.importCopy(from: url) else {
        DispatchQueue.main.async { onReject() }
        return
    }
    Task {
        let ratio = await BoardVideoStore.aspectRatio(
            forFileAt: BoardVideoStore.fileURL(for: fileName))
        await MainActor.run { onPickVideo(fileName, ratio) }
    }
}

/// مثل السابق لكن النسخ على خيط خلفي، للكاميرا والملفات حيث يبقى المصدر
/// صالحاً ما دام المنتقي معروضاً (وهو يُغلق من callback نفسه).
private func boardImportVideoFileInBackground(from url: URL,
                                              onPickVideo: @escaping (String, CGFloat) -> Void,
                                              onReject: @escaping () -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        boardImportVideoFile(from: url, onPickVideo: onPickVideo, onReject: onReject)
    }
}

/// منتقي صور وفيديو معاً، عنصر واحد. الإلغاء يغلق المنتقي بلا callback
/// (نفس سلوك BoardPhotoImporter الحالي).
struct BoardPhotoVideoImporter: UIViewControllerRepresentable {
    let onPickImage: (UIImage) -> Void
    let onPickVideo: (String, CGFloat) -> Void
    var onReject: () -> Void = {}

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .any(of: [.images, .videos])
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .current
        let controller = PHPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator {
        Coordinator(onPickImage: onPickImage, onPickVideo: onPickVideo, onReject: onReject)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onPickImage: (UIImage) -> Void
        private let onPickVideo: (String, CGFloat) -> Void
        private let onReject: () -> Void

        init(onPickImage: @escaping (UIImage) -> Void,
             onPickVideo: @escaping (String, CGFloat) -> Void,
             onReject: @escaping () -> Void) {
            self.onPickImage = onPickImage
            self.onPickVideo = onPickVideo
            self.onReject = onReject
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider else { return } // إلغاء
            let pickImage = onPickImage
            let pickVideo = onPickVideo
            let reject = onReject

            // الصورة أولاً: صورة Live Photo تحمل تمثيل فيديو أيضاً،
            // والمقصود بها صورة.
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                boardLoadPickedImage(from: provider) { image in
                    DispatchQueue.main.async {
                        guard let image else { reject(); return }
                        pickImage(image)
                    }
                }
                return
            }

            guard provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
                    || provider.hasItemConformingToTypeIdentifier(UTType.video.identifier) else {
                DispatchQueue.main.async { reject() }
                return
            }
            // النوع الأخصّ المتاح حتى يحتفظ الملف بامتداده الحقيقي.
            let typeIdentifier = provider.registeredTypeIdentifiers.first {
                UTType($0)?.conforms(to: .movie) == true
            } ?? UTType.movie.identifier
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
                guard let url else {
                    DispatchQueue.main.async { reject() }
                    return
                }
                // انسخ فوراً هنا: الملف المؤقت يختفي بعد عودة هذا الـcompletion.
                boardImportVideoFile(from: url, onPickVideo: pickVideo, onReject: reject)
            }
        }
    }
}

/// تجميع نتائج متعددة مع الحفاظ على ترتيب الاختيار، بأمان عبر الخيوط.
/// تُحفظ البيانات المضغوطة المصغّرة لا الصور المفكوكة: عشرات الصور
/// عالية الدقة مفكوكة دفعة واحدة كانت تستدعي قتل الذاكرة.
private final class BoardIndexedImageCollector {
    private var storage: [Int: Data] = [:]
    private let lock = NSLock()

    func set(_ data: Data, at index: Int) {
        lock.lock()
        storage[index] = data
        lock.unlock()
    }

    var orderedImages: [UIImage] {
        lock.lock()
        defer { lock.unlock() }
        return storage.keys.sorted().compactMap { storage[$0] }
            .compactMap { UIImage(data: $0) }
    }
}

/// منتقي صور متعدد (معرض) يحافظ على ترتيب الاختيار، بسقف دفاعي
/// ١٠٠ صورة وتحميل تسلسلي مصغّر حتى لا تنفجر الذاكرة.
/// ما فشل تحميله يُتخطى، وإن فشل الكل يُستدعى onReject.
struct BoardGalleryImporter: UIViewControllerRepresentable {
    let onPickImages: ([UIImage]) -> Void
    var onReject: () -> Void = {}

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 100
        configuration.preferredAssetRepresentationMode = .current
        let controller = PHPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator {
        Coordinator(onPickImages: onPickImages, onReject: onReject)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onPickImages: ([UIImage]) -> Void
        private let onReject: () -> Void

        init(onPickImages: @escaping ([UIImage]) -> Void, onReject: @escaping () -> Void) {
            self.onPickImages = onPickImages
            self.onReject = onReject
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else { return } // إلغاء
            let pick = onPickImages
            let reject = onReject
            let collector = BoardIndexedImageCollector()
            let providers = results.map(\.itemProvider)
            // تسلسلياً صورةً صورة مع تصغير فوري وتحرير المفكوك، بدل
            // تحميل الكل بالتوازي بكامل الدقة في الذاكرة.
            func loadNext(_ index: Int) {
                guard index < providers.count else {
                    DispatchQueue.main.async {
                        let images = collector.orderedImages
                        if images.isEmpty { reject() } else { pick(images) }
                    }
                    return
                }
                boardLoadPickedImage(from: providers[index]) { image in
                    if let image {
                        let data: Data? = autoreleasepool {
                            image.boardCappedForStorage().boardPNGData()
                        }
                        if let data { collector.set(data, at: index) }
                    }
                    DispatchQueue.global(qos: .userInitiated).async {
                        loadNext(index + 1)
                    }
                }
            }
            loadNext(0)
        }
    }
}

/// كاميرا صورة وفيلم معاً. لا يغلق نفسه؛ المستدعي يغلق من الـcallbacks
/// (نفس نمط BoardCameraCapture الحالي).
struct BoardVideoCameraCapture: UIViewControllerRepresentable {
    let onCaptureImage: (UIImage) -> Void
    let onCaptureVideo: (String, CGFloat) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            picker.sourceType = .camera
            picker.cameraDevice = .rear
            picker.videoQuality = .typeHigh
        } else {
            picker.sourceType = .photoLibrary
        }
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator {
        Coordinator(onCaptureImage: onCaptureImage, onCaptureVideo: onCaptureVideo, onCancel: onCancel)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onCaptureImage: (UIImage) -> Void
        private let onCaptureVideo: (String, CGFloat) -> Void
        private let onCancel: () -> Void

        init(onCaptureImage: @escaping (UIImage) -> Void,
             onCaptureVideo: @escaping (String, CGFloat) -> Void,
             onCancel: @escaping () -> Void) {
            self.onCaptureImage = onCaptureImage
            self.onCaptureVideo = onCaptureVideo
            self.onCancel = onCancel
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let url = info[.mediaURL] as? URL {
                // الملف المؤقت صالح ما دام المنتقي معروضاً، والإغلاق من callback.
                boardImportVideoFileInBackground(from: url,
                                                 onPickVideo: onCaptureVideo,
                                                 onReject: onCancel)
            } else if let image = info[.originalImage] as? UIImage {
                onCaptureImage(image)
            } else {
                onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onCancel() }
    }
}

/// منتقي ملفات (صورة أو فيلم)، عنصر واحد، بلا نسخ وسيط: نقرأ الأصل
/// بـsecurity scope وننسخ الفيديو مباشرة إلى المخزن. الإلغاء يغلقه النظام
/// بلا callback حتى لا يظهر كخطأ.
struct BoardFileImporter: UIViewControllerRepresentable {
    let onPickImage: (UIImage) -> Void
    let onPickVideo: (String, CGFloat) -> Void
    var onReject: () -> Void = {}

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image, .movie],
                                                    asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator {
        Coordinator(onPickImage: onPickImage, onPickVideo: onPickVideo, onReject: onReject)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPickImage: (UIImage) -> Void
        private let onPickVideo: (String, CGFloat) -> Void
        private let onReject: () -> Void

        init(onPickImage: @escaping (UIImage) -> Void,
             onPickVideo: @escaping (String, CGFloat) -> Void,
             onReject: @escaping () -> Void) {
            self.onPickImage = onPickImage
            self.onPickVideo = onPickVideo
            self.onReject = onReject
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { onReject(); return }
            let pickImage = onPickImage
            let pickVideo = onPickVideo
            let reject = onReject
            let contentType = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
                ?? UTType(filenameExtension: url.pathExtension)

            if contentType?.conforms(to: .movie) == true {
                // المنتقي يبقى معروضاً حتى callback، فالـsecurity scope صالح أثناء النسخ.
                boardImportVideoFileInBackground(from: url, onPickVideo: pickVideo, onReject: reject)
                return
            }

            DispatchQueue.global(qos: .userInitiated).async {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let image = UIImage(contentsOfFile: url.path)
                DispatchQueue.main.async {
                    guard let image else { reject(); return }
                    pickImage(image)
                }
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            // النظام أغلق المنتقي؛ الإلغاء ليس خطأ فلا onReject.
        }
    }
}

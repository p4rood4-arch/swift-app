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
    var sizeDescription: String { ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file) }
    var dateDescription: String { let formatter = DateFormatter(); formatter.locale = Locale(identifier: "ar"); formatter.dateStyle = .medium; formatter.timeStyle = .short; return formatter.string(from: createdAt) }
}

@MainActor
final class ScreenRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isBusy = false
    @Published private(set) var recordings: [ScreenRecording] = []
    @Published var microphoneEnabled = true
    @Published var errorMessage: String?
    private let folderName = "CivilBoard/Recordings"
    
    init() { createFolderIfNeeded(); reload(); isRecording = RPScreenRecorder.shared().isRecording }
    private var folderURL: URL { (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory).appendingPathComponent(folderName, isDirectory: true) }
    private func createFolderIfNeeded() { try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true) }
    private func newRecordingURL() -> URL { let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd-HHmmss"; let name = "CivilBoard-\(formatter.string(from: Date()))"; return folderURL.appendingPathComponent(name).appendingPathExtension("mp4") }
    
    func reload() {
        createFolderIfNeeded(); let manager = FileManager.default
        let urls = (try? manager.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.creationDateKey, .fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        recordings = urls.filter { $0.pathExtension.lowercased() == "mp4" || $0.pathExtension.lowercased() == "mov" }.map { url in let values = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey]); return ScreenRecording(url: url, createdAt: values?.creationDate ?? Date(), fileSize: Int64(values?.fileSize ?? 0)) }.sorted { $0.createdAt > $1.createdAt }
    }
    
    func deleteRecording(_ recording: ScreenRecording) { try? FileManager.default.removeItem(at: recording.url); reload() }
    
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

struct RecordingLibraryView: View {
    @ObservedObject var recorder: ScreenRecorder; @Environment(\.dismiss) private var dismiss
    @State private var playerURL: URL?; @State private var shareURL: URL?; @State private var showShareSheet = false
    var body: some View {
        NavigationStack {
            List {
                Section { recordButton; Toggle("تسجيل صوت المايكروفون", isOn: $recorder.microphoneEnabled).disabled(recorder.isRecording); Button("وضع المايكروفون (إلغاء الضوضاء)") { recorder.showMicrophoneModes() } } footer: { Text("يسجّل الشاشة كاملة. أوقف التسجيل ليُحفظ المقطع هنا.") }
                LessonVideosSection()
                Section("التسجيلات") { if recorder.recordings.isEmpty { Text("لا توجد تسجيلات بعد.").foregroundStyle(.secondary) } else { ForEach(recorder.recordings) { recording in recordingRow(recording) } } }
            }
            .navigationTitle("التسجيل").navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button { recorder.reload() } label: { Label("تحديث", systemImage: "arrow.clockwise") }
                    Spacer()
                    Button("تم") { dismiss() }.font(.headline)
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(.ultraThinMaterial)
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .sheet(isPresented: Binding(get: { playerURL != nil }, set: { if !$0 { playerURL = nil } })) { if let playerURL { RecordingPlayerView(url: playerURL, recorder: recorder) } }
        .sheet(isPresented: $showShareSheet) { if let shareURL { PageListShareSheet(items: [shareURL]) } }
        .alert("Board", isPresented: Binding(get: { recorder.errorMessage != nil }, set: { if !$0 { recorder.errorMessage = nil } })) { Button("حسناً", role: .cancel) {} } message: { Text(recorder.errorMessage ?? "") }
    }
    private var recordButton: some View { Button { recorder.toggleRecording() } label: { HStack(spacing: 10) { Image(systemName: recorder.isRecording ? "stop.circle.fill" : "record.circle").font(.system(size: 20)).foregroundStyle(recorder.isRecording ? Color.red : Color.accentColor); Text(recorder.isRecording ? "إيقاف التسجيل" : "بدء التسجيل"); Spacer(); if recorder.isBusy { ProgressView() } } }.disabled(recorder.isBusy) }
    private func recordingRow(_ recording: ScreenRecording) -> some View {
        HStack(spacing: 12) { Image(systemName: "film").font(.system(size: 20)).foregroundStyle(.secondary); VStack(alignment: .leading, spacing: 3) { Text(recording.displayName).font(.subheadline).lineLimit(1); Text("\(recording.dateDescription) · \(recording.sizeDescription)").font(.caption).foregroundStyle(.secondary) }; Spacer() }
            .contentShape(Rectangle()).onTapGesture { playerURL = recording.url }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button { shareURL = recording.url; showShareSheet = true } label: { Label("مشاركة", systemImage: "square.and.arrow.up") }.tint(.blue)
                Button { BoardVideoPlaybackCenter.shared.playFloating(url: recording.url, title: recording.displayName); dismiss() } label: { Label("نافذة عائمة", systemImage: "rectangle.on.rectangle") }.tint(.orange)
                Button { BoardVideoPlaybackCenter.shared.requestEdit(url: recording.url, title: recording.displayName); dismiss() } label: { Label("تحرير", systemImage: "scissors") }.tint(.purple)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) { Button(role: .destructive) { recorder.deleteRecording(recording) } label: { Label("حذف", systemImage: "trash") } }
    }
}

extension ScreenRecorder {
    /// ينشئ مقطعاً جديداً من مجالات زمنية للمقطع الأصلي (قص / تقطيع / حذف جزء) ويحفظه في مجلد التسجيلات.
    /// كل مجال يُثبَّت داخل حدود مسار الفيديو ومسار الصوت الفعليين قبل الإدراج:
    /// إدراج مجال يتجاوز نهاية مسار (الصوت في تسجيلات الشاشة أقصر من الفيديو
    /// عادةً) أو يبدأ قبل الصفر أو يحمل زمناً غير منتهٍ قد يرمي استثناءً لا
    /// يمسكه do/catch فينهار التطبيق، لذا لا يصل insertTimeRange إلا مجال سليم.
    @discardableResult
    func exportClip(from url: URL, ranges: [CMTimeRange], suffix: String) async -> URL? {
        // تنقية المجالات: أزمنة منتهية فقط، بداية غير سالبة، ومدة حقيقية.
        let requested: [(start: Double, end: Double)] = ranges.compactMap { range in
            let start = range.start.seconds
            let end = range.end.seconds
            guard start.isFinite, end.isFinite else { return nil }
            let clampedStart = max(start, 0)
            guard end > clampedStart + 0.1 else { return nil }
            return (clampedStart, end)
        }
        guard !requested.isEmpty else { errorMessage = "المجال المحدد فارغ."; return nil }
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "الملف الأصلي لم يعد موجوداً."
            return nil
        }
        let asset = AVURLAsset(url: url)
        let composition = AVMutableComposition()
        var output: URL?
        do {
            let assetDuration = try await asset.load(.duration).seconds
            guard assetDuration.isFinite, assetDuration > 0.1 else {
                errorMessage = "تعذّرت قراءة مدة المقطع."
                return nil
            }
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard videoTracks.first != nil || audioTracks.first != nil else {
                errorMessage = "المقطع لا يحتوي مسار فيديو أو صوت صالحاً."
                return nil
            }
            // لا نضيف مساراً فارغاً أبداً: مسار فيديو بلا أي إدراج قد يُسقط التصدير.
            var videoTrack: AVMutableCompositionTrack?
            if videoTracks.first != nil {
                videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                guard videoTrack != nil else { errorMessage = "تعذّر تجهيز مسار الفيديو."; return nil }
            }
            var audioTrack: AVMutableCompositionTrack?
            if audioTracks.first != nil {
                audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                guard audioTrack != nil else { errorMessage = "تعذّر تجهيز مسار الصوت."; return nil }
            }
            if let source = videoTracks.first, let videoTrack {
                let transform = try await source.load(.preferredTransform)
                if transform.a.isFinite, transform.b.isFinite, transform.c.isFinite,
                   transform.d.isFinite, transform.tx.isFinite, transform.ty.isFinite {
                    videoTrack.preferredTransform = transform
                }
            }
            // حدود كل مسار فعلياً؛ مدة الأصل قد تتجاوز نهاية أحد المسارين.
            func trackBounds(_ track: AVAssetTrack?) async throws -> (start: Double, end: Double)? {
                guard let track else { return nil }
                let range = try await track.load(.timeRange)
                let start = range.start.seconds
                let duration = range.duration.seconds
                guard start.isFinite, duration.isFinite, duration > 0 else { return nil }
                return (max(start, 0), max(start + duration, 0))
            }
            let videoBounds = try await trackBounds(videoTracks.first)
            let audioBounds = try await trackBounds(audioTracks.first)
            // مسار موجود بحدود غير صالحة لا يُدرج منه شيء ولا يُترك فارغاً
            // في التركيب؛ المقطع تالف فنتوقف برسالة بدل المخاطرة.
            guard videoBounds != nil || audioBounds != nil,
                  videoTracks.first == nil || videoBounds != nil,
                  audioTracks.first == nil || audioBounds != nil else {
                errorMessage = "المقطع لا يحتوي مساراً قابلاً للقص."
                return nil
            }

            var cursor = CMTime.zero
            var insertedAny = false
            for item in requested {
                // المجال داخل حدود الفيديو إن وجد، وإلا داخل حدود الصوت.
                let primary = videoBounds ?? audioBounds
                guard let primary else { continue }
                let start = max(item.start, primary.start)
                let end = min(item.end, primary.end, assetDuration)
                guard end > start + 0.05 else { continue }
                let duration = end - start
                var insertedRange = false
                if let source = videoTracks.first, let videoTrack {
                    try videoTrack.insertTimeRange(
                        CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                    duration: CMTime(seconds: duration, preferredTimescale: 600)),
                        of: source, at: cursor)
                    insertedRange = true
                }
                if let source = audioTracks.first, let audioTrack, let audioBounds {
                    // الصوت يُثبَّت داخل حدوده هو، مع إزاحة تحفظ تزامنه مع الفيديو.
                    let audioStart = max(start, audioBounds.start)
                    let audioEnd = min(end, audioBounds.end)
                    if audioEnd > audioStart + 0.01 {
                        let audioCursor = CMTimeAdd(
                            cursor,
                            CMTime(seconds: audioStart - start, preferredTimescale: 600))
                        try audioTrack.insertTimeRange(
                            CMTimeRange(start: CMTime(seconds: audioStart, preferredTimescale: 600),
                                        duration: CMTime(seconds: audioEnd - audioStart, preferredTimescale: 600)),
                            of: source, at: audioCursor)
                        insertedRange = true
                    } else if videoTrack != nil {
                        // صمت صريح حتى لا ينزاح صوت المجالات التالية.
                        audioTrack.insertEmptyTimeRange(
                            CMTimeRange(start: cursor,
                                        duration: CMTime(seconds: duration, preferredTimescale: 600)))
                        insertedRange = true
                    }
                }
                guard insertedRange else { continue }
                cursor = CMTimeAdd(cursor, CMTime(seconds: duration, preferredTimescale: 600))
                insertedAny = true
            }
            guard insertedAny, cursor.seconds.isFinite, cursor.seconds > 0.05 else {
                errorMessage = "المجال المحدد خارج مدة المقطع."
                return nil
            }
            guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { errorMessage = "تعذّر تجهيز التصدير."; return nil }
            let folder = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let safeSuffix = suffix.isEmpty ? "cut" : suffix
            let baseName = "\(url.deletingPathExtension().lastPathComponent)-\(safeSuffix)-\(Int(Date().timeIntervalSince1970) % 100000)"
            var candidate = folder.appendingPathComponent(baseName).appendingPathExtension("mp4")
            var counter = 2
            // التصدير فوق ملف موجود يفشل؛ اسم فريد دائماً (قصّتان في نفس الثانية).
            while FileManager.default.fileExists(atPath: candidate.path) {
                candidate = folder.appendingPathComponent("\(baseName)-\(counter)").appendingPathExtension("mp4")
                counter += 1
            }
            output = candidate
            try await session.export(to: candidate, as: .mp4)
            let size = (try? candidate.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard FileManager.default.fileExists(atPath: candidate.path), size > 0 else {
                try? FileManager.default.removeItem(at: candidate)
                errorMessage = "لم يُنشأ ملف المقطع الجديد."
                return nil
            }
            reload()
            return candidate
        } catch {
            // لا نترك ملفاً جزئياً يظهر في القائمة كمقطع تالف.
            if let output { try? FileManager.default.removeItem(at: output) }
            errorMessage = error.localizedDescription
            return nil
        }
    }
}

struct RecordingPlayerView: View {
    let url: URL
    var recorder: ScreenRecorder? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var duration: Double = 0
    @State private var current: Double = 0
    @State private var markStart: Double?
    @State private var markEnd: Double?
    @State private var isScrubbing = false
    @State private var timeObserver: Any?
    @State private var busy = false
    @State private var status: String?
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                VideoPlayer(player: player)
                if duration > 0 {
                    VStack(spacing: 6) {
                        Slider(value: Binding(get: { clampedTime(current) }, set: { current = clampedTime($0) }), in: 0...max(duration, 0.1), onEditingChanged: { editing in
                            isScrubbing = editing
                            if !editing { seek(to: current) }
                        })
                        HStack {
                            Text(format(current)).monospacedDigit()
                            Spacer()
                            Text(format(duration)).monospacedDigit()
                        }.font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal)
                }
                if recorder != nil { editControls }
                if let status { Text(status).font(.footnote).foregroundStyle(.secondary).padding(.horizontal) }
            }
            .padding(.bottom, 8)
            .navigationTitle(url.deletingPathExtension().lastPathComponent).navigationBarTitleDisplayMode(.inline)
            // الإغلاق في الأسفل فقط، لا زر في شريط علوي (قاعدة Omar).
            .safeAreaInset(edge: .bottom) {
                Button("إغلاق") { dismiss() }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial)
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers]) // يمتزج مع مكالمة Muse ولا يقطعها؛ بلا تفعيل جلسة
            // onAppear قد يتكرر؛ مشغّل ثانٍ يترك مراقب وقت يتيماً يحدّث الحالة.
            guard player == nil else { return }
            let p = AVPlayer(url: url); player = p
            timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main) { time in
                // زمن غير منتهٍ (مقطع تالف/غير محدد المدة) لا يصل الحالة أبداً:
                // Slider وInt() ينهاران مع NaN.
                guard !isScrubbing, time.seconds.isFinite else { return }
                current = clampedTime(time.seconds)
            }
            p.play()
        }
        .onDisappear {
            if let observer = timeObserver { player?.removeTimeObserver(observer); timeObserver = nil }
            player?.pause(); player = nil
        }
        .task {
            if let value = try? await AVURLAsset(url: url).load(.duration).seconds,
               value.isFinite, value > 0 {
                duration = value
                current = clampedTime(current)
                if let start = markStart { markStart = clampedTime(start) }
                if let end = markEnd { markEnd = clampedTime(end) }
            }
        }
    }
    
    private var editControls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { markStart = clampedTime(current); player?.pause() } label: { Label(markStart.map { "البداية \(format($0))" } ?? "تحديد البداية", systemImage: "arrow.right.to.line") }
                Button { markEnd = clampedTime(current); player?.pause() } label: { Label(markEnd.map { "النهاية \(format($0))" } ?? "تحديد النهاية", systemImage: "arrow.left.to.line") }
                Button { markStart = nil; markEnd = nil } label: { Image(systemName: "xmark.circle") }
            }.buttonStyle(.bordered).font(.footnote)
            HStack(spacing: 8) {
                Button { trimSelection() } label: { Label("قص", systemImage: "scissors") }
                Button { splitAtPlayhead() } label: { Label("تقطيع", systemImage: "rectangle.split.2x1") }
                Button(role: .destructive) { removeSelection() } label: { Label("حذف الجزء", systemImage: "trash") }
            }.buttonStyle(.borderedProminent).font(.footnote)
            if busy { ProgressView() }
        }.disabled(busy).padding(.horizontal)
    }
    
    /// زمن آمن دائماً: منتهٍ، غير سالب، وداخل المدة إن عُرفت.
    private func clampedTime(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        let lower = max(seconds, 0)
        return duration.isFinite && duration > 0 ? min(lower, duration) : lower
    }
    private func range(_ a: Double, _ b: Double) -> CMTimeRange {
        let start = clampedTime(min(a, b))
        let end = max(clampedTime(max(a, b)), start)
        return CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                           end: CMTime(seconds: end, preferredTimescale: 600))
    }
    private func selection() -> (Double, Double) {
        let a = clampedTime(markStart ?? 0)
        let b = clampedTime(markEnd ?? duration)
        return (min(a, b), max(a, b))
    }
    private func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        player?.seek(to: CMTime(seconds: clampedTime(seconds), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    private func format(_ seconds: Double) -> String {
        // Int(NaN/∞/قيمة ضخمة) ينهار فوراً؛ نثبّت قبل التحويل.
        let safe = seconds.isFinite ? min(max(seconds, 0), 604_800) : 0
        let total = Int(safe.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
    
    private func run(_ message: String, _ job: @escaping (ScreenRecorder) async -> Bool) {
        guard let recorder, !busy else { return }
        // بلا مدة معروفة بعد تكون حدود القص خاطئة؛ انتظر تحميلها بدل مجال فاسد.
        guard duration.isFinite, duration > 0.1 else {
            status = "جارٍ تحميل المقطع… جرّب بعد لحظة."
            return
        }
        busy = true; status = nil
        Task { @MainActor in
            let ok = await job(recorder)
            busy = false
            status = ok ? message : "لم يتم إنشاء مقطع جديد."
        }
    }
    
    /// قص: يحتفظ بالجزء المحدد فقط في مقطع جديد.
    private func trimSelection() {
        let (a, b) = selection()
        run("تم حفظ المقطع المقصوص في قائمة التسجيلات.") { await $0.exportClip(from: url, ranges: [range(a, b)], suffix: "cut") != nil }
    }
    
    /// تقطيع: يقسم المقطع عند موضع التشغيل الحالي إلى مقطعين.
    private func splitAtPlayhead() {
        let t = clampedTime(current)
        guard duration.isFinite, duration > 0.6, t > 0.3, t < duration - 0.3 else { status = "ضع المؤشر داخل المقطع ثم اضغط تقطيع."; return }
        run("تم تقطيع المقطع إلى جزئين في قائمة التسجيلات.") { recorder in
            let first = await recorder.exportClip(from: url, ranges: [range(0, t)], suffix: "part1")
            let second = await recorder.exportClip(from: url, ranges: [range(t, duration)], suffix: "part2")
            return first != nil && second != nil
        }
    }
    
    /// حذف الجزء المحدد وإبقاء الباقي في مقطع جديد.
    private func removeSelection() {
        let (a, b) = selection()
        run("تم حفظ المقطع بعد حذف الجزء المحدد.") { await $0.exportClip(from: url, ranges: [range(0, a), range(b, duration)], suffix: "edit") != nil }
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
    private static func normalizeWAV(at url: URL) {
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

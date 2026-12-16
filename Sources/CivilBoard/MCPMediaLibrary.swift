import Foundation
import UIKit
import SwiftUI
import AVFoundation

/// مكتبة مقاطع الشرح والملاحظات الصوتية: قائمة/مشاركة/دمج/قص/ترتيب
/// وحذف ناعم إلى المهملات مع استعادة، وملاحظات صوتية بصوت Muse (TTS)
/// مرساة بجانب سطر الشرح. الحذف نقلٌ إلى مجلد .trash لا مسح نهائي.
enum MediaLibrary {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var lessonsFolder: URL { documents.appendingPathComponent("Lessons", isDirectory: true) }
    static var recordingsFolder: URL {
        documents.appendingPathComponent("CivilBoard/Recordings", isDirectory: true)
    }
    static var audioFolder: URL {
        documents.appendingPathComponent("CivilBoard/AudioAnchors", isDirectory: true)
    }

    static func ensure(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    static func files(in folder: URL, extensions: [String]) -> [URL] {
        ensure(folder)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles])) ?? []
        return urls
            .filter { extensions.contains($0.pathExtension.lowercased()) }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return a > b
            }
    }

    static func trashFolder(for folder: URL) -> URL {
        folder.appendingPathComponent(".trash", isDirectory: true)
    }

    @discardableResult
    static func moveToTrash(_ url: URL) -> Bool {
        let trash = trashFolder(for: url.deletingLastPathComponent())
        ensure(trash)
        var destination = trash.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: destination.path) {
            destination = trash.appendingPathComponent(
                "\(url.deletingPathExtension().lastPathComponent)-\(Int(Date().timeIntervalSince1970)).\(url.pathExtension)")
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return true
        } catch { return false }
    }

    @discardableResult
    static func restoreFromTrash(_ url: URL) -> Bool {
        let parent = url.deletingLastPathComponent().deletingLastPathComponent()
        var destination = parent.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: destination.path) {
            destination = parent.appendingPathComponent(
                "\(url.deletingPathExtension().lastPathComponent)-restored.\(url.pathExtension)")
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return true
        } catch { return false }
    }

    static func describe(_ url: URL, index: Int) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
        let size = ByteCountFormatter.string(
            fromByteCount: Int64(values?.fileSize ?? 0), countStyle: .file)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ar")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let date = values?.creationDate.map { formatter.string(from: $0) } ?? ""
        return "[\(index)] \(url.lastPathComponent) — \(size) — \(date)"
    }

    /// يكتب عينات PCM أحادية كملف WAV 16-bit.
    static func writeWAV(samples: [Float], sampleRate: Double, to url: URL) throws {
        // معدل/عينات غير منتهية كانت تنهار في Int/UInt32/Int16.
        guard sampleRate.isFinite, sampleRate >= 8000, sampleRate <= 192_000,
              samples.count <= 100_000_000 else {
            throw MCPToolError(message: "بيانات صوت غير صالحة لكتابة WAV.")
        }
        var data = Data()
        let channels = 1
        let bitsPerSample = 16
        let byteRate = Int(sampleRate) * channels * bitsPerSample / 8
        let blockAlign = channels * bitsPerSample / 8
        let dataSize = samples.count * 2
        func appendString(_ string: String) { data.append(string.data(using: .ascii)!) }
        func appendUInt32(_ value: UInt32) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        func appendUInt16(_ value: UInt16) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        appendString("RIFF")
        appendUInt32(UInt32(36 + dataSize))
        appendString("WAVEfmt ")
        appendUInt32(16)
        appendUInt16(1)
        appendUInt16(UInt16(channels))
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(byteRate))
        appendUInt16(UInt16(blockAlign))
        appendUInt16(UInt16(bitsPerSample))
        appendString("data")
        appendUInt32(UInt32(dataSize))
        for sample in samples {
            let clamped: Float = sample.isFinite ? min(max(sample, -1), 1) : 0
            appendUInt16(UInt16(bitPattern: Int16(clamped * 32767)))
        }
        try data.write(to: url)
    }
}

extension MCPTools {

    static let extraToolNames4: [String] = [
        "list_lesson_videos", "share_video", "merge_videos", "trim_video",
        "delete_video", "restore_video", "list_media_trash",
        "voice_note", "list_audio_clips", "play_audio_clip",
        "delete_audio_clip", "restore_audio_clip"
    ]

    private static func videoURLs(source: String) -> [URL] {
        switch source {
        case "recording", "recordings", "screen":
            return MediaLibrary.files(in: MediaLibrary.recordingsFolder,
                                      extensions: ["mp4", "mov"])
        case "all":
            return MediaLibrary.files(in: MediaLibrary.lessonsFolder, extensions: ["mp4", "mov"])
                + MediaLibrary.files(in: MediaLibrary.recordingsFolder, extensions: ["mp4", "mov"])
        default:
            return MediaLibrary.files(in: MediaLibrary.lessonsFolder, extensions: ["mp4", "mov"])
        }
    }

    private static func pickVideo(args: [String: Any], urls: [URL]) throws -> URL {
        if let name = stringArg(args, "name") ?? stringArg(args, "file") {
            guard let found = urls.first(where: { $0.lastPathComponent == name }) else {
                throw MCPToolError(message: "لا فيديو باسم \(name). استخدم list_lesson_videos.")
            }
            return found
        }
        let i = intArg(args, "index") ?? 0
        guard urls.indices.contains(i) else {
            throw MCPToolError(message: "لا فيديو برقم \(i). استخدم list_lesson_videos.")
        }
        return urls[i]
    }

    /// يدمج/يقص مقاطع بترتيب معطى إلى ملف واحد في مجلد Lessons.
    private static func composeVideos(clips: [(url: URL, start: Double, end: Double?)],
                                      title: String) async throws -> URL {
        let composition = AVMutableComposition()
        let videoTrack = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        let audioTrack = composition.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        var insertedAny = false
        for clip in clips {
            let asset = AVURLAsset(url: clip.url)
            let duration = try await asset.load(.duration)
            // نفس حاجز كراش القص الأصلي: مجالات غير منتهية أو خارج
            // حدود المسار الفعلية في insertTimeRange ترمي استثناء
            // Objective-C ينهار به التطبيق (لا خطأ Swift قابل للمسك).
            guard duration.isNumeric, duration.seconds.isFinite,
                  duration.seconds > 0, clip.start.isFinite else { continue }
            let assetDuration = duration.seconds
            let startSeconds = min(max(clip.start, 0), assetDuration)
            let rawEnd = clip.end ?? assetDuration
            guard rawEnd.isFinite else { continue }
            let endSeconds = min(max(rawEnd, startSeconds), assetDuration)
            guard endSeconds - startSeconds > 0.01 else { continue }

            func trackBounds(_ track: AVAssetTrack?) async throws -> (start: Double, end: Double)? {
                guard let track else { return nil }
                let range = try await track.load(.timeRange)
                let start = range.start.seconds
                let end = range.end.seconds
                guard start.isFinite, end.isFinite, end > start else { return nil }
                return (max(start, 0), min(end, assetDuration))
            }

            let videoSource = try await asset.loadTracks(withMediaType: .video).first
            let audioSource = try await asset.loadTracks(withMediaType: .audio).first
            let videoBounds = try await trackBounds(videoSource)
            let audioBounds = try await trackBounds(audioSource)
            // المجال المشترك داخل حدود المسارين معاً حتى لا يتجاوز
            // الصوت الأقصر من الفيديو (سبب الكراش الأصلي).
            var clipStart = startSeconds
            var clipEnd = endSeconds
            if let videoBounds {
                clipStart = max(clipStart, videoBounds.start)
                clipEnd = min(clipEnd, videoBounds.end)
            }
            if let audioBounds {
                clipStart = max(clipStart, audioBounds.start)
                clipEnd = min(clipEnd, audioBounds.end)
            }
            guard clipEnd - clipStart > 0.01,
                  (videoSource != nil && videoBounds != nil)
                    || (audioSource != nil && audioBounds != nil) else { continue }
            let range = CMTimeRange(
                start: CMTime(seconds: clipStart, preferredTimescale: 600),
                end: CMTime(seconds: clipEnd, preferredTimescale: 600))
            var insertedClip = false
            if let videoSource, videoBounds != nil, let videoTrack {
                if !insertedAny {
                    let transform = try await videoSource.load(.preferredTransform)
                    if transform.a.isFinite, transform.b.isFinite,
                       transform.c.isFinite, transform.d.isFinite,
                       transform.tx.isFinite, transform.ty.isFinite {
                        videoTrack.preferredTransform = transform
                    }
                }
                try videoTrack.insertTimeRange(range, of: videoSource, at: cursor)
                insertedClip = true
            }
            if let audioSource, audioBounds != nil, let audioTrack {
                try audioTrack.insertTimeRange(range, of: audioSource, at: cursor)
                insertedClip = true
            }
            guard insertedClip else { continue }
            cursor = CMTimeAdd(cursor, range.duration)
            insertedAny = true
        }
        guard insertedAny, cursor.seconds > 0.1 else {
            throw MCPToolError(message: "لا مقاطع صالحة للدمج/القص.")
        }
        guard let exporter = AVAssetExportSession(
            asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw MCPToolError(message: "تعذّر تجهيز تصدير الفيديو.")
        }
        MediaLibrary.ensure(MediaLibrary.lessonsFolder)
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
            .joined(separator: "-")
        let stamp = Int(Date().timeIntervalSince1970) % 1000000
        let output = MediaLibrary.lessonsFolder
            .appendingPathComponent("\(safe.isEmpty ? "merged" : safe)-\(stamp).mp4")
        try await exporter.export(to: output, as: .mp4)
        return output
    }

    static func extraTool4(name: String, args: [String: Any],
                           session: EditorSession) async throws -> String? {
        guard extraToolNames4.contains(name) else { return nil }
        let doc = try currentDocument(session)
        let index = min(max(session.activePageIndex, 0), max(doc.pages.count - 1, 0))
        let page = doc.pages[index]
        let source = (stringArg(args, "source") ?? "lesson").lowercased()

        switch name {
        case "list_lesson_videos":
            let lessons = videoURLs(source: "lesson")
            let recordings = videoURLs(source: "recording")
            var lines: [String] = []
            lines.append("فيديوهات الشرح (source=lesson):")
            lines += lessons.isEmpty ? ["لا شيء بعد."]
                : lessons.enumerated().map { MediaLibrary.describe($0.element, index: $0.offset) }
            lines.append("تسجيلات الشاشة (source=recording):")
            lines += recordings.isEmpty ? ["لا شيء بعد."]
                : recordings.enumerated().map { MediaLibrary.describe($0.element, index: $0.offset) }
            lines.append("شارك بـ share_video، ادمج بـ merge_videos، قصّ بـ trim_video، احذف ناعماً بـ delete_video.")
            return lines.joined(separator: "\n")

        case "share_video":
            let url = try pickVideo(args: args, urls: videoURLs(source: source))
            FileExporter.export(url)
            return "فُتحت نافذة مشاركة الفيديو «\(url.lastPathComponent)» أمام عمر."

        case "merge_videos":
            let urls = videoURLs(source: source)
            var indices: [Int] = []
            if let raw = args["indices"] as? [Any] {
                indices = raw.compactMap { ($0 as? NSNumber)?.intValue }
            } else if let raw = args["order"] as? [Any] {
                indices = raw.compactMap { ($0 as? NSNumber)?.intValue }
            }
            guard indices.count >= 2 else {
                throw MCPToolError(message: "indices: رقما فيديو على الأقل بالترتيب المطلوب (من list_lesson_videos).")
            }
            var clips: [(url: URL, start: Double, end: Double?)] = []
            for i in indices {
                guard urls.indices.contains(i) else {
                    throw MCPToolError(message: "لا فيديو برقم \(i).")
                }
                clips.append((urls[i], 0, nil))
            }
            let output = try await composeVideos(
                clips: clips, title: stringArg(args, "title") ?? "merged-lesson")
            return "دُمجت \(clips.count) مقاطع بالترتيب المعطى في «\(output.lastPathComponent)» بمجلد Lessons، جاهز للمشاركة بـ share_video."

        case "trim_video":
            let url = try pickVideo(args: args, urls: videoURLs(source: source))
            let start = doubleArg(args, "start") ?? 0
            let end = doubleArg(args, "end")
            guard end == nil || (end ?? 0) > start else {
                throw MCPToolError(message: "end يجب أن يكون أكبر من start (بالثواني).")
            }
            let base = url.deletingPathExtension().lastPathComponent
            let output = try await composeVideos(
                clips: [(url, start, end)],
                title: stringArg(args, "title") ?? (base + "-trimmed"))
            return "قُصّ الفيديو من \(start) إلى \(end.map { "\($0)" } ?? "النهاية") ثانية في «\(output.lastPathComponent)» بمجلد Lessons."

        case "delete_video":
            let url = try pickVideo(args: args, urls: videoURLs(source: source))
            guard MediaLibrary.moveToTrash(url) else {
                throw MCPToolError(message: "تعذّر نقل الفيديو إلى المهملات.")
            }
            return "نُقل «\(url.lastPathComponent)» إلى مهملات الفيديو (حذف ناعم؛ استعده بـ restore_video)."

        case "restore_video":
            let trash = MediaLibrary.trashFolder(
                for: source == "recording" ? MediaLibrary.recordingsFolder : MediaLibrary.lessonsFolder)
            let trashed = MediaLibrary.files(in: trash, extensions: ["mp4", "mov"])
            let url = try pickVideo(args: args, urls: trashed)
            guard MediaLibrary.restoreFromTrash(url) else {
                throw MCPToolError(message: "تعذّر استعادة الفيديو.")
            }
            return "استُعيد «\(url.lastPathComponent)» من المهملات."

        case "list_media_trash":
            var lines: [String] = ["مهملات الفيديو (شرح):"]
            let lessonTrash = MediaLibrary.files(
                in: MediaLibrary.trashFolder(for: MediaLibrary.lessonsFolder),
                extensions: ["mp4", "mov"])
            lines += lessonTrash.isEmpty ? ["فارغة."]
                : lessonTrash.enumerated().map { MediaLibrary.describe($0.element, index: $0.offset) }
            lines.append("مهملات تسجيلات الشاشة:")
            let recTrash = MediaLibrary.files(
                in: MediaLibrary.trashFolder(for: MediaLibrary.recordingsFolder),
                extensions: ["mp4", "mov"])
            lines += recTrash.isEmpty ? ["فارغة."]
                : recTrash.enumerated().map { MediaLibrary.describe($0.element, index: $0.offset) }
            lines.append("مهملات الصوت:")
            let audioTrash = MediaLibrary.files(
                in: MediaLibrary.trashFolder(for: MediaLibrary.audioFolder),
                extensions: ["wav", "m4a", "caf", "mp3"])
            lines += audioTrash.isEmpty ? ["فارغة."]
                : audioTrash.enumerated().map { MediaLibrary.describe($0.element, index: $0.offset) }
            return lines.joined(separator: "\n")

        case "voice_note":
            guard let text = stringArg(args, "text"), !text.isEmpty else {
                throw MCPToolError(message: "text مطلوب (نص الملاحظة الصوتية).")
            }
            let samples = await LessonVideoRecorder.synthesizePCM(text: text)
            guard !samples.isEmpty else {
                throw MCPToolError(message: "تعذّر توليد الصوت العربي على هذا الجهاز.")
            }
            MediaLibrary.ensure(MediaLibrary.audioFolder)
            let fileName = "muse-voice-\(Int(Date().timeIntervalSince1970))-\(Int.random(in: 1000...9999)).wav"
            let url = MediaLibrary.audioFolder.appendingPathComponent(fileName)
            try MediaLibrary.writeWAV(samples: samples,
                                      sampleRate: LessonVideoRecorder.sampleRate, to: url)
            // الموضع: x,y صريحان، أو بجانب سطر point_text (OCR)، أو منتصف الصفحة.
            var point = CGPoint(x: page.pageSize.width / 2, y: page.pageSize.height / 2)
            if let x = doubleArg(args, "x"), let y = doubleArg(args, "y") {
                point = CGPoint(x: CGFloat(min(max(x, 0), 1)) * page.pageSize.width,
                                y: CGFloat(min(max(y, 0), 1)) * page.pageSize.height)
            } else if let lineText = stringArg(args, "point_text"), !lineText.isEmpty {
                var lineArgs = args
                lineArgs["text"] = lineText
                if let matched = try? await matchedTextRects(session: session, args: lineArgs),
                   let rect = matched.rects.first {
                    // المرساة بجانب السطر: يساره إن اتسع، وإلا يمينه.
                    let anchorX = rect.minX > 60 ? rect.minX - 34 : rect.maxX + 34
                    point = CGPoint(x: min(max(anchorX, 24), page.pageSize.width - 24),
                                    y: rect.midY)
                }
            }
            session.addAudioAnchor(fileName: fileName, documentID: doc.id,
                                   pageIndex: index, point: point)
            session.save()
            let seconds = Double(samples.count) / LessonVideoRecorder.sampleRate
            return "سُجّلت ملاحظة صوتية بصوت Muse (\(String(format: "%.1f", seconds)) ثانية) ووُضعت مرساتها بجانب السطر في صفحة \(index + 1)؛ انقرها للتشغيل. الملف: \(fileName)"

        case "list_audio_clips":
            let clips = MediaLibrary.files(in: MediaLibrary.audioFolder,
                                           extensions: ["wav", "m4a", "caf", "mp3"])
            var lines: [String] = ["مراسي الصوت في الصفحة الحالية:"]
            if page.extras.audioAnchors.isEmpty {
                lines.append("لا مراسي في هذه الصفحة.")
            } else {
                for (i, anchor) in page.extras.audioAnchors.enumerated() {
                    let fx = frac(anchor.x, page.pageSize.width)
                    let fy = frac(anchor.y, page.pageSize.height)
                    lines.append("audio[\(i)] \(anchor.fileName) عند x=\(fx) y=\(fy)")
                }
            }
            lines.append("كل المقاطع الصوتية:")
            lines += clips.isEmpty ? ["لا مقاطع."]
                : clips.enumerated().map { MediaLibrary.describe($0.element, index: $0.offset) }
            let trash = MediaLibrary.files(
                in: MediaLibrary.trashFolder(for: MediaLibrary.audioFolder),
                extensions: ["wav", "m4a", "caf", "mp3"])
            lines.append("مهملات الصوت:")
            lines += trash.isEmpty ? ["فارغة."]
                : trash.enumerated().map { MediaLibrary.describe($0.element, index: $0.offset) }
            return lines.joined(separator: "\n")

        case "play_audio_clip":
            if (stringArg(args, "action") ?? "play").lowercased() == "stop" {
                if let playing = AudioAnchorRecorder.shared.playingFileName {
                    AudioAnchorRecorder.shared.togglePlayback(fileName: playing)
                }
                return "أُوقف تشغيل الصوت."
            }
            let fileName: String
            if let name = stringArg(args, "name") ?? stringArg(args, "file") {
                fileName = name
            } else {
                let clips = MediaLibrary.files(in: MediaLibrary.audioFolder,
                                               extensions: ["wav", "m4a", "caf", "mp3"])
                let i = intArg(args, "index") ?? 0
                guard clips.indices.contains(i) else {
                    throw MCPToolError(message: "لا مقطع صوتي برقم \(i). استخدم list_audio_clips.")
                }
                fileName = clips[i].lastPathComponent
            }
            AudioAnchorRecorder.shared.togglePlayback(fileName: fileName)
            return "تشغيل/إيقاف المقطع \(fileName)."

        case "delete_audio_clip":
            let fileName: String
            if let name = stringArg(args, "name") ?? stringArg(args, "file") {
                fileName = name
            } else if let i = intArg(args, "index"),
                      page.extras.audioAnchors.indices.contains(i),
                      boolArg(args, "anchor") ?? false {
                fileName = page.extras.audioAnchors[i].fileName
            } else {
                let clips = MediaLibrary.files(in: MediaLibrary.audioFolder,
                                               extensions: ["wav", "m4a", "caf", "mp3"])
                let i = intArg(args, "index") ?? -1
                guard clips.indices.contains(i) else {
                    throw MCPToolError(message: "لا مقطع برقم \(i). استخدم list_audio_clips.")
                }
                fileName = clips[i].lastPathComponent
            }
            let url = MediaLibrary.audioFolder.appendingPathComponent(fileName)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw MCPToolError(message: "الملف \(fileName) غير موجود (ربما في المهملات أصلاً).")
            }
            guard MediaLibrary.moveToTrash(url) else {
                throw MCPToolError(message: "تعذّر نقل المقطع إلى المهملات.")
            }
            return "نُقل المقطع \(fileName) إلى مهملات الصوت (حذف ناعم؛ مرساته تبقى واستعده بـ restore_audio_clip فيعود يعمل)."

        case "restore_audio_clip":
            let trash = MediaLibrary.trashFolder(for: MediaLibrary.audioFolder)
            let trashed = MediaLibrary.files(in: trash,
                                             extensions: ["wav", "m4a", "caf", "mp3"])
            let url: URL
            if let name = stringArg(args, "name") ?? stringArg(args, "file") {
                guard let found = trashed.first(where: { $0.lastPathComponent == name }) else {
                    throw MCPToolError(message: "لا مقطع \(name) في المهملات.")
                }
                url = found
            } else {
                let i = intArg(args, "index") ?? 0
                guard trashed.indices.contains(i) else {
                    throw MCPToolError(message: "لا مقطع برقم \(i) في المهملات.")
                }
                url = trashed[i]
            }
            guard MediaLibrary.restoreFromTrash(url) else {
                throw MCPToolError(message: "تعذّر استعادة المقطع.")
            }
            if let x = doubleArg(args, "x"), let y = doubleArg(args, "y") {
                let point = CGPoint(x: CGFloat(min(max(x, 0), 1)) * page.pageSize.width,
                                    y: CGFloat(min(max(y, 0), 1)) * page.pageSize.height)
                session.addAudioAnchor(fileName: url.lastPathComponent,
                                       documentID: doc.id, pageIndex: index, point: point)
                session.save()
                return "استُعيد المقطع \(url.lastPathComponent) ووُضعت مرساته في الصفحة الحالية."
            }
            return "استُعيد المقطع \(url.lastPathComponent) من المهملات؛ مرساته القديمة تعود تعمل."

        default:
            return nil
        }
    }
}

// MARK: - واجهة مكتبة المقاطع (ضغط مطوّل على زر التسجيل الصوتي)

struct AudioClipsLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var clips: [URL] = []
    @State private var trashed: [URL] = []
    @State private var refreshToken = 0

    var body: some View {
        NavigationStack {
            List {
                Section("المقاطع الصوتية") {
                    if clips.isEmpty {
                        Text("لا مقاطع بعد.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(clips.enumerated()), id: \.element) { _, url in
                        clipRow(url, inTrash: false)
                    }
                }
                Section("المهملات") {
                    if trashed.isEmpty {
                        Text("المهملات فارغة.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(trashed.enumerated()), id: \.element) { _, url in
                        clipRow(url, inTrash: true)
                    }
                }
            }
            .navigationTitle("المقاطع الصوتية")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق") { dismiss() }
                }
            }
            .onAppear { reload() }
            .id(refreshToken)
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func reload() {
        clips = MediaLibrary.files(in: MediaLibrary.audioFolder,
                                   extensions: ["wav", "m4a", "caf", "mp3"])
        trashed = MediaLibrary.files(
            in: MediaLibrary.trashFolder(for: MediaLibrary.audioFolder),
            extensions: ["wav", "m4a", "caf", "mp3"])
    }

    private func clipRow(_ url: URL, inTrash: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: inTrash ? "trash" : "waveform")
                .foregroundStyle(.secondary)
            Text(url.lastPathComponent)
                .font(.subheadline)
                .lineLimit(1)
            Spacer()
            if !inTrash {
                Button {
                    AudioAnchorRecorder.shared.togglePlayback(fileName: url.lastPathComponent)
                } label: {
                    Image(systemName: "play.circle")
                }
                .buttonStyle(.plain)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if inTrash {
                Button {
                    _ = MediaLibrary.restoreFromTrash(url)
                    reload()
                    refreshToken += 1
                } label: {
                    Label("استعادة", systemImage: "arrow.uturn.backward")
                }
                .tint(.green)
            } else {
                Button(role: .destructive) {
                    _ = MediaLibrary.moveToTrash(url)
                    reload()
                    refreshToken += 1
                } label: {
                    Label("حذف", systemImage: "trash")
                }
            }
        }
    }
}

/// قسم فيديوهات الشرح داخل مكتبة التسجيلات: قائمة جاهزة للمشاركة والحذف الناعم.
struct LessonVideosSection: View {
    @State private var videos: [URL] = []
    @State private var trashed: [URL] = []
    @State private var shareURL: URL?
    @State private var showShareSheet = false
    @State private var refreshToken = 0

    var body: some View {
        Section("فيديوهات الشرح") {
            if videos.isEmpty {
                Text("لا فيديوهات شرح بعد.").foregroundStyle(.secondary)
            }
            ForEach(Array(videos.enumerated()), id: \.element) { _, url in
                videoRow(url, inTrash: false)
            }
            if !trashed.isEmpty {
                Text("مهملات الفيديو").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(trashed.enumerated()), id: \.element) { _, url in
                    videoRow(url, inTrash: true)
                }
            }
        }
        .onAppear { reload() }
        .sheet(isPresented: $showShareSheet) {
            if let shareURL { PageListShareSheet(items: [shareURL]) }
        }
    }

    private func reload() {
        videos = MediaLibrary.files(in: MediaLibrary.lessonsFolder,
                                    extensions: ["mp4", "mov"])
        trashed = MediaLibrary.files(
            in: MediaLibrary.trashFolder(for: MediaLibrary.lessonsFolder),
            extensions: ["mp4", "mov"])
    }

    private func videoRow(_ url: URL, inTrash: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: inTrash ? "trash" : "film")
                .foregroundStyle(.secondary)
            Text(url.lastPathComponent)
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .frame(height: 44)
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if !inTrash {
                Button {
                    shareURL = url
                    showShareSheet = true
                } label: {
                    Label("مشاركة", systemImage: "square.and.arrow.up")
                }
                .tint(.blue)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if inTrash {
                Button {
                    _ = MediaLibrary.restoreFromTrash(url)
                    reload()
                    refreshToken += 1
                } label: {
                    Label("استعادة", systemImage: "arrow.uturn.backward")
                }
                .tint(.green)
            } else {
                Button(role: .destructive) {
                    _ = MediaLibrary.moveToTrash(url)
                    reload()
                    refreshToken += 1
                } label: {
                    Label("حذف", systemImage: "trash")
                }
            }
        }
    }
}

import SwiftUI
import UIKit
import Combine

// Focus sessions tie deep-work timers to Omar's own study material.

// MARK: - محرك التركيز (Focus Engine)
// جلسات تركيز عميق على طريقة بومودورو لكن مربوطة بدراسة عمر نفسه:
// Muse يبدأ الجلسة بموضوع الدرس، والتطبيق يحسب دقائق اليوم نحو هدف
// يومي، ويربط التركيز بالذاكرة الحية ومدرب الامتحان. لا تطبيق
// ملاحظات يحوّل وقت المذاكرة نفسه إلى نظام تحفيز حي هكذا.

enum FocusPhase: String {
    case idle
    case focus
    case rest
    case longRest

    var title: String {
        switch self {
        case .idle: return "جاهز للتركيز"
        case .focus: return "تركيز عميق"
        case .rest: return "استراحة قصيرة"
        case .longRest: return "استراحة طويلة"
        }
    }

    var symbol: String {
        switch self {
        case .idle: return "target"
        case .focus: return "flame.fill"
        case .rest: return "cup.and.saucer.fill"
        case .longRest: return "moon.zzz.fill"
        }
    }
}

@MainActor
final class FocusStore: ObservableObject {
    static let shared = FocusStore()

    @Published var isPresented = false
    @Published private(set) var phase: FocusPhase = .idle
    @Published private(set) var topic = ""
    @Published private(set) var isPaused = false
    @Published private(set) var sessionsToday = 0
    @Published private(set) var minutesToday = 0
    @Published private(set) var totalSessions = 0
    @Published private(set) var totalMinutes = 0
    @Published private(set) var bestDayMinutes = 0
    @Published var dailyGoalMinutes = 100 {
        didSet { save() }
    }

    private var endsAt: Date? = nil
    private var pausedRemaining: TimeInterval = 0
    private var phaseSeconds: TimeInterval = 25 * 60
    private var focusMinutesPlanned = 25
    private var dayStamp = ""

    private let statsKey = "CivilBoard.Focus.Stats.v1"

    private init() {
        load()
        rolloverIfNeeded()
    }

    var isRunning: Bool { phase != .idle && !isPaused }
    var isActive: Bool { phase != .idle }

    func remaining(now: Date = Date()) -> TimeInterval {
        if phase == .idle { return phaseSeconds }
        if isPaused { return pausedRemaining }
        guard let endsAt else { return 0 }
        return max(0, endsAt.timeIntervalSince(now))
    }

    func progress(now: Date = Date()) -> Double {
        guard phaseSeconds > 0 else { return 0 }
        let done = phaseSeconds - remaining(now: now)
        return min(1, max(0, done / phaseSeconds))
    }

    var goalProgress: Double {
        guard dailyGoalMinutes > 0 else { return 0 }
        return min(1, Double(minutesToday) / Double(dailyGoalMinutes))
    }

    var goalReached: Bool { minutesToday >= dailyGoalMinutes }

    func start(minutes: Int, topic newTopic: String) {
        rolloverIfNeeded()
        let clamped = min(max(minutes, 1), 180)
        focusMinutesPlanned = clamped
        topic = newTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        begin(phase: .focus, seconds: TimeInterval(clamped * 60))
    }

    func pause() {
        guard isRunning else { return }
        pausedRemaining = remaining()
        endsAt = nil
        isPaused = true
    }

    func resume() {
        guard phase != .idle, isPaused else { return }
        endsAt = Date().addingTimeInterval(pausedRemaining)
        isPaused = false
    }

    /// إنهاء يدوي: تُحتسب دقائق التركيز المنجزة فعلاً إن بلغت دقيقة.
    func stop() {
        if phase == .focus {
            let elapsed = phaseSeconds - remaining()
            credit(minutes: Int(elapsed / 60), completed: false)
        }
        resetToIdle()
    }

    /// يُستدعى من الواجهة كل ثانية ومن أدوات Muse: إن انتهت المرحلة
    /// ننتقل تلقائياً (تركيز ← استراحة، وبعد كل ٤ جلسات استراحة طويلة).
    @discardableResult
    func completeIfNeeded(now: Date = Date()) -> Bool {
        rolloverIfNeeded()
        guard phase != .idle, !isPaused, remaining(now: now) <= 0 else {
            return false
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if phase == .focus {
            credit(minutes: focusMinutesPlanned, completed: true)
            if sessionsToday % 4 == 0 {
                begin(phase: .longRest, seconds: 15 * 60)
            } else {
                begin(phase: .rest, seconds: 5 * 60)
            }
        } else {
            resetToIdle()
        }
        return true
    }

    private func begin(phase newPhase: FocusPhase, seconds: TimeInterval) {
        phase = newPhase
        phaseSeconds = seconds
        pausedRemaining = seconds
        endsAt = Date().addingTimeInterval(seconds)
        isPaused = false
    }

    private func resetToIdle() {
        phase = .idle
        endsAt = nil
        isPaused = false
        phaseSeconds = TimeInterval(focusMinutesPlanned * 60)
    }

    private func credit(minutes: Int, completed: Bool) {
        guard minutes > 0 else { return }
        minutesToday += minutes
        totalMinutes += minutes
        if completed {
            sessionsToday += 1
            totalSessions += 1
        }
        bestDayMinutes = max(bestDayMinutes, minutesToday)
        save()
    }

    private func todayStamp() -> String {
        let parts = Calendar.current.dateComponents(
            [.year, .month, .day], from: Date())
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    private func rolloverIfNeeded() {
        let today = todayStamp()
        guard dayStamp != today else { return }
        if !dayStamp.isEmpty {
            sessionsToday = 0
            minutesToday = 0
        }
        dayStamp = today
        save()
    }

    var statusText: String {
        rolloverIfNeeded()
        completeIfNeeded()
        var lines: [String] = []
        if phase == .idle {
            lines.append("محرك التركيز: لا جلسة جارية.")
        } else {
            let left = Int(remaining().rounded())
            let mm = left / 60
            let ss = left % 60
            var line = "محرك التركيز: \(phase.title)"
            if !topic.isEmpty { line += " في «\(topic)»" }
            line += "، المتبقي \(mm):\(ss < 10 ? "0" : "")\(ss)"
            if isPaused { line += " (متوقف مؤقتاً)" }
            lines.append(line + ".")
        }
        lines.append("اليوم: \(minutesToday) دقيقة تركيز من هدف "
            + "\(dailyGoalMinutes) (\(Int(goalProgress * 100))٪)، "
            + "\(sessionsToday) جلسة مكتملة.")
        lines.append("المجموع الكلي: \(totalSessions) جلسة، "
            + "\(totalMinutes) دقيقة، أفضل يوم \(bestDayMinutes) دقيقة.")
        if goalReached {
            lines.append("هدف اليوم تحقق — اقترح على عمر مراجعة الذاكرة الحية أو امتحاناً تجريبياً.")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: الحفظ

    private struct SavedStats: Codable {
        var sessionsToday: Int
        var minutesToday: Int
        var totalSessions: Int
        var totalMinutes: Int
        var bestDayMinutes: Int
        var dailyGoalMinutes: Int
        var dayStamp: String
    }

    private func save() {
        let stats = SavedStats(
            sessionsToday: sessionsToday,
            minutesToday: minutesToday,
            totalSessions: totalSessions,
            totalMinutes: totalMinutes,
            bestDayMinutes: bestDayMinutes,
            dailyGoalMinutes: dailyGoalMinutes,
            dayStamp: dayStamp)
        if let data = try? JSONEncoder().encode(stats) {
            UserDefaults.standard.set(data, forKey: statsKey)
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: statsKey),
              let stats = try? JSONDecoder().decode(SavedStats.self, from: data)
        else { return }
        sessionsToday = stats.sessionsToday
        minutesToday = stats.minutesToday
        totalSessions = stats.totalSessions
        totalMinutes = stats.totalMinutes
        bestDayMinutes = stats.bestDayMinutes
        dailyGoalMinutes = stats.dailyGoalMinutes
        dayStamp = stats.dayStamp
    }
}

// MARK: - شاشة محرك التركيز

struct FocusEngineView: View {
    @ObservedObject private var store = FocusStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var now = Date()
    @State private var topicText = ""
    @State private var selectedMinutes = 25

    private let presets = [15, 25, 50, 90]
    private let ticker = Timer.publish(every: 1, on: .main, in: .common)
        .autoconnect()

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color.teal.opacity(0.16), Color.indigo.opacity(0.12)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 22) {
                        ring
                        if store.phase == .idle {
                            setupSection
                        } else {
                            runningSection
                        }
                        goalSection
                    }
                    .padding(20)
                }
            }
            .navigationTitle("محرك التركيز")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق") { dismiss() }
                }
            }
            .onReceive(ticker) { tick in
                now = tick
                store.completeIfNeeded(now: tick)
            }
            .onAppear {
                topicText = store.topic
                store.completeIfNeeded()
            }
        }
    }

    private var ringColor: Color {
        switch store.phase {
        case .focus: return .teal
        case .rest, .longRest: return .green
        case .idle: return .indigo
        }
    }

    private var timeText: String {
        let left: TimeInterval
        if store.phase == .idle {
            left = TimeInterval(selectedMinutes * 60)
        } else {
            left = store.remaining(now: now)
        }
        let total = Int(left.rounded())
        let mm = total / 60
        let ss = total % 60
        return "\(mm):\(ss < 10 ? "0" : "")\(ss)"
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(ringColor.opacity(0.15), lineWidth: 16)
            Circle()
                .trim(from: 0, to: store.phase == .idle
                      ? 0 : store.progress(now: now))
                .stroke(ringColor,
                        style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.4), value: store.progress(now: now))
            VStack(spacing: 6) {
                Image(systemName: store.phase.symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(ringColor)
                Text(timeText)
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(store.isPaused ? "متوقف مؤقتاً" : store.phase.title)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                if store.phase != .idle, !store.topic.isEmpty {
                    Text(store.topic)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ringColor)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: 260, height: 260)
        .padding(.top, 8)
    }

    private var setupSection: some View {
        VStack(spacing: 16) {
            TextField("موضوع الجلسة (مثال: مقاومة المواد)", text: $topicText)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                ForEach(presets, id: \.self) { minutes in
                    Button {
                        selectedMinutes = minutes
                    } label: {
                        Text("\(minutes) د")
                            .font(.headline)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(selectedMinutes == minutes
                                        ? Color.teal : Color.teal.opacity(0.12),
                                        in: Capsule())
                            .foregroundStyle(selectedMinutes == minutes
                                             ? Color.white : Color.teal)
                    }
                }
            }
            Button {
                store.start(minutes: selectedMinutes, topic: topicText)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } label: {
                Label("ابدأ التركيز", systemImage: "play.fill")
                    .font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.teal, in: RoundedRectangle(cornerRadius: 16))
                    .foregroundStyle(.white)
            }
            Text("بعد كل جلسة استراحة ٥ دقائق، وبعد ٤ جلسات استراحة طويلة ١٥ دقيقة.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var runningSection: some View {
        HStack(spacing: 12) {
            if store.isPaused {
                Button {
                    store.resume()
                } label: {
                    Label("استئناف", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.teal, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }
            } else {
                Button {
                    store.pause()
                } label: {
                    Label("إيقاف مؤقت", systemImage: "pause.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }
            }
            Button(role: .destructive) {
                store.stop()
            } label: {
                Label("إنهاء", systemImage: "stop.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color.red.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.red)
            }
        }
    }

    private var goalSection: some View {
        VStack(spacing: 10) {
            HStack {
                Label("هدف اليوم", systemImage: "flag.fill")
                    .font(.headline)
                    .foregroundStyle(.indigo)
                Spacer()
                Text("\(store.minutesToday) / \(store.dailyGoalMinutes) دقيقة")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            ProgressView(value: store.goalProgress)
                .tint(store.goalReached ? .green : .indigo)
            HStack(spacing: 14) {
                statChip(symbol: "checkmark.circle.fill",
                         text: "\(store.sessionsToday) جلسة اليوم")
                statChip(symbol: "trophy.fill",
                         text: "أفضل يوم \(store.bestDayMinutes) د")
                statChip(symbol: "sum",
                         text: "المجموع \(store.totalMinutes) د")
            }
            if store.goalReached {
                Label("هدف اليوم تحقق — أحسنت يا عمر",
                      systemImage: "party.popper.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.green)
            }
            Stepper("الهدف اليومي: \(store.dailyGoalMinutes) دقيقة",
                    value: $store.dailyGoalMinutes, in: 25...600, step: 25)
                .font(.subheadline)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground).opacity(0.7),
                    in: RoundedRectangle(cornerRadius: 18))
    }

    private func statChip(symbol: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(.indigo)
            Text(text)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.indigo.opacity(0.10), in: Capsule())
    }
}

// MARK: - أدوات Muse لمحرك التركيز

extension MCPTools {
    static let focusToolNames: [String] = [
        "start_focus", "stop_focus", "focus_status", "open_focus"
    ]

    static func focusTool(name: String, args: [String: Any]) throws -> String? {
        guard focusToolNames.contains(name) else { return nil }
        let store = FocusStore.shared
        switch name {
        case "start_focus":
            let minutes = intArg(args, "minutes") ?? 25
            let topic = stringArg(args, "topic") ?? ""
            store.start(minutes: minutes, topic: topic)
            if boolArg(args, "open") ?? true {
                store.isPresented = true
            }
            let topicPart = topic.isEmpty ? "" : " في «\(topic)»"
            return "بدأت جلسة تركيز \(min(max(minutes, 1), 180)) دقيقة\(topicPart) "
                + "أمام عمر. بعدها استراحة تلقائية، ودقائقها تُحتسب نحو هدف اليوم "
                + "(\(store.minutesToday)/\(store.dailyGoalMinutes)). "
                + "اشرح له بهدوء أثناء الجلسة وذكّره بالاستراحة عند انتهائها."
        case "stop_focus":
            let action = (stringArg(args, "action") ?? "stop").lowercased()
            if action == "pause" {
                store.pause()
                return "أُوقفت جلسة التركيز مؤقتاً.\n" + store.statusText
            }
            if action == "resume" {
                store.resume()
                return "استُؤنفت جلسة التركيز.\n" + store.statusText
            }
            store.stop()
            return "أُنهيت الجلسة واحتُسبت الدقائق المنجزة.\n" + store.statusText
        case "focus_status":
            return store.statusText
        case "open_focus":
            store.isPresented = true
            return "فُتح محرك التركيز أمام عمر.\n" + store.statusText
        default:
            return nil
        }
    }
}

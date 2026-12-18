import AppKit
import Foundation
import UserNotifications

enum PomodoroPhase: Equatable {
    case focus
    case shortBreak
    case longBreak

    var title: String {
        switch self {
        case .focus: L10n.string("Focus")
        case .shortBreak: L10n.string("Short Break")
        case .longBreak: L10n.string("Long Break")
        }
    }

    var notificationTitle: String {
        switch self {
        case .focus: L10n.string("Focus Complete")
        case .shortBreak: L10n.string("Break Complete")
        case .longBreak: L10n.string("Long Break Complete")
        }
    }
}

enum PomodoroTimerMode: Equatable {
    case idle
    case running
    case paused
}

struct PomodoroConfiguration: Equatable {
    var focusDuration: Int
    var shortBreakDuration: Int
    var longBreakDuration: Int
    var focusSessionsBeforeLongBreak: Int

    static let `default` = PomodoroConfiguration(
        focusDuration: 25 * 60,
        shortBreakDuration: 5 * 60,
        longBreakDuration: 15 * 60,
        focusSessionsBeforeLongBreak: 4
    )
}

@MainActor
final class PomodoroTimer: ObservableObject {
    static let shared = PomodoroTimer()

    @Published private(set) var mode: PomodoroTimerMode = .idle
    @Published private(set) var phase: PomodoroPhase?
    @Published private(set) var remainingSeconds: Int
    @Published private(set) var durationSeconds: Int
    @Published private(set) var completedFocusCount = 0

    private let configuration: PomodoroConfiguration
    private nonisolated(unsafe) var timer: Timer?
    private var endDate: Date?
    private var pausedRemainingInterval: TimeInterval?
    private var focusSessionsInCycle = 0

    init(configuration: PomodoroConfiguration = .default) {
        self.configuration = configuration
        remainingSeconds = configuration.focusDuration
        durationSeconds = configuration.focusDuration
    }

    deinit {
        timer?.invalidate()
    }

    var isActive: Bool {
        mode != .idle
    }

    var phaseTitle: String {
        phase?.title ?? L10n.string("Pomodoro")
    }

    var formattedRemaining: String {
        Self.format(seconds: remainingSeconds)
    }

    var progressFraction: Double {
        guard durationSeconds > 0 else { return 0 }
        let elapsedSeconds = max(durationSeconds - remainingSeconds, 0)
        return min(max(Double(elapsedSeconds) / Double(durationSeconds), 0), 1)
    }

    var primaryActionTitle: String {
        switch mode {
        case .idle: L10n.string("Start")
        case .running: L10n.string("Pause")
        case .paused: L10n.string("Resume")
        }
    }

    var primaryActionSystemImage: String {
        switch mode {
        case .idle, .paused: "play.fill"
        case .running: "pause.fill"
        }
    }

    var statusItemTitle: String? {
        isActive ? "\(statusItemPhaseToken) \(formattedRemaining)" : nil
    }

    var statusItemSystemImage: String {
        switch mode {
        case .paused:
            "pause.circle"
        case .idle:
            "timer"
        case .running:
            phase == .shortBreak || phase == .longBreak ? "cup.and.saucer.fill" : "timer"
        }
    }

    var statusItemAccessibilityDescription: String {
        "\(phaseTitle) \(formattedRemaining)"
    }

    private var statusItemPhaseToken: String {
        switch phase {
        case .focus: "F"
        case .shortBreak: "B"
        case .longBreak: "L"
        case nil: "P"
        }
    }

    func togglePrimaryAction() {
        switch mode {
        case .idle: startFocus()
        case .running: pause()
        case .paused: resume()
        }
    }

    func startFocus() {
        begin(.focus)
    }

    func pause() {
        guard mode == .running, let endDate else {
            return
        }

        let remaining = endDate.timeIntervalSinceNow
        if remaining <= 0 {
            completeCurrentPhase(wasSkipped: false, shouldNotify: true)
            return
        }

        timer?.invalidate()
        timer = nil
        self.endDate = nil
        pausedRemainingInterval = remaining
        let seconds = max(Int(ceil(remaining)), 1)
        if remainingSeconds != seconds {
            remainingSeconds = seconds
        }
        mode = .paused
    }

    func resume() {
        guard mode == .paused else {
            return
        }

        let interval = pausedRemainingInterval ?? TimeInterval(remainingSeconds)
        pausedRemainingInterval = nil
        mode = .running
        endDate = Date().addingTimeInterval(max(interval, 0.01))
        startTicker()
    }

    func skip() {
        completeCurrentPhase(wasSkipped: true, shouldNotify: false)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        endDate = nil
        pausedRemainingInterval = nil
        focusSessionsInCycle = 0
        phase = nil
        mode = .idle
        durationSeconds = configuration.focusDuration
        remainingSeconds = configuration.focusDuration
    }

    private func begin(_ phase: PomodoroPhase) {
        let duration = duration(for: phase)

        timer?.invalidate()
        timer = nil
        pausedRemainingInterval = nil

        self.phase = phase
        durationSeconds = duration
        remainingSeconds = duration
        mode = .running
        endDate = Date().addingTimeInterval(TimeInterval(duration))
        startTicker()
    }

    private func startTicker() {
        timer?.invalidate()
        let scheduledTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        scheduledTimer.tolerance = 0.1
        RunLoop.main.add(scheduledTimer, forMode: .common)
        timer = scheduledTimer
    }

    private func tick() {
        guard mode == .running, let endDate else {
            return
        }

        let seconds = max(Int(ceil(endDate.timeIntervalSinceNow)), 0)
        if remainingSeconds != seconds {
            remainingSeconds = seconds
        }

        if seconds <= 0 {
            completeCurrentPhase(wasSkipped: false, shouldNotify: true)
        }
    }

    private func completeCurrentPhase(wasSkipped: Bool, shouldNotify: Bool) {
        guard let phase else {
            stop()
            return
        }

        timer?.invalidate()
        timer = nil
        endDate = nil
        pausedRemainingInterval = nil

        switch phase {
        case .focus:
            if !wasSkipped {
                completedFocusCount += 1
            }
            focusSessionsInCycle += 1

            let nextPhase: PomodoroPhase
            if focusSessionsInCycle >= configuration.focusSessionsBeforeLongBreak {
                focusSessionsInCycle = 0
                nextPhase = .longBreak
            } else {
                nextPhase = .shortBreak
            }

            if shouldNotify {
                PomodoroNotificationService.deliver(
                    title: phase.notificationTitle,
                    body: L10n.string("\(Self.minutes(for: duration(for: nextPhase))) min break")
                )
            }

            begin(nextPhase)
        case .shortBreak, .longBreak:
            if shouldNotify {
                PomodoroNotificationService.deliver(
                    title: phase.notificationTitle,
                    body: L10n.string("Ready for the next focus session")
                )
            }

            self.phase = nil
            mode = .idle
            durationSeconds = configuration.focusDuration
            remainingSeconds = configuration.focusDuration
        }
    }

    private func duration(for phase: PomodoroPhase) -> Int {
        switch phase {
        case .focus: configuration.focusDuration
        case .shortBreak: configuration.shortBreakDuration
        case .longBreak: configuration.longBreakDuration
        }
    }

    private static func minutes(for seconds: Int) -> Int {
        max(seconds / 60, 1)
    }

    private static func format(seconds: Int) -> String {
        let clamped = max(seconds, 0)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }
}

@MainActor
private enum PomodoroNotificationService {
    private static let delegate = PomodoroNotificationDelegate()
    private static var hasRequestedAuthorization = false

    static func deliver(title: String, body: String) {
        // Guard against unit test / CLI processes without a valid .app bundle.
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return
        }

        NSApp.requestUserAttention(.informationalRequest)

        Task {
            let center = UNUserNotificationCenter.current()
            if center.delegate == nil {
                center.delegate = delegate
            }

            do {
                let granted: Bool
                if !hasRequestedAuthorization {
                    hasRequestedAuthorization = true
                    granted = try await center.requestAuthorization(options: [.alert, .sound])
                } else {
                    let settings = await center.notificationSettings()
                    granted = settings.authorizationStatus == .authorized
                        || settings.authorizationStatus == .provisional
                }

                guard granted else {
                    NSSound.beep()
                    return
                }

                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default

                let request = UNNotificationRequest(
                    identifier: UUID().uuidString,
                    content: content,
                    trigger: nil
                )
                try await center.add(request)
            } catch {
                NSSound.beep()
            }
        }
    }
}

private final class PomodoroNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

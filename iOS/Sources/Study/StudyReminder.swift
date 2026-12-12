import Foundation
import Observation
import UserNotifications

/// Store wall-clock components, so travel and daylight saving do not pin the reminder to UTC.
struct ReminderTime: Equatable, Sendable {
    let hour: Int
    let minute: Int

    init?(_ components: DateComponents) {
        guard let hour = components.hour, (0..<24).contains(hour),
              let minute = components.minute, (0..<60).contains(minute) else { return nil }
        self.hour = hour
        self.minute = minute
    }

    init(_ date: Date, calendar: Calendar = .current) {
        hour = calendar.component(.hour, from: date)
        minute = calendar.component(.minute, from: date)
    }

    var components: DateComponents { DateComponents(hour: hour, minute: minute) }
    var label: String { String(format: "%02d:%02d", hour, minute) }
}

@MainActor
protocol ReminderScheduling {
    func authorization() async -> UNAuthorizationStatus
    func requestAccess() async throws -> Bool
    func pendingTime() async -> ReminderTime?
    func replace(with time: ReminderTime) async throws
    func remove()
}

@MainActor
struct SystemReminderScheduler: ReminderScheduling {
    static let identifier = "daily-study-reminder"

    static func notification(for time: ReminderTime) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "每日学习提醒"
        content.body = "花几分钟回想单词，或听一小段英语。"
        let trigger = UNCalendarNotificationTrigger(dateMatching: time.components, repeats: true)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    func authorization() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    func requestAccess() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
    }

    func pendingTime() async -> ReminderTime? {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        guard let request = pending.first(where: { $0.identifier == Self.identifier }),
              let trigger = request.trigger as? UNCalendarNotificationTrigger, trigger.repeats else { return nil }
        return ReminderTime(trigger.dateComponents)
    }

    func replace(with time: ReminderTime) async throws {
        // Adding the same identifier replaces the existing request without a removal window.
        try await UNUserNotificationCenter.current().add(Self.notification(for: time))
    }

    func remove() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
    }
}

@MainActor
@Observable
final class StudyReminder {
    private let scheduler: any ReminderScheduling
    private(set) var busy = false
    private(set) var loaded = false
    private(set) var blocked = false
    private(set) var scheduled: ReminderTime?
    private(set) var error: String?

    init(scheduler: any ReminderScheduling) {
        self.scheduler = scheduler
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        blocked = await scheduler.authorization() == .denied
        scheduled = await scheduler.pendingTime()
        loaded = true
    }

    /// Only called from the explicit save action. Refreshing never prompts for permission.
    func save(_ time: ReminderTime) async -> Bool {
        guard loaded, !busy else { return false }
        busy = true
        error = nil
        defer { busy = false }
        do {
            switch await scheduler.authorization() {
            case .notDetermined:
                let granted = try await scheduler.requestAccess()
                blocked = !granted
            case .authorized, .provisional, .ephemeral:
                blocked = false
            case .denied:
                blocked = true
            @unknown default:
                error = "暂时无法确认通知权限，请稍后重试。"
                return false
            }
            guard !blocked else { return false }
            try await scheduler.replace(with: time)
            scheduled = time
            return true
        } catch {
            scheduled = await scheduler.pendingTime()
            self.error = "提醒未能保存，请稍后重试。"
            return false
        }
    }

    func disable() {
        guard !busy, scheduled != nil else { return }
        scheduler.remove()
        scheduled = nil
        error = nil
    }
}

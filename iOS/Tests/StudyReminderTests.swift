import UserNotifications
import XCTest
@testable import VocabularyPractice

@MainActor
private final class ReminderFixture: ReminderScheduling {
    var permission: UNAuthorizationStatus = .notDetermined
    var grant = true
    var pending: ReminderTime?
    var failSave = false
    var prompts = 0
    var saves = 0
    var removals = 0

    func authorization() async -> UNAuthorizationStatus { permission }
    func requestAccess() async throws -> Bool {
        prompts += 1
        permission = grant ? .authorized : .denied
        return grant
    }
    func pendingTime() async -> ReminderTime? { pending }
    func replace(with time: ReminderTime) async throws {
        saves += 1
        if failSave { throw CocoaError(.fileWriteUnknown) }
        pending = time
    }
    func remove() {
        removals += 1
        pending = nil
    }
}

@MainActor
final class StudyReminderTests: XCTestCase {
    func testOnlyExplicitActivationRequestsPermissionAndTimeChangesReplaceOneRequest() async throws {
        let system = ReminderFixture()
        let model = StudyReminder(scheduler: system)
        await model.refresh()
        await model.refresh()
        XCTAssertEqual(system.prompts, 0)
        XCTAssertNil(model.scheduled)
        let morning = try XCTUnwrap(ReminderTime(DateComponents(hour: 7, minute: 5)))
        let evening = try XCTUnwrap(ReminderTime(DateComponents(hour: 21, minute: 15)))
        let enabled = await model.save(morning)
        XCTAssertTrue(enabled)
        XCTAssertEqual(model.scheduled?.label, "07:05")
        let updated = await model.save(evening)
        XCTAssertTrue(updated)
        XCTAssertEqual(system.prompts, 1)
        XCTAssertEqual(system.saves, 2)
        XCTAssertEqual(system.removals, 0)

        let reopened = StudyReminder(scheduler: system)
        await reopened.refresh()
        XCTAssertEqual(reopened.scheduled, evening)
        reopened.disable()
        reopened.disable()
        XCTAssertNil(reopened.scheduled)
        XCTAssertNil(system.pending)
        XCTAssertEqual(system.removals, 1)
    }

    func testDeniedAccessNeverSchedulesOrRePromptsAndSettingsChangeIsRespected() async throws {
        let system = ReminderFixture()
        let model = StudyReminder(scheduler: system)
        system.grant = false
        await model.refresh()
        let midnight = try XCTUnwrap(ReminderTime(DateComponents(hour: 0, minute: 0)))
        for _ in 0..<2 {
            let saved = await model.save(midnight)
            XCTAssertFalse(saved)
            XCTAssertTrue(model.blocked)
        }
        XCTAssertEqual(system.prompts, 1)
        XCTAssertEqual(system.saves, 0)
        XCTAssertNil(model.scheduled)
        system.permission = .authorized
        await model.refresh()
        XCTAssertFalse(model.blocked)
        XCTAssertNil(model.scheduled)
        let activated = await model.save(midnight)
        XCTAssertTrue(activated)
        XCTAssertEqual(model.scheduled?.label, "00:00")
        system.permission = .denied
        await model.refresh()
        XCTAssertTrue(model.blocked)
        model.disable()
        XCTAssertNil(system.pending)
    }

    func testFailedChangePreservesTheScheduledTimeAndAllowsRetry() async throws {
        let initial = try XCTUnwrap(ReminderTime(DateComponents(hour: 9, minute: 1)))
        let next = try XCTUnwrap(ReminderTime(DateComponents(hour: 23, minute: 59)))
        let system = ReminderFixture()
        system.permission = .authorized
        system.pending = initial
        system.failSave = true
        let model = StudyReminder(scheduler: system)
        await model.refresh()
        let first = await model.save(next)
        XCTAssertFalse(first)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.scheduled, initial)
        XCTAssertEqual(system.removals, 0)
        system.failSave = false
        let retry = await model.save(next)
        XCTAssertTrue(retry)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.scheduled, next)
    }

    func testSystemRequestUsesLocalClockNoDateOrAccountMetadataAndStableID() throws {
        XCTAssertNil(ReminderTime(DateComponents(hour: -1, minute: 0)))
        XCTAssertNil(ReminderTime(DateComponents(hour: 24, minute: 0)))
        XCTAssertNil(ReminderTime(DateComponents(hour: 12, minute: 60)))
        XCTAssertNil(ReminderTime(DateComponents(hour: 12)))
        let clock = try XCTUnwrap(ReminderTime(DateComponents(hour: 23, minute: 59)))
        let request = SystemReminderScheduler.notification(for: clock)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertTrue(trigger.repeats)
        XCTAssertEqual(ReminderTime(trigger.dateComponents), clock)
        XCTAssertNil(trigger.dateComponents.timeZone)
        XCTAssertNil(trigger.dateComponents.day)
        XCTAssertNil(trigger.dateComponents.weekday)
        XCTAssertTrue(request.content.userInfo.isEmpty)
        XCTAssertNil(request.content.sound)
        XCTAssertEqual(request.identifier, SystemReminderScheduler.notification(for: ReminderTime(.now)).identifier)
    }
}

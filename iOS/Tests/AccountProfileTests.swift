import XCTest
@testable import VocabularyPractice

@MainActor
final class AccountProfileTests: XCTestCase {
    func testSignOutAndSwitchingAccountsPreserveSeparateProgress() throws {
        let name = "profile-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let directory = URL.temporaryDirectory.appending(path: name)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
        }
        var profiles = AccountProfiles()
        profiles.defaults = defaults
        profiles.directory = directory
        let first = profiles.activate(phone: "00000000001")
        XCTAssertEqual(profiles.current, first)
        profiles.store(for: first).setGoal(27)
        profiles.deactivate()
        XCTAssertNil(profiles.current)
        let second = profiles.activate(phone: "00000000002")
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(profiles.store(for: second).state.dailyGoal, 27)
        XCTAssertTrue(profiles.store(for: second).state.words.isEmpty)
        XCTAssertEqual(profiles.activate(phone: "00000000001"), first)
        XCTAssertEqual(profiles.store(for: first).state.dailyGoal, 27)
    }
}

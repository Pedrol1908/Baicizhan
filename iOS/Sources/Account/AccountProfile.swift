import CryptoKit
import Foundation

/// A device-local namespace derived only after a successful SMS sign-in.
struct AccountProfiles {
    var defaults: UserDefaults = .standard
    var directory = URL.applicationSupportDirectory.appending(path: "VocabularyPractice")
    private let currentKey = "verifiedStudyProfile"
    private let saltKey = "studyProfileSalt"

    var current: String? { defaults.string(forKey: currentKey) }

    func activate(phone: String) -> String {
        let salt = defaults.string(forKey: saltKey) ?? UUID().uuidString
        defaults.set(salt, forKey: saltKey)
        let key = SymmetricKey(data: Data(salt.utf8))
        let digest = HMAC<SHA256>.authenticationCode(for: Data(phone.utf8), using: key)
        let name = digest.map { String(format: "%02x", $0) }.joined()
        defaults.set(name, forKey: currentKey)
        return name
    }

    func deactivate() { defaults.removeObject(forKey: currentKey) }

    func folder(for identity: String) -> URL {
        directory.appending(path: "Accounts").appending(path: identity, directoryHint: .isDirectory)
    }

    @MainActor func store(for identity: String) -> StudyStore {
        StudyStore(stateURL: folder(for: identity).appending(path: "progress.json"), initialWords: [])
    }

    /// Legacy installations used one file for both offline and authenticated practice.
    /// Only an entirely local history can safely remain in the guest UI.
    @MainActor func guestStore() -> StudyStore {
        let old = StudyStore(stateURL: directory.appending(path: "progress.json"))
        if old.state.sourceBookID == nil,
           old.state.receipts.allSatisfy({ $0.topics == nil }),
           [StudyMode.learning, .review, .spelling].allSatisfy({ old.state.activeRound($0)?.topics == nil }) {
            return old
        }
        return StudyStore(stateURL: directory.appending(path: "Guest/progress.json"))
    }
}

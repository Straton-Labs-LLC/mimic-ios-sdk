import Foundation
import os.log

/// A stable per-install UUID persisted in the Keychain (survives app updates and
/// localStorage clears; reset on full device wipe / keychain reset).
final class DeviceIDStore {
    private let store: KeyValueStore
    private let key = "device_id"
    private let lock = NSLock()

    init(store: KeyValueStore = KeychainStore()) {
        self.store = store
    }

    func currentID() -> String {
        lock.lock()
        defer { lock.unlock() }
        if let existing = store.string(forKey: key) { return existing }
        if let fallback = UserDefaults.standard.string(forKey: key) { return fallback }
        let fresh = UUID().uuidString.lowercased()
        do {
            try store.set(fresh, forKey: key)
        } catch {
            os_log("Keychain write failed for device_id: %{public}@", log: .default, type: .error, String(describing: error))
            // Fallback to UserDefaults so the ID remains stable across launches
            UserDefaults.standard.set(fresh, forKey: key)
            if UserDefaults.standard.string(forKey: key) == nil {
                os_log("UserDefaults fallback also failed for device_id", log: .default, type: .fault)
            }
        }
        return fresh
    }
}

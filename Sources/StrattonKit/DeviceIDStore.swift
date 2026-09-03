import Foundation
import os.log

/// A stable per-install UUID persisted in the Keychain (survives app updates and
/// localStorage clears; reset on full device wipe / keychain reset).
final class DeviceIDStore {
    private let store: KeyValueStore
    private let defaults: UserDefaults
    private let key = "ai.stratton.pixel.device_id"
    private let legacyKeychainKey = "device_id"
    private let lock = NSLock()

    init(
        store: KeyValueStore = KeychainStore(),
        defaults: UserDefaults = .standard
    ) {
        self.store = store
        self.defaults = defaults
    }

    func currentID() -> String {
        lock.lock()
        defer { lock.unlock() }
        if let existing = store.string(forKey: key) { return existing }

        // The Keychain service is SDK-specific, so its old account name is known
        // to belong to StrattonKit and can be migrated safely. The old generic
        // UserDefaults key is intentionally never read: a host app may own it.
        if let legacy = store.string(forKey: legacyKeychainKey) {
            do {
                try store.set(legacy, forKey: key)
            } catch {
                os_log("Keychain device ID migration failed: %{public}@", log: .default, type: .error, String(describing: error))
            }
            return legacy
        }

        if let fallback = defaults.string(forKey: key) {
            // Opportunistically restore the fallback to the Keychain if a prior
            // transient Keychain failure has cleared.
            try? store.set(fallback, forKey: key)
            return fallback
        }
        let fresh = UUID().uuidString.lowercased()
        do {
            try store.set(fresh, forKey: key)
        } catch {
            os_log("Keychain write failed for device ID: %{public}@", log: .default, type: .error, String(describing: error))
            // Fallback to UserDefaults so the ID remains stable across launches
            defaults.set(fresh, forKey: key)
            if defaults.string(forKey: key) == nil {
                os_log("UserDefaults fallback also failed for device ID", log: .default, type: .fault)
            }
        }
        return fresh
    }
}

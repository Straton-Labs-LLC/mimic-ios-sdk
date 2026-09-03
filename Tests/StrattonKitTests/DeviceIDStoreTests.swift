import XCTest
@testable import StrattonKit

final class DeviceIDStoreTests: XCTestCase {
    func testGeneratesOnceAndPersists() {
        let store = InMemoryKeyValueStore()
        let defaults = isolatedDefaults()
        let id1 = DeviceIDStore(store: store, defaults: defaults).currentID()
        let id2 = DeviceIDStore(store: store, defaults: defaults).currentID()
        XCTAssertEqual(id1, id2, "second read must return the persisted id")
        XCTAssertEqual(UUID(uuidString: id1)?.uuidString.lowercased(), id1.lowercased())
    }

    func testDistinctStoresProduceDistinctIDs() {
        let a = DeviceIDStore(
            store: InMemoryKeyValueStore(), defaults: isolatedDefaults()
        ).currentID()
        let b = DeviceIDStore(
            store: InMemoryKeyValueStore(), defaults: isolatedDefaults()
        ).currentID()
        XCTAssertNotEqual(a, b)
    }

    func testDoesNotReadOrOverwriteHostAppsGenericDefaultsKey() {
        let defaults = isolatedDefaults()
        defaults.set("host-app-identifier", forKey: "device_id")

        let id = DeviceIDStore(
            store: FailingKeyValueStore(), defaults: defaults
        ).currentID()

        XCTAssertNotEqual(id, "host-app-identifier")
        XCTAssertEqual(defaults.string(forKey: "device_id"), "host-app-identifier")
        XCTAssertEqual(defaults.string(forKey: "ai.stratton.pixel.device_id"), id)
    }

    func testMigratesLegacySDKKeychainEntryToNamespacedKey() throws {
        let store = InMemoryKeyValueStore()
        try store.set("legacy-sdk-id", forKey: "device_id")

        let id = DeviceIDStore(
            store: store, defaults: isolatedDefaults()
        ).currentID()

        XCTAssertEqual(id, "legacy-sdk-id")
        XCTAssertEqual(
            store.string(forKey: "ai.stratton.pixel.device_id"),
            "legacy-sdk-id"
        )
    }

    private func isolatedDefaults() -> UserDefaults {
        let suiteName = "DeviceIDStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}

private struct FailingKeyValueStore: KeyValueStore {
    struct WriteError: Error {}

    func string(forKey key: String) -> String? { nil }
    func set(_ value: String, forKey key: String) throws { throw WriteError() }
}

import XCTest
@testable import StrattonKit

final class DeviceIDStoreTests: XCTestCase {
    func testGeneratesOnceAndPersists() {
        let store = InMemoryKeyValueStore()
        let id1 = DeviceIDStore(store: store).currentID()
        let id2 = DeviceIDStore(store: store).currentID()
        XCTAssertEqual(id1, id2, "second read must return the persisted id")
        XCTAssertEqual(UUID(uuidString: id1)?.uuidString.lowercased(), id1.lowercased())
    }

    func testDistinctStoresProduceDistinctIDs() {
        let a = DeviceIDStore(store: InMemoryKeyValueStore()).currentID()
        let b = DeviceIDStore(store: InMemoryKeyValueStore()).currentID()
        XCTAssertNotEqual(a, b)
    }
}

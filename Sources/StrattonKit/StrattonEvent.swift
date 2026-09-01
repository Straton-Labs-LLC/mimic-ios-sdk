import Foundation

/// Standard event names (Meta-style PascalCase; the server normalizes them).
/// Use these constants to avoid typos, or pass any String.
public enum StrattonEventName {
    public static let pageView = "PageView"
    public static let viewContent = "ViewContent"
    public static let search = "Search"
    public static let addToCart = "AddToCart"
    public static let addToWishlist = "AddToWishlist"
    public static let addPaymentInfo = "AddPaymentInfo"
    public static let initiateCheckout = "InitiateCheckout"
    public static let purchase = "Purchase"
    public static let lead = "Lead"
    public static let completeRegistration = "CompleteRegistration"
    public static let contact = "Contact"
    public static let customizeProduct = "CustomizeProduct"
    public static let subscribe = "Subscribe"
    public static let startTrial = "StartTrial"
}

/// One conversion event as recorded by the client and persisted in the queue.
/// `eventTime` is captured synchronously by `track` so an offline delay cannot
/// change when the event is reported as having occurred.
struct StrattonEvent: Codable, Equatable {
    let eventName: String
    let valueCents: Int?
    let currency: String?
    let externalId: String?
    let clickId: String?
    let deviceID: String?
    let appVersion: String?
    let osVersion: String?
    let metadata: [String: String]?
    /// Unix time in seconds. Optional only so queues written by older SDKs can
    /// still be decoded and delivered after an upgrade.
    let eventTime: Int?

    enum CodingKeys: String, CodingKey {
        case eventName = "event_name"
        case valueCents = "value_cents"
        case currency
        case externalId = "external_id"
        case clickId = "click_id"
        case deviceID = "device_id"
        case appVersion = "app_version"
        case osVersion = "os_version"
        case metadata
        case eventTime = "event_time"
    }
}

/// The flattened representation sent to the collection endpoint. The durable
/// queue ID is deliberately added only at this boundary so every retry of a
/// queued record carries the same idempotency key.
struct StrattonWireEvent: Encodable {
    let eventID: String
    let eventName: String
    let valueCents: Int?
    let currency: String?
    let externalId: String?
    let clickId: String?
    let deviceID: String?
    let appVersion: String?
    let osVersion: String?
    let metadata: [String: String]?
    let eventTime: Int?

    init(queuedEvent: QueuedEvent) {
        let event = queuedEvent.event
        self.eventID = queuedEvent.id
        self.eventName = event.eventName
        self.valueCents = event.valueCents
        self.currency = event.currency
        self.externalId = event.externalId
        self.clickId = event.clickId
        self.deviceID = event.deviceID
        self.appVersion = event.appVersion
        self.osVersion = event.osVersion
        self.metadata = event.metadata
        self.eventTime = event.eventTime
    }

    enum CodingKeys: String, CodingKey {
        case eventID = "event_id"
        case eventName = "event_name"
        case valueCents = "value_cents"
        case currency
        case externalId = "external_id"
        case clickId = "click_id"
        case deviceID = "device_id"
        case appVersion = "app_version"
        case osVersion = "os_version"
        case metadata
        case eventTime = "event_time"
    }
}

/// The batch envelope POSTed to /api/pixel/collect/ios.
struct StrattonBatch: Encodable {
    let events: [StrattonWireEvent]
}

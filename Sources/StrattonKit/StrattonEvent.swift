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

/// One conversion event as sent on the wire (snake_case keys, nil fields omitted).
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
    }
}

/// The batch envelope POSTed to /api/pixel/collect/ios.
struct StrattonBatch: Codable {
    let events: [StrattonEvent]
}

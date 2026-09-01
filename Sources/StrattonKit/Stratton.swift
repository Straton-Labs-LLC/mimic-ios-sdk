import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// StrattonKit — conversion tracking for native apps.
///
/// Setup (e.g. in `application(_:didFinishLaunchingWithOptions:)`):
///   Stratton.shared.configure(
///       publicKey: "px_live_…",
///       secret: "sk_live_…"           // see README "Security model"
///   )
///
/// Track:
///   Stratton.shared.track(StrattonEventName.purchase, valueCents: 4995, currency: "USD", externalId: orderId)
///   Stratton.shared.identify(externalId: "user_123")
public final class Stratton {
    public static let shared = Stratton()
    private init() {}

    private let lock = NSLock()
    private var config: StrattonConfig?
    private var queue: EventQueue?
    private var uploader: BatchUploader?
    private var reachability: ReachabilityMonitor?
    private var flushTimer: Timer?
    private var identifiedExternalID: String?

    /// Configure once at launch. `secret` is the iOS pixel's signing token.
    public func configure(
        publicKey: String,
        secret: String,
        endpoint: String = "https://app.trymimic.ai/api/pixel/collect/ios"
    ) {
        // Guard before locking so the early return doesn't matter, and so the
        // lock is never held across flush() (NSLock isn't reentrant — flush()
        // re-acquires it, which would deadlock).
        guard let url = URL(string: endpoint) else { return }

        let cfg = StrattonConfig(
            publicKey: publicKey,
            secret: secret,
            endpoint: url,
            deviceID: DeviceIDStore().currentID(),
            appVersion: StrattonConfig.appVersionString(),
            osVersion: StrattonConfig.osVersionString()
        )
        let q = EventQueue(fileURL: EventQueue.defaultFileURL())

        lock.lock()
        self.config = cfg
        self.queue = q
        self.uploader = BatchUploader(config: cfg, queue: q)
        self.reachability = ReachabilityMonitor { [weak self] in self?.flush() }
        let reach = self.reachability
        lock.unlock()

        reach?.start()

        #if canImport(UIKit)
        // Re-configuring must not stack duplicate observers.
        NotificationCenter.default.removeObserver(
            self, name: UIApplication.willEnterForegroundNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil
        )
        #endif

        DispatchQueue.main.async {
            self.flushTimer?.invalidate() // replace any timer from a prior configure()
            self.flushTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                self?.flush()
            }
        }
        flush()
    }

    /// Associate subsequent events with a stable user id (sent as external_id when
    /// the event doesn't carry its own).
    public func identify(externalId: String) {
        lock.lock(); identifiedExternalID = externalId; lock.unlock()
    }

    /// Record a conversion event. Returns immediately; upload is async + batched.
    public func track(
        _ eventName: String,
        valueCents: Int? = nil,
        currency: String? = nil,
        externalId: String? = nil,
        clickId: String? = nil,
        metadata: [String: String]? = nil
    ) {
        // Capture occurrence before locking or starting any asynchronous work.
        let eventTime = Int(Date().timeIntervalSince1970)
        lock.lock()
        guard let cfg = config, let q = queue else { lock.unlock(); return }
        let up = uploader
        let resolvedExternal = externalId ?? identifiedExternalID
        lock.unlock()

        let event = StrattonEvent(
            eventName: eventName,
            valueCents: valueCents,
            currency: currency,
            externalId: resolvedExternal,
            clickId: clickId,
            deviceID: cfg.deviceID,
            appVersion: cfg.appVersion,
            osVersion: cfg.osVersion,
            metadata: metadata,
            eventTime: eventTime
        )
        Task {
            await q.enqueue(event)
            await up?.flush()
        }
    }

    /// Force a flush of all queued events.
    public func flush() {
        let up = { () -> BatchUploader? in
            lock.lock(); defer { lock.unlock() }; return uploader
        }()
        Task { await up?.flush() }
    }

    #if canImport(UIKit)
    @objc private func appWillEnterForeground() { flush() }
    #endif
}

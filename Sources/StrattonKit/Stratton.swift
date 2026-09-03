import Foundation
import OSLog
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

    private let identityLock = NSLock()
    private let lifecycleLock = NSLock()
    private let configuration: ConfigurationStore
    private let queue: EventQueue
    private let uploader: BatchUploader
    private let reachabilityFactory: (@escaping () -> Void) -> ReachabilityMonitoring
    private let schedulesFlushTimer: Bool
    private var reachability: ReachabilityMonitoring?
    private var flushTimer: Timer?
    private var identifiedExternalID: String?
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.stratton",
        category: "Stratton"
    )

    private convenience init() {
        self.init(queueFileURL: EventQueue.defaultFileURL())
    }

    init(
        queueFileURL: URL,
        session: URLSession = .shared,
        reachabilityFactory: @escaping (@escaping () -> Void) -> ReachabilityMonitoring = {
            ReachabilityMonitor(onReconnect: $0)
        },
        schedulesFlushTimer: Bool = true
    ) {
        let configuration = ConfigurationStore()
        let queue = EventQueue(fileURL: queueFileURL)
        self.configuration = configuration
        self.queue = queue
        self.uploader = BatchUploader(
            configuration: configuration,
            queue: queue,
            session: session
        )
        self.reachabilityFactory = reachabilityFactory
        self.schedulesFlushTimer = schedulesFlushTimer
    }

    /// Configure at launch. Calling again atomically updates the uploader and
    /// replaces the reachability monitor. `secret` is the iOS pixel's signing token.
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
        lifecycleLock.lock()
        configuration.current = cfg
        reachability?.stop()
        let reach = reachabilityFactory { [weak self] in self?.flush() }
        reachability = reach
        reach.start()
        lifecycleLock.unlock()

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

        if schedulesFlushTimer {
            DispatchQueue.main.async {
                self.flushTimer?.invalidate() // replace any timer from a prior configure()
                self.flushTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                    self?.flush()
                }
            }
        }
        flush()
    }

    /// Associate subsequent events with a stable user id (sent as external_id when
    /// the event doesn't carry its own).
    public func identify(externalId: String) {
        identityLock.lock(); identifiedExternalID = externalId; identityLock.unlock()
    }

    /// Clear the identified user. Call this during logout and before switching
    /// accounts so subsequent events are not attributed to the previous user.
    public func resetIdentity() {
        identityLock.lock(); identifiedExternalID = nil; identityLock.unlock()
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
        guard let cfg = configuration.current else { return }
        let resolvedExternal = resolvedExternalID(explicit: externalId)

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
            do {
                try await queue.enqueue(event)
                await uploader.flush()
            } catch {
                // The queue keeps the mutation in memory and retries persistence
                // before any future upload; surface the failure in SDK diagnostics.
                Self.logger.error("Event queue persistence failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Force a flush of all queued events.
    public func flush() {
        Task { await uploader.flush() }
    }

    func resolvedExternalID(explicit: String?) -> String? {
        identityLock.lock(); defer { identityLock.unlock() }
        return explicit ?? identifiedExternalID
    }

    #if canImport(UIKit)
    @objc private func appWillEnterForeground() { flush() }
    #endif
}

final class ConfigurationStore: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: StrattonConfig?

    init(_ configuration: StrattonConfig? = nil) {
        stored = configuration
    }

    var current: StrattonConfig? {
        get {
            lock.lock(); defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock(); stored = newValue; lock.unlock()
        }
    }
}

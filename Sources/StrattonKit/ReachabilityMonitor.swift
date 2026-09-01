import Foundation
import Network

/// Fires `onReconnect` when the path transitions to satisfied (offline → online),
/// so queued events flush as soon as connectivity returns.
protocol ReachabilityMonitoring: AnyObject {
    func start()
    func stop()
}

final class ReachabilityMonitor: ReachabilityMonitoring {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "ai.stratton.reachability")
    private var wasSatisfied = true
    private let onReconnect: () -> Void

    init(onReconnect: @escaping () -> Void) {
        self.onReconnect = onReconnect
    }

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let satisfied = path.status == .satisfied
            if satisfied && !self.wasSatisfied { self.onReconnect() }
            self.wasSatisfied = satisfied
        }
        monitor.start(queue: queue)
    }

    func stop() { monitor.cancel() }
}

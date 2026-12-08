import Foundation
import Network

/// Whether the phone has a usable network path right now (the assistant's offline note).
@MainActor @Observable
final class OnlineWatch {
    private(set) var connected = true
    @ObservationIgnored private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor in self?.connected = ok }
        }
        monitor.start(queue: DispatchQueue(label: "bucks.online"))
    }
    deinit { monitor.cancel() }
}

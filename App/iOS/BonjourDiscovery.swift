import Foundation
import Combine

@MainActor
final class BonjourDiscovery: NSObject, ObservableObject {
    @Published private(set) var baseURL: URL?
    @Published private(set) var isSearching = false

    private let browser = NetServiceBrowser()
    private var services: [NetService] = []

    override init() {
        super.init()
        browser.delegate = self
    }

    func start() {
        guard !isSearching else { return }
        isSearching = true
        browser.searchForServices(ofType: "_prettify._tcp.", inDomain: "local.")
    }

    func stop() {
        browser.stop()
        isSearching = false
    }
}

extension BonjourDiscovery: NetServiceBrowserDelegate, NetServiceDelegate {
    nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService,
        moreComing: Bool
    ) {
        Task { @MainActor in
            guard !services.contains(where: { $0 === service }) else { return }
            services.append(service)
            service.delegate = self
            service.resolve(withTimeout: 8)
        }
    }

    nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didRemove service: NetService,
        moreComing: Bool
    ) {
        Task { @MainActor in
            services.removeAll { $0 === service }
        }
    }

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        Task { @MainActor in
            guard let host = sender.hostName, sender.port > 0 else { return }
            var components = URLComponents()
            components.scheme = "http"
            components.host = host.hasSuffix(".") ? String(host.dropLast()) : host
            components.port = sender.port
            baseURL = components.url
        }
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        Task { @MainActor in
            sender.resolve(withTimeout: 8)
        }
    }
}

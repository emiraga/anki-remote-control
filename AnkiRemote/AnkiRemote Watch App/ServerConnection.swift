//
//  ServerConnection.swift
//  AnkiRemote Watch App
//

import Foundation
import Network
import Observation
import WatchKit

@Observable
class ServerConnection {
    /// Per-attempt timeout. A warm LAN round trip takes well under 100 ms, so a
    /// slow attempt is better retried than waited on.
    private static let requestTimeout: TimeInterval = 2

    private var browser: NWBrowser?

    @ObservationIgnored private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = requestTimeout
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    private(set) var baseURL: String?

    func start() {
        guard browser == nil else { return }
        if baseURL != nil { return }
        startBrowsing()
    }

    func rediscover() {
        baseURL = nil
        stopBrowsing()
        startBrowsing()
    }

    private func startBrowsing() {
        let browser = NWBrowser(
            for: .bonjourWithTXTRecord(type: "_ankiremote._tcp.", domain: nil),
            using: NWParameters()
        )
        self.browser = browser

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            if let result = results.first {
                resolveBaseURL(from: result)
                stopBrowsing()
            }
            // Don't nil baseURL on transient empty results — keep last known server
        }

        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                self?.stopBrowsing()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self?.startBrowsing()
                }
            }
        }

        browser.start(queue: .main)
    }

    private func resolveBaseURL(from result: NWBrowser.Result) {
        if case let .bonjour(txtRecord) = result.metadata,
           let ip = txtRecord.dictionary["ip"],
           let portStr = txtRecord.dictionary["port"],
           let port = Int(portStr)
        {
            baseURL = "http://\(ip):\(port)"
        }
    }

    private func stopBrowsing() {
        browser?.cancel()
        browser = nil
    }

    /// Wakes the network path (Wi-Fi is often asleep right after wrist raise) so
    /// the first real command doesn't pay for it; rediscovers if the cached
    /// server is gone.
    func warmUp() async {
        guard let baseURL, let url = URL(string: baseURL + "/health") else { return }
        do {
            _ = try await session.data(from: url)
        } catch {
            rediscover()
        }
    }

    /// Sends `command` with haptics: a click as soon as it is triggered (so a
    /// recognized Double Tap is felt even if the network then fails), then a
    /// success/retry/failure haptic for the outcome.
    func send(_ command: RemoteCommand) async -> CommandResult {
        WKInterfaceDevice.current().play(.click)
        let result = await perform(command)
        WKInterfaceDevice.current().play(result.haptic)
        return result
    }

    private func perform(_ command: RemoteCommand) async -> CommandResult {
        let maxAttempts = command.isRetryable ? 2 : 1
        var earlierAttemptMayHaveLanded = false
        var lastError = ""
        for _ in 1...maxAttempts {
            guard let baseURL else { return .failed("No server") }
            guard let url = URL(string: baseURL + command.path) else { return .failed("Bad URL") }
            do {
                switch try await post(url) {
                case 200:
                    return .ok
                case 409:
                    // A timed-out earlier attempt that reached Anki makes the
                    // retry hit the state guard: the command did take effect.
                    return earlierAttemptMayHaveLanded ? .ok : .notApplicable
                case let status:
                    return .failed("HTTP \(status)")
                }
            } catch {
                lastError = error.localizedDescription
                let code = (error as? URLError)?.code
                if code == .timedOut || code == .networkConnectionLost {
                    earlierAttemptMayHaveLanded = true
                }
            }
        }
        rediscover()
        return .failed(lastError)
    }

    private func post(_ url: URL) async throws -> Int {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return http.statusCode
    }

    func stop() {
        stopBrowsing()
        // Keep baseURL cached — rediscover() will clear it if needed
    }
}

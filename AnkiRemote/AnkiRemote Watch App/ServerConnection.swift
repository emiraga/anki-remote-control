//
//  ServerConnection.swift
//  AnkiRemote Watch App
//

import Foundation
import Network
import Observation
import WatchKit

/// Finds the Anki add-on via Bonjour, mirrors Anki's state by long-polling
/// `/state`, and sends commands.
@Observable
class ServerConnection {
    /// Per-attempt timeout. A warm LAN round trip takes well under 100 ms, so a
    /// slow attempt is better retried than waited on.
    private static let requestTimeout: TimeInterval = 2
    /// Above the add-on's 25 s long-poll window, so the server always answers first.
    private static let longPollTimeout: TimeInterval = 35
    private static let pollRetryDelay: Duration = .seconds(1)
    private static let waitForServerDelay: Duration = .milliseconds(300)

    private(set) var baseURL: String?
    /// What Anki is showing; nil until the first /state answer, and again after
    /// a failed one.
    private(set) var ankiState: AnkiState?

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var stateUpdates: Task<Void, Never>?
    @ObservationIgnored private let session = makeSession(timeout: requestTimeout)
    @ObservationIgnored private let longPollSession = makeSession(timeout: longPollTimeout)

    private static func makeSession(timeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }

    // MARK: - Lifecycle

    /// Call when the app becomes active. The first /state request is answered
    /// immediately, which also wakes the network path (Wi-Fi is often asleep
    /// right after wrist raise) before the first real command.
    func start() {
        if stateUpdates == nil {
            stateUpdates = Task { [weak self] in await self?.pollState() }
        }
        if browser == nil, baseURL == nil {
            startBrowsing()
        }
    }

    /// Call when the app goes inactive. Keeps `baseURL` cached; `rediscover()`
    /// clears it if the server has moved.
    func stop() {
        stateUpdates?.cancel()
        stateUpdates = nil
        stopBrowsing()
    }

    func rediscover() {
        baseURL = nil
        stopBrowsing()
        startBrowsing()
    }

    // MARK: - State

    private func pollState() async {
        // nil asks for an immediate answer: on (re)start and after an error.
        var after: Int?
        while !Task.isCancelled {
            guard let baseURL else {
                await pause(Self.waitForServerDelay)
                continue
            }
            do {
                let state: AnkiState
                if let after {
                    state = try await get(baseURL + "/state?after=\(after)", session: longPollSession)
                } else {
                    state = try await get(baseURL + "/state", session: session)
                }
                apply(state)
                after = state.version
            } catch {
                if Task.isCancelled { return }
                after = nil
                ankiState = nil
                rediscover()
                await pause(Self.pollRetryDelay)
            }
        }
    }

    private func apply(_ state: AnkiState) {
        if let ankiState, !ankiState.isSuperseded(by: state) { return }
        ankiState = state
    }

    /// Sleeps; returns early on cancellation, which the poll loop then checks.
    private func pause(_ duration: Duration) async {
        do {
            try await Task.sleep(for: duration)
        } catch {
            // Only thrown on cancellation; the caller's loop condition handles it.
        }
    }

    func fetchDecks() async throws -> [DeckInfo] {
        guard let baseURL else { throw URLError(.cannotFindHost) }
        let response: DeckListResponse = try await get(baseURL + "/decks", session: session)
        return response.decks
    }

    private func get<T: Decodable>(_ urlString: String, session: URLSession) async throws -> T {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Commands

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
            let status: Int
            let body: Data
            do {
                (status, body) = try await post(url)
            } catch {
                lastError = error.localizedDescription
                let code = (error as? URLError)?.code
                if code == .timedOut || code == .networkConnectionLost {
                    earlierAttemptMayHaveLanded = true
                }
                continue
            }
            switch status {
            case 200, 409:
                // Both carry the resulting state, so the screen updates now
                // rather than on the next long-poll answer.
                do {
                    apply(try JSONDecoder().decode(CommandResponse.self, from: body).state)
                } catch {
                    return .failed("Bad response")
                }
                // A timed-out earlier attempt that reached Anki makes the
                // retry hit the state guard: the command did take effect.
                return status == 200 || earlierAttemptMayHaveLanded ? .ok : .notApplicable
            default:
                return .failed("HTTP \(status)")
            }
        }
        rediscover()
        return .failed(lastError)
    }

    private func post(_ url: URL) async throws -> (Int, Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (http.statusCode, data)
    }

    // MARK: - Bonjour discovery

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
}

import Combine
import Foundation
import MetricKit

private extension UUID {
    var isV4: Bool { uuid.6 >> 4 == 4 && uuid.8 >> 6 == 2 }
}

/// Only predefined failures may cross the privacy boundary, never an Error, path or document.
public enum SproutIssue: String, Codable, Sendable {
    case courseLoad, draftRead, draftWrite, imageExport, processCrash

    var message: String {
        switch self {
        case .courseLoad: "课程资源读取失败"
        case .draftRead: "画板草稿读取失败"
        case .draftWrite: "画板草稿保存失败"
        case .imageExport: "图片导出失败"
        case .processCrash: "系统报告应用异常退出"
        }
    }
}

struct Report: Codable, Equatable {
    let id: UUID
    let timestamp: Int
    let version: String
    let issue: SproutIssue?
    var signal: Int? = nil

    var isCurrentVersionFormat: Bool {
        version.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._+-]{0,63}\z"#, options: .regularExpression) != nil
    }

    func valid(at now: Int) -> Bool {
        id.isV4 && isCurrentVersionFormat && (now - (issue == nil ? 86_400 : 604_800)...now + 300).contains(timestamp)
    }

    func request(installation: UUID) throws -> URLRequest {
        #if os(iOS)
        let platform = "ios"
        #else
        let platform = "macos"
        #endif
        var body: [String: Any] = [
            "app_id": "kid-sprout", "installation_id": installation.uuidString.lowercased(),
            "event_id": id.uuidString.lowercased(), "timestamp": timestamp,
            "version": version, "os": platform
        ]
        if let issue {
            body["level"] = issue == .processCrash ? "fatal" : "error"
            var exception = ["type": issue.rawValue, "message": issue.message]
            if let signal { exception["signal"] = String(signal) }
            body["exception"] = exception
        } else {
            body["event"] = "startup"
        }
        let endpoint = issue == nil ? "report" : "crash"
        var request = URLRequest(url: URL(string: "https://\(Telemetry.host)/api/telemetry/v1/\(endpoint)")!)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 2
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("kid-sprout", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        return request
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct ReportResponse {
    let status: Int
    var retryAfter: Int = 0
    var accepted: Bool = false

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 2
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    static func send(_ request: URLRequest) async throws -> Self {
        struct Response: Decodable { let code: Int }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let code = try? JSONDecoder().decode(Response.self, from: data).code
        return Self(status: http.statusCode, retryAfter: Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0,
                    accepted: http.statusCode == 200 && code == 0)
    }

    var retryable: Bool { status == 0 || status == 429 || (500...599).contains(status) }

    func delay(after attempt: Int) -> Int {
        max(attempt == 0 ? 5 : 30, min(retryAfter, 604_801))
    }
}

/// One owner per application process. Startups are in memory only; failures survive offline launches.
@MainActor public final class Telemetry: ObservableObject {
    public nonisolated static let host = "api.feiwenchao.com"
    public static let shared = Telemetry(
        directory: URL.applicationSupportDirectory.appendingPathComponent("SproutDiagnostics", isDirectory: true),
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        monitor: SystemCrashes()
    )

    struct State: Codable {
        // Earlier versions saved a valid installation ID only after a parent opted in.
        var initialChoiceMade: Bool?
        var installation: UUID?
        var startup = false
        var diagnosticsSince: Date?
        var pending: [Report] = []
        var received: [String] = []
        var retryAfter: Date?
    }

    @Published private(set) var state: State
    @Published public private(set) var storageFailure = false
    public var needsInitialChoice: Bool { state.initialChoiceMade != true && state.installation == nil }
    public var reportsEnabled: Bool { state.startup && state.diagnosticsSince != nil }

    private let file: URL
    private let version: String
    private let monitor: SystemCrashes?
    private let send: (URLRequest) async throws -> ReportResponse
    private let wait: (Duration) async throws -> Void
    private let now: () -> Date
    private var started = false
    private var launched = false
    private var startupSent = false
    private var startupTask: Task<Void, Never>?
    private var jobs: [UUID: Task<Void, Never>] = [:]
    private var lastIssue: [SproutIssue: Date] = [:]
    private var replayBudget = 5

    init(directory: URL, version: String, monitor: SystemCrashes? = nil, now: @escaping () -> Date = Date.init,
         wait: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         send: @escaping (URLRequest) async throws -> ReportResponse = ReportResponse.send) {
        file = directory.appendingPathComponent("reports.json")
        self.version = version
        self.monitor = monitor
        self.now = now
        self.send = send
        self.wait = wait
        let saved = try? JSONDecoder().decode(State.self, from: Data(contentsOf: file))
        if let saved, saved.installation?.isV4 == true {
            state = saved
            // Never expand a legacy opt-in for one kind of data to cover both.
            if saved.startup != (saved.diagnosticsSince != nil) { setReportsEnabled(false) }
        } else if let saved, saved.initialChoiceMade == true, !saved.startup, saved.diagnosticsSince == nil {
            state = State(initialChoiceMade: true)
        } else {
            state = State()
        }
    }

    /// Do not send anything until the per-install ID and consent are durably stored.
    @discardableResult private func save(_ next: State) -> Bool {
        do {
            var folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
            state = next
            storageFailure = false
            return true
        } catch {
            if !next.startup && (state.startup || state.diagnosticsSince != nil) {
                // Revocation takes precedence over recovering preferences on a full disk.
                try? FileManager.default.removeItem(at: file)
                state = next
            }
            storageFailure = true
            return false
        }
    }

    public func start(success: Bool) {
        guard !started else { return }
        started = true
        launched = success
        if let since = state.diagnosticsSince {
            if let monitor { MXMetricManager.shared.add(monitor) }
            var clean = state
            let current = seconds
            clean.pending = Array(clean.pending.filter {
                $0.issue != nil && $0.valid(at: current) && $0.timestamp >= Int(since.timeIntervalSince1970)
            }.suffix(20))
            clean.received.removeAll { key in
                guard let first = key.split(separator: ":").first, let begin = Double(first) else { return true }
                return begin < Double(current - 604_800)
            }
            if clean.pending != state.pending || clean.received != state.received { save(clean) }
            for report in clean.pending.prefix(replayBudget) {
                replayBudget -= 1
                schedule(report)
            }
            if !success { record(.courseLoad) }
        }
        reportStartup()
    }

    public func chooseReports(_ enabled: Bool) {
        if needsInitialChoice { setReportsEnabled(enabled) }
    }

    public func setReportsEnabled(_ enabled: Bool) {
        guard needsInitialChoice || state.startup != enabled || (state.diagnosticsSince != nil) != enabled else { return }
        // Keep both legacy fields in sync in a single atomic write.
        var next = State(initialChoiceMade: true, installation: state.installation)
        if enabled {
            next.installation = state.installation ?? UUID()
            next.startup = true
            next.diagnosticsSince = now()
        } else {
            startupTask?.cancel()
            jobs.values.forEach { $0.cancel() }
            jobs.removeAll()
            lastIssue.removeAll()
        }
        if !save(next) {
            guard !enabled else { return }
            // A full disk must not prevent a refusal or keep monitoring active.
            state = next
        }
        if started, let monitor {
            if enabled { MXMetricManager.shared.add(monitor) }
            else { MXMetricManager.shared.remove(monitor) }
        }
        reportStartup()
    }

    private var seconds: Int { Int(now().timeIntervalSince1970) }
    private func reportStartup() {
        guard launched, reportsEnabled, !startupSent else { return }
        startupSent = true
        let event = Report(id: UUID(), timestamp: seconds, version: version, issue: nil)
        startupTask = Task { await deliver(event) }
    }

    public func record(_ issue: SproutIssue) {
        guard reportsEnabled, issue != .processCrash else { return }
        // A full disk should not produce a report for every pencil stroke.
        if let last = lastIssue[issue], now().timeIntervalSince(last) < 60 { return }
        lastIssue[issue] = now()
        enqueue(Report(id: UUID(), timestamp: seconds, version: version, issue: issue))
    }

    public func recordSystemCrash(begin: Date, end: Date, version: String, signal: Int?, index: Int) {
        guard let since = state.diagnosticsSince, since <= begin, begin <= end,
              begin >= now().addingTimeInterval(-604_800) else { return }
        let key = "\(begin.timeIntervalSince1970):\(end.timeIntervalSince1970):\(index)"
        guard !state.received.contains(key) else { return }
        let report = Report(id: UUID(), timestamp: Int(end.timeIntervalSince1970), version: version,
                            issue: .processCrash, signal: signal)
        enqueue(report, systemKey: key)
    }

    private func enqueue(_ event: Report, systemKey: String? = nil) {
        guard event.valid(at: seconds) else { return }
        var next = state
        next.pending.removeAll { !$0.valid(at: seconds) }
        next.pending = Array((next.pending + [event]).suffix(20))
        if let systemKey { next.received = Array((next.received + [systemKey]).suffix(64)) }
        guard save(next) else { return }
        for id in Array(jobs.keys) where !next.pending.contains(where: { $0.id == id }) {
            jobs.removeValue(forKey: id)?.cancel()
        }
        if systemKey != nil {
            guard replayBudget > 0 else { return }
            replayBudget -= 1
        }
        schedule(event)
    }

    private func schedule(_ event: Report) {
        guard jobs[event.id] == nil else { return }
        jobs[event.id] = Task {
            await deliver(event)
            jobs[event.id] = nil
        }
    }

    private func deliver(_ event: Report) async {
        guard let installation = state.installation,
              let request = try? event.request(installation: installation) else { return }
        for attempt in 0...2 {
            while event.issue != nil, let until = state.retryAfter, !Task.isCancelled {
                let delay = until.timeIntervalSince(now())
                if delay <= 0 { break }
                guard delay <= 604_801 else { return }
                do { try await wait(.seconds(delay)) } catch { return }
            }
            guard !Task.isCancelled, reportsEnabled else { return }
            if !event.valid(at: seconds) { break }
            let response = (try? await send(request)) ?? ReportResponse(status: 0)
            guard !Task.isCancelled else { return }
            if response.accepted { break }
            if !response.retryable {
                // A gateway returning HTML with a 200 isn't a receipt. Keep it until a later launch.
                if response.status == 200 { return }
                break
            }
            let delay = response.delay(after: attempt)
            if event.issue != nil && (response.status == 429 || response.retryAfter > 0) {
                var next = state
                next.retryAfter = max(next.retryAfter ?? .distantPast, now().addingTimeInterval(Double(delay)))
                save(next)
            }
            guard attempt < 2 else { return }
            try? await wait(.seconds(delay) + .milliseconds(Int.random(in: 1...800)))
        }
        if event.issue != nil, !Task.isCancelled {
            var next = state
            next.pending.removeAll { $0.id == event.id }
            save(next)
        }
    }
}

// MetricKit can deliver a previous version's diagnostics. Never store the raw payload,
// exception reason, stack, device metadata or reports spanning a period before consent.
final class SystemCrashes: NSObject, MXMetricManagerSubscriber {
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let begin = payload.timeStampBegin, end = payload.timeStampEnd
            for (index, crash) in (payload.crashDiagnostics ?? []).enumerated() {
                let version = crash.applicationVersion
                let signal = crash.signal?.intValue
                Task { @MainActor in
                    Telemetry.shared.recordSystemCrash(begin: begin, end: end, version: version,
                                                       signal: signal, index: index)
                }
            }
        }
    }
}

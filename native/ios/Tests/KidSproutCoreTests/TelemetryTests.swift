import XCTest
@testable import KidSproutCore

final class TelemetryTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let startupURL = "https://api.feiwenchao.com/api/telemetry/v1/report"
    private let crashURL = "https://api.feiwenchao.com/api/telemetry/v1/crash"
    private let accepted = ReportResponse(status: 200, accepted: true)
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.timeoutInterval, 2)
        let raw = try XCTUnwrap(request.httpBody)
        XCTAssertLessThan(raw.count, 4096)
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        XCTAssertEqual(data["app_id"] as? String, "kid-sprout")
        for field in ["installation_id", "event_id"] {
            let id = try XCTUnwrap(data[field] as? String)
            XCTAssertEqual(id, UUID(uuidString: id)?.uuidString.lowercased())
            XCTAssertEqual(id.split(separator: "-")[2].first, "4")
        }
        return data
    }

    @MainActor func testStartupIsAutomaticAndInstallationPersists() async throws {
        var requests = [URLRequest]()
        let first = Telemetry(directory: folder, version: "1.0", send: { request in
            requests.append(request); return self.accepted
        })
        first.start(success: true)
        await Task.yield()
        XCTAssertEqual(requests.count, 1)
        let startup = try body(requests[0])
        XCTAssertEqual(requests[0].url?.absoluteString, startupURL)
        XCTAssertEqual(startup["event"] as? String, "startup")
        XCTAssertFalse(first.crashReportsEnabled)
        XCTAssertFalse(first.shouldPromptCrashChoice)
        let installation = try XCTUnwrap(startup["installation_id"] as? String)

        let second = Telemetry(directory: folder, version: "2.0", send: { request in
            requests.append(request); return self.accepted
        })
        second.start(success: true)
        await Task.yield()
        XCTAssertEqual(requests.count, 2)
        let upgraded = try body(requests[1])
        XCTAssertEqual(requests[1].url?.absoluteString, startupURL)
        XCTAssertEqual(upgraded["installation_id"] as? String, installation)
        XCTAssertNotEqual(upgraded["event_id"] as? String, startup["event_id"] as? String)
    }

    @MainActor func testCrashStaysLocalUntilAllowedThenSends() async throws {
        var requests = [URLRequest]()
        let first = Telemetry(directory: folder, version: "1.0", send: { request in
            requests.append(request); return self.accepted
        })
        first.start(success: true)
        first.record(.draftRead)
        await Task.yield()
        XCTAssertEqual(requests.filter { $0.url?.absoluteString == startupURL }.count, 1)

        let next = Telemetry(directory: folder, version: "1.1", send: { request in
            requests.append(request); return self.accepted
        })
        next.start(success: true)
        XCTAssertTrue(next.shouldPromptCrashChoice)
        XCTAssertFalse(requests.contains { $0.url?.absoluteString == crashURL })
        next.setCrashReportsEnabled(true)
        await Task.yield()
        XCTAssertTrue(next.crashReportsEnabled)
        XCTAssertEqual(requests.filter { $0.url?.absoluteString == crashURL }.count, 1)
        XCTAssertTrue(next.state.pending.isEmpty)
    }

    @MainActor func testDeniedCrashCooldownAndManualAllow() async throws {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var requests = [URLRequest]()
        let client = Telemetry(directory: folder, version: "1.0", now: { now }, send: { request in
            requests.append(request); return self.accepted
        })
        client.start(success: true)
        client.record(.imageExport)
        let restart = Telemetry(directory: folder, version: "1.0", now: { now }, send: { request in
            requests.append(request); return self.accepted
        })
        restart.start(success: true)
        XCTAssertTrue(restart.shouldPromptCrashChoice)
        restart.setCrashReportsEnabled(false)
        XCTAssertFalse(restart.crashReportsEnabled)
        restart.record(.draftWrite)

        now.addTimeInterval(2 * 86_400)
        let withinCooldown = Telemetry(directory: folder, version: "1.0", now: { now }, send: { request in
            requests.append(request); return self.accepted
        })
        withinCooldown.start(success: true)
        XCTAssertFalse(withinCooldown.shouldPromptCrashChoice)
        XCTAssertFalse(requests.contains { $0.url?.absoluteString == crashURL })
        withinCooldown.setCrashReportsEnabled(true)
        await Task.yield()
        XCTAssertTrue(requests.contains { $0.url?.absoluteString == crashURL })
    }

    @MainActor func testExpiredDenialPromptsOnlyWhenPendingExists() async throws {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let client = Telemetry(directory: folder, version: "1.0", now: { now }, send: { _ in self.accepted })
        client.start(success: true)
        client.setCrashReportsEnabled(false)
        now.addTimeInterval(31 * 86_400)
        let noPending = Telemetry(directory: folder, version: "1.0", now: { now }, send: { _ in self.accepted })
        noPending.start(success: true)
        XCTAssertFalse(noPending.shouldPromptCrashChoice)
        noPending.record(.draftRead)
        let pending = Telemetry(directory: folder, version: "1.0", now: { now }, send: { _ in self.accepted })
        pending.start(success: true)
        XCTAssertTrue(pending.shouldPromptCrashChoice)
    }

    @MainActor func testLegacyUnifiedConsentMigratesToCrashPermission() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let legacy = Telemetry.State(installation: UUID(), startup: true, diagnosticsSince: now)
        try JSONEncoder().encode(legacy).write(to: folder.appendingPathComponent("reports.json"))
        let client = Telemetry(directory: folder, version: "2.0", now: { now })
        XCTAssertTrue(client.crashReportsEnabled)
        client.start(success: true)
        XCTAssertFalse(client.shouldPromptCrashChoice)
    }

    @MainActor func testSystemCrashIsStoredWithoutConsentAndReplayedAfterAllow() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var requests = [URLRequest]()
        let client = Telemetry(directory: folder, version: "1.0", now: { now }, send: { request in
            requests.append(request); return self.accepted
        })
        client.start(success: true)
        client.recordSystemCrash(begin: now.addingTimeInterval(-1), end: now, version: "1.0", signal: 11, index: 0)
        await Task.yield()
        XCTAssertFalse(requests.contains { $0.url?.absoluteString == crashURL })
        let restart = Telemetry(directory: folder, version: "1.0", now: { now }, send: { request in
            requests.append(request); return self.accepted
        })
        restart.start(success: true)
        XCTAssertTrue(restart.shouldPromptCrashChoice)
        restart.setCrashReportsEnabled(true)
        await Task.yield()
        let crash = try XCTUnwrap(requests.first { $0.url?.absoluteString == crashURL })
        XCTAssertEqual(try body(crash)["level"] as? String, "fatal")
        XCTAssertTrue(restart.state.pending.isEmpty)
    }

    @MainActor func testBoundedStartupRetryKeepsOriginalPayload() async throws {
        var delays = [Duration]()
        var requests = [URLRequest]()
        let client = Telemetry(directory: folder, version: "1.0", wait: { delays.append($0) }) { request in
            requests.append(request)
            return ReportResponse(status: requests.count == 1 ? 429 : 503, retryAfter: 65)
        }
        client.start(success: true)
        await Task.yield()
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(Set(requests.compactMap(\.httpBody)).count, 1)
        XCTAssertTrue(delays.allSatisfy { $0 >= .seconds(65) })
    }

    @MainActor func testInstallationPersistenceFailureSkipsAutomaticStartup() {
        let client = Telemetry(directory: folder, version: "1.0", send: { _ in
            XCTFail("Cannot send without a persisted installation ID")
            return self.accepted
        })
        try? Data().write(to: folder)
        client.start(success: true)
        XCTAssertTrue(client.storageFailure)
    }

    @MainActor func testCrashChoiceStaysOpenWhenPreferenceCannotBeSaved() throws {
        let first = Telemetry(directory: folder, version: "1.0")
        first.start(success: true)
        first.record(.draftRead)

        let client = Telemetry(directory: folder, version: "1.0")
        client.start(success: true)
        XCTAssertTrue(client.shouldPromptCrashChoice)

        try FileManager.default.removeItem(at: folder.appendingPathComponent("reports.json"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("reports.json"), withIntermediateDirectories: true)

        XCTAssertFalse(client.setCrashReportsEnabled(true))
        XCTAssertTrue(client.storageFailure)
        XCTAssertTrue(client.shouldPromptCrashChoice)
        XCTAssertFalse(client.crashReportsEnabled)
    }
}

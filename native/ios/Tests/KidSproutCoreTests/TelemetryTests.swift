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

    @MainActor func testSingleChoiceIsSavedOnceAndSurvivesUpgrades() async throws {
        for enabled in [false, true] {
            let directory = folder.appendingPathComponent(String(enabled))
            var requests = [URLRequest]()
            let capture: (URLRequest) async throws -> ReportResponse = { requests.append($0); return self.accepted }
            let first = Telemetry(directory: directory, version: "1", send: capture)
            first.start(success: true)
            first.record(.draftRead)
            XCTAssertTrue(first.needsInitialChoice)
            XCTAssertNil(first.state.installation)
            first.chooseReports(enabled)
            first.chooseReports(!enabled)
            XCTAssertFalse(first.needsInitialChoice)
            XCTAssertEqual(first.state.installation != nil, enabled)
            first.record(.draftWrite)
            await Task.yield()
            let next = Telemetry(directory: directory, version: "2", send: capture)
            XCTAssertFalse(next.needsInitialChoice)
            XCTAssertEqual(next.state.installation, first.state.installation)
            XCTAssertEqual(next.reportsEnabled, enabled)
            next.start(success: true)
            next.record(.draftWrite)
            await Task.yield()
            XCTAssertEqual(requests.filter { $0.url?.lastPathComponent == "report" }.count, enabled ? 2 : 0)
            XCTAssertEqual(requests.filter { $0.url?.lastPathComponent == "crash" }.count, enabled ? 2 : 0)
            next.setReportsEnabled(false)
            let later = Telemetry(directory: directory, version: "3", send: capture)
            XCTAssertFalse(later.needsInitialChoice)
            XCTAssertFalse(later.reportsEnabled)
        }
    }

    @MainActor func testLegacyPartialConsentDoesNotEnableBothOrKeepPendingLogs() async throws {
        let now = Date()
        for (startup, diagnostics) in [(false, false), (true, false), (false, true), (true, true)] {
            let directory = folder.appendingPathComponent("\(startup)-\(diagnostics)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let log = Report(id: UUID(), timestamp: Int(now.timeIntervalSince1970), version: "1", issue: .imageExport)
            let saved = Telemetry.State(installation: UUID(), startup: startup, diagnosticsSince: diagnostics ? now : nil,
                                        pending: diagnostics ? [log] : [])
            let file = directory.appendingPathComponent("reports.json")
            try JSONEncoder().encode(saved).write(to: file)
            var requests = [URLRequest]()
            let client = Telemetry(directory: directory, version: "2", now: { now }, send: {
                requests.append($0)
                return self.accepted
            })
            XCTAssertFalse(client.needsInitialChoice)
            client.chooseReports(true)
            client.start(success: true)
            await Task.yield()
            XCTAssertEqual(client.reportsEnabled, startup && diagnostics)
            if startup && diagnostics {
                XCTAssertEqual(requests.count, 2)
            } else {
                XCTAssertTrue(requests.isEmpty)
                let migrated = try JSONDecoder().decode(Telemetry.State.self, from: Data(contentsOf: file))
                XCTAssertTrue(migrated.pending.isEmpty)
                client.setReportsEnabled(true)
                await Task.yield()
                XCTAssertEqual(requests.map { $0.url?.lastPathComponent }, ["report"])
            }
        }
    }

    @MainActor func testInitialSaveFailureNeverEnablesReportingOrBlocksRefusal() throws {
        try Data().write(to: folder)
        let client = Telemetry(directory: folder, version: "1")
        client.chooseReports(true)
        XCTAssertTrue(client.needsInitialChoice)
        XCTAssertTrue(client.storageFailure)
        XCTAssertFalse(client.reportsEnabled)
        client.chooseReports(false)
        XCTAssertFalse(client.needsInitialChoice)
        XCTAssertNil(client.state.installation)
    }

    @MainActor func testOneSwitchEnablesBothReportsAndDeduplicatesStartup() async throws {
        var requests = [URLRequest]()
        let capture: (URLRequest) async throws -> ReportResponse = { requests.append($0); return self.accepted }
        let client = Telemetry(directory: folder, version: "1.0", send: capture)
        client.start(success: true)
        client.record(.draftRead)
        await Task.yield()
        XCTAssertTrue(requests.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        client.setReportsEnabled(true)
        client.record(.draftWrite)
        await Task.yield()
        XCTAssertEqual(requests.count, 2)
        let crashRequest = try XCTUnwrap(requests.first { $0.url?.lastPathComponent == "crash" })
        XCTAssertEqual(crashRequest.url?.absoluteString, crashURL)
        let crash = try body(crashRequest)
        XCTAssertEqual(crash["level"] as? String, "error")
        XCTAssertNil(crash["event"])
        XCTAssertTrue(client.state.pending.isEmpty)
        client.start(success: true)
        client.setReportsEnabled(false)
        client.record(.imageExport)
        client.setReportsEnabled(true)
        let next = Telemetry(directory: folder, version: "1.1", send: capture)
        XCTAssertFalse(next.needsInitialChoice)
        next.start(success: true)
        await Task.yield()
        XCTAssertEqual(requests.count, 3)
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(request.url?.absoluteString, startupURL)
        let startup = try body(request)
        XCTAssertEqual(startup["installation_id"] as? String, crash["installation_id"] as? String)
        XCTAssertNotEqual(startup["event_id"] as? String, crash["event_id"] as? String)
        XCTAssertEqual(startup["version"] as? String, "1.1")
        XCTAssertEqual(startup["event"] as? String, "startup")
        XCTAssertNil(startup["exception"])
    }

    @MainActor func testBoundedRetryAndFailedPersistence() async throws {
        var delays = [Duration]()
        var requests = [URLRequest]()
        let client = Telemetry(directory: folder, version: "1.0", wait: { delays.append($0) }) { request in
            requests.append(request)
            return ReportResponse(status: requests.count == 1 ? 429 : 503, retryAfter: 65)
        }
        client.setReportsEnabled(true)
        client.start(success: true)
        await Task.yield()
        XCTAssertEqual(requests.count, 3)
        XCTAssertTrue(requests.allSatisfy { $0.url?.absoluteString == startupURL })
        XCTAssertEqual(Set(requests.compactMap(\.httpBody)).count, 1)
        XCTAssertEqual(delays.count, 2)
        XCTAssertTrue(delays.allSatisfy { $0 >= .seconds(65) })
        let blocked = Telemetry(directory: folder.appendingPathComponent("reports.json"), version: "1.0", send: { _ in
            XCTFail("Cannot send without persistent state"); return self.accepted
        })
        blocked.setReportsEnabled(true)
        blocked.start(success: true)
        XCTAssertTrue(blocked.storageFailure)
        XCTAssertFalse(blocked.reportsEnabled)
    }

    @MainActor func testSystemCrashesAreFilteredDeduplicatedAndReplayedInSmallBatches() async throws {
        var time = Date(timeIntervalSince1970: 1_800_000_000)
        var requests = [URLRequest]()
        let client = Telemetry(directory: folder, version: "1.0", now: { time }, send: { request in
            requests.append(request)
            return ReportResponse(status: 200, accepted: false)
        })
        client.setReportsEnabled(true)
        client.start(success: true)
        client.recordSystemCrash(begin: time.addingTimeInterval(-1), end: time, version: "1", signal: nil, index: 0)
        XCTAssertTrue(client.state.pending.isEmpty)
        for i in 1...23 {
            for _ in 0..<2 {
                client.recordSystemCrash(begin: time, end: time, version: "1.0", signal: 11, index: i)
            }
        }
        await Task.yield()
        let pending = client.state.pending
        XCTAssertEqual(pending.count, 20)
        XCTAssertEqual(client.state.received.count, 23)
        XCTAssertLessThanOrEqual(requests.filter { $0.url?.lastPathComponent == "crash" }.count, 5)
        requests.removeAll()
        let upgrade = Telemetry(directory: folder, version: "2.0", now: { time }, send: { request in
            requests.append(request)
            return self.accepted
        })
        upgrade.start(success: true)
        for _ in 0..<8 { await Task.yield() }
        let replayed = requests.filter { $0.url?.lastPathComponent == "crash" }
        XCTAssertEqual(replayed.count, 5)
        XCTAssertTrue(replayed.allSatisfy { $0.url?.absoluteString == crashURL })
        XCTAssertEqual(upgrade.state.pending.count, 15)
        let payload = try body(XCTUnwrap(replayed.first))
        XCTAssertEqual(payload["level"] as? String, "fatal")
        XCTAssertEqual(payload["version"] as? String, "1.0")
        XCTAssertEqual(payload["timestamp"] as? Int, 1_800_000_000)
        XCTAssertTrue(pending.contains { $0.id.uuidString.lowercased() == payload["event_id"] as? String })
        time.addTimeInterval(604_801)
        let later = Telemetry(directory: folder, version: "2.0", now: { time }, send: { request in
            XCTAssertEqual(request.url?.lastPathComponent, "report", "Expired reports must not be replayed")
            return self.accepted
        })
        later.start(success: true)
        XCTAssertTrue(later.state.pending.isEmpty)
    }

    @MainActor func testRestoredQueueRejectsPreConsentAndInvalidRecords() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let client = Telemetry(directory: folder, version: "1.0", now: { now })
        client.setReportsEnabled(true)
        var saved = client.state
        let time = Int(now.timeIntervalSince1970)
        let valid = Report(id: UUID(), timestamp: time, version: "1.0", issue: .imageExport)
        saved.pending = [
            Report(id: UUID(), timestamp: time - 1, version: "1.0", issue: .courseLoad),
            Report(id: UUID(), timestamp: time, version: "1.0", issue: nil),
            Report(id: UUID(), timestamp: time, version: "/private/path", issue: .draftWrite),
            Report(id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
                   timestamp: time, version: "1.0", issue: .draftRead),
            valid
        ]
        try JSONEncoder().encode(saved).write(to: folder.appendingPathComponent("reports.json"))
        var requests = [URLRequest]()
        let restored = Telemetry(directory: folder, version: "1.1", now: { now }, send: { request in
            requests.append(request)
            return self.accepted
        })
        restored.start(success: true)
        XCTAssertEqual(restored.state.pending, [valid])
        await Task.yield()
        let crashes = requests.filter { $0.url?.lastPathComponent == "crash" }
        XCTAssertEqual(crashes.count, 1)
        XCTAssertEqual(try body(XCTUnwrap(crashes.first))["event_id"] as? String, valid.id.uuidString.lowercased())
    }

    @MainActor func testDisableCancelsBothRetriesAndClearsPendingLogs() async throws {
        let retrying = expectation(description: "retries scheduled")
        retrying.expectedFulfillmentCount = 2
        let cancelled = expectation(description: "retries cancelled")
        cancelled.expectedFulfillmentCount = 2
        let client = Telemetry(directory: folder, version: "1.0", wait: { _ in
            retrying.fulfill()
            defer { if Task.isCancelled { cancelled.fulfill() } }
            try await Task.sleep(for: .seconds(30))
        }) { _ in ReportResponse(status: 503) }
        client.start(success: true)
        client.setReportsEnabled(true)
        client.record(.courseLoad)
        await fulfillment(of: [retrying], timeout: 2)
        XCTAssertEqual(client.state.pending.count, 1)
        client.setReportsEnabled(false)
        await fulfillment(of: [cancelled], timeout: 2)
        let next = Telemetry(directory: folder, version: "1.0")
        XCTAssertFalse(next.reportsEnabled)
        XCTAssertTrue(next.state.pending.isEmpty)
    }
}

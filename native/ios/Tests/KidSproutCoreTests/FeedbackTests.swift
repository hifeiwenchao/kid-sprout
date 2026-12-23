import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import KidSproutCore

final class FeedbackTests: XCTestCase {
    private let receipt = UUID().uuidString.lowercased()
    private let api = "https://api.feiwenchao.com/api/telemetry/v1/"
    private let oss = "https://kid-sprout.oss-cn-shanghai.aliyuncs.com"
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var requests = [URLRequest]()
    private var replies = [FeedbackResponse]()
    private var waits = [Int]()

    private var success: FeedbackResponse {
        FeedbackResponse(status: 200, data: Data(#"{"code":0,"data":{"feedback_id":"\#(receipt)"}}"#.utf8))
    }

    @MainActor private func client() -> FeedbackSubmission {
        FeedbackSubmission(send: { request in
            self.requests.append(request)
            guard !self.replies.isEmpty else { XCTFail("Unexpected request"); return FeedbackResponse(status: 400) }
            return self.replies.removeFirst()
        }, now: { self.now }, wait: { seconds in
            self.waits.append(seconds)
            self.now.addTimeInterval(TimeInterval(seconds))
        })
    }

    private func body(_ index: Int) throws -> [String: Any] {
        let request = requests[index]
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let data = try XCTUnwrap(request.httpBody)
        XCTAssertLessThanOrEqual(data.count, 32768)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["app_id"] as? String, "kid-sprout")
        let id = try XCTUnwrap(body["request_id"] as? String)
        let uuid = try XCTUnwrap(UUID(uuidString: id))
        XCTAssertTrue(uuid.isV4)
        XCTAssertEqual(id, uuid.uuidString.lowercased())
        return body
    }

    private func screenshot() throws -> FeedbackScreenshot {
        let context = try XCTUnwrap(CGContext(data: nil, width: 20, height: 16, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let properties = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.0]]
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return try FeedbackScreenshot(imageData: data as Data)
    }

    private func forms(_ ids: [String], url: String? = nil, lifetime: TimeInterval = 300) throws -> FeedbackResponse {
        let formatter = ISO8601DateFormatter()
        let uploads: [[String: Any]] = ids.map { id in
            ["upload_id": id, "upload_url": url ?? oss,
             "expires_at": formatter.string(from: now.addingTimeInterval(lifetime)),
             "bind_expires_at": formatter.string(from: now.addingTimeInterval(lifetime + 1800)),
             "fields": ["key": "incoming/\(id).jpg", "Content-Type": "image/jpeg", "success_action_status": "201",
                        "policy": "example", "x-oss-signature": "test", "additional": "preserved"]]
        }
        return FeedbackResponse(status: 200, data: try JSONSerialization.data(withJSONObject: [
            "code": 0, "data": ["uploads": uploads]
        ]))
    }

    func testDraftValidationAndImageSanitization() throws {
        var draft = FeedbackDraft()
        draft.content = "  \n\t"
        XCTAssertNotNil(draft.validationError)
        draft.content = String(repeating: "🌱", count: 1998) + "e\u{301}"
        XCTAssertEqual(draft.characterCount, 2000)
        XCTAssertNil(draft.validationError)
        draft.content += "a"
        XCTAssertNotNil(draft.validationError)
        draft.content = "问题\u{7f}"
        XCTAssertNotNil(draft.validationError)
        draft.content = "建议"
        for email in ["a", "a@b", " user@example.com", "a@b.co\n", "a@b.co,c@d.cn", "Name <a@b.co>", "a..b@c.co"] {
            draft.email = email
            XCTAssertNotNil(draft.validationError)
        }
        draft.email = "parent+app@example.com"
        XCTAssertNil(draft.validationError)
        let image = try screenshot()
        let source = try XCTUnwrap(CGImageSourceCreateWithData(image.jpeg as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.jpeg")
        let metadata = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertNil(metadata[kCGImagePropertyGPSDictionary])
        XCTAssertThrowsError(try FeedbackScreenshot(imageData: Data("test".utf8)))
        draft.screenshots = Array(repeating: image, count: 4)
        XCTAssertNotNil(draft.validationError)
    }

    @MainActor func testTextIsIndependentAndReceiptRequiresFullSuccess() async throws {
        let client = client()
        await client.submit(FeedbackDraft())
        XCTAssertTrue(requests.isEmpty)
        var draft = FeedbackDraft()
        draft.content = "你好\r\n建议\t🌱"
        draft.category = .suggestion
        replies = [FeedbackResponse(status: 200, data: Data(#"{"code":1,"data":{"feedback_id":"\#(receipt)"}}"#.utf8)),
                   FeedbackResponse(status: 200, data: Data(#"{"code":0,"data":{"feedback_id":"bad"}}"#.utf8)), success]
        for _ in 0..<2 {
            await client.submit(draft)
            XCTAssertNil(client.receipt)
            XCTAssertTrue(client.awaitingReceipt)
        }
        await client.submit(draft)
        await client.submit(draft)
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(client.receipt, receipt)
        XCTAssertEqual(requests.first?.url?.absoluteString, api + "feedback/submit")
        let fields = try body(0)
        XCTAssertEqual(Set(fields.keys), ["app_id", "request_id", "category", "content", "os"])
        XCTAssertEqual(fields["category"] as? String, "suggestion")
        XCTAssertEqual(fields["content"] as? String, "你好\n建议\t🌱")
        XCTAssertEqual(fields["os"] as? String, Telemetry.platform)
    }

    @MainActor func testPartialUploadOnlyReissuesMissingFileAndReplaysOriginalSubmitAfterExpiry() async throws {
        let client = client()
        var draft = FeedbackDraft()
        draft.screenshots = try [screenshot(), screenshot()]
        let ids = (0..<3).map { _ in UUID().uuidString.lowercased() }
        let uploaded = FeedbackResponse(status: 201)
        replies = [try forms(Array(ids.prefix(2))), uploaded, FeedbackResponse(status: 503),
                   try forms([ids[2]]), uploaded] + Array(repeating: FeedbackResponse(status: 0), count: 3) + [success]
        await client.submit(draft)
        XCTAssertTrue(client.awaitingReceipt)
        XCTAssertEqual(requests.count, 8)
        let initial = try body(0)
        XCTAssertEqual(requests[0].url?.absoluteString, api + "oss_token")
        XCTAssertEqual(Set(initial.keys), ["app_id", "request_id", "scene", "files"])
        XCTAssertEqual(initial["scene"] as? String, "feedback_screenshot")
        let files = try XCTUnwrap(initial["files"] as? [[String: Any]])
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(files[0]["size"] as? Int, draft.screenshots[0].jpeg.count)
        XCTAssertEqual(files[0]["content_type"] as? String, "image/jpeg")
        let upload = requests[1]
        XCTAssertEqual(upload.url?.absoluteString, oss)
        XCTAssertFalse(upload.httpShouldHandleCookies)
        let multipart = try XCTUnwrap(upload.httpBody)
        let file = try XCTUnwrap(multipart.range(of: draft.screenshots[0].jpeg))
        let headers = String(decoding: multipart[..<file.lowerBound], as: UTF8.self)
        XCTAssertTrue(headers.contains("name=\"additional\"\r\n\r\npreserved"))
        XCTAssertTrue(headers.hasSuffix("name=\"file\"; filename=\"screenshot\"\r\nContent-Type: image/jpeg\r\n\r\n"))
        XCTAssertFalse(String(decoding: multipart[file.upperBound...], as: UTF8.self).contains("Content-Disposition"))
        let retry = try body(3)
        XCTAssertEqual((retry["files"] as? [[String: Any]])?.count, 1)
        let submit = try body(5)
        XCTAssertEqual(Set(submit.keys), ["app_id", "request_id", "category", "os", "upload_ids"])
        XCTAssertEqual(submit["upload_ids"] as? [String], [ids[0], ids[2]])
        XCTAssertGreaterThan(requests[5].timeoutInterval, 45)
        XCTAssertEqual(initial["request_id"] as? String, retry["request_id"] as? String)
        XCTAssertEqual(initial["request_id"] as? String, submit["request_id"] as? String)
        now.addTimeInterval(3600)
        await client.submit(FeedbackDraft())
        XCTAssertEqual(client.receipt, receipt)
        XCTAssertEqual(requests.count, 9)
        XCTAssertEqual(Set(requests.dropFirst(5).compactMap(\.httpBody)).count, 1)
    }

    @MainActor func testInvalidFormAndRejectedUploadNeverDropAttachments() async throws {
        let client = client()
        var draft = FeedbackDraft()
        draft.content = "问题"
        draft.screenshots = try [screenshot()]
        let id = UUID().uuidString.lowercased()
        replies = [try forms([id], url: oss + ".example.com"), try forms([id], lifetime: -1),
                   try forms([id]), FeedbackResponse(status: 200), FeedbackResponse(status: 403)]
        for _ in 0..<4 {
            await client.submit(draft)
            XCTAssertNotNil(client.failure)
            XCTAssertFalse(client.awaitingReceipt)
        }
        XCTAssertFalse(requests.contains { $0.url?.absoluteString == api + "feedback/submit" })
        XCTAssertEqual(requests.filter { $0.url?.absoluteString == oss }.count, 1)
    }

    @MainActor func testValidationErrorAllowsCorrectionAndConflictStopsResending() async throws {
        let client = client()
        var draft = FeedbackDraft()
        draft.content = "建议"
        replies = [FeedbackResponse(status: 422), FeedbackResponse(status: 409)]
        await client.submit(draft)
        XCTAssertFalse(client.awaitingReceipt)
        draft.email = "parent@example.com"
        await client.submit(draft)
        XCTAssertTrue(client.conflicted)
        await client.submit(draft)
        XCTAssertEqual(requests.count, 2)
        let corrected = try body(1)
        XCTAssertEqual(corrected["email"] as? String, draft.email)
        XCTAssertEqual(try body(0)["request_id"] as? String, corrected["request_id"] as? String)
    }

    @MainActor func testRateLimitIsRespectedOnAutomaticAndManualRetry() async {
        var draft = FeedbackDraft()
        draft.content = "建议"
        let client = client()
        replies = Array(repeating: FeedbackResponse(status: 429, retryAfter: 60), count: 3) + [success]
        await client.submit(draft)
        await client.submit(draft)
        XCTAssertEqual(waits, [60, 60])
        XCTAssertEqual(requests.count, 3)
        now.addTimeInterval(60)
        await client.submit(draft)
        XCTAssertEqual(client.receipt, receipt)
    }

    @MainActor func testExplicitlyRemovingScreenshotsAllowsTextDuringUploadCooldown() async throws {
        let client = client()
        var draft = FeedbackDraft()
        draft.content = "建议"
        draft.screenshots = try [screenshot()]
        replies = [FeedbackResponse(status: 429, retryAfter: 3600), success]
        await client.submit(draft)
        await client.submit(draft)
        XCTAssertEqual(requests.count, 1)
        XCTAssertFalse(client.awaitingReceipt)
        draft.screenshots = []
        await client.submit(draft)
        XCTAssertEqual(client.receipt, receipt)
        XCTAssertNil(try body(1)["upload_ids"])
        XCTAssertEqual(try body(0)["request_id"] as? String, try body(1)["request_id"] as? String)
    }

    @MainActor func testCorrectedFeedbackReusesValidScreenshotAndRefreshesOnlyExpiredOne() async throws {
        let client = client()
        var draft = FeedbackDraft()
        draft.content = "描述"
        draft.screenshots = try [screenshot(), screenshot()]
        let ids = (0..<3).map { _ in UUID().uuidString.lowercased() }
        let uploaded = FeedbackResponse(status: 201)
        replies = [try forms(Array(ids.prefix(2))), uploaded, FeedbackResponse(status: 403)]
        await client.submit(draft)
        XCTAssertFalse(client.awaitingReceipt)
        now.addTimeInterval(600)
        replies = [try forms([ids[2]]), uploaded, FeedbackResponse(status: 422)]
        await client.submit(draft)
        XCTAssertFalse(client.awaitingReceipt)
        XCTAssertEqual(try body(5)["upload_ids"] as? [String], [ids[0], ids[2]])
        now.addTimeInterval(1500)
        draft.content = "补充描述"
        let replacement = UUID().uuidString.lowercased()
        replies = [try forms([replacement]), uploaded, success]
        await client.submit(draft)
        XCTAssertEqual(client.receipt, receipt)
        XCTAssertEqual((try body(6)["files"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(try body(8)["upload_ids"] as? [String], [replacement, ids[2]])
        XCTAssertEqual(try body(8)["content"] as? String, draft.content)
    }

    @MainActor func testCancelDuringBackoffStopsRetry() async {
        var draft = FeedbackDraft()
        draft.content = "建议"
        let client = FeedbackSubmission(send: { request in
            self.requests.append(request)
            throw URLError(.timedOut)
        }, wait: { _ in throw CancellationError() })
        await client.submit(draft)
        XCTAssertEqual(requests.count, 1)
        XCTAssertTrue(client.awaitingReceipt)
        XCTAssertNil(client.progress)
    }
}

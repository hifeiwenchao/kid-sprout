import Combine
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct FeedbackScreenshot: Identifiable, Sendable {
    public let id = UUID()
    public let jpeg: Data

    // Only pixels from a single, oriented frame reach the encoder. Never copy source metadata.
    public init(imageData: Data) throws {
        guard imageData.count <= 32 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png, .jpeg, .webP].contains(where: { $0.identifier == type }),
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete else { throw FeedbackError.image }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2560
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw FeedbackError.image
        }
        for quality in [0.90, 0.75, 0.55] {
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw FeedbackError.image }
            let properties: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: quality,
                kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1)
            ]
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            if CGImageDestinationFinalize(destination), output.length > 0, output.length <= 5 * 1024 * 1024 {
                jpeg = output as Data
                return
            }
        }
        throw FeedbackError.image
    }
}

public struct FeedbackDraft {
    public enum Category: String {
        case bug, suggestion, other
    }

    public var category: Category = .other
    public var content = ""
    public var email = ""
    public var screenshots: [FeedbackScreenshot] = []
    public init() {}

    var text: String { content.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") }
    public var characterCount: Int { text.unicodeScalars.count }
    var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public var validationError: String? {
        if characterCount > 2000 { return "反馈内容最多 2000 字。" }
        if text.unicodeScalars.contains(where: { ($0.value < 32 && $0 != "\n" && $0 != "\t") || $0.value == 127 }) {
            return "反馈内容含有不支持的字符，请检查后再试。"
        }
        if !email.isEmpty && (email.unicodeScalars.count > 254 ||
            email.range(of: #"^[^\s\p{Cc}@<>,;:()\[\]\\".]+(?:\.[^\s\p{Cc}@<>,;:()\[\]\\".]+)*@[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)+\z"#, options: .regularExpression) == nil) {
            return "请填写一个有效的联系邮箱，或留空。"
        }
        if screenshots.count > 3 { return "最多可添加 3 张截图。" }
        if !hasText && screenshots.isEmpty { return "请填写反馈内容或添加截图。" }
        return nil
    }
}

private enum FeedbackError: String, Error {
    case image = "请选择静态 PNG、JPEG 或 WebP 截图。"
    case form = "暂时无法获取上传凭证，请重试。也可以移除截图后提交文字。"
    case upload = "截图上传失败，请重试或更换截图。"
    case expired = "截图已过期，请重试以补传。"
    case invalid = "请检查内容和邮箱。如截图无效，请移除后重新添加。"
    case conflict = "该编号已用于其他反馈，请关闭后重新填写。"
    case unavailable = "反馈服务暂时不可用，请稍后再试。"
    case receipt = "暂未确认提交结果，请重试获取原回执。"
    case limited = "请求过于频繁，请稍后再试。"
}

struct FeedbackResponse {
    let status: Int
    var data = Data()
    var retryAfter = 0
    var retryable: Bool { status == 0 || status == 429 || (500...599).contains(status) }
    private static let session = Telemetry.session(timeout: 90)

    static func send(_ request: URLRequest) async throws -> Self {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return Self(status: http.statusCode, data: data,
                    retryAfter: Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0)
    }

    private struct Envelope<Payload: Decodable>: Decodable {
        let code: Int
        let data: Payload
    }

    func payload<T: Decodable>(_ type: T.Type) -> T? {
        guard status == 200, let envelope = try? JSONDecoder().decode(Envelope<T>.self, from: data),
              envelope.code == 0 else { return nil }
        return envelope.data
    }
}

private func validFeedbackID(_ value: String) -> Bool {
    guard let uuid = UUID(uuidString: value), uuid.isV4 else { return false }
    return uuid.uuidString.lowercased() == value
}

private struct UploadForm: Decodable {
    let upload_id: String
    let upload_url: String
    let expires_at: String
    let bind_expires_at: String
    let fields: [String: String]

    func request(for screenshot: FeedbackScreenshot) throws -> URLRequest {
        guard upload_url.range(of: #"^https://kid-sprout\.oss-[a-z0-9-]+\.aliyuncs\.com/?\z"#, options: .regularExpression) != nil,
              let url = URL(string: upload_url), fields["Content-Type"] == "image/jpeg",
              fields["success_action_status"] == "201", validFeedbackID(upload_id),
              ["key", "policy", "x-oss-signature"].allSatisfy({ fields[$0]?.isEmpty == false }) else {
            throw FeedbackError.form
        }
        let boundary = "Sprout-\(UUID().uuidString)"
        var data = Data()
        for (name, value) in fields {
            guard name.lowercased() != "file", name.range(of: #"^[a-zA-Z0-9_.-]+\z"#, options: .regularExpression) != nil
            else { throw FeedbackError.form }
            data.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
        }
        data.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"screenshot\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
        data.append(screenshot.jpeg)
        data.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 75
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        return request
    }
}

/// One in-memory operation per feedback sheet. No association with installation or crash consent.
@MainActor public final class FeedbackSubmission: ObservableObject {
    @Published public private(set) var progress: String?
    @Published public private(set) var failure: String?
    @Published public private(set) var receipt: String?
    @Published public private(set) var conflicted = false
    public var awaitingReceipt: Bool { pending != nil }

    private let requestID = UUID().uuidString.lowercased()
    private var retryAt = Date.distantPast
    private var pending: URLRequest?
    private var uploaded: [UUID: (id: String, expiry: Date)] = [:]
    private let send: (URLRequest) async throws -> FeedbackResponse
    private let wait: (Int) async throws -> Void
    private let now: () -> Date

    public convenience init() { self.init(send: FeedbackResponse.send) }

    init(send: @escaping (URLRequest) async throws -> FeedbackResponse,
         now: @escaping () -> Date = Date.init,
         wait: @escaping (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.send = send
        self.wait = wait
        self.now = now
    }

    public func submit(_ draft: FeedbackDraft) async {
        struct Receipt: Decodable { let feedback_id: String }
        guard progress == nil, receipt == nil, !conflicted else { return }
        failure = nil
        progress = "正在提交…"
        defer { progress = nil }
        do {
            let remaining = retryAt.timeIntervalSince(now())
            // Upload quotas are independent of submit. Parents can explicitly remove all images.
            if remaining > 0 && (awaitingReceipt || !draft.screenshots.isEmpty) {
                failure = "请求过于频繁，请在 \(Int(ceil(remaining))) 秒后重试。"
                return
            }
            // A lost response must be recovered with the exact JSON, even after attachment expiry.
            if pending == nil {
                if let error = draft.validationError { failure = error; return }
                let ids = try await upload(draft.screenshots)
                try Task.checkCancellation()
                var body: [String: Any] = [
                    "category": draft.category.rawValue, "os": Telemetry.platform
                ]
                if draft.hasText { body["content"] = draft.text }
                if !draft.email.isEmpty { body["email"] = draft.email }
                if !ids.isEmpty { body["upload_ids"] = ids }
                pending = try request("feedback/submit", fields: body, timeout: ids.isEmpty ? 15 : 75)
            }
            guard let pending else { return }
            progress = "正在提交…"
            let response = try await post(pending)
            if [400, 403, 413, 415, 422].contains(response.status) {
                self.pending = nil
                if response.status == 403 { uploaded.removeAll() }
                throw response.status == 403 ? FeedbackError.unavailable : FeedbackError.invalid
            }
            guard let id = response.payload(Receipt.self)?.feedback_id, validFeedbackID(id) else {
                throw FeedbackError.receipt
            }
            receipt = id
            self.pending = nil
            uploaded.removeAll()
        } catch is CancellationError {
            if awaitingReceipt { failure = FeedbackError.receipt.rawValue }
            return
        } catch let error as FeedbackError {
            if error == .conflict { conflicted = true }
            failure = error.rawValue
        } catch {
            failure = awaitingReceipt ? FeedbackError.receipt.rawValue : FeedbackError.upload.rawValue
        }
    }

    private func request(_ endpoint: String, fields: [String: Any], timeout: TimeInterval = 15) throws -> URLRequest {
        var body = fields
        body["app_id"] = Telemetry.appID
        body["request_id"] = requestID
        let request = try Telemetry.request(endpoint, body: body, timeout: timeout)
        guard let bytes = request.httpBody, bytes.count <= 32_768 else { throw FeedbackError.invalid }
        return request
    }

    private func transmit(_ request: URLRequest) async throws -> FeedbackResponse {
        try Task.checkCancellation()
        do {
            let result = try await send(request)
            try Task.checkCancellation()
            return result
        } catch is URLError {
            try Task.checkCancellation()
            return FeedbackResponse(status: 0)
        }
    }

    private func retry(_ response: FeedbackResponse, attempt: Int) async throws -> Bool {
        guard response.retryable else { return false }
        let delay = max(attempt == 0 ? 2 : 5, min(response.retryAfter, 604_801))
        if response.status == 429 || response.retryAfter > 0 {
            retryAt = now().addingTimeInterval(TimeInterval(delay))
        }
        guard attempt < 2, delay <= 60 else {
            if response.status == 429 { throw FeedbackError.limited }
            return false
        }
        progress = "将在 \(delay) 秒后重试…"
        try await wait(delay)
        try Task.checkCancellation()
        progress = awaitingReceipt ? "正在提交…" : "正在准备截图…"
        return true
    }

    private func post(_ request: URLRequest) async throws -> FeedbackResponse {
        for attempt in 0...2 {
            let response = try await transmit(request)
            if response.status == 409 { throw FeedbackError.conflict }
            if try await !retry(response, attempt: attempt) { return response }
        }
        throw FeedbackError.unavailable
    }

    private func upload(_ screenshots: [FeedbackScreenshot]) async throws -> [String] {
        struct Batch: Decodable { let uploads: [UploadForm] }
        // Reserve time for the server's 45-second validation window on the first submit.
        func usable(_ screenshot: FeedbackScreenshot) -> Bool {
            (uploaded[screenshot.id]?.expiry ?? .distantPast).timeIntervalSince(now()) > 60
        }
        for attempt in 0...2 {
            let missing = screenshots.filter { !usable($0) }
            if missing.isEmpty { break }
            progress = "正在准备截图…"
            let files: [[String: Any]] = missing.map { ["content_type": "image/jpeg", "size": $0.jpeg.count] }
            let token = try request("oss_token", fields: ["scene": "feedback_screenshot", "files": files])
            let response = try await post(token)
            if response.status == 403 { uploaded.removeAll() }
            guard let forms = response.payload(Batch.self)?.uploads, forms.count == missing.count,
                  Set(forms.map(\.upload_id)).count == forms.count else {
                throw FeedbackError.form
            }
            let formatter = ISO8601DateFormatter()
            for (index, form) in forms.enumerated() {
                try Task.checkCancellation()
                guard let expires = formatter.date(from: form.expires_at),
                      let bindUntil = formatter.date(from: form.bind_expires_at),
                      expires > now(), bindUntil >= expires else { throw FeedbackError.expired }
                progress = "正在上传截图 \(index + 1)/\(missing.count)…"
                let screenshot = missing[index]
                let result = try await transmit(form.request(for: screenshot))
                // Never replay a signed form. Only unconfirmed images need a fresh one.
                if try await retry(result, attempt: attempt) { break }
                guard result.status == 201 else { throw FeedbackError.upload }
                uploaded[screenshot.id] = (form.upload_id, bindUntil)
            }
        }
        let ids = try screenshots.map { screenshot in
            guard let upload = uploaded[screenshot.id], usable(screenshot) else { throw FeedbackError.expired }
            return upload.id
        }
        guard Set(ids).count == ids.count else { throw FeedbackError.form }
        return ids
    }
}

import Foundation

public extension MobileHostAPI {
    static func isValidIDEMessage(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && text.unicodeScalars.count <= 4_000
            && !trimmed.hasPrefix("/") && !trimmed.hasPrefix("!")
            && !text.contains("\0")
            && text.range(of: #"(?:^|\s)@\S"#, options: .regularExpression) == nil
    }

    func fetchIDEThread(baseURL: String, apiKey: String) async throws -> IDEThread {
        let data = try await ideRequest("v1/ide/thread", baseURL, apiKey)
        return try JSONDecoder().decode(IDEThread.self, from: data).validated(expectedID: nil)
    }

    /// Reuse the same ID and exact text after a lost response.
    func submitIDEMessage(baseURL: String, apiKey: String, requestID: UUID, text: String) async throws -> String {
        guard Self.isValidIDEMessage(text) else { throw MobileHostAPIError.rejected(422, nil) }
        let body = try JSONEncoder().encode(["request_id": requestID.uuidString, "text": text])
        let data = try await ideRequest("v1/ide/messages", baseURL, apiKey, body)
        return try Self.proposalStatus(data)
    }

    func ideMessageStatus(baseURL: String, apiKey: String, requestID: UUID) async throws -> String {
        let data = try await ideRequest("v1/ide/messages/" + requestID.uuidString, baseURL, apiKey)
        return try Self.proposalStatus(data)
    }

    private static func proposalStatus(_ data: Data) throws -> String {
        let response = try JSONDecoder().decode([String: String].self, from: data)
        guard let status = response["status"], ["pending", "accepted", "rejected"].contains(status)
        else { throw MobileHostAPIError.invalidResponse }
        return status
    }

    private func ideRequest(_ path: String, _ baseURL: String, _ apiKey: String, _ body: Data? = nil) async throws -> Data {
        let (data, status) = try await send(path: path, method: body == nil ? "GET" : "POST",
                                            baseURL: normalizedBaseURL(baseURL), apiKey: apiKey, body: body)
        switch status {
        case 200, 202:
            guard data.count <= 512_000 else { throw MobileHostAPIError.invalidResponse }
            return data
        case 401: throw MobileHostAPIError.unauthorized
        case 410: throw MobileHostAPIError.expiredCredential
        default: throw MobileHostAPIError.rejected(status, nil)
        }
    }
}

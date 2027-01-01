import Foundation

public struct IDEMessage: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let role: String
    public let text: String
}

public struct IDEThread: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let state: String
    public let messages: [IDEMessage]

    /// Validate the entire replacement snapshot before publishing it to the UI.
    public func validated(expectedID: String?) throws -> IDEThread {
        guard !id.isEmpty, id.utf8.count <= 128, expectedID == nil || expectedID == id,
              ["empty", "running", "completed", "cancelled", "failed", "interrupted"].contains(state),
              messages.count <= 80 else { throw MobileHostAPIError.invalidResponse }
        var remaining = 64_000
        var seen = Set<String>()
        for message in messages {
            remaining -= message.text.unicodeScalars.count
            guard remaining >= 0, !message.id.isEmpty, message.id.utf8.count <= 128,
                  seen.insert(message.id).inserted,
                  message.role == "user" || message.role == "assistant"
            else { throw MobileHostAPIError.invalidResponse }
        }
        return self
    }
}

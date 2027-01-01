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
        var safeMessages: [IDEMessage] = []
        for message in messages {
            remaining -= message.text.unicodeScalars.count
            guard remaining >= 0, !message.id.isEmpty, message.id.utf8.count <= 128,
                  seen.insert(message.id).inserted,
                  message.role == "user" || message.role == "assistant"
            else { throw MobileHostAPIError.invalidResponse }
            let text = message.role == "assistant" ? Self.removingNextStepMarker(message.text) : message.text
            safeMessages.append(IDEMessage(id: message.id, role: message.role, text: text))
        }
        return IDEThread(id: id, state: state, messages: safeMessages)
    }

    private static func removingNextStepMarker(_ text: String) -> String {
        let pattern = #"(?s)\n?<!--[ \t]*isycode-next[ \t]*:.*?(?:-->|$)[ \t\r\n]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let matched = Range(match.range, in: text) else { return text }
        return String(text[..<matched.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

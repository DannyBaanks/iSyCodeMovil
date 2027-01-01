import Foundation

@main struct IDEChatProbe {
    static func sync(_ marker: String) -> String {
        print(marker)
        fflush(stdout)
        return readLine()!
    }

    static func main() async throws {
        let base = CommandLine.arguments[1]
        let api = MobileHostAPI()
        try await api.checkHealth(baseURL: base)
        let (credential, key) = try await api.exchangePairingCode(
            baseURL: base, code: sync("ready"), deviceName: "Test iPhone")
        try await api.sendHeartbeat(baseURL: base, apiKey: key, clientID: "test", deviceName: "Test iPhone")
        do {
            _ = try await api.fetchIDEThread(baseURL: base, apiKey: key)
            fatalError("Missing desktop authorization")
        } catch MobileHostAPIError.rejected(403, _) {}
        _ = sync("waiting")
        let first = try await api.fetchIDEThread(baseURL: base, apiKey: key).validated(expectedID: credential.keyID)
        precondition(first.messages.map { $0.text } == ["pregunta", "hol"] && first.state == "running")
        _ = sync("partial")
        let last = try await api.fetchIDEThread(baseURL: base, apiKey: key).validated(expectedID: credential.keyID)
        precondition(last.messages.map { $0.text } == ["pregunta", "hola"] && last.state == "completed")
        precondition(first.messages.last?.id == last.messages.last?.id)
        let id = UUID()
        for _ in 1...2 {
            let status = try await api.submitIDEMessage(baseURL: base, apiKey: key, requestID: id, text: "Desde el móvil")
            precondition(status == "pending")
        }
        _ = sync("pending")
        let status = try await api.ideMessageStatus(baseURL: base, apiKey: key, requestID: id)
        precondition(status == "accepted")
    }
}

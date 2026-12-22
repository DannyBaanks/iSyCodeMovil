import Foundation

/// A tool that a remote MCP server offers (`tools/list`).
public struct MCPToolInfo: Codable, Equatable, Sendable, Identifiable {
    public struct Param: Codable, Equatable, Sendable {
        public let name: String
        public let type: String
        public let description: String?
        public let required: Bool
    }

    public let name: String
    public let title: String?
    public let description: String
    public let params: [Param]
    public let readOnly: Bool
    public let destructive: Bool

    public var id: String { name }

    public init(name: String, title: String?, description: String, params: [Param], readOnly: Bool, destructive: Bool) {
        self.name = name
        self.title = title
        self.description = description
        self.params = params
        self.readOnly = readOnly
        self.destructive = destructive
    }

    /// Reads one entry of `tools/list`. Annotations are hints; a tool without them counts as one that changes things.
    public init?(json: [String: Any]) {
        guard let name = json["name"] as? String, !name.isEmpty else { return nil }
        self.name = name
        let annotations = json["annotations"] as? [String: Any] ?? [:]
        title = (json["title"] as? String) ?? (annotations["title"] as? String)
        description = json["description"] as? String ?? ""
        readOnly = annotations["readOnlyHint"] as? Bool ?? false
        destructive = annotations["destructiveHint"] as? Bool ?? !readOnly
        let schema = json["inputSchema"] as? [String: Any] ?? [:]
        let properties = schema["properties"] as? [String: Any] ?? [:]
        let required = Set(schema["required"] as? [String] ?? [])
        params = properties.keys.sorted().map { key in
            let prop = properties[key] as? [String: Any] ?? [:]
            var type = prop["type"] as? String ?? "string"
            if let types = prop["type"] as? [String] { type = types.first(where: { $0 != "null" }) ?? "string" }
            return Param(name: key, type: type, description: prop["description"] as? String, required: required.contains(key))
        }
    }

    /// Turns the model's text arguments into JSON values of the type the server declared.
    public func typedArguments(_ raw: [String: String]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in raw {
            switch params.first(where: { $0.name == key })?.type ?? "string" {
            case "integer":
                if let int = Int(value) { out[key] = int } else if let double = Double(value) { out[key] = double } else { out[key] = value }
            case "number":
                if let double = Double(value) { out[key] = double } else { out[key] = value }
            case "boolean":
                out[key] = ["true", "1", "sí", "si", "yes"].contains(value.lowercased())
            case "array", "object":
                if let data = value.data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: data) {
                    out[key] = parsed
                } else {
                    out[key] = value
                }
            default:
                out[key] = value
            }
        }
        return out
    }
}

public struct MCPClientError: LocalizedError, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case needsSignIn
        case badResponse
        case server
        case http
        case badURL
    }

    public let kind: Kind
    public let detail: String
    /// From `WWW-Authenticate: Bearer resource_metadata="…"`, when the server sent it.
    public let resourceMetadataURL: String?

    public init(_ kind: Kind, _ detail: String, resourceMetadataURL: String? = nil) {
        self.kind = kind
        self.detail = detail
        self.resourceMetadataURL = resourceMetadataURL
    }

    public var errorDescription: String? {
        switch kind {
        case .needsSignIn: return "Este conector pide iniciar sesión. Ábrelo en Conectores y toca Iniciar sesión."
        case .badURL: return "La dirección del conector no es válida. Debe empezar con https://."
        case .badResponse: return "El conector respondió algo que no entiendo. \(detail)"
        case .server: return detail
        case .http: return "El conector no respondió bien (\(detail))."
        }
    }
}

/// Minimal MCP client over Streamable HTTP: `initialize`, `tools/list`, `tools/call`.
/// Answers can come as JSON or as a short event stream; both are read.
public actor MCPRemoteClient {
    public static let protocolVersion = "2025-06-18"

    public let endpoint: URL
    private let session: URLSession
    private var accessToken: String?
    private var sessionID: String?
    private var negotiatedVersion: String?
    private var nextID = 1
    private var initialized = false

    public init(endpoint: URL, accessToken: String?, session: URLSession? = nil) {
        self.endpoint = endpoint
        self.accessToken = accessToken
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 45
            self.session = URLSession(configuration: cfg)
        }
    }

    public func setAccessToken(_ token: String?) {
        accessToken = token
    }

    /// The server's own name, from `initialize`.
    public private(set) var serverName: String?

    public func initialize() async throws {
        guard !initialized else { return }
        let result = try await rpc("initialize", params: [
            "protocolVersion": Self.protocolVersion,
            "capabilities": [String: Any](),
            "clientInfo": ["name": "iSyCode Movil", "version": "0.5"]
        ], skipInit: true)
        negotiatedVersion = result["protocolVersion"] as? String ?? Self.protocolVersion
        if let info = result["serverInfo"] as? [String: Any] {
            serverName = (info["title"] as? String) ?? (info["name"] as? String)
        }
        try await notify("notifications/initialized")
        initialized = true
    }

    public func listTools() async throws -> [MCPToolInfo] {
        try await initialize()
        var tools: [MCPToolInfo] = []
        var cursor: String?
        repeat {
            let result = try await rpc("tools/list", params: cursor.map { ["cursor": $0] } ?? [:])
            tools += (result["tools"] as? [[String: Any]] ?? []).compactMap(MCPToolInfo.init(json:))
            cursor = result["nextCursor"] as? String
        } while cursor != nil && tools.count < 500
        return tools
    }

    /// Calls a tool and returns its text. A tool error comes back as text too, marked, so the model can read it.
    public func callTool(_ name: String, arguments: [String: Any]) async throws -> (text: String, isError: Bool) {
        try await initialize()
        let result = try await rpc("tools/call", params: ["name": name, "arguments": arguments])
        return (Self.text(from: result), (result["isError"] as? Bool) == true)
    }

    static func text(from result: [String: Any]) -> String {
        var parts: [String] = []
        for item in result["content"] as? [[String: Any]] ?? [] {
            switch item["type"] as? String {
            case "text":
                parts.append(item["text"] as? String ?? "")
            case "image":
                parts.append("[imagen \(item["mimeType"] as? String ?? "")]")
            case "resource", "resource_link":
                let res = item["resource"] as? [String: Any] ?? item
                parts.append((res["text"] as? String) ?? "[recurso \(res["uri"] as? String ?? "")]")
            default:
                break
            }
        }
        if parts.isEmpty, let structured = result["structuredContent"],
           let data = try? JSONSerialization.data(withJSONObject: structured, options: [.prettyPrinted, .sortedKeys]) {
            parts.append(String(data: data, encoding: .utf8) ?? "")
        }
        let joined = parts.joined(separator: "\n")
        return joined.count > 48_000 ? String(joined.prefix(48_000)) + "\n… (salida recortada)" : joined
    }

    // MARK: Transport

    private func notify(_ method: String) async throws {
        let body: [String: Any] = ["jsonrpc": "2.0", "method": method]
        _ = try await post(body)
    }

    private func rpc(_ method: String, params: [String: Any], skipInit: Bool = false) async throws -> [String: Any] {
        if !skipInit && !initialized { try await initialize() }
        let id = nextID
        nextID += 1
        let body: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        let (data, contentType) = try await post(body)
        let message = try Self.message(withID: id, in: data, contentType: contentType)
        if let error = message["error"] as? [String: Any] {
            throw MCPClientError(.server, error["message"] as? String ?? "El conector devolvió un error.")
        }
        return message["result"] as? [String: Any] ?? [:]
    }

    private func post(_ body: [String: Any]) async throws -> (Data, String) {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let negotiatedVersion { req.setValue(negotiatedVersion, forHTTPHeaderField: "MCP-Protocol-Version") }
        if let sessionID { req.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        if let accessToken, !accessToken.isEmpty { req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw MCPClientError(.badResponse, "sin respuesta HTTP") }
        if let id = http.value(forHTTPHeaderField: "Mcp-Session-Id"), !id.isEmpty { sessionID = id }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw MCPClientError(.needsSignIn, "HTTP \(http.statusCode)",
                                 resourceMetadataURL: Self.resourceMetadata(fromAuthenticate: http.value(forHTTPHeaderField: "WWW-Authenticate")))
        }
        if http.statusCode == 404, sessionID != nil {
            // The server forgot the session: start over on the next call.
            sessionID = nil
            initialized = false
            throw MCPClientError(.http, "la sesión expiró; vuelve a intentar")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MCPClientError(.http, "HTTP \(http.statusCode)")
        }
        return (data, http.value(forHTTPHeaderField: "Content-Type") ?? "")
    }

    // MARK: Parsing (static so tests can use them)

    /// The JSON-RPC message with this id, from a JSON body or an SSE stream.
    static func message(withID id: Int, in data: Data, contentType: String) throws -> [String: Any] {
        if contentType.lowercased().contains("text/event-stream") {
            for payload in sseDataPayloads(String(data: data, encoding: .utf8) ?? "") {
                guard let obj = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else { continue }
                if matches(obj["id"], id) { return obj }
            }
            throw MCPClientError(.badResponse, "El flujo terminó sin la respuesta.")
        }
        let parsed = try? JSONSerialization.jsonObject(with: data)
        if let obj = parsed as? [String: Any] { return obj }
        if let batch = parsed as? [[String: Any]], let obj = batch.first(where: { matches($0["id"], id) }) { return obj }
        throw MCPClientError(.badResponse, "Respuesta no es JSON.")
    }

    static func sseDataPayloads(_ text: String) -> [String] {
        var events: [String] = []
        var current: [String] = []
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.isEmpty {
                if !current.isEmpty { events.append(current.joined(separator: "\n")); current = [] }
            } else if line.hasPrefix("data:") {
                current.append(line.dropFirst(5).trimmingCharacters(in: .whitespaces))
            }
        }
        if !current.isEmpty { events.append(current.joined(separator: "\n")) }
        return events
    }

    private static func matches(_ value: Any?, _ id: Int) -> Bool {
        if let number = value as? NSNumber { return number.intValue == id }
        if let text = value as? String { return text == String(id) }
        return false
    }

    static func resourceMetadata(fromAuthenticate header: String?) -> String? {
        guard let header, let range = header.range(of: "resource_metadata=\"") else { return nil }
        let rest = header[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }
}

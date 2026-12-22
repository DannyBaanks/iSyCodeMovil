import Foundation

/// Something an agent asked to do on the computer, which ISyMCP held back until the person says yes.
public struct ISyMCPPendingRequest: Identifiable, Equatable, Sendable {
    public let id: String
    public let date: Date?
    /// `host_shell` or `agent_spawn`.
    public let capability: String
    public let action: String
    public let agent: String?
    public let command: String?

    public init?(json: [String: Any]) {
        guard let cap = json["cap"] as? String, !cap.isEmpty else { return nil }
        let ts = json["ts"] as? String ?? ""
        let action = json["action"] as? String ?? ""
        capability = cap
        self.action = action
        agent = (json["agent"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        command = (json["command"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        date = ISO8601DateFormatter.flexible(ts)
        id = "\(ts)|\(cap)|\(action)"
    }

    /// "Claude", "Codex"… or "Un agente" when the computer did not say who.
    public var whoPlain: String {
        guard let agent else { return "Un agente" }
        let known = ["claude": "Claude", "codex": "Codex", "agy": "Antigravity", "gemini": "Gemini", "chatgpt": "ChatGPT", "opencode": "OpenCode", "grok": "Grok"]
        return known[agent.lowercased()] ?? agent.prefix(1).uppercased() + agent.dropFirst()
    }

    /// "usar la terminal" or "abrir una consola de agente".
    public var whatPlain: String {
        capability == "agent_spawn" ? "abrir una consola de agente" : "usar la terminal"
    }

    /// "Claude pidió usar la terminal".
    public var headline: String { "\(whoPlain) pidió \(whatPlain)" }
}

/// One line of what happened on the computer, from ISyMCP's audit log.
public struct ISyMCPActivity: Identifiable, Equatable, Sendable {
    public let id: String
    public let date: Date?
    public let text: String
    public let fromPhone: Bool

    public init?(json: [String: Any]) {
        let action = json["action"] as? String ?? ""
        guard !action.isEmpty else { return nil }
        let ts = json["ts"] as? String ?? ""
        date = ISO8601DateFormatter.flexible(ts)
        fromPhone = (json["source"] as? String) == "phone"
        let decision = json["decision"] as? String ?? ""
        id = "\(ts)|\(action)|\(decision)"
        text = Self.plain(action: action, decision: decision, json: json)
    }

    static func plain(action: String, decision: String, json: [String: Any]) -> String {
        let command = (json["command"] as? String).map { " · \($0.prefix(60))" } ?? ""
        if action.hasPrefix("phone tool ") {
            return "Usaste \(action.dropFirst("phone tool ".count)) desde el iPhone"
        }
        switch action {
        case "phone pair": return "Se emparejó un iPhone"
        case "phone allow once": return "Permitiste una vez desde el iPhone"
        case let a where a.hasPrefix("phone allow on"): return "Permitiste por un rato desde el iPhone"
        case let a where a.hasPrefix("phone allow off"): return "Cerraste el permiso desde el iPhone"
        case "phone taint clear": return "Limpiaste el aviso de contenido de internet"
        case "phone task respond": return "Respondiste una tarea"
        default:
            if decision == "deny" { return "Se pidió \(action) y no se permitió\(command)" }
            if decision == "allow" { return "Se permitió \(action)\(command)" }
            return action + command
        }
    }
}

/// A tool the computer offers to the assistant on this iPhone (`GET /v1/tools` in ISyMCP 2).
public struct ISyMCPRemoteTool: Codable, Equatable, Sendable, Identifiable {
    public struct Param: Codable, Equatable, Sendable {
        public let name: String
        public let type: String
        public let description: String
        public let required: Bool
    }

    public let action: String
    public let title: String
    public let family: String
    /// "read" or "change".
    public let risk: String
    public let description: String
    public let params: [Param]

    public var id: String { action }
    public var changesSomething: Bool { risk != "read" }

    /// The name the model sees: `isymcp_shell_exec` for `shell.exec`.
    public var toolName: String {
        "isymcp_" + action.replacingOccurrences(of: ".", with: "_").replacingOccurrences(of: "-", with: "_")
    }

    public init?(json: [String: Any]) {
        guard let action = json["action"] as? String, !action.isEmpty else { return nil }
        self.action = action
        title = json["title"] as? String ?? action
        family = json["family"] as? String ?? ""
        risk = json["risk"] as? String ?? "change"
        description = json["description"] as? String ?? ""
        params = (json["params"] as? [[String: Any]] ?? []).compactMap { p in
            guard let name = p["name"] as? String, !name.isEmpty else { return nil }
            return Param(
                name: name,
                type: p["type"] as? String ?? "string",
                description: p["description"] as? String ?? "",
                required: p["required"] as? Bool ?? false
            )
        }
    }

    public init(action: String, title: String, family: String, risk: String, description: String, params: [Param]) {
        self.action = action
        self.title = title
        self.family = family
        self.risk = risk
        self.description = description
        self.params = params
    }

    /// Turns the model's text arguments into the JSON types the computer expects.
    public func typedArguments(_ raw: [String: String]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in raw {
            let type = params.first(where: { $0.name == key })?.type ?? "string"
            switch type {
            case "number":
                if let int = Int(value) { out[key] = int } else if let double = Double(value) { out[key] = double } else { out[key] = value }
            case "boolean":
                out[key] = ["true", "1", "sí", "si", "yes"].contains(value.lowercased())
            default:
                out[key] = value
            }
        }
        return out
    }
}

/// Calls the computer's tools from the agent, outside the main actor.
public enum ISyMCPToolRunner {
    /// The tool behind a model-facing name, from the last list the computer sent.
    public static func tool(named name: String) -> ISyMCPRemoteTool? {
        ISyMCPStore.cachedTools().first { $0.toolName == name }
    }

    public static func call(_ tool: ISyMCPRemoteTool, arguments: [String: String]) async throws -> String {
        guard let client = ISyMCPStore.currentClient else {
            throw ISyMCPAPIError(code: "not_paired")
        }
        let response = try await client.request(
            "POST",
            "/v1/tools/call",
            body: ["action": tool.action, "arguments": tool.typedArguments(arguments)],
            key: tool.changesSomething ? .approve : .read,
            reason: "\(tool.title) en \(ISyMCPStore.cachedDisplayName)"
        )
        let output = response["output"] as? String ?? ""
        let truncated = (response["truncated"] as? Bool) == true
        return truncated ? output + "\n(La computadora recortó la salida.)" : output
    }
}

extension ISO8601DateFormatter {
    /// Parses ISO 8601 with or without fractional seconds.
    static func flexible(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }
}

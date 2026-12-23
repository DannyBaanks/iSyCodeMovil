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
    /// "Se corrió un comando", in plain words.
    public let text: String
    /// The part of the command a person recognizes, in one line.
    public let command: String?
    public let fromPhone: Bool
    /// How many equal lines in a row this one stands for.
    public private(set) var count = 1

    public init?(json: [String: Any]) {
        let action = json["action"] as? String ?? ""
        guard !action.isEmpty else { return nil }
        let ts = json["ts"] as? String ?? ""
        date = ISO8601DateFormatter.flexible(ts)
        fromPhone = (json["source"] as? String) == "phone"
        let decision = json["decision"] as? String ?? ""
        id = "\(ts)|\(action)|\(decision)"
        text = Self.plain(action: action, decision: decision)
        command = (json["command"] as? String).flatMap(Self.essence)
    }

    public var headline: String { count > 1 ? "\(text) · \(count) veces" : text }

    /// Agents run many commands in a row: equal neighbours become one line with a count.
    public static func grouped(_ items: [ISyMCPActivity]) -> [ISyMCPActivity] {
        items.reduce(into: []) { result, item in
            if let last = result.last, last.text == item.text, last.fromPhone == item.fromPhone {
                result[result.count - 1].count += 1
            } else {
                result.append(item)
            }
        }
    }

    static func plain(action: String, decision: String) -> String {
        if action.hasPrefix("phone tool ") {
            return "Usaste desde el iPhone: \(what(String(action.dropFirst("phone tool ".count))))"
        }
        switch action {
        case "phone pair": return "Se emparejó un iPhone"
        case "phone revoke": return "Se quitó un iPhone"
        case "phone allow once": return "Permitiste una vez desde el iPhone"
        case let a where a.hasPrefix("phone allow on"): return "Permitiste por un rato desde el iPhone"
        case let a where a.hasPrefix("phone allow off"): return "Cerraste el permiso desde el iPhone"
        case "phone taint clear": return "Limpiaste el aviso de contenido de internet"
        case "phone task respond": return "Respondiste una tarea"
        case "phone media import": return "Mandaste un video desde el iPhone"
        default:
            return decision == "deny" ? "No se permitió \(what(action))" : "Un agente pudo \(what(action))"
        }
    }

    /// The action as something a person would say, after "pudo" or "no se permitió".
    static func what(_ action: String) -> String {
        let name = action.lowercased().replacingOccurrences(of: "operator_confirm:", with: "")
        let known: [(String, String)] = [
            ("shell", "usar la terminal"), ("run_command", "usar la terminal"), ("command_", "usar la terminal"),
            ("tui", "usar una consola de agente"), ("exec", "correr una tarea"), ("compose", "coordinar agentes"),
            ("edit", "cambiar un archivo"), ("write", "cambiar un archivo"),
            ("read_file", "leer archivos"), ("list_files", "leer archivos"), ("search", "buscar en los archivos"),
            ("view_image", "ver una imagen"), ("github", "usar GitHub"), ("memory", "usar su memoria"),
            ("monitor", "revisar tareas"), ("video", "trabajar con un video"), ("sandbox", "usar un espacio aislado")
        ]
        if let match = known.first(where: { name.hasPrefix($0.0) }) { return match.1 }
        return "usar \(name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: " "))"
    }

    /// "set -e\numask 077\ncd /x && git status" → "git status".
    static func essence(_ command: String) -> String? {
        let setup = ["set ", "umask ", "cd ", "export ", "source ", "#", "exec ", "trap "]
        let steps = command
            .replacingOccurrences(of: "&&", with: "\n")
            .replacingOccurrences(of: ";", with: "\n")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let main = steps.first { step in !setup.contains(where: step.hasPrefix) } ?? steps.first
        return main.map { String($0.prefix(120)) }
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

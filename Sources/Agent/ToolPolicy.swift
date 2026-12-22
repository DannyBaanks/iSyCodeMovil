import Foundation

/// What the person chose for one tool in Conectores: use it without asking, ask each time, or never.
public enum ToolPolicyChoice: String, Codable, Sendable, CaseIterable, Identifiable {
    case always
    case ask
    case never

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .always: return "Siempre"
        case .ask: return "Preguntar"
        case .never: return "No"
        }
    }
}

/// The connectors the assistant can use and the person's choices for each of their tools.
///
/// It is the one place those choices live, read by the agent loop on every turn:
/// - a connector that is off, or off in this conversation, does not reach the model;
/// - a tool set to "No" does not reach the model, and a call to it is refused;
/// - a tool set to "Siempre" skips the card, except where the tool itself asks every time
///   (a password from the Keychain, sending a receipt…). Face ID still applies where it did.
/// Everything is kept in `UserDefaults`, so it can be read from any thread.
public enum ToolPolicy {
    // MARK: Which connector a tool belongs to

    public static let googleID = "google"
    public static let computerID = "isymcp"
    public static let iphoneID = "iphone"
    public static let mcpPrefix = "mcp:"

    private static let googlePrefixes = ["gmail.", "googlecalendar.", "googletasks.", "googledrive.", "googledocs.", "googlecontacts.", "googlesheets.", "googleclassroom.", "google"]
    private static let iphonePrefixes = ["notifications.", "shortcuts.", "iphone_", "browser_", "secret_vault_", "learn_action_"]

    /// The connector of a tool, or nil for the assistant's own tools (files, Python…), which have no switch.
    public static func connectorID(for toolName: String) -> String? {
        if toolName.hasPrefix("isymcp_") { return computerID }
        if let slug = MCPToolNaming.connectorSlug(fromToolName: toolName) { return mcpPrefix + slug }
        if googlePrefixes.contains(where: { toolName.hasPrefix($0) }) { return googleID }
        if iphonePrefixes.contains(where: { toolName.hasPrefix($0) }) { return iphoneID }
        return nil
    }

    // MARK: Connector on/off

    private static let enabledKey = "connectors.enabled"
    private static let conversationKey = "connectors.byConversation"
    private static let toolKey = "connectors.toolPolicy"

    public static func isConnectorEnabled(_ id: String, defaults: UserDefaults = .standard) -> Bool {
        let all = defaults.dictionary(forKey: enabledKey) as? [String: Bool] ?? [:]
        return all[id] ?? true
    }

    public static func setConnectorEnabled(_ enabled: Bool, _ id: String, defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: enabledKey) as? [String: Bool] ?? [:]
        all[id] = enabled
        defaults.set(all, forKey: enabledKey)
    }

    /// Whether a connector is on in one conversation: its own choice there, or the general one.
    public static func isConnectorEnabled(_ id: String, conversationID: String?, defaults: UserDefaults = .standard) -> Bool {
        guard isConnectorEnabled(id, defaults: defaults) else { return false }
        guard let conversationID, !conversationID.isEmpty else { return true }
        let all = defaults.dictionary(forKey: conversationKey) as? [String: [String: Bool]] ?? [:]
        return all[conversationID]?[id] ?? true
    }

    public static func setConnectorEnabled(_ enabled: Bool, _ id: String, conversationID: String, defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: conversationKey) as? [String: [String: Bool]] ?? [:]
        var own = all[conversationID] ?? [:]
        own[id] = enabled
        all[conversationID] = own
        defaults.set(all, forKey: conversationKey)
    }

    // MARK: Per-tool choice

    public static func choice(for toolName: String, defaults: UserDefaults = .standard) -> ToolPolicyChoice {
        let all = defaults.dictionary(forKey: toolKey) as? [String: String] ?? [:]
        return all[toolName].flatMap(ToolPolicyChoice.init(rawValue:)) ?? .ask
    }

    public static func setChoice(_ choice: ToolPolicyChoice, for toolName: String, defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: toolKey) as? [String: String] ?? [:]
        all[toolName] = choice == .ask ? nil : choice.rawValue
        defaults.set(all, forKey: toolKey)
    }

    /// Tools the person set to "Siempre", so they can review and take them back.
    public static func alwaysAllowedToolNames(defaults: UserDefaults = .standard) -> [String] {
        let all = defaults.dictionary(forKey: toolKey) as? [String: String] ?? [:]
        return all.filter { $0.value == ToolPolicyChoice.always.rawValue }.map(\.key).sorted()
    }

    // MARK: What the agent loop asks

    /// A call the model must not make: its connector is off here, or the tool is set to "No".
    public static func isBlocked(_ toolName: String, conversationID: String?, defaults: UserDefaults = .standard) -> Bool {
        if choice(for: toolName, defaults: defaults) == .never { return true }
        guard let connector = connectorID(for: toolName) else { return false }
        return !isConnectorEnabled(connector, conversationID: conversationID, defaults: defaults)
    }

    /// The tools the model may see in this conversation.
    public static func filter(_ tools: [AgentTool], conversationID: String?, defaults: UserDefaults = .standard) -> [AgentTool] {
        tools.filter { !isBlocked($0.name, conversationID: conversationID, defaults: defaults) }
    }

    /// Of these tools, the ones the person lets run without the card.
    public static func alwaysAllowed(in tools: [AgentTool], defaults: UserDefaults = .standard) -> Set<String> {
        Set(tools.filter { !$0.capabilities.requiresApprovalEveryTime && choice(for: $0.name, defaults: defaults) == .always }.map(\.name))
    }

    /// Why a blocked call was refused, in words the model can repeat to the person.
    public static func blockedReason(for toolName: String) -> String {
        if let connector = connectorID(for: toolName), choice(for: toolName) != .never {
            let name = connector == googleID ? "Google" : connector == computerID ? "tu computadora" : connector == iphoneID ? "este iPhone" : "ese conector"
            return "La persona apagó \(name) para esta conversación en Conectores. No uses sus herramientas; dile que puede encenderlo en el menú +."
        }
        return "La persona marcó esta herramienta como No en Conectores. No la uses."
    }
}

/// How tools of remote MCP connectors are named for the model: `mcp_<slug>__<tool>`.
public enum MCPToolNaming {
    public static func toolName(connectorSlug: String, tool: String) -> String {
        let cleanTool = tool.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" ? String($0) : "_" }.joined()
        return String("mcp_\(connectorSlug)__\(cleanTool)".prefix(64))
    }

    public static func connectorSlug(fromToolName name: String) -> String? {
        guard name.hasPrefix("mcp_"), let range = name.range(of: "__") else { return nil }
        let slug = name[name.index(name.startIndex, offsetBy: 4)..<range.lowerBound]
        return slug.isEmpty ? nil : String(slug)
    }

    /// A short, safe id from the server's name or host: "linear", "github_mcp".
    public static func slug(from text: String) -> String {
        let lowered = text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        var out = ""
        for ch in lowered {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch) } else if !out.hasSuffix("_") { out.append("_") }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return String((trimmed.isEmpty ? "mcp" : trimmed).prefix(20))
    }
}

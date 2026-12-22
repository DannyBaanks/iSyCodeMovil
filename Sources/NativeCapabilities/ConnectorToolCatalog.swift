import Foundation

/// Tools that come from outside the app: the ones the person's computer offers through ISyMCP
/// and the ones of the MCP servers added by address in Conectores. Both lists are read from what
/// was last fetched, so building the turn never waits on the network.
public enum ConnectorToolCatalog {
    /// Arguments always travel as text (the agent loop's contract); the expected type goes in the description.
    private static func property(_ type: String, _ description: String?) -> AgentTool.PropertySchema {
        let hint = type == "string" ? "" : " (\(type))"
        return .init(type: "string", description: ((description ?? "") + hint).trimmingCharacters(in: .whitespaces))
    }

    /// The computer's tools, when it is paired and offers them.
    public static func computerTools() -> [AgentTool] {
        guard ISyMCPStore.currentClient != nil else { return [] }
        let computer = ISyMCPStore.cachedDisplayName
        return ISyMCPStore.cachedTools().map { tool in
            var properties: [String: AgentTool.PropertySchema] = [:]
            for param in tool.params {
                properties[param.name] = property(param.type, param.description)
            }
            return AgentTool(
                name: tool.toolName,
                description: "En \(computer) (por ISyMCP): \(tool.title). \(tool.description)",
                properties: properties,
                required: tool.params.filter(\.required).map(\.name),
                capabilities: .init(
                    requiresNetwork: true,
                    isDestructive: tool.changesSomething,
                    approvalReason: tool.changesSomething
                        ? "Va a \(tool.title.lowercased()) en \(computer). Te pedirá Face ID."
                        : nil
                )
            )
        }
    }

    /// The tools of every MCP server added in Conectores.
    public static func mcpTools() -> [AgentTool] {
        MCPConnectorStore.load().flatMap { connector in
            connector.tools.map { tool in
                var properties: [String: AgentTool.PropertySchema] = [:]
                for param in tool.params {
                    properties[param.name] = property(param.type, param.description)
                }
                let label = tool.title ?? tool.name
                return AgentTool(
                    name: connector.modelToolName(tool),
                    description: "Conector \(connector.name): \(label). \(tool.description)",
                    properties: properties,
                    required: tool.params.filter(\.required).map(\.name),
                    capabilities: .init(
                        requiresNetwork: true,
                        isDestructive: !tool.readOnly,
                        approvalReason: tool.readOnly ? nil : "Va a usar \(label) en \(connector.name). Lo que mande sale de este iPhone hacia ese servicio."
                    )
                )
            }
        }
    }

    /// Whether a name belongs to these catalogs.
    public static func owns(_ name: String) -> Bool {
        ISyMCPToolRunner.tool(named: name) != nil || MCPToolNaming.connectorSlug(fromToolName: name) != nil
    }

    /// Runs one of these tools. Anything that changes something needs the card's approval first.
    public static func execute(_ invocation: ToolInvocation, approval: PermissionResponse.Decision?) async -> ToolExecutionResult {
        let started = Date()
        let approved = approval == .allowOnce || approval == .allowAlways
        func result(_ output: String) -> ToolExecutionResult {
            ToolExecutionResult(toolCallId: invocation.id, output: output, duration: Date().timeIntervalSince(started))
        }
        func failure(_ message: String) -> ToolExecutionResult {
            ToolExecutionResult(toolCallId: invocation.id, output: "", error: message, duration: Date().timeIntervalSince(started))
        }
        if let tool = ISyMCPToolRunner.tool(named: invocation.name) {
            if tool.changesSomething && !approved {
                return failure("Esta acción en tu computadora necesita tu permiso en pantalla.")
            }
            do {
                return result(try await ISyMCPToolRunner.call(tool, arguments: invocation.arguments))
            } catch {
                return failure(error.localizedDescription)
            }
        }
        if let resolved = MCPConnectorStore.resolve(toolName: invocation.name) {
            if !resolved.1.readOnly && !approved {
                return failure("Esta acción en \(resolved.0.name) necesita tu permiso en pantalla.")
            }
            do {
                return result(try await MCPConnectorStore.call(toolName: invocation.name, arguments: invocation.arguments))
            } catch {
                return failure(error.localizedDescription)
            }
        }
        return failure("Ese conector o herramienta ya no está disponible. Revisa Conectores.")
    }
}

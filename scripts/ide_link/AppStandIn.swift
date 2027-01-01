// Types of the app that live in files with views. Only their cases matter here.
public enum AgentMode: String, Sendable { case build, plan, explore, review, custom }
public enum WorkSurface: String, Sendable { case chat, files, review, terminal }
public enum ToolCallState: String, Sendable { case running, success, failed, permission }
public enum TimelineEventKind: String, Sendable {
    case userPrompt, assistantText, toolCall, toolResult, diff, codeBlock, permission, question, thinking, todo, system
}
public enum ConnectionHealth: String, Sendable { case connected, connecting, disconnected }
public enum GUSDualModelStatus: String, Sendable { case idle }
public struct SequenceApprovalScope: Sendable {}
public struct PermissionResponse: Sendable {
    public enum Decision: String, Sendable { case allowOnce, allowAlways, deny, decline, cancel, allowSequence }
}
public struct ModelMessage: Sendable {
    public struct ContentPart: Sendable {
        public enum Kind: Sendable { case text, imageBase64, documentText }
        public let kind: Kind, text: String?, filename: String?
    }
}
enum ModelDisplayName { static func friendly(_ raw: String) -> String { raw } }
public struct OpenCodePairing: Sendable {}

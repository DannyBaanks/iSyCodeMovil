import Foundation
import SwiftUI

public enum BackendMode: String, Sendable {
    case unconfigured
    case native
    case remote
}

public enum BackendPairing: Sendable {
    case openCode(OpenCodePairing)
    case codex(CodexPairing)
    case grok(GrokPairing)
    case remote(RemotePairing)
    case ide(IDEPairing)
}

public struct WorkbenchFileNode: Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let size: Int64
    public let modifiedAt: Date
    public let status: String?
    
    public init(id: String = UUID().uuidString, name: String, path: String, isDirectory: Bool, size: Int64 = 0, modifiedAt: Date = Date(), status: String? = nil) {
        self.id = id
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
        self.status = status
    }
}

public struct WorkbenchFileContent: Sendable {
    public let path: String
    public let content: String
    public let mimeType: String?
    public let encoding: String?
}

public struct SessionDiffFile: Sendable, Identifiable {
    public let id: String
    public let path: String
    public let additions: Int
    public let deletions: Int
    public let before: String?
    public let after: String?
    
    public init(id: String = UUID().uuidString, path: String, additions: Int, deletions: Int, before: String? = nil, after: String? = nil) {
        self.id = id
        self.path = path
        self.additions = additions
        self.deletions = deletions
        self.before = before
        self.after = after
    }
}






public enum WorkbenchEvent: Sendable {
    case connected
    case disconnected(String?)
    case partUpdated(partID: String, kind: String, text: String?, tool: String?, callID: String?, status: String?, input: [String: String], output: String?, error: String?)
    case partDelta(partID: String, delta: String)
    case permissionAsked(requestID: String, sessionID: String, tool: String, command: String, explanation: String)
    case sessionIdle(sessionID: String)
    case sessionError(String)
    case sessionsChanged
    case filesChanged
    case agentModeChanged(AgentMode)
    case modelChanged(ModelInfo?)
    case auxiliaryModelStatus(GUSDualModelStatus)
    case sequenceScopeChanged(SequenceApprovalScope?)
    /// A conversation started, queued for the on-device model, or finished a turn.
    /// Sent for every conversation, not only the one on screen, so the store knows which
    /// ones are busy while the person moves between them.
    case sessionRunState(sessionID: String, state: ConversationRunState)
    /// The whole conversation as the computer has it now. It replaces what was on screen.
    case timeline(sessionID: String, events: [TimelineEvent])
    case approvalAsked(IDEApproval, sessionID: String)
    /// A question that was answered elsewhere, or whose turn ended. Nil: whichever was on screen.
    case permissionGone(requestID: String?)
    /// A conversation that is not on screen waits for an answer.
    case sessionNeedsYou(sessionID: String, title: String)
    /// A conversation that only existed here got its identifier on the computer.
    case sessionBecame(old: String, new: String)
    case turnEnded(sessionID: String)
    case linkHealth(ConnectionHealth, String?)
}

public enum ConversationRunState: String, Sendable, Equatable {
    case running
    /// Waiting for the on-device model, which another conversation is using.
    case queued
    case idle
}

public protocol WorkbenchBackend: Sendable {
    var mode: BackendMode { get }
    var usesLiveModel: Bool { get }
    var connectionStatus: String { get async }
    var currentSessionID: String? { get async }
    var eventStream: AsyncStream<WorkbenchEvent> { get }
    
    func connectRemote(pairing: BackendPairing) async throws
    func disconnect() async
    func useNativeRuntime() async throws
    
    func listProjects() async throws -> [Project]
    func listSessions(projectID: String) async throws -> [Session]
    func createSession(projectID: String, title: String) async throws -> Session
    func renameSession(sessionID: String, title: String) async throws
    func deleteSession(sessionID: String) async throws
    func selectSession(_ sessionID: String) async throws
    
    func sendPrompt(_ text: String, agent: String?, model: ModelInfo?) async throws
    func sendPrompt(_ text: String, multimodalParts: [ModelMessage.ContentPart], agent: String?, model: ModelInfo?) async throws
    func abort() async throws
    
    func replyPermission(requestID: String, decision: PermissionResponse.Decision) async throws
    
    func loadHistory(sessionID: String) async throws -> [TimelineEvent]
    func startEventStream() async throws
    func stopEventStream() async
    
    func listFiles(path: String) async throws -> [WorkbenchFileNode]
    func fileContent(path: String) async throws -> WorkbenchFileContent
    func sessionDiff(sessionID: String) async throws -> [SessionDiffFile]
    func runShell(command: String, agent: String?) async throws -> ShellResult
    
    func availableProviders() async throws -> ProviderListResult
    func config() async throws -> ConfigInfo
    func availableCommands() async throws -> [CommandInfo]
    
    func sendWorkbenchEvent(_ event: WorkbenchEvent)
}

public extension WorkbenchBackend {
    func sendPrompt(
        _ text: String,
        multimodalParts: [ModelMessage.ContentPart],
        agent: String?,
        model: ModelInfo?
    ) async throws {
        let combined = remotePromptText(text, parts: multimodalParts)
        try await sendPrompt(combined, agent: agent, model: model)
    }
}

public extension WorkbenchBackend {
    var usesLiveModel: Bool { false }
}

func remotePromptText(_ text: String, parts: [ModelMessage.ContentPart]) -> String {
    let docBlocks = parts.compactMap { part -> String? in
        guard part.kind == .documentText || part.kind == .text, let t = part.text, !t.isEmpty else { return nil }
        return part.filename.map { "[Archivo adjunto: \($0)]\n\(t)" } ?? t
    }
    return docBlocks.isEmpty ? text : ([text] + docBlocks).filter { !$0.isEmpty }.joined(separator: "\n\n")
}

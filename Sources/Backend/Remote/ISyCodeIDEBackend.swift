import Foundation
import SwiftUI

/// ISyCode IDE on the computer, as the engine of this app. The conversations, their permissions and
/// their Git live there; the phone follows them and acts on them, so both always show the same thing.
///
/// Two long requests stay open: one tells when any conversation changes, the other follows the one on
/// screen. They reconnect by themselves, and come back at once when the app returns from the background.
@MainActor
public final class ISyCodeIDEBackend: WorkbenchBackend {
    public static let route = "isycode-ide"
    public nonisolated let mode: BackendMode = .remote
    public nonisolated let eventStream: AsyncStream<WorkbenchEvent>
    private nonisolated let continuation: AsyncStream<WorkbenchEvent>.Continuation

    public let pairing: IDEPairing
    public let client: IDEClient
    public private(set) var home: IDEHome?
    public private(set) var currentSessionID: String?

    private var conversation = IDEConversation()
    private var turns = IDETurns.first
    private var homeTask: Task<Void, Never>?
    private var chatTask: Task<Void, Never>?
    private var reachable = true
    private var asked: String?
    /// Written here and not yet seen in the conversation of the PC.
    private var outbox: [Outgoing] = []
    /// Model chosen on the phone for the next message of each conversation.
    private var chosen: [String: (provider: String, model: String)] = [:]
    /// Conversations that start with their first message: identifier on this phone → folder.
    private var drafts: [String: String] = [:]
    private var firstSeen: [String: Date] = [:]
    /// What the phone asked about a folder's mode and the PC has not repeated yet.
    private var modeAsked: [String: String] = [:]

    private struct Outgoing { let id: String; var chat: String; let text: String; var files: [String] = []; var delivered = false }

    public init(pairing: IDEPairing) {
        self.pairing = pairing
        client = IDEClient(server: pairing.server, token: pairing.token)
        (eventStream, continuation) = AsyncStream<WorkbenchEvent>.makeStream(bufferingPolicy: .bufferingNewest(256))
    }

    public var connectionStatus: String { "Conectado a \(pairing.computer)" }
    public var sharesEverything: Bool { pairing.sharesEverything }
    public var gusEnabled = false
    public var isBusy: Bool { conversation.isBusy }
    public var hasOlder: Bool { conversation.older }
    public var doing: String { conversation.doing }

    public nonisolated func sendWorkbenchEvent(_ event: WorkbenchEvent) { continuation.yield(event) }

    // MARK: life

    public func connectRemote(pairing _: BackendPairing) async throws {
        home = try await client.home()
    }

    public func useNativeRuntime() async throws { throw RemoteBackendError.unsupportedFeature("native") }

    public func startEventStream() async throws {
        guard homeTask == nil else { return }
        homeTask = Task { [weak self] in await self?.followHome() }
    }

    public func stopEventStream() async {
        homeTask?.cancel()
        chatTask?.cancel()
        homeTask = nil
        chatTask = nil
    }

    public func disconnect() async { await stopEventStream() }

    /// The app is back: ask again now instead of waiting for a request that died while it slept.
    public func wake() {
        guard homeTask != nil else { return }
        homeTask?.cancel()
        homeTask = Task { [weak self] in await self?.followHome() }
        if let currentSessionID { follow(currentSessionID) }
    }

    private func report(_ error: Error) -> Bool {
        let error = error as? IDEError ?? .unreachable
        if error.needsPairing {
            reachable = false
            sendWorkbenchEvent(.linkHealth(.disconnected, error.localizedDescription))
            return false
        }
        if reachable {
            reachable = false
            sendWorkbenchEvent(.linkHealth(.disconnected, error.localizedDescription))
        }
        return true
    }

    private func answered() {
        guard !reachable else { return }
        reachable = true
        sendWorkbenchEvent(.linkHealth(.connected, nil))
    }

    private func followHome() async {
        var failures = 0
        while !Task.isCancelled {
            do {
                let news = try await client.home(since: home?.rev ?? "", wait: IDEClient.waitSeconds)
                guard !Task.isCancelled else { return }
                failures = 0
                answered()
                if news != home {
                    let before = home
                    home = news
                    sendWorkbenchEvent(.sessionsChanged)
                    announce(before, news)
                }
            } catch is CancellationError {
                return
            } catch {
                failures += 1
                // One lost request is normal when the phone changes networks.
                if failures > 1, !report(error) { return }
                if (error as? IDEError)?.needsPairing == true, !report(error) { return }
                try? await Task.sleep(nanoseconds: UInt64(min(failures, 6)) * 1_500_000_000)
            }
        }
    }

    /// Which conversations work or wait, and a notice when one that is not on screen needs the person.
    private func announce(_ before: IDEHome?, _ now: IDEHome) {
        let old = Dictionary((before?.chats ?? []).map { ($0.id, $0.status) }, uniquingKeysWith: { $1 })
        for chat in now.chats where old[chat.id] != chat.status {
            sendWorkbenchEvent(.sessionRunState(sessionID: chat.id, state: chat.status == "idle" ? .idle : .running))
            if chat.status == "waiting", chat.id != currentSessionID {
                sendWorkbenchEvent(.sessionNeedsYou(sessionID: chat.id, title: chat.title))
            }
        }
        if let folder = folderOfCurrent { sendMode(of: folder) }
    }

    // MARK: the conversation on screen

    private func follow(_ chat: String) {
        chatTask?.cancel()
        guard drafts[chat] == nil else { return }
        chatTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let self, self.currentSessionID == chat else { return }
                do {
                    let picture = try await self.client.picture(chat, since: self.conversation.rev, wait: IDEClient.waitSeconds, turns: self.turns)
                    guard !Task.isCancelled, self.currentSessionID == chat else { return }
                    failures = 0
                    self.answered()
                    if picture.same != true { self.take(picture, chat) }
                } catch is CancellationError {
                    return
                } catch {
                    if case .said(404, let text) = error as? IDEError {
                        self.sendWorkbenchEvent(.sessionError(text))
                        return
                    }
                    failures += 1
                    if failures > 1 || (error as? IDEError)?.needsPairing == true, !self.report(error) { return }
                    try? await Task.sleep(nanoseconds: UInt64(min(failures, 6)) * 1_500_000_000)
                }
            }
        }
    }

    private func take(_ picture: IDEPicture, _ chat: String) {
        let wasBusy = conversation.isBusy
        guard conversation.apply(picture) else { return }   // the next request brings it whole
        outbox.removeAll { $0.chat == chat && $0.delivered }
        publish(chat)
        if wasBusy, !conversation.isBusy { sendWorkbenchEvent(.turnEnded(sessionID: chat)) }
    }

    private func publish(_ chat: String) {
        sendWorkbenchEvent(.timeline(sessionID: chat, events: events(chat)))
        sendWorkbenchEvent(.sessionRunState(sessionID: chat, state: conversation.isBusy ? .running : .idle))
        if chosen[chat] == nil, !conversation.model.isEmpty {
            sendWorkbenchEvent(.modelChanged(Self.model(conversation.provider, conversation.model)))
        }
        if let folder = folderOfCurrent, !conversation.mode.isEmpty, modeAsked[folder] == nil || modeAsked[folder] == conversation.mode {
            modeAsked[folder] = nil
            sendWorkbenchEvent(.agentModeChanged(Self.agentMode(conversation.mode)))
        }
        let question = conversation.approvals.first
        if let question, question.id != asked {
            sendWorkbenchEvent(.approvalAsked(question, sessionID: chat))
        } else if question == nil, let asked {
            sendWorkbenchEvent(.permissionGone(requestID: asked))
        }
        asked = question?.id
    }

    private func events(_ chat: String) -> [TimelineEvent] {
        let mode = Self.agentMode(conversation.mode)
        var rows = conversation.blocks.map { event($0, mode) }
        for item in outbox where item.chat == chat {
            var row = TimelineEvent(id: item.id, kind: .userPrompt, timestamp: seen(item.id, ""), agentMode: mode)
            row.promptText = item.text
            row.isQueued = conversation.isBusy
            row.attachments = item.files.map { Attachment(id: item.id + $0, type: .file, state: .uploading, name: $0) }
            rows.append(row)
        }
        return rows
    }

    private func seen(_ id: String, _ when: String) -> Date {
        if let date = IDEDate.parse(when) { return date }
        if let date = firstSeen[id] { return date }
        let now = Date()
        firstSeen[id] = now
        return now
    }

    private func event(_ block: IDEBlock, _ mode: AgentMode) -> TimelineEvent {
        func make(_ kind: TimelineEventKind) -> TimelineEvent {
            TimelineEvent(id: block.id, kind: kind, timestamp: seen(block.id, block.when), agentMode: mode)
        }
        switch block.kind {
        case "user", "queued":
            var row = make(.userPrompt)
            row.promptText = block.text
            row.isQueued = block.kind == "queued"
            row.attachments = block.files.map { Attachment(id: block.id + $0, type: .file, state: .sent, name: $0) }
            return row
        case "text":
            var row = make(.assistantText)
            row.assistantText = block.text
            return row
        case "reasoning":
            var row = make(.thinking)
            row.statusLabel = "Thinking"
            row.assistantText = block.text
            return row
        case "tool":
            var row = make(.toolCall)
            row.toolName = block.name
            row.toolTitle = block.title
            row.toolSummary = block.summary == block.title ? "" : block.summary
            row.toolArguments = block.path.isEmpty ? [:] : ["path": block.path]
            // A tool whose result never arrived says nothing instead of claiming that it failed.
            switch block.state {
            case "ok": row.toolState = .success
            case "error": row.toolState = .failed
            case "running": row.toolState = .running
            default: row.toolState = nil
            }
            row.toolOutput = block.output.isEmpty ? nil : block.output
            row.toolDiff = block.diff.isEmpty ? nil : block.diff
            row.toolDuration = block.seconds > 0 ? block.seconds : nil
            return row
        case "failure":
            var row = make(.system)
            row.assistantText = "Error: " + block.text
            return row
        default:
            var row = make(.system)
            row.assistantText = block.text
            return row
        }
    }

    /// The previous turns of this conversation. They come a page at a time.
    public func loadOlder() async throws {
        guard let chat = currentSessionID, conversation.older else { return }
        let more = turns + IDETurns.page
        let picture = try await client.picture(chat, turns: more)
        guard currentSessionID == chat else { return }
        var whole = IDEConversation()
        guard whole.apply(picture) else { return }
        turns = more
        conversation = whole
        publish(chat)
        follow(chat)
    }

    // MARK: folders and conversations

    public func listProjects() async throws -> [Project] {
        let home = try await known()
        return home.folders.map { folder in
            Project(id: folder.id, name: folder.name, path: folder.path, avatarColor: nil,
                    sessionCount: home.chats.filter { $0.folder == folder.id }.count)
        }
    }

    private func known() async throws -> IDEHome {
        if let home { return home }
        let found = try await client.home()
        home = found
        return found
    }

    /// Every conversation that this phone may see, whatever its folder: like the side panel of the IDE.
    public func listSessions(projectID _: String) async throws -> [Session] {
        try await known().chats.map(Self.session)
    }

    public func refresh() async throws {
        home = try await client.home()
        answered()
    }

    private static func session(_ chat: IDEChat) -> Session {
        Session(id: chat.id, projectId: chat.folder, title: chat.title, lastEventSummary: chat.branch.isEmpty ? nil : chat.branch,
                timestamp: IDEDate.parse(chat.updated) ?? Date(timeIntervalSince1970: 0), isRunning: chat.status != "idle")
    }

    public func chat(_ identifier: String) -> IDEChat? { home?.chats.first { $0.id == identifier } }
    public func folder(_ identifier: String) -> IDEFolder? { home?.folders.first { $0.id == identifier } }

    /// Folder of the conversation on screen.
    public var folderOfCurrent: String? {
        guard let currentSessionID else { return nil }
        return drafts[currentSessionID] ?? currentSessionID.split(separator: ".").first.map(String.init)
    }

    /// The IDE creates a conversation with its first message, so until then it only exists here.
    public func createSession(projectID: String, title: String) async throws -> Session {
        guard sharesEverything else {
            throw IDEError.said(403, "Este iPhone solo tiene una conversación. Para abrir otras escribe /movil todo en la PC.")
        }
        let identifier = "nueva." + UUID().uuidString
        drafts[identifier] = projectID
        return Session(id: identifier, projectId: projectID, title: title)
    }

    public func selectSession(_ sessionID: String) async throws {
        chatTask?.cancel()
        currentSessionID = sessionID
        conversation = IDEConversation()
        turns = IDETurns.first
        asked = nil
        if let folder = folderOfCurrent { sendMode(of: folder) }
        if drafts[sessionID] == nil {
            sendWorkbenchEvent(.permissionGone(requestID: nil))
        }
    }

    public func loadHistory(sessionID: String) async throws -> [TimelineEvent] {
        guard drafts[sessionID] == nil else { return events(sessionID) }
        let picture: IDEPicture
        do {
            picture = try await client.picture(sessionID, turns: turns)
        } catch {
            if error as? IDEError == .unreachable, currentSessionID == sessionID { follow(sessionID) }   // it opens when the PC is back
            throw error
        }
        answered()
        guard currentSessionID == sessionID else { return [] }
        take(picture, sessionID)
        follow(sessionID)
        return events(sessionID)
    }

    public func renameSession(sessionID: String, title: String) async throws {
        guard drafts[sessionID] == nil else { return }
        try await client.rename(sessionID, title: title)
    }

    public func deleteSession(sessionID: String) async throws {
        if drafts.removeValue(forKey: sessionID) == nil { try await client.delete(sessionID) }
        if currentSessionID == sessionID {
            chatTask?.cancel()
            currentSessionID = nil
        }
    }

    // MARK: writing

    /// Sends a message. While the agent works it waits its turn and the agent reads it at its next step,
    /// as when it is written on the PC.
    public func send(_ text: String, files: [IDEFile] = [], to chat: String) async throws {
        let item = Outgoing(id: "envio." + UUID().uuidString, chat: chat, text: text, files: files.map(\.name))
        outbox.append(item)
        if currentSessionID == chat { sendWorkbenchEvent(.timeline(sessionID: chat, events: events(chat))) }
        let pick = chosen[chat]
        do {
            if let folder = drafts[chat] {
                let made = try await client.start(folder: folder, text: text, provider: pick?.provider ?? "", model: pick?.model ?? "", files: files, gus: gusEnabled)
                drafts[chat] = nil
                chosen[chat] = nil
                if let index = outbox.firstIndex(where: { $0.id == item.id }) { (outbox[index].chat, outbox[index].delivered) = (made, true) }
                let onScreen = currentSessionID == chat
                if onScreen { currentSessionID = made }
                sendWorkbenchEvent(.sessionBecame(old: chat, new: made))
                if onScreen { follow(made) }
            } else {
                try await client.send(chat, text: text, provider: pick?.provider ?? "", model: pick?.model ?? "", files: files, gus: gusEnabled)
                chosen[chat] = nil
                if let index = outbox.firstIndex(where: { $0.id == item.id }) { outbox[index].delivered = true }
            }
        } catch {
            outbox.removeAll { $0.id == item.id }
            if currentSessionID == chat { sendWorkbenchEvent(.timeline(sessionID: chat, events: events(chat))) }
            throw error
        }
    }

    public func sendPrompt(_ text: String, agent _: String?, model _: ModelInfo?) async throws {
        guard let currentSessionID else { throw RemoteBackendError.missingSession }
        try await send(text, to: currentSessionID)
    }

    public func abort() async throws {
        guard let currentSessionID, drafts[currentSessionID] == nil else { return }
        try await client.stop(currentSessionID)
    }

    public func replyPermission(requestID: String, decision: PermissionResponse.Decision) async throws {
        // The phone only ever answers once: "always" is decided on the PC.
        let approve = decision == .allowOnce
        do {
            try await client.answer(requestID, approve: approve)
        } catch IDEError.said(410, _) {
            // Answered on the PC in the meantime: there is nothing left to answer.
        }
    }

    // MARK: model and mode

    public static func model(_ provider: String, _ model: String) -> ModelInfo {
        ModelInfo(id: "\(provider)|\(model)", name: ModelDisplayName.friendly(model), provider: provider, providerIcon: "desktopcomputer",
                  apiModelId: model, route: route)
    }

    public func models() async throws -> (all: [ModelInfo], current: ModelInfo?) {
        let answer = try await client.models()
        let all = answer.connections.flatMap { connection in connection.models.map { Self.model(connection.name, $0) } }
        return (all, answer.model.isEmpty ? nil : Self.model(answer.provider, answer.model))
    }

    public func choose(_ model: ModelInfo) {
        guard let chat = currentSessionID, let name = model.apiModelId else { return }
        chosen[chat] = (model.provider, name)
    }

    public static func agentMode(_ mode: String) -> AgentMode { mode == "plan" ? .plan : .build }

    private func sendMode(of folder: String) {
        guard modeAsked[folder] == nil, let mode = self.folder(folder)?.mode else { return }
        sendWorkbenchEvent(.agentModeChanged(Self.agentMode(mode)))
    }

    /// The person moved the switch here. Returns false when the folder already is in that mode.
    public func setMode(_ mode: AgentMode) async throws {
        guard let folder = folderOfCurrent ?? home?.folders.first(where: \.current)?.id, sharesEverything else {
            throw IDEError.said(403, "Este iPhone no puede cambiar el modo. Cámbialo en la PC.")
        }
        let wanted = mode == .plan ? "plan" : "coder"
        guard wanted != (modeAsked[folder] ?? (conversation.mode.isEmpty ? self.folder(folder)?.mode : conversation.mode)) else { return }
        modeAsked[folder] = wanted
        do {
            try await client.setMode(folder, wanted)
            home = try? await client.home()
            modeAsked[folder] = nil
        } catch {
            modeAsked[folder] = nil
            sendMode(of: folder)
            throw error
        }
    }

    // MARK: files

    private func currentFolder() throws -> String {
        guard let folder = folderOfCurrent ?? home?.folders.first(where: \.current)?.id else { throw RemoteBackendError.missingSession }
        return folder
    }

    public func listFiles(path: String) async throws -> [WorkbenchFileNode] {
        try await client.files(currentFolder(), path: path).entries.map {
            WorkbenchFileNode(id: $0.path, name: $0.name, path: $0.path, isDirectory: $0.folder, size: $0.size)
        }
    }

    public func fileContent(path: String) async throws -> WorkbenchFileContent {
        let file = try await client.file(currentFolder(), path: path)
        return WorkbenchFileContent(path: file.path, content: file.more ? file.text + "\n\n… El archivo sigue en la PC." : file.text,
                                    mimeType: nil, encoding: nil)
    }

    // MARK: what the IDE does in its own way

    public func sessionDiff(sessionID _: String) async throws -> [SessionDiffFile] { [] }
    public func runShell(command _: String, agent _: String?) async throws -> ShellResult {
        throw RemoteBackendError.unsupportedFeature("La terminal del IDE se usa en la PC.")
    }
    public func availableProviders() async throws -> ProviderListResult { ProviderListResult(all: [], connected: [], defaultProvider: nil) }
    public func config() async throws -> ConfigInfo { ConfigInfo(agents: nil, provider: nil) }
    public func availableCommands() async throws -> [CommandInfo] { [] }
}

private enum IDETurns {
    static let first = 30
    static let page = 40
}

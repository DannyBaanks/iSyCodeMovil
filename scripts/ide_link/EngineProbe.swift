import Foundation

/// The engine that the app puts behind the chat, followed the way that the screen follows it: by its events.
@MainActor final class Screen {
    var rows: [TimelineEvent] = []
    var session = "", running = false, mode: AgentMode?, model: ModelInfo?, question: IDEApproval?
    var health: [ConnectionHealth] = [], waiting: [String] = [], ended = 0, became: [String] = [], lists = 0
    /// Every picture that was drawn, to see that nothing blinks.
    var pictures: [[String]] = []

    func take(_ event: WorkbenchEvent) {
        switch event {
        case .timeline(let id, let events) where id == session:
            rows = events
            pictures.append(events.map { $0.promptText ?? $0.assistantText ?? $0.toolName ?? "" })
        case .sessionRunState(let id, let state) where id == session: running = state == .running
        case .agentModeChanged(let value): mode = value
        case .modelChanged(let value): model = value
        case .approvalAsked(let value, _): question = value
        case .permissionGone(let id): if id == nil || id == question?.id { question = nil }
        case .sessionBecame(let old, let new):
            became.append(new)
            if session == old { session = new }
        case .linkHealth(let value, _): health.append(value)
        case .sessionNeedsYou(let id, _): waiting.append(id)
        case .turnEnded: ended += 1
        case .sessionsChanged: lists += 1
        default: break
        }
    }

    func until(_ what: String, _ seconds: Double = 8, _ check: () -> Bool) async {
        for _ in 0..<Int(seconds * 20) {
            if check() { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        print("No pasó: \(what). Filas: \(rows.map { "\($0.kind) \($0.promptText ?? $0.assistantText ?? $0.toolName ?? "")" }) trabajando=\(running)")
        exit(1)
    }
}

@MainActor func probeEngine(_ server: URL, _ tell: (String) -> String) async throws {
    let pairing = try await IDEClient.pair(server: server, code: tell("code"), deviceName: "iPhone")
    let engine = ISyCodeIDEBackend(pairing: pairing), screen = Screen()
    let events = Task { @MainActor in for await event in engine.eventStream { screen.take(event) } }
    defer { events.cancel() }
    try await engine.connectRemote(pairing: .ide(pairing))
    let folders = try await engine.listProjects()
    precondition(folders.map(\.name) == ["uno", "dos"])
    try await engine.startEventStream()

    // A conversation that only exists here until its first message.
    let draft = try await engine.createSession(projectID: folders[1].id, title: "Nueva")
    screen.session = draft.id
    try await engine.selectSession(draft.id)
    engine.choose(ISyCodeIDEBackend.model("codex", "modelo-x"))
    try await engine.send("Primero", files: [IDEFile(name: "foto.jpg", data: Data(repeating: 7, count: 700_000))], to: draft.id)
    precondition(screen.pictures.first == ["Primero"] || screen.pictures.isEmpty)
    await screen.until("la conversación ya es de la PC") { screen.became.count == 1 && screen.rows.count == 2 && screen.running }
    precondition(screen.rows.map(\.kind) == [.userPrompt, .assistantText])
    precondition(engine.currentSessionID == screen.session && !screen.session.hasPrefix("nueva."))
    precondition(screen.pictures.allSatisfy { $0.first == "Primero" && $0.filter { $0 == "Primero" }.count == 1 }, "\(screen.pictures)")
    precondition(tell("model") == "codex modelo-x")

    // Written while it works: it stays in sight, waiting, and appears once.
    screen.pictures = []
    try await engine.send("Y también esto", to: screen.session)
    await screen.until("el mensaje en espera") { screen.rows.last?.promptText == "Y también esto" && screen.rows.last?.isQueued == true && screen.rows.last?.id.hasPrefix("queued") == true }
    precondition(screen.pictures.allSatisfy { $0.filter { $0 == "Y también esto" }.count == 1 }, "\(screen.pictures)")

    // A question, answered on the PC: it leaves this screen by itself.
    _ = tell("ask")
    await screen.until("la pregunta") { screen.question?.id == "q2" }
    _ = tell("answered")
    await screen.until("la pregunta se fue") { screen.question == nil }

    // The mode belongs to the folder.
    precondition(screen.mode == .build)
    try await engine.setMode(.plan)
    precondition(tell("mode") == "plan")
    await screen.until("el modo") { screen.mode == .plan }

    // The turn ends; then the connection is lost and comes back, and what happened meanwhile is here.
    _ = tell("end")
    await screen.until("fin del turno") { !screen.running && screen.ended == 1 }
    _ = tell("down")
    await screen.until("sin conexión", 15) { screen.health == [.disconnected] }
    do {
        try await engine.send("Sin red", to: screen.session)
        preconditionFailure("Dijo que se envió")
    } catch IDEError.unreachable {
    } catch IDEError.said(503, _) {}
    await screen.until("lo que no se envió no finge estar") { !screen.rows.contains { $0.promptText == "Sin red" } }
    _ = tell("up")
    await screen.until("vuelve sola", 25) { screen.health.last == .connected && screen.rows.contains { $0.assistantText == "Mientras no estabas" } }

    // Another conversation needs an answer while this one is on screen.
    _ = tell("other")
    await screen.until("el aviso de la otra", 10) { screen.waiting.count == 1 && screen.waiting[0] != screen.session }

    _ = tell("revoke")
    await screen.until("quitado desde la PC", 10) { screen.health.last == .disconnected }
    await engine.stopEventStream()
}

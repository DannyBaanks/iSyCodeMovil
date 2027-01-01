import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(VisionKit) && canImport(UIKit)
import VisionKit
#endif
#if canImport(AVFoundation)
import AVFoundation
#endif

/// One computer in "Tus computadoras", whatever kind of link it came from.
enum ComputerEntry: Identifiable, Equatable {
    /// ISyMCP on the computer: its tools for the assistant on this iPhone.
    case isymcp
    /// An agent that runs on the computer (OpenCode, Codex, Grok) and answers in the chat.
    case agent(StoredComputerLink)
    /// A folder of the computer, where the iPhone's assistant works in a sandbox.
    case sandbox(SandboxLinkState)

    var id: String {
        switch self {
        case .isymcp: return ISyMCPStore.computerID
        case .agent(let link): return link.id
        case .sandbox(let state): return "sandbox:\(state.sandboxID)"
        }
    }

    var symbol: String {
        switch self {
        case .isymcp: return "desktopcomputer"
        case .agent: return "laptopcomputer"
        case .sandbox: return "folder"
        }
    }
}

/// "Tus computadoras": every computer this iPhone knows, which one answers, and one way to add another.
/// It replaces the four separate forms (link, sandbox, ISyMCP, PIN) that used to live under "Avanzado".
public struct ComputersView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @EnvironmentObject private var assistant: AssistantStore
    @ObservedObject private var isymcp = ISyMCPStore.shared
    @State private var links: [StoredComputerLink] = []
    @State private var showAdd = false
    @State private var showIDE = false
    @State private var linkToConfirm: String?
    @State private var busyID: String?

    public init() {}

    private var entries: [ComputerEntry] {
        var list: [ComputerEntry] = []
        if isymcp.isPaired { list.append(.isymcp) }
        let active = store.activeComputerLink
        var seen = Set<String>()
        if let active {
            list.append(.agent(active))
            seen.insert(active.id)
        }
        for link in links where !seen.contains(link.id) {
            list.append(.agent(link))
        }
        if let sandbox = store.sandboxLink { list.append(.sandbox(sandbox)) }
        return list
    }

    public var body: some View {
        List {
            Section {
                Text("El asistente puede usar los archivos y la terminal de tu computadora. Lo que cambia algo te pide permiso, y lo sensible, Face ID.")
                    .font(.subheadline)
                    .foregroundColor(OCColor.textSecondary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }

            if isymcp.isPaired, !isymcp.openRequests.isEmpty {
                Section {
                    ForEach(isymcp.openRequests.prefix(3)) { request in
                        PendingComputerRequestRow(request: request)
                    }
                } header: {
                    Text("Esperan tu permiso")
                }
            }

            if entries.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Todavía no hay computadoras")
                            .font(.headline)
                            .foregroundColor(OCColor.textPrimary)
                        Text("Conecta la tuya con el código que da /movil en ISyCode IDE.")
                            .font(.subheadline)
                            .foregroundColor(OCColor.textSecondary)
                    }
                    .padding(.vertical, 6)
                }
            } else {
                Section {
                    ForEach(entries) { entry in
                        NavigationLink {
                            ComputerDetailView(entry: entry, onChanged: { Task { await reload() } })
                        } label: {
                            ComputerRow(entry: entry, busy: busyID == entry.id) { action in
                                Task { await run(action, on: entry) }
                            }
                        }
                        .accessibilityIdentifier("computer-row-\(entry.id)")
                    }
                } footer: {
                    Text("Una computadora responde en el chat a la vez.")
                }
            }

            Section {
                Button {
                    showIDE = true
                } label: {
                    Label("Conectar mi PC", systemImage: "desktopcomputer")
                        .font(.body.weight(.semibold))
                }
                .accessibilityIdentifier("computers-ide")
            } footer: {
                Text("Con ISyCode IDE abierto, escribe /movil en la PC y pon aquí el código.")
            }

            Section {
                Button {
                    showAdd = true
                } label: {
                    Label("Agregar de otra forma", systemImage: "plus")
                }
                .accessibilityIdentifier("computers-add")
            } footer: {
                Text("Para ISyMCP, OpenCode, Codex o Grok en una terminal.")
            }

            if assistant.developerMode {
                Section("Opciones técnicas") {
                    NavigationLink("Conexiones avanzadas (IP, sandbox, VPN, PIN)") {
                        ConnectionsView()
                    }
                    // The previous link, for an IDE that doesn't have /movil yet.
                    NavigationLink("Chat del IDE con PIN") {
                        IDEChatView()
                    }
                    .accessibilityIdentifier("computers-ide-chat")
                }
            }
        }
        .navigationTitle("Tus computadoras")
        .navigationBarTitleDisplayMode(.large)
        .task { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $showIDE, onDismiss: { Task { await reload() } }) {
            NavigationStack {
                ConnectIDEView { showIDE = false }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { showIDE = false } } }
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $showAdd, onDismiss: {
            // The confirmation sheet lives at the app's root: open it once this one is gone.
            if let pending = linkToConfirm {
                linkToConfirm = nil
                store.offeredPairingLink = pending
            }
            Task { await reload() }
        }) {
            AddComputerSheet { otherLink in
                linkToConfirm = otherLink
                showAdd = false
            }
            .environmentObject(store)
        }
    }

    private func reload() async {
        links = await store.storedComputerLinks()
        if isymcp.isPaired { await isymcp.refresh() }
    }

    private func run(_ action: ComputerRow.Action, on entry: ComputerEntry) async {
        busyID = entry.id
        defer { busyID = nil }
        switch (action, entry) {
        case (.reconnect, .isymcp):
            await isymcp.refresh()
        case (.use, .agent(let link)):
            await store.connectStoredComputer(link.kind)
        case (.reconnect, .agent):
            await store.reconnect()
        default:
            break
        }
        await reload()
    }
}

/// One row of the list: name, how it is doing, and the one action that helps now.
struct ComputerRow: View {
    enum Action { case use, reconnect }

    @EnvironmentObject private var store: WorkbenchStore
    @ObservedObject private var isymcp = ISyMCPStore.shared
    let entry: ComputerEntry
    let busy: Bool
    let perform: (Action) -> Void

    var body: some View {
        HStack(spacing: OCSpacing.md) {
            Image(systemName: entry.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(isActive ? OCColor.onAccent : OCColor.iconPrimary)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 9).fill(isActive ? OCColor.textPrimary : OCColor.bgLayer1))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.body.weight(.medium))
                    .foregroundColor(OCColor.textPrimary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Circle().fill(state.tint).frame(width: 7, height: 7)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1.5 }
                    Text(state.text)
                        .font(.footnote)
                        .foregroundColor(OCColor.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if busy {
                ProgressView()
            } else if let action = state.action {
                Button(action.label) { perform(action.value) }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else if isActive {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundColor(OCColor.textPrimary)
                    .accessibilityLabel("Activa")
            }
        }
        .padding(.vertical, 2)
    }

    private var isActive: Bool {
        switch entry {
        case .isymcp: return isymcp.unreachableSince == nil && isymcp.lastRefresh != nil
        case .agent(let link): return store.activeComputerLink?.id == link.id && store.connectionHealth == .connected
        case .sandbox: return true
        }
    }

    var name: String { ComputerDisplay.name(for: entry, isymcp: isymcp) }

    private struct RowState {
        let text: String
        let tint: Color
        let action: (label: String, value: Action)?
    }

    private var state: RowState {
        switch entry {
        case .isymcp:
            if isymcp.needsPairing {
                return RowState(text: "Ya no reconoce este iPhone. Vuelve a emparejarla.", tint: OCColor.danger, action: nil)
            }
            if let since = isymcp.unreachableSince {
                return RowState(text: "Sin conexión \(RelativeAgo.text(since: since)). Revisa que esté encendida y en Tailscale.",
                                tint: OCColor.textFaint, action: ("Reconectar", .reconnect))
            }
            if isymcp.lastRefresh == nil {
                return RowState(text: "Comprobando…", tint: OCColor.warning, action: nil)
            }
            let tools = isymcp.remoteTools.count
            return RowState(text: tools > 0 ? "Conectada · \(ToolCount.text(tools))" : "Conectada", tint: OCColor.success, action: nil)
        case .agent(let link):
            let active = store.activeComputerLink?.id == link.id
            if active {
                switch store.connectionHealth {
                case .connected:
                    return RowState(text: "Responde en el chat · \(link.kind.displayName)", tint: OCColor.success, action: nil)
                case .connecting:
                    return RowState(text: "Conectando…", tint: OCColor.warning, action: nil)
                default:
                    return RowState(text: link.kind == .isycode ? "Sin conexión. Revisa que el IDE y Tailscale estén abiertos." : "Se desconectó. Revisa que la terminal siga abierta.", tint: OCColor.danger, action: ("Reconectar", .reconnect))
                }
            }
            return RowState(text: "Guardada · \(link.kind.displayName)", tint: OCColor.textFaint, action: ("Usar", .use))
        case .sandbox(let state):
            return RowState(text: "Carpeta \(state.projectName) · \(state.phaseLabel)", tint: state.phase == "active" ? OCColor.success : OCColor.warning, action: nil)
        }
    }
}

/// Names shown for each computer: the one the person chose, the computer's own, or a plain description.
@MainActor
enum ComputerDisplay {
    static func name(for entry: ComputerEntry, isymcp: ISyMCPStore) -> String {
        switch entry {
        case .isymcp:
            return isymcp.displayName
        case .agent(let link):
            return ComputerNames.display(id: link.id, reported: link.name, fallback: "\(link.kind.displayName) en \(link.host)")
        case .sandbox(let state):
            return ComputerNames.display(id: entry.id, reported: nil, fallback: state.repo ?? state.projectName)
        }
    }
}

/// A request the computer held back, with the three answers.
struct PendingComputerRequestRow: View {
    @ObservedObject private var isymcp = ISyMCPStore.shared
    let request: ISyMCPPendingRequest

    var body: some View {
        VStack(alignment: .leading, spacing: OCSpacing.sm) {
            HStack(spacing: 8) {
                Image(systemName: request.capability == "agent_spawn" ? "rectangle.stack.badge.person.crop" : "terminal")
                    .foregroundColor(OCColor.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.headline)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(OCColor.textPrimary)
                    Text(detail)
                        .font(.footnote)
                        .foregroundColor(OCColor.textSecondary)
                        .lineLimit(2)
                }
            }
            HStack(spacing: 8) {
                Button {
                    Task { await isymcp.allow(request, hours: nil) }
                } label: {
                    Label("Una vez", systemImage: "faceid")
                }
                .buttonStyle(.borderedProminent)
                .foregroundColor(OCColor.onAccent)
                Button("1 hora") {
                    Task { await isymcp.allow(request, hours: 1) }
                }
                .buttonStyle(.bordered)
                Button("No") {
                    isymcp.dismiss(request)
                }
                .buttonStyle(.bordered)
            }
            .font(.footnote.weight(.semibold))
            .controlSize(.small)
            .disabled(isymcp.isBusy)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private var detail: String {
        var parts: [String] = ["En \(isymcp.displayName)"]
        if let date = request.date { parts.append(RelativeAgo.text(since: date)) }
        if let command = request.command { parts.append(String(command.prefix(60))) }
        return parts.joined(separator: " · ")
    }
}

/// Detail of one computer: its name, state, what it can do and what it did.
struct ComputerDetailView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @EnvironmentObject private var assistant: AssistantStore
    @ObservedObject private var isymcp = ISyMCPStore.shared
    @Environment(\.dismiss) private var dismiss
    let entry: ComputerEntry
    let onChanged: () -> Void
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmForget = false
    @State private var showSandboxPanel = false
    @State private var policyVersion = 0

    var body: some View {
        List {
            Section {
                HStack(spacing: OCSpacing.md) {
                    Image(systemName: entry.symbol)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundColor(OCColor.onAccent)
                        .frame(width: 52, height: 52)
                        .background(RoundedRectangle(cornerRadius: 13).fill(OCColor.textPrimary))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ComputerDisplay.name(for: entry, isymcp: isymcp))
                            .font(.title3.weight(.bold))
                            .foregroundColor(OCColor.textPrimary)
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundColor(OCColor.textSecondary)
                    }
                }
                .padding(.vertical, 4)
                Button("Cambiar nombre") {
                    newName = ComputerDisplay.name(for: entry, isymcp: isymcp)
                    renaming = true
                }
            }

            switch entry {
            case .isymcp:
                isymcpSections
            case .agent(let link):
                agentSections(link)
            case .sandbox:
                Section {
                    Button("Administrar la carpeta") { showSandboxPanel = true }
                    Button {
                        Task { await store.disconnect(); onChanged(); dismiss() }
                    } label: {
                        Text("Dejar de usarla")
                    }
                } footer: {
                    Text("El asistente sigue en este iPhone; solo los archivos y las pruebas corren en la computadora.")
                }
            }
        }
        .navigationTitle(ComputerDisplay.name(for: entry, isymcp: isymcp))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            if case .isymcp = entry { await isymcp.refresh() }
        }
        .alert("Nombre de la computadora", isPresented: $renaming) {
            TextField("Laptop de Daniel", text: $newName)
            Button("Guardar") {
                ComputerNames.setName(newName, for: entry.id)
                onChanged()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Solo se guarda en este iPhone.")
        }
        .confirmationDialog("¿Olvidar esta computadora?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Olvidar", role: .destructive) {
                Task {
                    switch entry {
                    case .isymcp: isymcp.unpair()
                    case .agent(let link): await store.forgetStoredComputer(link.kind)
                    case .sandbox: await store.disconnect()
                    }
                    onChanged()
                    dismiss()
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Para volver a usarla tendrás que escanear su código otra vez.")
        }
        .sheet(isPresented: $showSandboxPanel) {
            SandboxPanelView().environmentObject(store)
        }
    }

    private var subtitle: String {
        switch entry {
        case .isymcp:
            if isymcp.needsPairing { return "Vuelve a emparejarla con su código QR" }
            if let since = isymcp.unreachableSince { return "Sin conexión \(RelativeAgo.text(since: since))" }
            if let last = isymcp.lastRefresh { return "Conectada por ISyMCP · \(RelativeAgo.text(since: last))" }
            return "ISyMCP"
        case .agent(let link):
            let folder = link.folderName.map { " · \($0)" } ?? ""
            return "\(link.kind.displayName)\(folder)"
        case .sandbox(let state):
            return state.remainingLabel.map { "\(state.phaseLabel) · \($0)" } ?? state.phaseLabel
        }
    }

    // MARK: ISyMCP

    @ViewBuilder private var isymcpSections: some View {
        Section {
            Toggle("Usar en conversaciones", isOn: Binding(
                get: { _ = policyVersion; return ToolPolicy.isConnectorEnabled(ToolPolicy.computerID) },
                set: { ToolPolicy.setConnectorEnabled($0, ToolPolicy.computerID); policyVersion += 1 }
            ))
        } footer: {
            Text("Apagada, el asistente no ve sus herramientas en ninguna conversación.")
        }

        if !isymcp.openRequests.isEmpty {
            Section("Esperan tu permiso") {
                ForEach(isymcp.openRequests) { request in
                    PendingComputerRequestRow(request: request)
                }
            }
        }

        if let taint = isymcp.taintSummary {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Leyó contenido de internet")
                            .font(.subheadline.weight(.semibold))
                        Text("Por seguridad, la terminal pide tu permiso hasta que quites este aviso.")
                            .font(.footnote)
                            .foregroundColor(OCColor.textSecondary)
                        if assistant.developerMode {
                            Text(taint).font(.caption).foregroundColor(OCColor.textFaint)
                        }
                    }
                } icon: {
                    Image(systemName: "exclamationmark.shield").foregroundColor(OCColor.warning)
                }
                Button {
                    Task { await isymcp.clearTaint() }
                } label: {
                    Label("Quitar el aviso", systemImage: "faceid")
                }
                .disabled(isymcp.isBusy)
            }
        }

        if isymcp.remoteTools.isEmpty {
            Section("Herramientas") {
                Text("Actualiza ISyMCP en tu computadora para usar sus herramientas desde aquí.")
                    .font(.footnote)
                    .foregroundColor(OCColor.textSecondary)
            }
        } else {
            ToolPolicySections(
                items: isymcp.remoteTools.map { .init(id: $0.toolName, title: $0.title, changesSomething: $0.changesSomething) },
                changesDetail: "Además te piden Face ID.",
                version: $policyVersion
            )
        }

        if !isymcp.activity.isEmpty {
            Section("Actividad") {
                ForEach(ISyMCPActivity.grouped(isymcp.activity).prefix(8)) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.headline)
                            .font(.subheadline)
                            .foregroundColor(OCColor.textPrimary)
                        if let command = item.command {
                            Text(command)
                                .font(.caption.monospaced())
                                .foregroundColor(OCColor.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        if let date = item.date {
                            Text(RelativeAgo.text(since: date))
                                .font(.caption)
                                .foregroundColor(OCColor.textFaint)
                        }
                    }
                }
            }
        }

        Section {
            Button {
                Task { await isymcp.refresh() }
            } label: {
                Label("Actualizar", systemImage: "arrow.clockwise")
            }
            .disabled(isymcp.isRefreshing)
            Button("Olvidar esta computadora", role: .destructive) { confirmForget = true }
            if let error = isymcp.errorMessage {
                ConnectionProblemText(message: error, detail: assistant.developerMode ? isymcp.serverURLString : nil)
            }
        }
    }

    // MARK: Agent on the computer

    @ViewBuilder private func agentSections(_ link: StoredComputerLink) -> some View {
        let isActive = store.activeComputerLink?.id == link.id
        Section {
            if isActive {
                Button("Desconectar del chat") {
                    Task { await store.disconnect(); onChanged() }
                }
            } else {
                Button {
                    Task { await store.connectStoredComputer(link.kind); onChanged() }
                } label: {
                    Label("Usar en el chat", systemImage: "bubble.left.and.bubble.right")
                }
                .disabled(store.isConnecting)
            }
            if let folder = link.folderName {
                LabeledContent("Carpeta", value: folder)
            }
            if assistant.developerMode {
                LabeledContent("Dirección", value: "\(link.host):\(link.port)")
            }
        } footer: {
            Text(link.kind == .isycode
                ? (isActive && store.ide?.sharesEverything == false ? "Este iPhone tiene una sola conversación. Para llevar todo, escribe /movil todo en la PC y conéctate otra vez." : "Ves las mismas conversaciones que en la PC, con sus permisos y su Git.")
                : "\(link.kind.displayName) corre en la computadora y te pide permiso antes de cambiar archivos o correr comandos.")
        }
        if isActive, store.connectionHealth == .disconnected, !store.connectionStatus.isEmpty {
            Section {
                if link.kind == .isycode {
                    ConnectionProblemText(message: store.connectionStatus, detail: nil)
                } else {
                    ConnectionProblemText(message: "Se perdió la conexión. Revisa que la terminal de la computadora siga abierta.",
                                          detail: store.connectionStatus)
                }
            }
        }
        Section {
            Button("Olvidar esta computadora", role: .destructive) { confirmForget = true }
        }
    }
}

/// One tool and its "Siempre / Preguntar / No" in a menu, saved right away. One line each,
/// because a computer offers more than twenty tools.
struct ToolPolicyRow: View {
    let title: String
    let toolName: String
    /// Tools that only read never show the card, so "Preguntar" would promise something
    /// that doesn't happen: they are either allowed or not.
    let onlyReads: Bool
    @Binding var version: Int

    var body: some View {
        HStack(spacing: OCSpacing.base) {
            Text(title)
                .font(.subheadline)
                .foregroundColor(OCColor.textPrimary)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Picker(title, selection: Binding(
                get: { _ = version; return shown(ToolPolicy.choice(for: toolName)) },
                set: { ToolPolicy.setChoice($0, for: toolName); version += 1 }
            )) {
                ForEach(onlyReads ? [.ask, .never] : ToolPolicyChoice.allCases) { choice in
                    Text(onlyReads && choice == .ask ? "Permitida" : choice.label).tag(choice)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .tint(OCColor.textSecondary)
            .accessibilityIdentifier("tool-policy-\(toolName)")
        }
    }

    private func shown(_ choice: ToolPolicyChoice) -> ToolPolicyChoice {
        onlyReads && choice == .always ? .ask : choice
    }
}

/// The tools of a connector in two groups, the ones that only read and the ones that change something.
/// The reading group can be allowed or taken away all at once; the other is always decided one by one.
struct ToolPolicySections: View {
    struct Item: Identifiable {
        let id: String
        let title: String
        let changesSomething: Bool
    }

    let items: [Item]
    let changesDetail: String
    @Binding var version: Int

    private var reading: [Item] { items.filter { !$0.changesSomething } }
    private var changing: [Item] { items.filter(\.changesSomething) }

    var body: some View {
        if !reading.isEmpty {
            Section {
                rows(reading, onlyReads: true)
            } header: {
                HStack {
                    Text("Solo leen")
                    Spacer()
                    Menu("Todas") {
                        Button("Permitir todas") { setAllReading(.ask) }
                        Button("Quitar todas") { setAllReading(.never) }
                    }
                    .font(.footnote)
                    .textCase(nil)
                    .accessibilityIdentifier("tool-policy-all-reading")
                }
            } footer: {
                Text("No cambian nada, así que no te preguntan. Con No, el asistente no las ve.")
            }
        }
        if !changing.isEmpty {
            Section {
                rows(changing, onlyReads: false)
            } header: {
                Text("Cambian algo")
            } footer: {
                Text(["Siempre: no te pregunta. Preguntar: te muestra una tarjeta antes. No: el asistente no la ve.", changesDetail]
                    .filter { !$0.isEmpty }.joined(separator: " "))
            }
        }
    }

    private func setAllReading(_ choice: ToolPolicyChoice) {
        for item in reading { ToolPolicy.setChoice(choice, for: item.id) }
        version += 1
    }

    private func rows(_ list: [Item], onlyReads: Bool) -> some View {
        ForEach(list) { item in
            ToolPolicyRow(title: item.title, toolName: item.id, onlyReads: onlyReads, version: $version)
        }
    }
}

/// A problem in plain words, with the technical message behind "Ver detalles".
struct ConnectionProblemText: View {
    let message: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundColor(OCColor.textPrimary)
            if let detail, !detail.isEmpty {
                DisclosureGroup("Ver detalles") {
                    Text(detail).font(.caption).textSelection(.enabled)
                }
                .font(.footnote)
            }
        }
    }
}

/// "Agregar computadora": one command on the computer, then scan its code or paste its link.
/// Any of our links works here; the app figures out which kind it is.
struct AddComputerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: WorkbenchStore
    @ObservedObject private var isymcp = ISyMCPStore.shared
    /// For links that need the confirmation screen (an agent or a folder of the computer).
    let confirmOtherLink: (String) -> Void
    @State private var pasted = ""
    @State private var problem: String?
    @State private var pairing = false
    @State private var copiedCommand: String?
    @State private var handled = false
    @State private var cameraAccess = CameraAccess.current

    static let bridgeCommand = "npx --yes github:DannyBaanks/iSyCodeMovil#main link"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OCSpacing.lg) {
                    step(1, "En tu computadora") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Abre una terminal en la carpeta del proyecto y corre uno de estos:")
                                .font(.subheadline)
                                .foregroundColor(OCColor.textSecondary)
                            commandRow("isymcp phone pair", note: "Si usas ISyMCP")
                            commandRow(Self.bridgeCommand, note: "Para OpenCode, Codex o Grok")
                        }
                    }

                    step(2, "Escanea el código") {
                        scanner
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("O pega el enlace")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(OCColor.textSecondary)
                        HStack(spacing: 8) {
                            TextField("iyscodemovil://…", text: $pasted)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.footnote.monospaced())
                                .submitLabel(.go)
                                .onSubmit { handle(pasted) }
                            Button("Pegar") {
                                #if canImport(UIKit)
                                if let text = UIPasteboard.general.string { pasted = text; handle(text) }
                                #endif
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(OCColor.bgLayer1))
                        Text("El enlace lleva una clave temporal. No lo compartas.")
                            .font(.caption)
                            .foregroundColor(OCColor.textFaint)
                    }

                    if pairing || isymcp.isBusy {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(isymcp.isBusy ? "Emparejando… confirma con Face ID." : "Conectando…")
                                .font(.subheadline)
                        }
                    }
                    if let problem {
                        ConnectionProblemText(message: problem, detail: nil)
                    }
                }
                .padding(OCSpacing.contentMargin)
            }
            .background(OCColor.bgDeep.ignoresSafeArea())
            .navigationTitle("Agregar computadora")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private var scanner: some View {
        #if canImport(VisionKit) && canImport(UIKit)
        if cameraAccess == .denied {
            VStack(spacing: 10) {
                Text("iSyCode no tiene permiso para usar la cámara. Actívalo en Ajustes, o pega el enlace.")
                    .font(.subheadline)
                    .foregroundColor(OCColor.textSecondary)
                    .multilineTextAlignment(.center)
                Button("Abrir Ajustes") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.bordered)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 80)
            .background(RoundedRectangle(cornerRadius: 18).fill(OCColor.bgLayer1))
        } else if cameraAccess == .notAsked {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 260)
                .background(RoundedRectangle(cornerRadius: 18).fill(OCColor.bgLayer1))
                .task { cameraAccess = await CameraAccess.request() }
        } else if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
            QRCodeScannerView { value in handle(value) }
                .frame(height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(alignment: .bottom) {
                    Text("Apunta al código de tu terminal")
                        .font(.footnote)
                        .foregroundColor(.white)
                        .padding(.bottom, 12)
                }
                .accessibilityLabel("Cámara para escanear el código de la computadora")
        } else {
            scannerUnavailable
        }
        #else
        scannerUnavailable
        #endif
    }

    private var scannerUnavailable: some View {
        Text("La cámara no está disponible. Pega el enlace que muestra la terminal.")
            .font(.subheadline)
            .foregroundColor(OCColor.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 80)
            .background(RoundedRectangle(cornerRadius: 18).fill(OCColor.bgLayer1))
    }

    private func step<Content: View>(_ number: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(number) · \(title.uppercased())")
                .font(.caption.weight(.semibold))
                .foregroundColor(OCColor.textFaint)
            content()
        }
    }

    private func commandRow(_ command: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(command)
                    .font(.footnote.monospaced())
                    .foregroundColor(OCColor.textPrimary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                Button(copiedCommand == command ? "Copiado" : "Copiar") {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = command
                    #endif
                    copiedCommand = command
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        if copiedCommand == command { copiedCommand = nil }
                    }
                }
                .accessibilityLabel(copiedCommand == command ? "Copiado" : "Copiar \(command)")
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(OCColor.bgLayer1))
            Text(note)
                .font(.caption)
                .foregroundColor(OCColor.textFaint)
        }
    }

    private func handle(_ raw: String) {
        guard !handled else { return }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let kind = ComputerLinkKind.detect(text) else {
            if !text.isEmpty { problem = "Ese código no es de iSyCode. Usa el que aparece al correr el comando en tu computadora." }
            return
        }
        handled = true
        problem = nil
        OCHaptics.light()
        switch kind {
        case .isymcp:
            guard let link = ISyMCPPairingLink.parse(text) else { return }
            pairing = true
            Task {
                await isymcp.pair(link: link)
                pairing = false
                if isymcp.isPaired && isymcp.errorMessage == nil {
                    dismiss()
                } else {
                    problem = isymcp.errorMessage ?? "No se pudo emparejar. Pide un código nuevo en la computadora."
                    handled = false
                }
            }
        case .ide(let link):
            pairing = true
            Task {
                do {
                    try await store.pairIDE(server: link.server, code: link.code)
                    dismiss()
                } catch {
                    problem = error.localizedDescription
                    handled = false
                }
                pairing = false
            }
        case .sandbox, .agent:
            confirmOtherLink(text)
        }
    }
}

/// Whether the app may use the camera. The scanner says "not available" until the person has been asked,
/// so the sheet asks first.
enum CameraAccess {
    case notAsked, allowed, denied

    static var current: CameraAccess {
        #if canImport(AVFoundation) && canImport(UIKit)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined: return .notAsked
        case .authorized: return .allowed
        default: return .denied
        }
        #else
        return .allowed
        #endif
    }

    static func request() async -> CameraAccess {
        #if canImport(AVFoundation) && canImport(UIKit)
        return await AVCaptureDevice.requestAccess(for: .video) ? .allowed : .denied
        #else
        return .allowed
        #endif
    }
}

#if canImport(VisionKit) && canImport(UIKit)
/// The camera, looking for one QR code.
struct QRCodeScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            // Apple's hints only come in the phone's language when the app declares it, and
            // showed "Slow down." over our own Spanish instructions.
            isGuidanceEnabled: false,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        if !controller.isScanning {
            try? controller.startScanning()
        }
    }

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let code) = item, let value = code.payloadStringValue {
                    onCode(value)
                    return
                }
            }
        }
    }
}
#endif

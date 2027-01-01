import SwiftUI

/// ChatGPT/Claude-style sidebar drawer: search and new chat at the top, your agents,
/// conversations grouped by day, and everything else behind your account row at the bottom.
public struct ChatSidebarView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @EnvironmentObject private var sessionState: ActiveSessionState
    @EnvironmentObject private var router: AppShellRouter
    @ObservedObject private var contractStore = AgentContractStore.shared
    let showsCloseButton: Bool
    let onClose: () -> Void

    @State private var sessionToRename: Session?
    @State private var renameText = ""
    @State private var sessionToDelete: Session?
    @State private var showDeleteConfirm = false
    @State private var searchText = ""
    @State private var showMoreSheet = false
    /// A destination picked in the "Más" sheet runs after the sheet closes, so the
    /// sheet and the drawer don't try to dismiss at the same time.
    @State private var pendingMoreAction: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(showsCloseButton: Bool = false, onClose: @escaping () -> Void = {}) {
        self.showsCloseButton = showsCloseButton
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, OCSpacing.lg)
                .padding(.top, OCSpacing.md)
                .padding(.bottom, OCSpacing.sm)

            ScrollView {
                VStack(alignment: .leading, spacing: OCSpacing.xs) {
                    if searchText.isEmpty, store.ide == nil {
                        agentsSection
                    }
                    conversationsSection
                }
                .padding(.bottom, OCSpacing.lg)
            }
            .refreshable { await store.refreshConversations() }

            Divider().overlay(OCColor.borderMuted)
            accountRow
                .padding(.horizontal, OCSpacing.sm)
                .padding(.vertical, OCSpacing.xs)
        }
        .frame(maxHeight: .infinity)
        .background(OCColor.bgBase.ignoresSafeArea())
        .sheet(item: $sessionToRename) { session in
            SidebarRenameSessionSheet(initialTitle: session.title) { newTitle in
                Task { await store.renameSession(session, title: newTitle) }
            }
        }
        .sheet(isPresented: $showMoreSheet, onDismiss: {
            let action = pendingMoreAction
            pendingMoreAction = nil
            if let action {
                action()
                onClose()
            }
        }) {
            SidebarMoreSheet { action in
                pendingMoreAction = action
                showMoreSheet = false
            }
            .environmentObject(store)
            .environmentObject(router)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert("Eliminar conversación", isPresented: $showDeleteConfirm, presenting: sessionToDelete) { session in
            Button("Eliminar", role: .destructive) {
                Task { await store.deleteSession(session) }
            }
            Button("Cancelar", role: .cancel) { sessionToDelete = nil }
        } message: { _ in
            Text("¿Eliminar esta conversación? Esta acción no se puede deshacer.")
        }
    }

    // MARK: Header: search, new chat, close

    private var header: some View {
        HStack(spacing: OCSpacing.xs) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundColor(OCColor.textFaint)
                    .accessibilityHidden(true)
                TextField("Buscar", text: $searchText)
                    .font(.subheadline)
                    .foregroundColor(OCColor.textPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .accessibilityIdentifier("sidebar-search")
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(OCColor.textFaint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Borrar búsqueda")
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 38)
            .background(OCColor.bgLayer1)
            .clipShape(OCRoundedRect(OCRadius.r10))

            if store.canStartConversations {
            Button {
                OCHaptics.selection()
                router.openNewConversation()
                onClose()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.body.weight(.medium))
                    .foregroundColor(OCColor.iconPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Nueva conversación")
            .accessibilityIdentifier("sidebar-new-conversation")
            }

            if showsCloseButton {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(OCColor.textSecondary)
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cerrar barra lateral")
            }
        }
    }

    // MARK: Agents, like pinned GPTs

    private var agentsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(contractStore.agents.prefix(3))) { agent in
                Button {
                    OCHaptics.selection()
                    // An agent that still needs its permissions approved opens in Mis agentes,
                    // where that review lives; the rest start a chat right away.
                    if agent.localApprovalGrantedAt == nil && !agent.requiredScopes.isEmpty {
                        router.openMyAgents()
                    } else {
                        contractStore.activeAgentForSession = agent
                        router.openNewConversation()
                    }
                    onClose()
                } label: {
                    sidebarRow(title: agent.name) {
                        Image(systemName: agent.icon)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Color(hex: agent.accentHex))
                            .frame(width: 26, height: 26)
                            .background(OCRoundedRect(OCRadius.r8).fill(Color(hex: agent.accentHex).opacity(0.14)))
                    }
                }
                .buttonStyle(.plain)
            }

            Button {
                OCHaptics.selection()
                router.openMyAgents()
                onClose()
            } label: {
                sidebarRow(title: "Mis agentes", isMuted: true, isActive: router.activeDestination == .myAgents) {
                    Image(systemName: "square.grid.2x2")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(OCColor.iconMuted)
                        .frame(width: 26, height: 26)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sidebar-dest-myAgents")
        }
        .padding(.horizontal, OCSpacing.sm)
    }

    private func sidebarRow<Icon: View>(title: String, isMuted: Bool = false, isActive: Bool = false, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: OCSpacing.md) {
            icon().accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(isActive ? .semibold : .regular))
                .foregroundColor(isMuted ? OCColor.textSecondary : OCColor.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, OCSpacing.sm)
        .frame(minHeight: 44)
        .background(isActive ? OCColor.bgLayer1 : Color.clear)
        .clipShape(OCRoundedRect(OCRadius.r10))
        .contentShape(Rectangle())
    }

    // MARK: Conversations, open and grouped by day

    private var filteredSessions: [Session] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = store.sessions.sorted { $0.timestamp > $1.timestamp }
        guard !query.isEmpty else { return sorted }
        return sorted.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private var groupedSessions: [(title: String, sessions: [Session])] {
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        let startOfWeek = calendar.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfToday
        var today: [Session] = [], yesterday: [Session] = [], week: [Session] = [], older: [Session] = []
        for session in filteredSessions {
            if session.timestamp >= startOfToday { today.append(session) }
            else if session.timestamp >= startOfYesterday { yesterday.append(session) }
            else if session.timestamp >= startOfWeek { week.append(session) }
            else { older.append(session) }
        }
        return [("Hoy", today), ("Ayer", yesterday), ("Últimos 7 días", week), ("Anteriores", older)]
            .filter { !$0.1.isEmpty }
            .map { (title: $0.0, sessions: $0.1) }
    }

    private var conversationsSection: some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            if store.sessions.isEmpty {
                Text("Aún no hay conversaciones. Toca el lápiz de arriba para empezar una.")
                    .font(OCTypography.rowSecondary)
                    .foregroundColor(OCColor.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, OCSpacing.lg)
                    .padding(.vertical, OCSpacing.md)
            } else if filteredSessions.isEmpty {
                Text("Ninguna conversación tiene «\(searchText)» en el título.")
                    .font(OCTypography.rowSecondary)
                    .foregroundColor(OCColor.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, OCSpacing.lg)
                    .padding(.vertical, OCSpacing.md)
            } else {
                ForEach(groupedSessions, id: \.title) { group in
                    Text(group.title)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(OCColor.textFaint)
                        .padding(.horizontal, OCSpacing.lg)
                        .padding(.top, OCSpacing.md)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.sessions) { session in
                        conversationRow(session)
                    }
                }
            }
        }
        .accessibilityIdentifier("sidebar-history")
    }

    private func conversationRow(_ session: Session) -> some View {
        let isActive = router.activeDestination == .chat && !router.showsNewConversation && sessionState.currentSession?.id == session.id
        return Button {
            OCHaptics.selection()
            router.openConversations()
            onClose()
            Task {
                await store.selectSession(session)
            }
        } label: {
            HStack(spacing: OCSpacing.sm) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title)
                        .font(.subheadline.weight(isActive ? .medium : .regular))
                        .foregroundColor(OCColor.textPrimary)
                        .lineLimit(1)
                    if let place = place(of: session) {
                        Text(place).font(.caption2).foregroundColor(OCColor.textFaint).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                // Several conversations can work at once: show which ones are busy.
                if store.waitingSessionIDs.contains(session.id) {
                    Image(systemName: "hand.raised.fill")
                        .font(.caption)
                        .foregroundColor(OCColor.warning)
                        .accessibilityLabel("Espera tu permiso")
                } else if store.runningSessionIDs.contains(session.id) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(OCColor.textSecondary)
                        .accessibilityLabel("Trabajando")
                }
            }
            .padding(.horizontal, OCSpacing.md)
            .frame(minHeight: 40)
            .background(isActive ? OCColor.bgLayer1 : Color.clear)
            .clipShape(OCRoundedRect(OCRadius.r10))
            .animation(reduceMotion ? nil : OCMotion.softOut(0.18), value: isActive)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, OCSpacing.sm)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .contextMenu {
            if store.supportsSessionManagement {
                Button("Renombrar") {
                    renameText = session.title
                    sessionToRename = session
                }
                Button("Eliminar", role: .destructive) {
                    sessionToDelete = session
                    showDeleteConfirm = true
                }
            }
        }
    }

    /// With several folders open in the IDE, which one a conversation belongs to, and its branch.
    private func place(of session: Session) -> String? {
        guard store.ide != nil else { return nil }
        let folder = store.projects.count > 1 ? store.projects.first { $0.id == session.projectId }?.name : nil
        let words = [folder, session.lastEventSummary].compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }

    // MARK: Account row: everything that isn't a conversation lives behind it

    private var accountRow: some View {
        Button {
            OCHaptics.selection()
            showMoreSheet = true
        } label: {
            HStack(spacing: OCSpacing.md) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.title2)
                    .foregroundColor(OCColor.iconPrimary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Tu cuenta")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(OCColor.textPrimary)
                    Text("Ajustes, conectores, computadoras y más")
                        .font(.caption)
                        .foregroundColor(OCColor.textFaint)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(OCColor.iconMuted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, OCSpacing.sm)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tu cuenta: ajustes, conectores, computadoras y más")
        .accessibilityIdentifier("sidebar-account")
    }
}

/// Everything that used to be a row in the sidebar, grouped so the sidebar itself
/// only holds conversations. Nothing was removed: each row opens the same screen as before.
private struct SidebarMoreSheet: View {
    @EnvironmentObject private var store: WorkbenchStore
    @EnvironmentObject private var router: AppShellRouter
    let choose: (@escaping () -> Void) -> Void

    var body: some View {
        let runtime = store.runtimeSnapshot
        return NavigationStack {
            List {
                Section {
                    row("Ajustes", symbol: "gearshape", id: "settings") { router in router.openSettings() }
                    row("Modelos y claves", symbol: "sparkles", id: "models") { router in
                        router.openRuntimeSetup(track: runtime.isLocal ? .local : .connected, providerID: runtime.providerID)
                    }
                }
                Section("Tus apps") {
                    row("Google", symbol: "person.crop.circle.badge.checkmark", id: "google") { router in router.openGoogle() }
                    row("Lo que recuerdo de ti", symbol: "books.vertical", id: "memory") { router in router.openGoogle(subtab: .memory) }
                    row("Conectores", symbol: "puzzlepiece.extension", id: "connectors") { router in router.openConnectors() }
                    row("Tus computadoras", symbol: "desktopcomputer", id: "connections") { router in router.openConnections() }
                    row("Proyectos", symbol: "folder", id: "projects") { router in router.openProjects() }
                }
                Section("Herramientas") {
                    row("Ayuda para usar la app", symbol: "questionmark.circle", id: "help") { router in router.showGUSHelpSheet = true }
                    row("Crear un agente", symbol: "hammer", id: "builder") { router in router.openBuilder() }
                    row("Enseñarle una acción", symbol: "record.circle", id: "learn") { router in router.openLearnAction() }
                    row("Contraseñas guardadas", symbol: "key", id: "vault") { router in router.openSecretVault() }
                    row("Navegador", symbol: "safari", id: "browser") { router in router.openBrowser() }
                    row("Actividad reciente", symbol: "clock", id: "activity") { router in router.showActivitySheet = true }
                }
            }
            .navigationTitle("Tu cuenta")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// The router is captured when the row is tapped: the action runs after this sheet
    /// has closed, when its environment is no longer around.
    private func row(_ title: String, symbol: String, id: String, action: @escaping (AppShellRouter) -> Void) -> some View {
        Button {
            OCHaptics.light()
            let router = self.router
            choose { action(router) }
        } label: {
            Label {
                Text(title).foregroundColor(OCColor.textPrimary)
            } icon: {
                Image(systemName: symbol).foregroundColor(OCColor.iconPrimary)
            }
            .frame(minHeight: 36)
        }
        .accessibilityIdentifier("sidebar-more-\(id)")
    }
}

private struct SidebarRenameSessionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let initialTitle: String
    let onRename: (String) -> Void
    @State private var title = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Nombre de la conversación") {
                    TextField("Título", text: $title)
                }
            }
            .navigationTitle("Renombrar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        onRename(title)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { title = initialTitle }
        }
        .presentationDetents([.medium])
    }
}

/// The empty chat, like Claude and ChatGPT: a greeting, the model in the title, a few
/// suggestions above the text box. Tools, agents and settings live in the sidebar.
public struct ChatLandingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var sessionState: ActiveSessionState
    private var landingAttachments: Binding<[Attachment]> { sessionState.attachments(for: .landing) }
    @EnvironmentObject private var store: WorkbenchStore
    @EnvironmentObject private var router: AppShellRouter
    @ObservedObject private var contractStore = AgentContractStore.shared
    @ObservedObject private var isymcpStore = ISyMCPStore.shared
    @ObservedObject private var loopback = LoopbackDeviceSession.shared
    @State private var showStartError = false
    @State private var showModels = false
    @State private var sending = false
    @State private var hasAnimatedEntrance = false
    @StateObject private var mediaCoordinator = MultimodalComposerCoordinator()
    @FocusState private var isInputFocused: Bool
    let onOpenSidebar: () -> Void

    public init(onOpenSidebar: @escaping () -> Void) {
        self.onOpenSidebar = onOpenSidebar
    }

    public var body: some View {
        let runtime = store.runtimeSnapshot
        return VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: OCSpacing.lg) {
                    if let activeAgent = contractStore.activeAgentForSession {
                        activeAgentBanner(activeAgent)
                            .padding(.horizontal, OCSpacing.contentMargin)
                    }
                    Spacer(minLength: 0)
                    greeting(runtime: runtime)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 420)
                .padding(.top, OCSpacing.md)
                .padding(.bottom, OCSpacing.lg)
                .opacity(hasAnimatedEntrance || reduceMotion ? 1 : 0)
                .offset(y: hasAnimatedEntrance || reduceMotion ? 0 : 8)
                .onAppear {
                    guard !hasAnimatedEntrance else { return }
                    if reduceMotion {
                        hasAnimatedEntrance = true
                    } else {
                        withAnimation(OCMotion.expoOut(0.32)) {
                            hasAnimatedEntrance = true
                        }
                    }
                }
            }
            .refreshable {
                loopback.refreshState()
                await store.refreshConversations()
                if isymcpStore.isPaired {
                    await isymcpStore.refresh()
                }
            }
            .scrollDismissesKeyboard(.interactively)

            // The chips fade out while typing but keep their space: removing them moved the
            // text box under the finger on the first letter and broke typing.
            let showsSuggestions = router.landingDraft.isEmpty && landingAttachments.wrappedValue.isEmpty
            suggestedPromptsSection
                .padding(.bottom, OCSpacing.sm)
                .opacity(showsSuggestions ? 1 : 0)
                .allowsHitTesting(showsSuggestions)
                .accessibilityHidden(!showsSuggestions)
                .animation(reduceMotion ? nil : OCMotion.softOut(0.18), value: showsSuggestions)

            composerBar
        }
        .background(OCColor.bgDeep.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button(action: onOpenSidebar) {
                    Image(systemName: "line.3.horizontal")
                        .font(.body.weight(.semibold))
                        .foregroundColor(OCColor.iconPrimary)
                        .frame(width: 44, height: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Abrir barra lateral")
                .accessibilityIdentifier("chat-open-sidebar")
            }
            // The model, in the middle, is the one place to see and change it.
            ToolbarItem(placement: .principal) {
                ModelTitleButton(
                    title: landingModelTitle(runtime: runtime),
                    status: runtime.readiness.needsNoChoice ? nil : "Toca para elegir uno",
                    statusTint: runtime.readiness.needsNoChoice ? nil : OCColor.warning
                ) {
                    pickModel(runtime)
                }
                .accessibilityIdentifier("chat-assistant-selector")
            }
        }
        .sheet(isPresented: $showModels) {
            ModelPickerSheet(selectedModel: Binding(get: { sessionState.selectedModel }, set: { if let model = $0 { store.setModel(model) } }),
                             models: store.availableModels)
                .environmentObject(store)
        }
        .alert("No se pudo abrir la conversación", isPresented: $showStartError) {
            Button("Volver al borrador") { isInputFocused = true }
        } message: {
            Text("Tu mensaje sigue en el compositor. Revisa la conexión y vuelve a enviarlo.")
        }
    }

    private func pickModel(_ runtime: RuntimeSelectionSnapshot) {
        if store.ide != nil {
            showModels = true
        } else {
            router.openRuntimeSetup(track: runtime.isLocal ? .local : .connected, providerID: runtime.providerID)
        }
    }

    private func landingModelTitle(runtime: RuntimeSelectionSnapshot) -> String {
        guard runtime.readiness.needsNoChoice else { return "Elige un modelo" }
        return ModelDisplayName.short(runtime.modelName) ?? runtime.providerName
    }

    /// The empty chat says hello and nothing else, like Claude and ChatGPT. The sandbox chip
    /// stays because it explains where the work happens when a computer project is linked.
    private func greeting(runtime: RuntimeSelectionSnapshot) -> some View {
        VStack(spacing: OCSpacing.md) {
            Image(systemName: "sparkle")
                .font(.system(size: 28, weight: .semibold))
                .foregroundColor(OCColor.iconPrimary)
                .frame(width: 56, height: 56)
                .background(OCRoundedRect(OCRadius.r14).fill(OCColor.bgLayer1))
                .accessibilityHidden(true)

            Text("¿En qué te ayudo?")
                .font(.title2.weight(.semibold))
                .foregroundColor(OCColor.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            if store.ide != nil, store.connectionHealth == .disconnected {
                VStack(spacing: OCSpacing.md) {
                    Text(store.connectionStatus)
                        .font(.subheadline)
                        .foregroundColor(OCColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: OCSpacing.sm) {
                        Button("Reintentar") { Task { await store.reconnect() } }
                            .buttonStyle(.borderedProminent)
                            .foregroundColor(OCColor.onAccent)
                            .disabled(store.isConnecting)
                        Button("Poner otro código") { router.openConnections() }
                            .buttonStyle(.bordered)
                    }
                }
                .accessibilityIdentifier("landing-pc-away")
            } else if !runtime.readiness.needsNoChoice {
                Button {
                    router.openRuntimeSetup(track: runtime.isLocal ? .local : .connected, providerID: runtime.providerID)
                } label: {
                    Text("Elige un modelo para empezar")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(OCColor.onAccent)
                        .padding(.horizontal, OCSpacing.lg)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(IysThemePreferences.active.accent))
                }
                .buttonStyle(OCInteractiveButtonStyle())
                .accessibilityIdentifier("landing-choose-model")
            }

            if let ide = store.ide, let folder = sessionState.currentProject {
                Menu {
                    ForEach(store.projects) { option in
                        Button {
                            store.startIn(option)
                        } label: {
                            if option.id == folder.id { Label(option.name, systemImage: "checkmark") } else { Text(option.name) }
                        }
                    }
                } label: {
                    Label("\(folder.name) en \(ide.pairing.computer)", systemImage: "folder")
                        .font(.caption.weight(.medium))
                        .foregroundColor(OCColor.textSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(OCColor.bgLayer1))
                }
                .disabled(store.projects.count < 2)
                .accessibilityIdentifier("landing-folder")
            }

            if let link = store.sandboxLink {
                Button {
                    router.showSandboxExplanationSheet = true
                } label: {
                    Label(link.projectName, systemImage: "shippingbox")
                        .font(.caption.weight(.medium))
                        .foregroundColor(OCColor.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(OCColor.bgLayer1))
                }
                .buttonStyle(OCInteractiveButtonStyle())
                .accessibilityHint("Explica qué es el espacio aparte en tu computadora")
            }
        }
        .padding(.horizontal, OCSpacing.contentMargin)
    }


    private func activeAgentBanner(_ agent: AgentContract) -> some View {
        HStack(spacing: OCSpacing.sm) {
            Image(systemName: agent.icon)
                .foregroundColor(Color(hex: agent.accentHex))
            VStack(alignment: .leading, spacing: 1) {
                Text("Agente activo: \(agent.name)")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(OCColor.textPrimary)
                Text("\(agent.enabledL0Tools.count + agent.l1Tools.count) herramientas · \(agent.preferredBackend.shortLabel)")
                    .font(.caption2)
                    .foregroundColor(OCColor.textFaint)
            }
            Spacer()
            Button("Desactivar") {
                contractStore.activeAgentForSession = nil
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(IysThemePreferences.active.accent)
        }
        .padding(10)
        .ocCard(radius: OCRadius.r12, border: Color(hex: agent.accentHex).opacity(0.4))
    }

    private var suggestedPrompts: [(label: String, text: String)] {
        if store.ide != nil {
            return [("Explica este proyecto", "Explora este proyecto y dime qué hace y cómo está organizado."),
                    ("¿Qué cambió?", "Revisa los cambios sin commit de este proyecto y explícamelos."),
                    ("Busca un bug", "Busca un error real en este proyecto, demuéstralo con una prueba y dime cómo lo arreglarías.")]
        }
        return [
            ("Resume mis correos", "Revisa mis últimos correos de Gmail y dime qué es importante"),
            ("¿Qué tengo hoy?", "¿Qué eventos tengo hoy en mi agenda?"),
            store.sandboxLink != nil
                ? ("Explica mi proyecto", "Explora el proyecto del sandbox y dime qué hace")
                : ("Revisa mi iPhone", "Revisa el estado de mi iPhone y qué hay en pantalla")
        ]
    }

    /// Suggestions sit just above the text box as chips, the way Claude and ChatGPT show them.
    private var suggestedPromptsSection: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OCSpacing.sm) {
                ForEach(suggestedPrompts, id: \.label) { item in
                    Button {
                        router.landingDraft = item.text
                        isInputFocused = true
                    } label: {
                        Text(item.label)
                            .font(.subheadline)
                            .foregroundColor(OCColor.textPrimary)
                            .padding(.horizontal, OCSpacing.md)
                            .frame(minHeight: 40)
                            .background(Capsule().fill(OCColor.bgBase))
                            .overlay(Capsule().stroke(OCColor.borderMuted, lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(sending)
                    .accessibilityHint("Escribe la sugerencia en la caja de texto")
                }
            }
            .padding(.horizontal, OCSpacing.contentMargin)
        }
    }


    private var composerBar: some View {
        let trimmed = router.landingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAttachments = !landingAttachments.wrappedValue.isEmpty
        let canSend = (!trimmed.isEmpty || hasAttachments) && landingAttachments.wrappedValue.allSatisfy { $0.state.isReady }
        let runtime = store.runtimeSnapshot
        let capabilityReport = MultimodalProviderCompatibility.evaluate(
            providerID: store.sessionState.selectedModel?.route ?? runtime.providerID,
            modelID: store.sessionState.selectedModel?.apiModelId ?? runtime.modelName,
            backendMode: store.backendMode
        )

        return VStack(spacing: 6) {
            DictationLiveStatusBar()
                .padding(.horizontal, OCSpacing.contentMargin)

            if hasAttachments {
                RichAttachmentsBar(
                    attachments: landingAttachments.wrappedValue,
                    capabilityReport: capabilityReport,
                    onInspect: { mediaCoordinator.inspectingAttachment = $0 },
                    onRemove: { store.removeAttachment($0, from: landingAttachments) }
                )
                .padding(.horizontal, OCSpacing.contentMargin)
            }

            HStack(alignment: .bottom, spacing: OCSpacing.xs) {
                // Same "+" sheet as inside a chat. The model picker only exists in a chat, so
                // here "Modelo" opens the engine setup.
                ComposerOptionsButton(
                    coordinator: mediaCoordinator,
                    agentMode: store.agentModeChoice,
                    flowMode: $store.sessionState.flowMode,
                    availableModes: store.ide == nil ? AgentMode.allCases : store.availableAgents.compactMap(AgentMode.init(rawValue:)),
                    modelName: runtime.modelName ?? runtime.providerName,
                    onModelTap: { pickModel(runtime) }
                )

                TextField("Pregunta lo que quieras…", text: $router.landingDraft, axis: .vertical)
                    .focused($isInputFocused)
                    .lineLimit(1...6)
                    .font(.subheadline)
                    .foregroundColor(OCColor.textPrimary)
                    .padding(.vertical, 10)
                    .submitLabel(.send)
                    .onSubmit { send() }
                    .accessibilityIdentifier("chat-landing-input")

                DictationMicrophoneButton(targetText: $router.landingDraft) {
                    isInputFocused = true
                }

                Button(action: send) {
                    // Same rule as the chat composer: disabled is a gray disc, not a
                    // faded accent that still looks pressable.
                    Image(systemName: "arrow.up")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(canSend && !sending ? OCColor.onAccent : OCColor.iconMuted)
                        .frame(width: 34, height: 34)
                        .background(
                            Circle().fill(
                                canSend && !sending
                                    ? AnyShapeStyle(IysThemePreferences.active.accentGradient)
                                    : AnyShapeStyle(OCColor.bgLayer2)
                            )
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSend || sending)
                .padding(4)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("Enviar")
                .accessibilityIdentifier("chat-landing-send")
            }
            .padding(.leading, 4)
            .background(OCColor.bgBase)
            .clipShape(OCRoundedRect(OCRadius.r24))
            .overlay(OCRoundedRect(OCRadius.r24).stroke(OCColor.borderBase, lineWidth: 1))
            .padding(.horizontal, OCSpacing.contentMargin)
            .padding(.bottom, OCSpacing.sm)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Listo") { isInputFocused = false }
            }
        }
        .multimodalComposerSupport(
            coordinator: mediaCoordinator,
            attachments: landingAttachments,
            workspaceSheet: { AnyView(AttachmentsSheet(attachments: landingAttachments).environmentObject(store)) }
        )
        .alert("Adjuntos", isPresented: Binding(
            get: { mediaCoordinator.statusError != nil },
            set: { if !$0 { mediaCoordinator.statusError = nil } }
        )) {
            Button("Entendido", role: .cancel) { mediaCoordinator.statusError = nil }
        } message: {
            Text(mediaCoordinator.statusError ?? "")
        }
    }

    private func send() {
        let trimmed = router.landingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAttachments = !landingAttachments.wrappedValue.isEmpty
        guard (!trimmed.isEmpty || hasAttachments), landingAttachments.wrappedValue.allSatisfy({ $0.state.isReady }), !sending else { return }
        sendPrompt(trimmed.isEmpty ? "Analiza los archivos adjuntos." : trimmed)
    }

    private func sendPrompt(_ prompt: String) {
        guard !sending else { return }
        sending = true
        isInputFocused = false
        let originalDraft = router.landingDraft
        let selectedAttachments = landingAttachments.wrappedValue
        Task {
            if await store.openOrCreateConversation(preferNew: true, initialPrompt: prompt, landingAttachments: selectedAttachments) {
                router.showsNewConversation = false
                if router.landingDraft == originalDraft { router.landingDraft = "" }
            } else {
                showStartError = true
            }
            sending = false
        }
    }
}

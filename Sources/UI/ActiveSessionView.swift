import SwiftUI

public struct ActiveSessionView: View {
    @EnvironmentObject private var sessionState: ActiveSessionState
    @EnvironmentObject private var store: WorkbenchStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDisconnectConfirm = false
    @State private var showSandboxPanel = false
    let onOpenSidebar: (() -> Void)?
    
    public init(onOpenSidebar: (() -> Void)? = nil) {
        self.onOpenSidebar = onOpenSidebar
    }

    private var isCodexRemote: Bool {
        store.backendMode == .remote && sessionState.selectedModel?.route == "codex"
    }

    private var isGrokRemote: Bool {
        store.backendMode == .remote && sessionState.selectedModel?.route == "grok"
    }

    private var activeComputerLabel: String? {
        guard let link = store.activeComputerLink else { return nil }
        return ComputerNames.display(id: link.id, reported: nil, fallback: link.kind.displayName)
    }

    /// The computer that answers in this chat, shown under the model like "● Laptop de Daniel".
    private var activeComputerName: String? {
        guard let link = store.activeComputerLink, store.connectionHealth == .connected else { return nil }
        return ComputerNames.display(id: link.id, reported: nil, fallback: "\(link.kind.displayName) en \(link.host)")
    }

    private var sessionStatusLabel: String {
        if sessionState.pendingPermission != nil { return "Esperando tu permiso" }
        if sessionState.pendingQuestion != nil { return "Esperando tu respuesta" }
        if store.isConnecting || store.connectionHealth == .connecting { return "Conectando" }
        if store.backendMode == .remote && store.connectionHealth == .disconnected {
            return activeComputerLabel.map { "\($0) sin conexión" } ?? "Sin conexión"
        }
        if sessionState.isProcessing { return "Trabajando" }
        if store.backendMode == .native {
            return store.sandboxUsesLiveModel ? "En este iPhone" : "Guion de demo"
        }
        return "En pausa"
    }

    /// Color only for states that ask for attention; calm states stay neutral so the
    /// header never reads as an error.
    private var sessionStatusTint: Color? {
        if sessionState.pendingPermission != nil || sessionState.pendingQuestion != nil { return OCColor.warning }
        if store.backendMode == .remote && store.connectionHealth == .disconnected { return OCColor.danger }
        if sessionState.isProcessing { return IysThemePreferences.active.accent }
        return nil
    }

    private var availableSurfaces: [WorkSurface] {
        if isGrokRemote { return [.chat] }
        if isCodexRemote { return [.chat, .files] }
        return WorkSurface.allCases
    }
    
    // El switch vive en un @ViewBuilder propio: `Group { switch ... }` choca
    // con el overload `Group.init<R, C>(@TableColumnBuilder)` del iOS 26 SDK,
    // y un modificador colgado de un switch suelto no parsea como vista.
    @ViewBuilder private var surfaceContent: some View {
        switch sessionState.activeSurface {
        case .chat:
            ChatSurfaceView()
        case .files:
            if isCodexRemote {
                CodexWorkspaceFoldersUnavailableView(path: sessionState.currentProject?.path ?? "")
            } else {
                FilesSurfaceView()
            }
        case .review:
            ReviewSurfaceView()
        case .terminal:
            TerminalSurfaceView()
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Banner de conexion perdida: antes solo quedaba un evento en el
            // timeline y no existia forma de reconectar en caliente.
            ZStack {
                if store.backendMode == .remote && store.connectionHealth == .disconnected {
                    ConnectionLostBanner(
                        computerName: activeComputerLabel,
                        isReconnecting: store.isConnecting,
                        onReconnect: { Task { await store.reconnect() } }
                    )
                }
            }
            .animation(
                reduceMotion ? nil : OCMotion.softOut(),
                value: store.backendMode == .remote && store.connectionHealth == .disconnected
            )
            if let link = store.sandboxLink {
                SandboxStatusBar(link: link) { showSandboxPanel = true }
            }
            if store.backendMode == .native && !store.sandboxUsesLiveModel {
                Text("Estás en modo demo: las respuestas son de ejemplo. Toca el nombre del modelo arriba para usar uno real.")
                    .font(.footnote)
                    .foregroundColor(OCColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(OCSpacing.base)
                    .background(OCColor.bgBase)
            }

            if sessionState.activeSurface == .files || sessionState.activeSurface == .review {
                let reviewSurfaces = availableSurfaces.filter { $0 == .files || $0 == .review }
                if reviewSurfaces.count > 1 {
                    WorkSurfaceSwitcher(selectedSurface: $sessionState.activeSurface, surfaces: reviewSurfaces)
                        .padding(.horizontal, OCSpacing.contentMargin)
                        .padding(.top, OCSpacing.sm)
                        .padding(.bottom, OCSpacing.xs)
                }
            }
            
            surfaceContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isCodexRemote {
                CodexCapabilityNotice()
                    .padding(.horizontal, OCSpacing.contentMargin)
                    .padding(.bottom, OCSpacing.sm)
            }
            if isGrokRemote {
                GrokCapabilityNotice()
                    .padding(.horizontal, OCSpacing.contentMargin)
                    .padding(.bottom, OCSpacing.sm)
            }
            if sessionState.activeSurface == .files, !store.diffFiles.isEmpty, availableSurfaces.contains(.review) {
                Button { sessionState.activeSurface = .review } label: {
                    HStack {
                        Label("\(store.diffFiles.count) archivos modificados", systemImage: "doc.text.magnifyingglass")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(OCColor.textSecondary)
                        Spacer()
                        Label("Revisar cambios", systemImage: "arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(OCColor.onAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(IysThemePreferences.active.accent.gradient)
                            .clipShape(OCRoundedRect(OCRadius.r8))
                    }
                    .padding(10)
                    .background(OCColor.bgBase)
                    .clipShape(OCRoundedRect(OCRadius.r12))
                    .overlay(OCRoundedRect(OCRadius.r12).stroke(OCColor.borderMuted, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, OCSpacing.contentMargin)
                .padding(.vertical, OCSpacing.xs)
            }

            if sessionState.activeSurface == .chat {
                ComposerView()
            }
        }
        .background(OCColor.bgDeep.ignoresSafeArea())
        .navigationTitle(sessionState.currentSession?.title ?? "Sesión")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                if let onOpenSidebar {
                    Button(action: onOpenSidebar) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(OCColor.iconPrimary)
                            .frame(width: 44, height: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Abrir barra lateral")
                } else {
                    // RootView intercambia vistas por estado (no hay push), asi que
                    // la salida de la sesion es explicita: currentSession = nil.
                    Button {
                        sessionState.currentSession = nil
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(OCColor.iconPrimary)
                            .frame(width: 44, height: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Volver")
                }
            }

            // The model sits in the middle, like Claude and ChatGPT: it is the one place to
            // see and change it. The status line only appears when it asks for attention.
            ToolbarItem(placement: .principal) {
                ModelTitleButton(
                    title: ModelDisplayName.short(sessionState.selectedModel?.name) ?? "Elige un modelo",
                    status: sessionStatusTint == nil ? activeComputerName : sessionStatusLabel,
                    statusTint: sessionStatusTint ?? (activeComputerName == nil ? nil : OCColor.success)
                ) {
                    sessionState.showModelPicker = true
                }
                .frame(maxWidth: 240)
            }
            
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: OCSpacing.xs) {
                    if onOpenSidebar != nil {
                        Button {
                            Task { _ = await store.openOrCreateConversation(preferNew: true) }
                        } label: {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 16, weight: .medium))
                        }
                        .accessibilityLabel("Nueva conversación")
                    }

                    if sessionState.activeSurface == .files && !isCodexRemote && !isGrokRemote {
                        Button { Task { await store.loadFiles(path: store.filesPath) } } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 17))
                        }
                        .accessibilityLabel("Actualizar archivos")
                    }
                    
                    if sessionState.activeSurface == .review {
                        Button { Task { await store.loadDiff(sessionID: sessionState.currentSession?.id ?? "") } } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 17))
                        }
                        .accessibilityLabel("Actualizar cambios")
                    }
                    
                    // Un solo menú en vez de dos íconos sueltos: cambiar de vista es
                    // poco frecuente y desconectar no debe estar a un toque al lado del título.
                    Menu {
                        // What used to crowd the header (conversation, project, where it runs)
                        // lives here now, one tap away.
                        Section {
                            Text(sessionState.currentSession?.title ?? "Conversación")
                            Text("\(sessionState.currentProject?.name ?? "Sin proyecto") · \(sessionStatusLabel)")
                        }
                        if availableSurfaces.count > 1 {
                            Section("Vista") {
                                ForEach(availableSurfaces) { surface in
                                    Button {
                                        sessionState.activeSurface = surface
                                    } label: {
                                        if sessionState.activeSurface == surface {
                                            Label(surface.title, systemImage: "checkmark")
                                        } else {
                                            Label(surface.title, systemImage: surface.icon)
                                        }
                                    }
                                }
                            }
                        }
                        Button(role: .destructive) {
                            showDisconnectConfirm = true
                        } label: {
                            Label("Desconectar", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } label: {
                        Label("Más opciones", systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly)
                            .font(.body)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
        }
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(OCColor.bgDeep, for: .navigationBar)
        .toolbarColorScheme(nil, for: .navigationBar)
        .sheet(isPresented: $sessionState.showAgentPicker) {
            AgentPickerSheet(selectedMode: $sessionState.agentMode, availableModes: availableModesForPicker)
        }
        .sheet(isPresented: $sessionState.showModelPicker) {
            ModelPickerSheet(selectedModel: Binding(
                get: { sessionState.selectedModel },
                set: { if let model = $0 { store.setModel(model) } }
            ), models: store.availableModels)
        }
        .sheet(isPresented: $showSandboxPanel) {
            SandboxPanelView()
                .environmentObject(store)
        }
        .sheet(item: $sessionState.pendingPermission) { event in
            PermissionView(
                event: event,
                onAllow: {
                    store.respondToPermission(requestId: event.permissionRequestId ?? event.id, decision: .allowOnce)
                },
                onDeny: {
                    store.respondToPermission(requestId: event.permissionRequestId ?? event.id, decision: event.permissionTool?.hasPrefix("Codex") == true ? .decline : .deny)
                },
                onPersistent: {
                    store.respondToPermission(requestId: event.permissionRequestId ?? event.id, decision: .allowAlways)
                },
                onCodexCancel: {
                    store.respondToPermission(requestId: event.permissionRequestId ?? event.id, decision: .cancel)
                },
                onSequence: {
                    store.respondToPermission(requestId: event.permissionRequestId ?? event.id, decision: .allowSequence)
                }
            )
            .presentationDetents([.medium, .large])
            .interactiveDismissDisabled()
        }
        .onReceive(NotificationCenter.default.publisher(for: .composerSend)) { notification in
            if let text = notification.object as? String {
                store.sendPrompt(text)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .composerStop)) { _ in
            store.cancelCurrentRun()
        }
        .onChange(of: sessionState.activeSurface) { newSurface in
            if newSurface == .files && !isCodexRemote && !isGrokRemote {
                Task { await store.loadFiles() }
            } else if newSurface == .review, let sessionID = sessionState.currentSession?.id, !isGrokRemote {
                Task { await store.loadDiff(sessionID: sessionID) }
            }
        }
        .onAppear {
            if isCodexRemote || isGrokRemote {
                sessionState.activeSurface = .chat
            }
        }
        .onChange(of: sessionState.pendingPermission?.id) { _ in
            // Haptico al llegar una peticion de permiso (interaccion bloqueante).
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        .confirmationDialog(
            "¿Desconectar?",
            isPresented: $showDisconnectConfirm,
            titleVisibility: .visible
        ) {
            Button("Desconectar", role: .destructive) {
                Task { await store.disconnect() }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se termina la sesión y se vuelve a la pantalla de conexión.")
        }
    }
    
    private var availableModesForPicker: [AgentMode] {
        if store.backendMode == .remote, !store.availableAgents.isEmpty {
            return store.availableAgents.compactMap { AgentMode(rawValue: $0) }
        }
        return AgentMode.allCases
    }
}

private struct CodexWorkspaceFoldersUnavailableView: View {
    let path: String
    @State private var pathCopied = false

    var body: some View {
        VStack(spacing: OCSpacing.xl) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 42, weight: .light))
                .foregroundColor(OCColor.agentBuild)

            VStack(spacing: OCSpacing.sm) {
                Text("Workspace de Codex")
                    .font(OCTypography.bodyStrong)
                    .foregroundColor(OCColor.textPrimary)
                Text("La sesión está conectada a esta carpeta del PC:")
                    .font(OCTypography.meta)
                    .foregroundColor(OCColor.textSecondary)
                    .multilineTextAlignment(.center)
                Text(path.isEmpty ? "Ruta no disponible" : path)
                    .font(OCTypography.codeSmall)
                    .foregroundColor(OCColor.textFaint)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
            }

            Text("Este puente de Codex todavía no puede listar ni abrir sus carpetas. La vista no mostrará archivos hasta que se implemente esa capacidad en el escritorio.")
                .font(OCTypography.meta)
                .foregroundColor(OCColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(OCSpacing.lg)
                .frame(maxWidth: 340)
                .background(OCColor.bgBase)
                .clipShape(OCRoundedRect(OCRadius.r14))
                .overlay(OCRoundedRect(OCRadius.r14).stroke(OCColor.borderMuted, lineWidth: 1))

            Button {
                UIPasteboard.general.string = path
                pathCopied = true
            } label: {
                Label(pathCopied ? "Ruta copiada" : "Copiar ruta", systemImage: pathCopied ? "checkmark" : "doc.on.doc")
                    .font(OCTypography.control)
                    .foregroundColor(OCColor.agentBuild)
            }
            .disabled(path.isEmpty)
        }
        .padding(OCSpacing.huge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OCColor.bgDeep)
    }
}

struct ChatSurfaceView: View {
    @EnvironmentObject private var sessionState: ActiveSessionState
    @EnvironmentObject private var store: WorkbenchStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollProxy: ScrollViewProxy?
    @State private var showActivityDetail = false
    @State private var isPinnedToBottom = true
    @State private var settleTask: Task<Void, Never>?
    @State private var pinUpdateTask: Task<Void, Never>?
    @State private var pendingPinTarget: Bool?
    @State private var lastStreamScrollAt: Date = .distantPast
    @State private var lastAutoScrollAt: Date = .distantPast
    
    var body: some View {
        let snapshot = TimelineLayoutSnapshot.build(
            events: sessionState.timelineEvents,
            isProcessing: sessionState.isProcessing
        )
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if sessionState.isProcessing {
                    ThinkingShimmerView(
                        label: liveActivityLabel(in: snapshot.turnEvents),
                        activeStepCount: snapshot.toolCallCount,
                        startedAt: snapshot.turnEvents.first?.timestamp
                    ) {
                        showActivityDetail = true
                    }
                }
                ZStack {
                    if let scope = store.activeSequenceScope {
                        SequenceScopeBanner(scope: scope) {
                            OCHaptics.light()
                            store.revokeActiveSequenceApproval()
                        }
                    }
                }
                .animation(reduceMotion ? nil : OCMotion.softOut(), value: store.activeSequenceScope != nil)
                // Solo cuando el agente espera algo de la persona. "Listo para seguir"
                // repetía lo que ya dicen el subtítulo del header y el chip del compositor.
                ZStack {
                    if sessionState.pendingPermission != nil || sessionState.pendingQuestion != nil {
                        ChatActivityBar(
                            isProcessing: sessionState.isProcessing,
                            needsApproval: sessionState.pendingPermission != nil,
                            needsAnswer: sessionState.pendingQuestion != nil,
                            agentMode: sessionState.agentMode,
                            modelName: sessionState.selectedModel?.name
                        )
                        .padding(.horizontal, OCSpacing.contentMargin)
                        .padding(.top, OCSpacing.sm)
                        .padding(.bottom, OCSpacing.xs)
                    }
                }
                .animation(
                    reduceMotion ? nil : OCMotion.softOut(),
                    value: sessionState.pendingPermission != nil || sessionState.pendingQuestion != nil
                )

                // The GeometryReader answers a size question with the space it is offered and never
                // asks its content. Without it, the stacks above probe this area with an infinite
                // height, the ScrollView measures the whole chat (every message and its markdown)
                // to answer, and on a long chat that took over 5 s on the main thread: iOS killed
                // the app on scene updates (0x8BADF00D, 2026-11-18). Using VStack inside the
                // bounded ScrollView keeps concrete row heights (preventing LazyVStack's scrollTo
                // overshoot-into-blank-void bug on tall markdown responses), while GeometryReader
                // + Equatable/cached Markdown blocks avoid re-measuring untouched rows.
                GeometryReader { scrollGeo in
                ZStack(alignment: .bottomTrailing) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if sessionState.timelineEvents.isEmpty {
                                EmptyChatView(sessionTitle: sessionState.currentSession?.title)
                            }
                            ForEach(snapshot.items) { item in
                                switch item {
                                case .single(let event):
                                    TimelineEventContainer(
                                        event: event,
                                        showsSpeaker: snapshot.speakerIDs.contains(event.id),
                                        turnPrompt: snapshot.turnEndPrompts[event.id],
                                        isLiveTail: snapshot.liveTailID == event.id
                                    )
                                        .id(event.id)
                                case .toolCarousel(let steps):
                                    ToolStepsCarouselView(steps: steps, agentColor: sessionState.agentMode.color)
                                        .id(item.id)
                                }
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("chat-bottom-anchor")
                                .background(
                                    GeometryReader { anchorGeo in
                                        Color.clear.preference(
                                            key: ChatBottomAnchorMaxYKey.self,
                                            value: anchorGeo.frame(in: .named("chatScroll")).maxY
                                        )
                                    }
                                )
                        }
                        .padding(.horizontal, OCSpacing.contentMargin)
                        .padding(.top, OCSpacing.sm)
                        .padding(.bottom, OCSpacing.lg)
                    }
                    .coordinateSpace(name: "chatScroll")
                    .onPreferenceChange(ChatBottomAnchorMaxYKey.self) { maxY in
                        guard !sessionState.timelineEvents.isEmpty,
                              scrollGeo.size.height > 0,
                              maxY.isFinite else { return }
                        let isNearBottom = maxY <= scrollGeo.size.height + 80
                        if isNearBottom == isPinnedToBottom {
                            pinUpdateTask?.cancel()
                            pinUpdateTask = nil
                            pendingPinTarget = nil
                        } else {
                            schedulePinUpdate(isNearBottom)
                        }
                    }
                    .refreshable {
                        guard !sessionState.isProcessing, let current = sessionState.currentSession else { return }
                        await store.selectSession(current)
                    }
                    .scrollDismissesKeyboard(.interactively)

                    if !isPinnedToBottom && !sessionState.timelineEvents.isEmpty {
                        Button {
                            OCHaptics.selection()
                            pinUpdateTask?.cancel()
                            pinUpdateTask = nil
                            pendingPinTarget = nil
                            lastAutoScrollAt = Date()
                            isPinnedToBottom = true
                            DispatchQueue.main.async {
                                scrollToBottom(force: true)
                            }
                        } label: {
                            Label("Ir al final", systemImage: "arrow.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(OCColor.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(OCColor.bgBase.opacity(0.95)))
                                .overlay(Capsule().stroke(OCColor.borderBase, lineWidth: 1))
                                .shadow(color: Color.black.opacity(0.25), radius: 8, x: 0, y: 2)
                        }
                        .buttonStyle(OCInteractiveButtonStyle())
                        .padding(.trailing, OCSpacing.contentMargin)
                        .padding(.bottom, OCSpacing.sm)
                        .ocBlurReplaceTransition()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .onAppear {
                    scrollProxy = proxy
                    settleAtBottom()
                }
                .onDisappear {
                    settleTask?.cancel()
                    settleTask = nil
                    pinUpdateTask?.cancel()
                    pinUpdateTask = nil
                    pendingPinTarget = nil
                }
                .onChange(of: sessionState.currentSession?.id) { _ in
                    pinUpdateTask?.cancel()
                    pinUpdateTask = nil
                    pendingPinTarget = nil
                    isPinnedToBottom = true
                    settleAtBottom()
                }
                .onChange(of: sessionState.timelineEvents.count) { count in
                    if sessionState.timelineEvents.last?.kind == .userPrompt {
                        pinUpdateTask?.cancel()
                        pinUpdateTask = nil
                        pendingPinTarget = nil
                        isPinnedToBottom = true
                        scrollToBottom(force: true)
                    } else if isPinnedToBottom && count > 0 {
                        settleAtBottom()
                    }
                }
                .onChange(of: sessionState.timelineEvents.last?.assistantText) { _ in
                    guard isPinnedToBottom else { return }
                    let now = Date()
                    guard now.timeIntervalSince(lastStreamScrollAt) >= 0.15 else { return }
                    lastStreamScrollAt = now
                    lastAutoScrollAt = now
                    pinUpdateTask?.cancel()
                    pinUpdateTask = nil
                    pendingPinTarget = nil
                    scrollProxy?.scrollTo("chat-bottom-anchor", anchor: .bottom)
                }
                .onChange(of: sessionState.isProcessing) { processing in
                    if processing {
                        if isPinnedToBottom {
                            settleAtBottom()
                        }
                    } else if isPinnedToBottom {
                        scrollToBottom(force: true)
                    }
                }
                .sheet(isPresented: $showActivityDetail) {
                    AgentActivityDetailSheet(events: Array(snapshot.turnEvents))
                }
            }
        }
    }

    private func liveActivityLabel(in turn: ArraySlice<TimelineEvent>) -> String {
        if sessionState.pendingPermission != nil { return "Esperando tu permiso…" }
        if sessionState.pendingQuestion != nil { return "Esperando tu respuesta…" }
        if let activeTool = turn.last(where: { $0.kind == .toolCall && $0.toolState == .running }) {
            return "\(ToolCallCollapsedView.displayTitle(for: activeTool.toolName))…"
        }
        if let last = turn.last {
            switch last.kind {
            case .assistantText where !(last.assistantText ?? "").isEmpty: return "Escribiendo respuesta"
            case .thinking: return "Razonando"
            default: break
            }
        }
        return "Turno en curso"
    }

    /// Defer bottom-anchor visibility changes off the synchronous layout pass and coalesce
    /// brief transitions (e.g., keyboard/scroll settling or streaming tokens) so the overlay never oscillates.
    private func schedulePinUpdate(_ pinned: Bool) {
        if !pinned, Date().timeIntervalSince(lastAutoScrollAt) < 0.45 {
            return
        }
        if pinUpdateTask != nil && pendingPinTarget == pinned {
            return
        }
        pendingPinTarget = pinned
        pinUpdateTask?.cancel()
        pinUpdateTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            pendingPinTarget = nil
            pinUpdateTask = nil
            if !pinned, Date().timeIntervalSince(lastAutoScrollAt) < 0.45 {
                return
            }
            if isPinnedToBottom != pinned {
                OCMotion.perform(OCMotion.overshoot(0.28), reduceMotion: reduceMotion) {
                    isPinnedToBottom = pinned
                }
            }
        }
    }
    
    /// Opening or restoring a chat: give Text/Markdown one layout beat to finish settling
    /// before aligning the bottom anchor.
    private func settleAtBottom() {
        settleTask?.cancel()
        guard !sessionState.timelineEvents.isEmpty else { return }
        lastAutoScrollAt = Date()
        pinUpdateTask?.cancel()
        pinUpdateTask = nil
        pendingPinTarget = nil
        settleTask = Task { @MainActor in
            for delay: UInt64 in [50_000_000, 250_000_000] {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, isPinnedToBottom, let proxy = scrollProxy else { return }
                lastAutoScrollAt = Date()
                proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
            }
        }
    }

    private func scrollToBottom(force: Bool = false) {
        guard force || isPinnedToBottom, let proxy = scrollProxy else { return }
        lastAutoScrollAt = Date()
        pinUpdateTask?.cancel()
        pinUpdateTask = nil
        pendingPinTarget = nil
        proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
        if force {
            settleAtBottom()
        }
    }

    private enum TimelineRenderItem: Identifiable {
        case single(TimelineEvent)
        case toolCarousel([TimelineEvent])

        var id: String {
            switch self {
            case .single(let event): return event.id
            case .toolCarousel(let steps): return "steps-\(steps.first?.id ?? "")"
            }
        }
    }

    private struct TimelineLayoutSnapshot {
        let items: [TimelineRenderItem]
        let speakerIDs: Set<String>
        let turnEndPrompts: [String: String]
        let liveTailID: String?
        let turnEvents: ArraySlice<TimelineEvent>
        let toolCallCount: Int

        static func build(events: [TimelineEvent], isProcessing: Bool) -> TimelineLayoutSnapshot {
            var items: [TimelineRenderItem] = []
            var toolRun: [TimelineEvent] = []
            var speakerIDs = Set<String>()
            var turnEndPrompts: [String: String] = [:]
            var turnStart = events.endIndex
            var toolCallCount = 0

            var needsSpeaker = true
            var currentPrompt = ""
            var lastAnswerID: String?
            let liveTailID = isProcessing && events.last?.kind == .assistantText ? events.last?.id : nil

            func flushRun() {
                guard !toolRun.isEmpty else { return }
                if toolRun.count >= 2 {
                    items.append(.toolCarousel(toolRun))
                } else {
                    items.append(.single(toolRun[0]))
                }
                toolRun.removeAll(keepingCapacity: true)
            }

            for (index, event) in events.enumerated() {
                if event.kind == .toolCall {
                    toolCallCount += 1
                    toolRun.append(event)
                } else {
                    flushRun()
                    items.append(.single(event))
                }

                switch event.kind {
                case .userPrompt:
                    turnStart = index
                    toolCallCount = 0
                    needsSpeaker = true
                    if let lastAnswerID { turnEndPrompts[lastAnswerID] = currentPrompt }
                    currentPrompt = (event.attachments ?? []).isEmpty ? event.promptText ?? "" : ""
                    lastAnswerID = nil
                case .assistantText:
                    let nonEmpty = !(event.assistantText ?? "").isEmpty
                    if needsSpeaker && (nonEmpty || event.id == liveTailID) {
                        speakerIDs.insert(event.id)
                        needsSpeaker = false
                    }
                    if nonEmpty {
                        lastAnswerID = event.id
                    }
                default:
                    break
                }
            }
            flushRun()
            if let lastAnswerID, !isProcessing {
                turnEndPrompts[lastAnswerID] = currentPrompt
            }
            return TimelineLayoutSnapshot(
                items: items,
                speakerIDs: speakerIDs,
                turnEndPrompts: turnEndPrompts,
                liveTailID: liveTailID,
                turnEvents: events[turnStart...],
                toolCallCount: toolCallCount
            )
        }
    }
}

private struct ChatBottomAnchorMaxYKey: PreferenceKey {
    static var defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct SequenceScopeBanner: View {
    let scope: SequenceApprovalScope
    let onRevoke: () -> Void

    var body: some View {
        HStack(spacing: OCSpacing.sm) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(OCColor.warning)
            VStack(alignment: .leading, spacing: 1) {
                Text("Secuencia WDA acotada activa")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(OCColor.textPrimary)
                Text(scope.summary())
                    .font(OCTypography.metaMono)
                    .foregroundColor(OCColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Revocar", action: onRevoke)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(OCColor.onAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(OCColor.danger))
        }
        .padding(.horizontal, OCSpacing.contentMargin)
        .padding(.vertical, 7)
        .background(OCColor.warning.opacity(0.10))
        .overlay(Rectangle().frame(height: 0.5).foregroundColor(OCColor.warning.opacity(0.30)), alignment: .bottom)
        .ocBlurReplaceTransition()
    }
}

private struct ChatActivityBar: View {
    let isProcessing: Bool
    let needsApproval: Bool
    let needsAnswer: Bool
    let agentMode: AgentMode
    let modelName: String?

    private var title: String {
        if needsApproval { return "Esperando tu aprobación" }
        if needsAnswer { return "Esperando tu respuesta" }
        if isProcessing { return "Agente trabajando" }
        return "Listo para seguir"
    }

    private var symbol: String {
        if needsApproval { return "exclamationmark.shield.fill" }
        if needsAnswer { return "bubble.left.and.bubble.right" }
        if isProcessing { return "arrow.triangle.2.circlepath" }
        return "checkmark.circle.fill"
    }

    private var modeTitle: String {
        switch agentMode {
        case .build: return "Construir"
        case .plan: return "Planear"
        case .explore: return "Explorar"
        case .review: return "Revisar"
        case .custom: return "Personalizado"
        }
    }

    private var statusColor: Color {
        if needsApproval { return OCColor.warning }
        if needsAnswer { return OCColor.info }
        if isProcessing { return agentMode.color }
        return OCColor.success
    }

    var body: some View {
        HStack(spacing: OCSpacing.base) {
            Group {
                if isProcessing && !needsApproval && !needsAnswer {
                    ProgressView()
                        .controlSize(.small)
                        .tint(statusColor)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(statusColor)
                }
            }
            .frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(OCColor.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(modeTitle)
                    if let modelName, !modelName.isEmpty {
                        Text("·")
                        Text(modelName)
                            .lineLimit(1)
                    }
                }
                .font(OCTypography.meta)
                .foregroundColor(OCColor.textFaint)
                .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, OCSpacing.md)
        .padding(.vertical, OCSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OCColor.bgBase)
        .clipShape(OCRoundedRect(OCRadius.r12))
        .overlay {
            OCRoundedRect(OCRadius.r12)
                .stroke(statusColor.opacity(0.22), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat-activity-status")
        .ocBlurReplaceTransition()
    }
}

struct ConnectionLostBanner: View {
    let computerName: String?
    let isReconnecting: Bool
    let onReconnect: () -> Void
    /// Tries again by itself a few times (after 2, 5 and 15 s) before leaving it to the person.
    @State private var attempts = 0
    @State private var retryTask: Task<Void, Never>?
    private static let delays: [UInt64] = [2, 5, 15]

    var body: some View {
        HStack(spacing: OCSpacing.base) {
            Image(systemName: isReconnecting || attempts < Self.delays.count ? "arrow.triangle.2.circlepath" : "wifi.exclamationmark")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(OCColor.warning)
                .accessibilityHidden(true)

            Text(message)
                .font(OCTypography.control)
                .foregroundColor(OCColor.textPrimary)
                .lineLimit(2)

            Spacer()

            if isReconnecting {
                ProgressView()
                    .scaleEffect(0.7)
            } else {
                Button("Reconectar") {
                    attempts = Self.delays.count
                    onReconnect()
                }
                .font(OCTypography.controlMono)
                .foregroundColor(OCColor.warning)
            }
        }
        .padding(.horizontal, OCSpacing.contentMargin)
        .frame(minHeight: 38)
        .background(OCColor.warning.opacity(0.10))
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundColor(OCColor.warning.opacity(0.30)),
            alignment: .bottom
        )
        .ocBlurReplaceTransition()
        .accessibilityElement(children: .combine)
        .onAppear(perform: scheduleRetry)
        .onChange(of: isReconnecting) { reconnecting in
            if !reconnecting { scheduleRetry() }
        }
        .onDisappear {
            retryTask?.cancel()
            retryTask = nil
        }
    }

    private var message: String {
        let who = computerName ?? "Tu computadora"
        if isReconnecting { return "Reconectando con \(who)…" }
        if attempts < Self.delays.count { return "\(who) se desconectó. Reintentando…" }
        return "\(who) no responde. Revisa que la terminal siga abierta."
    }

    private func scheduleRetry() {
        guard attempts < Self.delays.count, retryTask == nil else { return }
        let delay = Self.delays[attempts]
        retryTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            retryTask = nil
            guard !Task.isCancelled, !isReconnecting else { return }
            attempts += 1
            onReconnect()
        }
    }
}

struct EmptyChatView: View {
    let sessionTitle: String?
    
    var body: some View {
        VStack(spacing: OCSpacing.lg) {
            Text("ISYCODE")
                .font(.system(size: 28, weight: .heavy, design: .rounded))
                .tracking(2.4)
                .foregroundColor(IysThemePreferences.active.accent)
            Text(sessionTitle ?? "Nueva conversación")
                .font(OCTypography.bodyStrong)
                .foregroundColor(OCColor.textPrimary)
                .multilineTextAlignment(.center)
            Text("Escribe abajo. Nada sale hasta que pulses enviar.")
                .font(OCTypography.meta)
                .foregroundColor(OCColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 88)
        .padding(.horizontal, OCSpacing.xxl)
    }
}

// `loadFiles(path:)` reemplaza el arbol completo al navegar una carpeta, asi
// que la barra de migas es la via de regreso a la raiz o a niveles superiores.
struct FilesBreadcrumbView: View {
    let path: String
    let onSelect: (String) -> Void
    
    // El server ecoa el separador del SO host ("/" en unix, "\" en Windows):
    // segmenta por ambos y conserva el prefijo crudo original para que el
    // drill-down use exactamente el path que devolvio el servidor.
    private var segments: [(label: String, subpath: String)] {
        var out: [(String, String)] = []
        var component = ""
        for index in path.indices {
            if path[index] == "/" || path[index] == "\\" {
                if !component.isEmpty {
                    out.append((component, String(path[path.startIndex..<index])))
                }
                component = ""
            } else {
                component.append(path[index])
            }
        }
        if !component.isEmpty {
            out.append((component, path))
        }
        return out
    }
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OCSpacing.xs) {
                Button("‹ root") { onSelect("") }
                    .font(OCTypography.controlMono)
                    .foregroundColor(OCColor.agentBuild)
                
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    Text("›")
                        .font(OCTypography.controlMono)
                        .foregroundColor(OCColor.textFaint)
                    
                    Button(segment.label) {
                        onSelect(segment.subpath)
                    }
                    .font(OCTypography.controlMono)
                    .foregroundColor(index == segments.count - 1 ? OCColor.textPrimary : OCColor.textSecondary)
                }
            }
            .padding(.horizontal, OCSpacing.contentMargin)
        }
        .frame(height: 34)
        .background(OCColor.bgBase)
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundColor(OCColor.borderMuted),
            alignment: .bottom
        )
    }
}

struct FilesSurfaceView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @State private var selectedFile: WorkbenchFileNode?
    @State private var filesLoaded = false
    @State private var filesLoading = false
    @State private var filesLoadError: String?
    @State private var filesLoadPath = ""
    
    var body: some View {
        VStack(spacing: 0) {
            if !store.filesPath.isEmpty {
                FilesBreadcrumbView(path: store.filesPath) { newPath in
                    Task { await loadDirectory(path: newPath) }
                }
            }
            
            if filesLoading {
                ProgressView("Cargando carpeta…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let filesLoadError {
                VStack(spacing: OCSpacing.base) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 30, weight: .light))
                        .foregroundColor(OCColor.warning)
                    Text(filesLoadError)
                        .font(OCTypography.meta)
                        .foregroundColor(OCColor.textSecondary)
                        .multilineTextAlignment(.center)
                    Button("Reintentar") {
                        Task { await loadDirectory(path: filesLoadPath) }
                    }
                    .font(OCTypography.control)
                    .foregroundColor(OCColor.agentBuild)
                }
                .padding(OCSpacing.huge)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.fileTree.isEmpty && filesLoaded {
                EmptyFilesView()
            } else {
                List {
                    ForEach(store.fileTree) { item in
                        FileTreeRowView(
                            item: item,
                            selectedFile: $selectedFile,
                            onTap: { file in
                                if file.isDirectory {
                                    Task { await loadDirectory(path: file.path) }
                                } else {
                                    selectedFile = file
                                }
                            }
                        )
                    }
                }
                .refreshable {
                    await loadDirectory(path: filesLoadPath)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(OCColor.bgDeep)
                .sheet(item: $selectedFile) { file in
                    FileViewerView(file: file)
                }
            }
        }
        .onAppear {
            guard !filesLoaded else { return }
            if store.fileTree.isEmpty {
                Task { await loadDirectory(path: store.filesPath) }
            } else {
                filesLoaded = true
            }
        }
    }

    @MainActor
    private func loadDirectory(path: String) async {
        filesLoadPath = path
        filesLoadError = nil
        filesLoading = true
        defer {
            filesLoading = false
            filesLoaded = true
        }

        let loaded = await store.loadFiles(path: path)
        if !loaded {
            filesLoadError = "No se pudo abrir esta carpeta. Comprueba el workspace e inténtalo de nuevo."
        }
    }
}

struct EmptyFilesView: View {
    var body: some View {
        VStack(spacing: OCSpacing.base) {
            Image(systemName: "folder")
                .font(.system(size: 40, weight: .light))
                .foregroundColor(OCColor.iconMuted)
            
            Text("Sin archivos")
                .font(OCTypography.bodyStrong)
                .foregroundColor(OCColor.textPrimary)
            
            Text("Este espacio de trabajo no tiene archivos visibles")
                .font(OCTypography.meta)
                .foregroundColor(OCColor.textFaint)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FileTreeRowView: View {
    let item: WorkbenchFileNode
    @Binding var selectedFile: WorkbenchFileNode?
    let onTap: (WorkbenchFileNode) -> Void
    
    init(item: WorkbenchFileNode, selectedFile: Binding<WorkbenchFileNode?>, onTap: @escaping (WorkbenchFileNode) -> Void) {
        self.item = item
        self._selectedFile = selectedFile
        self.onTap = onTap
    }
    
    var body: some View {
        Button {
            onTap(item)
        } label: {
            HStack(spacing: OCSpacing.xs) {
                if item.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(OCColor.iconMuted)
                        .frame(width: 32, height: 32)
                } else {
                    Color.clear.frame(width: 32, height: 32)
                }

                Image(systemName: item.isDirectory ? "folder.fill" : "doc.text")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(item.isDirectory ? OCColor.agentBuild : OCColor.iconPrimary)

                Text(item.name)
                    .font(OCTypography.fileRow)
                    .foregroundColor(OCColor.textPrimary)
                    .lineLimit(1)

                if let status = item.status, status == "ignored" {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(OCColor.textFaint)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, OCSpacing.contentMargin)
            .frame(height: 40)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(selectedFile?.id == item.id ? OCColor.bgLayer1.opacity(0.5) : Color.clear)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.isDirectory ? "Abrir carpeta \(item.name)" : "Abrir archivo \(item.name)")
        .accessibilityHint(item.isDirectory ? "Muestra el contenido de la carpeta" : "Abre una vista previa del archivo")
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundColor(OCColor.borderMuted),
            alignment: .bottom
        )
    }
}

private enum FileViewerLoadState {
    case loading
    case loaded(String)
    case failed
}

struct FileViewerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: WorkbenchStore
    @State private var loadState: FileViewerLoadState = .loading
    let file: WorkbenchFileNode

    private var loadedContent: String? {
        if case .loaded(let content) = loadState { return content }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                previewContent
                    .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                    .padding(OCSpacing.lg)
            }
            .background(OCColor.bgDeep)
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Text(file.path)
                        .font(OCTypography.metaMono)
                        .foregroundColor(OCColor.textFaint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: OCSpacing.base) {
                        Button {
                            UIPasteboard.general.string = loadedContent ?? ""
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 17))
                        }
                        .disabled(loadedContent == nil)
                        Button("Done") { dismiss() }
                    }
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(OCColor.bgDeep, for: .navigationBar)
            .toolbarColorScheme(nil, for: .navigationBar)
        }
        .task(id: file.path) { await loadContent() }
    }

    @ViewBuilder
    private var previewContent: some View {
        switch loadState {
        case .loading:
            VStack(spacing: OCSpacing.base) {
                ProgressView()
                Text("Cargando archivo…")
                    .font(OCTypography.meta)
                    .foregroundColor(OCColor.textFaint)
            }
            .frame(maxWidth: .infinity, minHeight: 180)
        case .loaded(let content) where content.isEmpty:
            Text("Este archivo está vacío.")
                .font(OCTypography.meta)
                .foregroundColor(OCColor.textFaint)
        case .loaded(let content):
            Text(content)
                .font(OCTypography.code)
                .foregroundColor(OCColor.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .failed:
            VStack(spacing: OCSpacing.base) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 30, weight: .light))
                    .foregroundColor(OCColor.warning)
                Text("No se pudo abrir el archivo.")
                    .font(OCTypography.meta)
                    .foregroundColor(OCColor.textSecondary)
                Button("Reintentar") {
                    Task { await loadContent() }
                }
                .font(OCTypography.control)
                .foregroundColor(OCColor.agentBuild)
            }
            .frame(maxWidth: .infinity, minHeight: 180)
        }
    }

    @MainActor
    private func loadContent() async {
        loadState = .loading
        guard let result = await store.loadFileContent(path: file.path) else {
            guard !Task.isCancelled else { return }
            loadState = .failed
            return
        }
        guard !Task.isCancelled else { return }
        loadState = .loaded(result.content)
    }
}

struct ReviewSurfaceView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @State private var selectedDiff: SessionDiffFile?
    
    var body: some View {
        if store.diffFiles.isEmpty {
            EmptyReviewView()
        } else {
            List {
                ForEach(store.diffFiles) { diff in
                    Button {
                        selectedDiff = diff
                    } label: {
                        DiffFileRowView(diff: diff)
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(OCColor.bgDeep)
            .sheet(item: $selectedDiff) { diff in
                DiffViewerView(diff: diff)
            }
        }
    }
}

struct EmptyReviewView: View {
    @EnvironmentObject private var sessionState: ActiveSessionState
    @EnvironmentObject private var store: WorkbenchStore
    
    var body: some View {
        VStack(spacing: OCSpacing.xl) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 48, weight: .light))
                .foregroundColor(OCColor.iconMuted)
            
            VStack(spacing: OCSpacing.xs) {
                Text("Sin cambios")
                    .font(OCTypography.bodyStrong)
                    .foregroundColor(OCColor.textPrimary)
                
                Text(store.backendMode == .native
                     ? "El diff corre en el escritorio enlazado, no en el sandbox"
                     : "No hay diff disponible para esta sesión")
                    .font(OCTypography.meta)
                    .foregroundColor(OCColor.textFaint)
                    .multilineTextAlignment(.center)
            }
            
            Button("Actualizar") {
                if let sessionID = sessionState.currentSession?.id {
                    Task { await store.loadDiff(sessionID: sessionID) }
                }
            }
            .font(OCTypography.control)
            .padding(.horizontal, OCSpacing.xl)
            .padding(.vertical, OCSpacing.base)
            .background(OCColor.agentBuild)
            .foregroundColor(OCColor.onAccent)
            .clipShape(OCRoundedRect(OCRadius.r24))
        }
        .padding(OCSpacing.huge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DiffFileRowView: View {
    let diff: SessionDiffFile
    
    var body: some View {
        HStack(spacing: OCSpacing.base) {
            VStack(alignment: .leading, spacing: 2) {
                Text(diff.path)
                    .font(OCTypography.fileRow)
                    .foregroundColor(OCColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                
                HStack(spacing: OCSpacing.sm) {
                    if diff.additions > 0 {
                        Label("+\(diff.additions)", systemImage: "plus")
                            .font(OCTypography.metaMono)
                            .foregroundColor(OCColor.diffAddFg)
                    }
                    if diff.deletions > 0 {
                        Label("-\(diff.deletions)", systemImage: "minus")
                            .font(OCTypography.metaMono)
                            .foregroundColor(OCColor.diffDeleteFg)
                    }
                }
            }
            
            Spacer()
            
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(OCColor.iconMuted)
        }
        .padding(.horizontal, OCSpacing.contentMargin)
        .padding(.vertical, OCSpacing.lg)
        .background(Color.clear)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundColor(OCColor.borderMuted),
            alignment: .bottom
        )
    }
}

struct DiffViewerView: View {
    @Environment(\.dismiss) private var dismiss
    let diff: SessionDiffFile

    private var lines: [DiffLine] {
        UnifiedDiffBuilder.lines(before: diff.before ?? "", after: diff.after ?? "")
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(diff.path)
                    .font(OCTypography.diffHeader)
                    .foregroundColor(OCColor.textFaint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, OCSpacing.contentMargin)
                    .padding(.vertical, OCSpacing.base)

                Divider().overlay(OCColor.borderBase)

                ScrollView(.horizontal, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in
                            DiffLineView(line: line)
                        }
                    }
                    .padding(.horizontal, OCSpacing.contentMargin)
                    .padding(.vertical, OCSpacing.base)
                }
                .textSelection(.enabled)
            }
            .background(OCColor.bgDeep)
            .navigationTitle("Cambios")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(OCColor.bgDeep, for: .navigationBar)
            .toolbarColorScheme(nil, for: .navigationBar)
        }
    }
}

/// Builds a unified, line-level diff (add/delete/context) from full before/after
/// file snapshots. Uses LCS to align lines so the Review surface reads as a
/// real developer diff, not two decorative before/after blocks.
struct UnifiedDiffBuilder {
    static func lines(before: String, after: String) -> [DiffLine] {
        let a = before.isEmpty ? [] : before.components(separatedBy: "\n")
        let b = after.isEmpty ? [] : after.components(separatedBy: "\n")
        let n = a.count
        let m = b.count

        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
            }
        }

        var result: [DiffLine] = []
        var i = 0
        var j = 0
        while i < n && j < m {
            if a[i] == b[j] {
                result.append(DiffLine(kind: .context, content: a[i]))
                i += 1
                j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                result.append(DiffLine(kind: .delete, content: a[i]))
                i += 1
            } else {
                result.append(DiffLine(kind: .add, content: b[j]))
                j += 1
            }
        }
        while i < n {
            result.append(DiffLine(kind: .delete, content: a[i]))
            i += 1
        }
        while j < m {
            result.append(DiffLine(kind: .add, content: b[j]))
            j += 1
        }
        return result
    }
}

struct TerminalSurfaceView: View {
    @EnvironmentObject private var sessionState: ActiveSessionState
    @EnvironmentObject private var store: WorkbenchStore
    @State private var command = ""
    @FocusState private var isFocused: Bool
    @State private var output: [TerminalOutput] = []
    @State private var showSettings = false
    
    var body: some View {
        ZStack {
            OCColor.bgDeep.ignoresSafeArea()
            
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(OCColor.success)
                        .frame(width: 7, height: 7)
                    Text("bash")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(OCColor.agentBuild)
                    Text("·")
                        .foregroundColor(OCColor.textFaint)
                    Text(sessionState.currentProject?.path ?? "workspace")
                        .font(OCTypography.controlMono)
                        .foregroundColor(OCColor.textFaint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(OCColor.textFaint)
                }
                .padding(.horizontal, OCSpacing.contentMargin)
                .frame(height: 38)
                .background(OCColor.bgBase)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(OCColor.borderMuted).frame(height: 1)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(output) { line in
                                Text(line.text)
                                    .font(OCTypography.code)
                                    .foregroundColor(line.color)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, OCSpacing.lg)
                                    .padding(.vertical, 1)
                                    .id(line.id)
                            }
                        }
                        .padding(.vertical, OCSpacing.base)
                    }
                    .onChange(of: output.count) { _ in
                        if let last = output.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                
                HStack(spacing: OCSpacing.base) {
                    Text("$")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundColor(OCColor.agentBuild)
                    
                    TextField("command", text: $command)
                        .font(OCTypography.code)
                        .foregroundColor(OCColor.textPrimary)
                        .textFieldStyle(.plain)
                        .focused($isFocused)
                        .submitLabel(.send)
                        .onSubmit { executeCommand() }
                }
                .padding(.horizontal, OCSpacing.lg)
                .padding(.vertical, OCSpacing.md)
                .background(OCColor.bgBase)
                .clipShape(OCRoundedRect(OCRadius.r12))
                .overlay(OCRoundedRect(OCRadius.r12).stroke(OCColor.borderBase, lineWidth: 1))
                .padding(OCSpacing.sm)
            }
        }
        .navigationTitle("Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(OCColor.bgDeep, for: .navigationBar)
        .toolbarColorScheme(nil, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 15))
                        .foregroundColor(OCColor.iconMuted)
                }
                Button {
                    output.removeAll()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 15))
                        .foregroundColor(OCColor.iconMuted)
                }
            }
        }
        .onAppear {
            if output.isEmpty {
                let banner = store.backendMode == .native
                    ? "Shell runs on the linked OpenCode server. The sandbox has no shell."
                    : "OpenCodeNative Terminal — commands run via OpenCode server"
                output.append(TerminalOutput(text: banner, color: OCColor.textFaint))
                output.append(TerminalOutput(text: "Type a command and press Enter", color: OCColor.textFaint))
                output.append(TerminalOutput(text: "", color: OCColor.textPrimary))
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet()
                .environmentObject(store)
        }
    }
    
    private func executeCommand() {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        
        output.append(TerminalOutput(text: "$ \(cmd)", color: OCColor.textSecondary))
        command = ""
        
        let agent = sessionState.agentMode.rawValue.lowercased()
        Task {
            await store.runShellCommand(cmd, agent: agent)
            if let last = store.shellHistory.last {
                for text in last.result?.textParts ?? [] {
                    output.append(TerminalOutput(text: text, color: OCColor.textPrimary))
                }
                if let error = last.result?.error {
                    output.append(TerminalOutput(text: "Error: \(error)", color: OCColor.danger))
                }
                output.append(TerminalOutput(text: "", color: OCColor.textPrimary))
            }
        }
    }
}

struct TerminalOutput: Identifiable {
    let id = UUID().uuidString
    let text: String
    let color: Color
}

// MARK: - Session Nav Title

struct SessionNavTitle: View {
    let title: String
    let subtitle: String
    var status: String = ""
    /// nil = a calm state (idle, demo, on this iPhone), drawn like the subtitle.
    var statusTint: Color? = nil

    var body: some View {
        VStack(alignment: .center, spacing: 1) {
            Text(title)
                .font(OCTypography.navTitle)
                .foregroundColor(OCColor.textPrimary)
                .lineLimit(1)
            subtitleLine
                .font(OCTypography.navSubtitle)
                .lineLimit(1)
                .truncationMode(.head)
        }
        .accessibilityElement(children: .combine)
    }

    /// Two lines instead of three: "project · status", status colored only when it asks
    /// for attention.
    private var subtitleLine: Text {
        let base = Text(subtitle).foregroundColor(OCColor.textFaint)
        guard !status.isEmpty else { return base }
        return base
            + Text(" · ").foregroundColor(OCColor.textFaint)
            + Text(status)
                .fontWeight(statusTint == nil ? .regular : .semibold)
                .foregroundColor(statusTint ?? OCColor.textFaint)
    }
}

// MARK: - Work Surface Switcher

struct WorkSurfaceSwitcher: View {
    @Binding var selectedSurface: WorkSurface
    var surfaces: [WorkSurface] = WorkSurface.allCases

    var body: some View {
        HStack(spacing: OCSpacing.sm) {
            ForEach(surfaces) { surface in
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    selectedSurface = surface
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: surface.icon)
                            .font(.system(size: 12, weight: .medium))
                        Text(surface.title)
                            .font(OCTypography.control)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundColor(selectedSurface == surface ? OCColor.textPrimary : OCColor.textFaint)
                    .padding(.horizontal, OCSpacing.xs)
                    // Los 4 botones se reparten el ancho; con padding fijo no
                    // cabian en un iPhone de 375pt y "Terminal" salia cortado.
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(
                        selectedSurface == surface ? OCColor.bgLayer1 : Color.clear
                    )
                    .clipShape(OCRoundedRect(OCRadius.r10))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .contentShape(Rectangle())
            }
        }
    }
}

private struct GrokCapabilityNotice: View {
    var body: some View {
        HStack(spacing: OCSpacing.sm) {
            Image(systemName: "sparkle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(OCColor.warning)

            Text("EXPERIMENTAL")
                .font(OCTypography.controlMono)
                .foregroundColor(OCColor.warning)

            Text("·")
                .foregroundColor(OCColor.textFaint)

            Text("Solo el chat. Las herramientas corren en tu computadora.")
                .font(OCTypography.metaMono)
                .foregroundColor(OCColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, OCSpacing.md)
        .padding(.vertical, OCSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Capsule()
                .fill(OCColor.bgBase)
                .overlay(Capsule().stroke(OCColor.warning.opacity(0.18), lineWidth: 1))
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Conexión experimental de Grok. Solo el chat. Las herramientas corren en tu computadora.")
    }
}

private struct CodexCapabilityNotice: View {
    var body: some View {
        HStack(spacing: OCSpacing.sm) {
            Image(systemName: "sparkle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(OCColor.warning)

            Text("EXPERIMENTAL")
                .font(OCTypography.controlMono)
                .foregroundColor(OCColor.warning)

            Text("·")
                .foregroundColor(OCColor.textFaint)

            Text("Chat + approvals only")
                .font(OCTypography.metaMono)
                .foregroundColor(OCColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, OCSpacing.md)
        .padding(.vertical, OCSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Capsule()
                .fill(OCColor.bgBase)
                .overlay(Capsule().stroke(OCColor.warning.opacity(0.18), lineWidth: 1))
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Conexión experimental de Codex. Solo chat y aprobaciones.")
    }
}

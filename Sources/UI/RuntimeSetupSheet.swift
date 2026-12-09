import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Shows the active provider and model at the points where people look for them.
struct ChatRuntimeRow: View {
    let runtime: RuntimeSelectionSnapshot
    var styled = true
    let action: () -> Void

    private var summary: String {
        guard runtime.providerID != nil || runtime.readiness.isUsableForChat else {
            return "Elige un proveedor o un modelo local."
        }
        if let model = runtime.modelName, model != runtime.providerName {
            return "\(runtime.providerName) · \(model)"
        }
        return runtime.providerName
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: OCSpacing.md) {
                Image(systemName: runtime.isLocal ? "iphone" : runtime.isRemoteHost ? "desktopcomputer" : "cpu")
                    .font(.body.weight(.medium))
                    .foregroundColor(IysThemePreferences.active.accent)
                    .frame(width: 36, height: 36)
                    .background(OCRoundedRect(OCRadius.r10).fill(OCColor.bgLayer1))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Proveedor y modelo")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(OCColor.textPrimary)
                    Text(summary)
                        .font(.footnote)
                        .foregroundColor(OCColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if runtime.readiness != .ready && runtime.readiness != .demo {
                        Label(runtime.readiness.badgeText, systemImage: runtime.readiness.symbol)
                            .font(.caption.weight(.medium))
                            .foregroundColor(runtime.readiness.tone.semanticColor)
                    }
                }
                Spacer(minLength: OCSpacing.xs)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(OCColor.iconMuted)
                    .accessibilityHidden(true)
            }
            .padding(styled ? OCSpacing.md : 0)
            .frame(minHeight: 44)
            .background {
                if styled {
                    OCRoundedRect(OCRadius.r14)
                        .fill(OCColor.bgBase)
                        .overlay(OCRoundedRect(OCRadius.r14).stroke(OCColor.borderMuted, lineWidth: 1))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Separates "Local on this iPhone" from "Connected cloud provider" into clear mental models
/// while persisting the user's chosen provider, key, and model.
public struct RuntimeSetupSheet: View {
    public let initialTrack: RuntimeSetupTrack
    public let initialProviderID: String?
    public var onOpenRemotePairing: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var store: WorkbenchStore
    @StateObject private var gusModelManager = GUSModelDownloadManager.shared
    @ObservedObject private var chatgptOAuth = ChatGPTOAuthStore.shared

    @State private var track: RuntimeSetupTrack = .connected
    @State private var selectedCloudProviderID = "nvidia"
    @State private var apiKeyDraft = ""
    @State private var savedKeyProviders: Set<String> = []
    @State private var isApplying = false
    @State private var initializedSelection = false
    @State private var showProviderHelp = false
    @FocusState private var keyFocused: Bool

    public init(
        initialTrack: RuntimeSetupTrack = .connected,
        initialProviderID: String? = nil,
        onOpenRemotePairing: (() -> Void)? = nil
    ) {
        self.initialTrack = initialTrack
        self.initialProviderID = initialProviderID
        self.onOpenRemotePairing = onOpenRemotePairing
    }

    private var selectedCloudProvider: SandboxModelProvider {
        SandboxModelProvider.provider(id: selectedCloudProviderID) ?? SandboxModelProvider.all[0]
    }

    private var hasSavedKeyForSelected: Bool {
        if selectedCloudProviderID == "chatgpt-oauth" {
            return chatgptOAuth.isSignedIn
        }
        return savedKeyProviders.contains(selectedCloudProviderID)
    }

    private var canStartSelectedCloud: Bool {
        if selectedCloudProviderID == "chatgpt-oauth" {
            return !isApplying && chatgptOAuth.isSignedIn
        }
        return !isApplying && (hasSavedKeyForSelected || !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var canStartLocal: Bool {
        !isApplying && gusModelManager.installedModelURL != nil
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OCSpacing.xl) {
                    headerSection
                    trackSwitcher
                        .disabled(isApplying)
                    trackContent
                    secondaryOptionsSection
                        .disabled(isApplying)
                }
                .padding(OCSpacing.contentMargin)
            }
            .background(OCColor.bgDeep.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Proveedor y modelo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                        .disabled(isApplying)
                        .accessibilityIdentifier("runtime-setup-close")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showProviderHelp = true } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel("Ayuda de proveedores y modelos")
                    .disabled(isApplying)
                }
            }
            .sheet(isPresented: $showProviderHelp) {
                ProviderDirectoryView()
            }
            .task {
                if !initializedSelection {
                    configureInitialSelection()
                    initializedSelection = true
                }
                await loadSavedProviderKeys()
            }
            .onChange(of: selectedCloudProviderID) { _ in
                apiKeyDraft = ""
                store.sandboxSetupError = nil
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(isApplying)
    }

    private var headerSection: some View {
        Text("¿Dónde quieres que responda el asistente?")
            .font(.title2.weight(.semibold))
            .foregroundColor(OCColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    private var trackSwitcher: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: OCSpacing.sm) {
                trackButton(.local)
                trackButton(.connected)
            }
            VStack(spacing: OCSpacing.sm) {
                trackButton(.local, wrap: true)
                trackButton(.connected, wrap: true)
            }
        }
    }

    private func trackButton(_ item: RuntimeSetupTrack, wrap: Bool = false) -> some View {
        let isSelected = track == item
        return Button {
            keyFocused = false
            track = item
            store.sandboxSetupError = nil
        } label: {
            Label(item == .local ? "En el iPhone" : "En la nube", systemImage: item.symbol)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: !wrap, vertical: wrap)
                .foregroundColor(isSelected ? OCColor.onAccent : OCColor.textPrimary)
                .padding(.horizontal, OCSpacing.sm)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isSelected ? IysThemePreferences.active.accent : OCColor.bgBase)
                .clipShape(OCRoundedRect(OCRadius.r12))
                .overlay(OCRoundedRect(OCRadius.r12).stroke(OCColor.borderMuted, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("runtime-track-\(item.rawValue)")
    }

    @ViewBuilder
    private var trackContent: some View {
        switch track {
        case .local:
            localTrackCard
        case .connected:
            connectedTrackCard
        }
    }

    private var localTrackCard: some View {
        VStack(alignment: .leading, spacing: OCSpacing.lg) {
            Text("Descarga un modelo para chatear sin conexión. El modelo se ejecuta en tu iPhone.")
                .font(.subheadline)
                .foregroundColor(OCColor.textSecondary)

            NavigationLink {
                ScrollView {
                    GUSModelDownloadView(manager: gusModelManager)
                        .padding(OCSpacing.contentMargin)
                }
                .background(OCColor.bgDeep)
                .navigationTitle("Modelos locales")
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                setupChoice(
                    title: gusModelManager.selectedManifest?.modelName ?? "Elegir modelo local",
                    detail: canStartLocal ? "Modelo descargado" : "Ver catálogo y descargas",
                    icon: "arrow.down.circle"
                )
            }
            .buttonStyle(.plain)
            .disabled(isApplying)
            .accessibilityIdentifier("runtime-choose-local-model")

            Button {
                applyLocalRuntime()
            } label: {
                HStack {
                    if isApplying {
                        ProgressView().tint(OCColor.onAccent)
                    }
                    Text(isApplying ? "Activando GUS local…" : "Usar GUS local")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: "arrow.right")
                }
                .foregroundColor(OCColor.onAccent)
                .padding(.horizontal, OCSpacing.xl)
                .frame(height: 48)
                .background(canStartLocal ? IysThemePreferences.active.accent : OCColor.textFaint)
                .clipShape(OCRoundedRect(OCRadius.r12))
            }
            .buttonStyle(.plain)
            .disabled(!canStartLocal)
            .accessibilityIdentifier("runtime-use-local-button")

            if !canStartLocal && !isApplying {
                Text("Descarga y selecciona un modelo para activar GUS local.")
                    .font(.system(size: 12.5))
                    .foregroundColor(OCColor.textFaint)
            }

            if let error = store.sandboxSetupError {
                errorBanner(error)
            }
        }
        .task { await gusModelManager.refresh() }
    }

    private var connectedTrackCard: some View {
        VStack(alignment: .leading, spacing: OCSpacing.lg) {
            NavigationLink {
                RuntimeProviderPicker(
                    selection: $selectedCloudProviderID,
                    savedKeyProviders: savedKeyProviders,
                    chatGPTSignedIn: chatgptOAuth.isSignedIn
                )
            } label: {
                setupChoice(title: selectedCloudProvider.name, detail: "Proveedor en la nube", icon: "cloud")
            }
            .buttonStyle(.plain)
            .disabled(isApplying)
            .accessibilityHint("Ver los proveedores disponibles y cambiar de proveedor")
            .accessibilityIdentifier("runtime-choose-provider")

            Text("Los mensajes se envían al proveedor que elijas.")
                .font(.footnote)
                .foregroundColor(OCColor.textSecondary)

            if selectedCloudProviderID == "gemini" {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(OCColor.info)
                    Text("Esta opción usa una API key de Gemini (AI Studio). Para conectar Gmail, Calendar, Drive o Tasks usa la pestaña Google con OAuth.")
                        .font(.system(size: 12.5))
                        .foregroundColor(OCColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(OCSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(OCRoundedRect(OCRadius.r12).fill(OCColor.info.opacity(0.10)))
            }

            if selectedCloudProviderID == "chatgpt-oauth" {
                VStack(alignment: .leading, spacing: OCSpacing.sm) {
                    Text("Iniciar sesión con ChatGPT")
                        .font(.headline)
                        .foregroundColor(OCColor.textFaint)

                    if let code = chatgptOAuth.userCode {
                        Text("Código copiado: \(code)")
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundColor(OCColor.textPrimary)
                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = code
                            #endif
                            openURL(ChatGPTOAuthStore.verificationURL)
                        } label: {
                            Label("Copiar código y abrir OpenAI", systemImage: "safari")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                    } else if chatgptOAuth.isPolling {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Esperando confirmación en Safari…")
                                .font(.system(size: 13))
                                .foregroundColor(OCColor.textSecondary)
                        }
                    } else if !chatgptOAuth.isSignedIn {
                        Button {
                            chatgptOAuth.startDeviceLogin()
                        } label: {
                            Label("Conectar ChatGPT Plus/Pro (OAuth)", systemImage: "person.badge.key")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Label("Sesión de ChatGPT iniciada.", systemImage: "checkmark.seal.fill")
                            .font(.system(size: 13))
                            .foregroundColor(OCColor.success)
                    }

                    if let oauthErr = chatgptOAuth.errorMessage ?? chatgptOAuth.lastDiscoveryError {
                        errorBanner(oauthErr)
                    }
                }
                .padding(OCSpacing.md)
                .ocCard(radius: OCRadius.r12)
            } else {
                VStack(alignment: .leading, spacing: OCSpacing.sm) {
                    Text("Clave de acceso")
                        .font(.headline)
                    if hasSavedKeyForSelected {
                        Label("Clave guardada", systemImage: "checkmark.circle")
                            .font(.subheadline)
                            .foregroundColor(OCColor.success)
                    }
                    SecureField(hasSavedKeyForSelected ? "Reemplazar clave (opcional)" : selectedCloudProvider.keyPlaceholder,
                                text: $apiKeyDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundColor(OCColor.textPrimary)
                    .focused($keyFocused)
                    .disabled(isApplying)
                    .accessibilityLabel("Clave de \(selectedCloudProvider.name)")
                    .padding(OCSpacing.md)
                    .background(OCColor.bgBase)
                    .clipShape(OCRoundedRect(OCRadius.r12))
                    .overlay(OCRoundedRect(OCRadius.r12).stroke(OCColor.borderBase, lineWidth: 1))
                    .accessibilityIdentifier("runtime-api-key-field")

                    Link(destination: selectedCloudProvider.apiKeyURL) {
                        Label("Obtener clave de \(selectedCloudProvider.name)", systemImage: "arrow.up.right.square")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(IysThemePreferences.active.accent)
                    }
                }
            }

            Button {
                applyConnectedProvider()
            } label: {
                HStack {
                    if isApplying {
                        ProgressView().tint(OCColor.onAccent)
                    }
                    Text(isApplying
                        ? "Verificando conexión…"
                        : (hasSavedKeyForSelected && apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "Usar \(selectedCloudProvider.name)"
                            : "Guardar clave y usar proveedor"))
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                }
                .foregroundColor(OCColor.onAccent)
                .padding(.horizontal, OCSpacing.xl)
                .frame(height: 48)
                .background(canStartSelectedCloud ? IysThemePreferences.active.accent : OCColor.textFaint)
                .clipShape(OCRoundedRect(OCRadius.r12))
            }
            .buttonStyle(.plain)
            .disabled(!canStartSelectedCloud)
            .accessibilityIdentifier("runtime-activate-cloud-button")

            if let error = store.sandboxSetupError {
                errorBanner(error)
            }
        }
    }

    private func setupChoice(title: String, detail: String, icon: String) -> some View {
        HStack(spacing: OCSpacing.md) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(IysThemePreferences.active.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundColor(OCColor.textPrimary)
                Text(detail)
                    .font(.footnote)
                    .foregroundColor(OCColor.textSecondary)
            }
            Spacer(minLength: OCSpacing.xs)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(OCColor.iconMuted)
                .accessibilityHidden(true)
        }
        .padding(OCSpacing.md)
        .frame(minHeight: 44)
        .ocCard(radius: OCRadius.r12)
        .contentShape(Rectangle())
    }

    private var secondaryOptionsSection: some View {
        VStack(alignment: .leading, spacing: OCSpacing.sm) {
            Text("Otras formas de empezar")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(OCColor.textFaint)

            Button {
                applyDemoRuntime()
            } label: {
                HStack {
                    Image(systemName: "play.rectangle.fill")
                        .foregroundColor(OCColor.info)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Probar guion de demo sin conexión")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(OCColor.textPrimary)
                        Text("Explora el chat y los permisos sin API key ni descargas.")
                            .font(.system(size: 12))
                            .foregroundColor(OCColor.textSecondary)
                    }
                    Spacer()
                }
                .padding(OCSpacing.md)
                .ocCard(radius: OCRadius.r12)
            }
            .buttonStyle(.plain)
            .disabled(isApplying)
            .accessibilityIdentifier("runtime-demo-button")

            if let onOpenRemotePairing {
                Button {
                    dismiss()
                    onOpenRemotePairing()
                } label: {
                    HStack {
                        Image(systemName: "desktopcomputer")
                            .foregroundColor(IysThemePreferences.active.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Conectar mi computadora")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(OCColor.textPrimary)
                            Text("Usa OpenCode, Codex o Grok corriendo en tu PC.")
                                .font(.system(size: 12))
                                .foregroundColor(OCColor.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundColor(OCColor.iconMuted)
                    }
                    .padding(OCSpacing.md)
                    .ocCard(radius: OCRadius.r12)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("runtime-remote-pairing-button")
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(OCColor.danger)
            Text(message)
                .font(.system(size: 13))
                .foregroundColor(OCColor.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(OCSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OCRoundedRect(OCRadius.r12).fill(OCColor.danger.opacity(0.10)))
        .accessibilityIdentifier("runtime-setup-error")
    }

    private func configureInitialSelection() {
        track = initialTrack
        let candidate = initialProviderID ?? store.configuredProviderID
        if let candidate {
            if candidate == "gus-local" {
                track = .local
            } else if SandboxModelProvider.provider(id: candidate) != nil {
                track = .connected
                selectedCloudProviderID = candidate
            }
        }
        store.sandboxSetupError = nil
    }

    private func loadSavedProviderKeys() async {
        guard let persistence = try? IOSPersistence() else { return }
        var found = Set<String>()
        for provider in SandboxModelProvider.all {
            if let saved = try? await persistence.loadAPIKey(provider: provider.id),
               !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                found.insert(provider.id)
            }
        }
        savedKeyProviders = found
    }

    private func applyLocalRuntime() {
        keyFocused = false
        isApplying = true
        Task {
            let started = await store.startSandbox(providerID: "gus-local", apiKey: nil)
            isApplying = false
            if started { dismiss() }
        }
    }

    private func applyConnectedProvider() {
        keyFocused = false
        let providerID = selectedCloudProviderID
        let typed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isApplying = true
        Task {
            let started = await store.startSandbox(
                providerID: providerID,
                apiKey: typed.isEmpty ? nil : typed
            )
            if started {
                await loadSavedProviderKeys()
                isApplying = false
                dismiss()
            } else {
                isApplying = false
            }
        }
    }

    private func applyDemoRuntime() {
        keyFocused = false
        isApplying = true
        Task {
            await store.useNativeDemoRuntime()
            isApplying = false
            if store.backendMode == .native, store.connectionHealth == .connected {
                dismiss()
            } else {
                store.sandboxSetupError = store.connectionStatus.isEmpty
                    ? "No pude iniciar el guion de demo."
                    : store.connectionStatus
            }
        }
    }
}


private struct RuntimeProviderPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String
    let savedKeyProviders: Set<String>
    let chatGPTSignedIn: Bool

    var body: some View {
        List {
            let ready = SandboxModelProvider.all.filter { hasAccess($0) }
            let available = SandboxModelProvider.all.filter { !hasAccess($0) }
            if !ready.isEmpty {
                Section("Con acceso guardado") {
                    ForEach(ready, content: providerRow)
                }
            }
            if !available.isEmpty {
                Section("Disponibles") {
                    ForEach(available, content: providerRow)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(OCColor.bgDeep)
        .navigationTitle("Proveedores en la nube")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func hasAccess(_ provider: SandboxModelProvider) -> Bool {
        provider.id == "chatgpt-oauth" ? chatGPTSignedIn : savedKeyProviders.contains(provider.id)
    }

    private func providerRow(_ provider: SandboxModelProvider) -> some View {
        let selected = selection == provider.id
        let usesAccount = provider.id == "chatgpt-oauth"
        let status = usesAccount
            ? (hasAccess(provider) ? "Sesión iniciada" : "Inicia sesión con tu cuenta")
            : (hasAccess(provider) ? "Clave guardada" : "Requiere una clave de API")

        return Button {
            selection = provider.id
            dismiss()
        } label: {
            HStack(spacing: OCSpacing.md) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(provider.name)
                        .font(.headline)
                        .foregroundColor(OCColor.textPrimary)
                    Text(provider.description)
                        .font(.subheadline)
                        .foregroundColor(OCColor.textSecondary)
                    Text(status)
                        .font(.caption.weight(.medium))
                        .foregroundColor(hasAccess(provider) ? OCColor.success : OCColor.textSecondary)
                }
                Spacer(minLength: OCSpacing.xs)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(IysThemePreferences.active.accent)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .padding(.vertical, OCSpacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("runtime-provider-\(provider.id)")
    }
}

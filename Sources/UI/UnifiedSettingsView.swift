import SwiftUI

/// Unified Settings view accessible as a top-level destination in AppShell,
/// keeping common actions human-friendly and burying raw diagnostics under "Avanzado".
public struct UnifiedSettingsView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @EnvironmentObject private var hostStore: MobileHostStore
    @EnvironmentObject private var assistant: AssistantStore
    @EnvironmentObject private var router: AppShellRouter

    @State private var showLegacySettingsSheet = false
    @State private var showAssistantOptionsSheet = false

    public init() {}

    private var runtime: RuntimeSelectionSnapshot { store.runtimeSnapshot }
    private var googleState: GoogleConnectionState { assistant.googleConnectionState }

    public var body: some View {
        // Ordered like the Claude and ChatGPT settings: account, models, personalization,
        // connectors and computers, permissions, and the technical options last.
        List {
            Section("Cuenta") {
                HStack {
                    Image(systemName: googleState.symbol)
                        .foregroundColor(googleState.tone.semanticColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(googleState.badgeText)
                            .font(.system(size: 14.5, weight: .semibold))
                        if let email = assistant.email {
                            Text(email)
                                .font(OCTypography.meta)
                                .foregroundColor(OCColor.textSecondary)
                        }
                    }
                }

                Button {
                    router.showGoogleOAuthSetupSheet = true
                } label: {
                    Label("Conectar o cambiar tu cuenta de Google", systemImage: "person.crop.circle.badge.checkmark")
                }
                .accessibilityIdentifier("settings-google-oauth")
            }

            Section("Modelos") {
                HStack(spacing: OCSpacing.md) {
                    Image(systemName: runtime.readiness.symbol)
                        .foregroundColor(runtime.readiness.tone.semanticColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(runtime.providerName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(OCColor.textPrimary)
                        Text(runtime.runtimeSummaryLine)
                            .font(OCTypography.meta)
                            .foregroundColor(OCColor.textSecondary)
                    }
                    Spacer()
                    Text(runtime.readiness.badgeText)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(runtime.readiness.tone.semanticColor)
                }

                Button {
                    router.openRuntimeSetup(
                        track: runtime.isLocal ? .local : .connected,
                        providerID: runtime.providerID
                    )
                } label: {
                    Label("Elegir el modelo que responde", systemImage: "sparkles")
                }
                .accessibilityIdentifier("settings-change-runtime")

                NavigationLink {
                    APIKeysView()
                } label: {
                    Label("Claves de servicios", systemImage: "key")
                }

                NavigationLink {
                    GUSModelDownloadView()
                } label: {
                    Label("Modelos en este iPhone", systemImage: "arrow.down.circle")
                }
            }

            Section("Personalización") {
                Button {
                    showLegacySettingsSheet = true
                } label: {
                    Label("Tema, apariencia y carpeta de trabajo", systemImage: "paintbrush")
                }

                Button {
                    router.openGoogle(subtab: .memory)
                } label: {
                    Label("Lo que recuerdo de ti", systemImage: "books.vertical")
                }
            }

            Section {
                NavigationLink {
                    ConnectorsView()
                } label: {
                    Label("Conectores", systemImage: "puzzlepiece.extension")
                }
                .accessibilityIdentifier("settings-connectors")

                NavigationLink {
                    ComputersView()
                } label: {
                    Label("Tus computadoras", systemImage: "desktopcomputer")
                }
                .accessibilityIdentifier("settings-computers")

                Button {
                    router.openGoogle()
                } label: {
                    Label("Gmail, Calendar, Drive y más", systemImage: "envelope")
                }
            } header: {
                Text("Apps conectadas")
            } footer: {
                Text("Elige qué puede usar el asistente y cuándo te pregunta.")
            }

            Section("Permisos y avisos") {
                NavigationLink {
                    NativeCapabilitySettingsView()
                } label: {
                    Label("Qué puede usar en tu iPhone", systemImage: "iphone")
                }

                Button {
                    showAssistantOptionsSheet = true
                } label: {
                    Label("Avisos de tu computadora y del correo", systemImage: "bell")
                }
            }

            ConversationSandboxesSection()

            Section("Avanzado") {
                Toggle(isOn: Binding(
                    get: { GUSMailboxWatcher.isEnabled },
                    set: { store.setMailboxWatcherEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hacer tareas que te mandas por correo")
                        Text("Mientras la app está abierta, revisa en Gmail la etiqueta [GUS] y hace las tareas que dejes ahí. Apagado de inicio.")
                            .font(OCTypography.meta)
                            .foregroundColor(OCColor.textSecondary)
                    }
                }
                .tint(IysThemePreferences.active.accent)

                Toggle(isOn: Binding(
                    get: { assistant.developerMode },
                    set: { assistant.setDeveloperMode($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Modo desarrollador")
                        Text("Muestra los registros, las direcciones de conexión y los detalles de las herramientas.")
                            .font(OCTypography.meta)
                            .foregroundColor(OCColor.textSecondary)
                    }
                }
                .tint(IysThemePreferences.active.accent)

                if assistant.developerMode {
                    NavigationLink("Registro técnico de eventos") {
                        AssistantLogSectionView()
                    }
                    NavigationLink("Servidor de conversaciones (PIN)") {
                        List {
                            MobileHostPairingSection()
                                .environmentObject(hostStore)
                                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                                .listRowBackground(Color.clear)
                        }
                        .navigationTitle("Servidor de conversaciones")
                    }
                    LabeledContent("Modo de backend", value: store.backendMode.rawValue)
                    LabeledContent("Estado de conexión", value: store.connectionStatus.isEmpty ? "—" : store.connectionStatus)
                }

                Button("Desconectar y volver a la bienvenida", role: .none) {
                    store.hasCompletedOnboarding = false
                    Task { await store.disconnect() }
                }
            }
        }
        .navigationTitle("Ajustes")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showLegacySettingsSheet) {
            SettingsSheet()
                .environmentObject(store)
                .environmentObject(hostStore)
        }
        .sheet(isPresented: $showAssistantOptionsSheet) {
            NavigationStack {
                AssistantOptionsSectionView()
                    .navigationTitle("Opciones del asistente")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Listo") { showAssistantOptionsSheet = false }
                        }
                    }
            }
        }
    }
}

/// Focused sheet for configuring Google OAuth Client ID and service scopes
/// without burying it inside unrelated settings.
public struct GoogleOAuthSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var assistant: AssistantStore

    public init() {}

    public var body: some View {
        NavigationStack {
            AssistantOptionsSectionView()
                .navigationTitle("Google OAuth y opciones")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Listo") { dismiss() }
                    }
                }
        }
        .presentationDetents([.large])
    }
}

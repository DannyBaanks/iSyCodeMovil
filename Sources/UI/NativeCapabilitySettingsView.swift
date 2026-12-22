import SwiftUI

struct NativeCapabilitySettingsView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Environment(\.openURL) private var openURL
    @State private var notificationState: NativeAuthorizationState = .notRequested
    @State private var shortcutName = ""
    @State private var configuredShortcut: ConfiguredShortcut?
    @State private var confirmShortcutLaunch = false
    @State private var statusMessage: String?
    @State private var registeredL1Tools: [L1ToolDefinition] = []
    @AppStorage("assistant.developerMode") private var developerMode = false
    @State private var connectorVersion = 0

    var body: some View {
        List {
            Section {
                Toggle("Usar en conversaciones", isOn: Binding(
                    get: { _ = connectorVersion; return ToolPolicy.isConnectorEnabled(ToolPolicy.iphoneID) },
                    set: { ToolPolicy.setConnectorEnabled($0, ToolPolicy.iphoneID); connectorVersion += 1 }
                ))
            } footer: {
                Text("Apagado, el asistente no usa recordatorios, atajos, el navegador ni otras apps de este iPhone.")
            }

            if developerMode {
            Section {
                LabeledContent("Motor embebido", value: PythonRuntimeService.shared.runtimeVersion)
                LabeledContent("Capacidades L1 guardadas", value: "\(registeredL1Tools.count)")
                ForEach(registeredL1Tools) { tool in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(tool.name)
                                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                            Spacer()
                            Text("v\(tool.version)")
                                .font(OCTypography.metaMono)
                                .foregroundStyle(OCColor.textFaint)
                        }
                        Text(tool.description)
                            .font(OCTypography.meta)
                            .foregroundStyle(OCColor.textSecondary)
                        Text("Permisos: \(tool.requiredPermissions.joined(separator: ", "))")
                            .font(.system(size: 11))
                            .foregroundStyle(OCColor.warning)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Python local y capacidades L1")
            } footer: {
                Text("Python local ejecuta en memoria con PK_ENABLE_OS=0 y watchdog de tiempo (sin sistema de archivos ni red directa). Las L1 heredan estrictamente los permisos de sus pasos L0.")
            }
            }

            Section {
                ForEach(GUSToolPermissionCatalog.permissions) { permission in
                    Toggle(isOn: gusPermissionBinding(for: permission)) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(permission.title)
                                if permission.changesData {
                                    Text("PIDE APROBACIÓN")
                                        .font(OCTypography.controlMonoBold)
                                        .foregroundStyle(OCColor.warning)
                                }
                            }
                            Text(permission.detail)
                                .font(OCTypography.meta)
                                .foregroundStyle(OCColor.textFaint)
                        }
                    }
                    .accessibilityIdentifier("gus-tool-permission-\(permission.id)")
                }
            } header: {
                Text("Lo que puede hacer el modelo en tu iPhone")
            } footer: {
                Text("Cada una empieza apagada. Encenderla solo deja que el modelo la use; cada cambio de archivos sigue pidiendo tu permiso en pantalla.")
            }

            Section {
                ForEach(capabilities) { capability in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: icon(for: capability))
                            .foregroundStyle(color(for: capability))
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(capability.title)
                                Spacer()
                                Text(capability.displayState)
                                    .font(OCTypography.metaMono)
                                    .foregroundStyle(color(for: capability))
                            }
                            Text(capability.detail)
                                .font(OCTypography.meta)
                                .foregroundStyle(OCColor.textFaint)
                        }
                    }
                    .padding(.vertical, 3)
                }
            } header: {
                Text("Funciones del iPhone")
            } footer: {
                Text("Que una función aparezca aquí no le da acceso: iOS y iSyCode te piden permiso por separado.")
            }

            Section {
                TextField("Nombre exacto del atajo", text: $shortcutName)
                    .textInputAutocapitalization(.sentences)
                    .autocorrectionDisabled()
                Button("Guardar atajo permitido") { saveShortcut() }
                    .disabled(shortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let configuredShortcut {
                    LabeledContent("Permitido", value: configuredShortcut.name)
                    Button {
                        confirmShortcutLaunch = true
                    } label: {
                        Label("Abrir en Atajos…", systemImage: "arrow.up.right.square")
                    }
                    .confirmationDialog("Abrir Atajos", isPresented: $confirmShortcutLaunch, titleVisibility: .visible) {
                        Button("Abrir \(configuredShortcut.name)") { launch(configuredShortcut) }
                        Button("Cancelar", role: .cancel) { }
                    } message: {
                        Text("iOS abrirá Shortcuts. Ese atajo puede mostrar interfaz o producir efectos externos; iSyCode no puede enumerar ni verificar su ejecución.")
                    }
                    Button("Quitar atajo permitido", role: .destructive) {
                        self.configuredShortcut = nil
                        ShortcutRegistry.remove()
                    }
                }
            } header: {
                Text("Shortcuts configurados por ti")
            } footer: {
                Text("Solo se configura este nombre. iSyCode no enumera tus atajos ni los ejecuta en segundo plano.")
            }

            Section {
                Button(notificationState == .authorized ? "Actualizar permiso" : "Permitir notificaciones") {
                    Task {
                        do {
                            notificationState = try await LocalNotificationCapability.shared.requestAuthorizationFromUserAction()
                            statusMessage = notificationState == .authorized ? "Permiso concedido por iOS." : "iOS no concedió permiso para notificaciones."
                        } catch {
                            statusMessage = error.localizedDescription
                        }
                    }
                }
                if let statusMessage {
                    Text(statusMessage).font(OCTypography.meta).foregroundStyle(OCColor.textFaint)
                }
            } header: {
                Text("Notificaciones")
            } footer: {
                Text("El permiso se solicita solo después de tocar el botón. iSyCode decide qué eventos de tarea merecen una notificación.")
            }
        }
        .refreshable {
            notificationState = await LocalNotificationCapability.shared.authorizationState()
            configuredShortcut = loadShortcut()
            registeredL1Tools = await DynamicToolRegistry.shared.definitions()
        }
        .navigationTitle("Este iPhone")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            notificationState = await LocalNotificationCapability.shared.authorizationState()
            configuredShortcut = loadShortcut()
            registeredL1Tools = await DynamicToolRegistry.shared.definitions()
        }
    }

    private var capabilities: [NativeCapabilityDescriptor] {
        NativeCapabilityCatalog.current(
            hasExternalFolderGrant: store.sandboxFolderName != nil,
            hasConfiguredShortcut: configuredShortcut != nil,
            notificationAuthorization: notificationState
        )
    }

    private func gusPermissionBinding(for permission: GUSToolPermissionCatalog.Permission) -> Binding<Bool> {
        Binding(
            get: { GUSToolPermissionCatalog.isEnabled(permission.id) },
            set: { GUSToolPermissionCatalog.setEnabled($0, for: permission.id) }
        )
    }

    private func saveShortcut() {
        let shortcut = ConfiguredShortcut(name: shortcutName)
        guard !shortcut.name.isEmpty else { return }
        configuredShortcut = shortcut
        shortcutName = ""
        ShortcutRegistry.save(shortcut)
    }

    private func loadShortcut() -> ConfiguredShortcut? {
        ShortcutRegistry.loadConfiguredShortcut()
    }

    private func launch(_ shortcut: ConfiguredShortcut) {
        guard configuredShortcut == shortcut else {
            statusMessage = "Este atajo ya no está en la lista configurada."
            return
        }
        let proposal = NativeCapabilityProposal(capabilityID: "shortcuts.configured", input: ["shortcut_id": shortcut.id])
        let decision = NativeCapabilityBroker().evaluate(
            proposal,
            catalog: capabilities,
            modelPermitted: true,
            userApproved: true // This method is reachable only from the explicit confirmation button.
        )
        guard decision == .allowed else {
            statusMessage = "iSyCode bloqueó este atajo porque su permiso local no está configurado."
            return
        }
        guard let url = ShortcutURLBuilder.runURL(shortcut: shortcut) else { return }
        openURL(url) { accepted in
            statusMessage = accepted ? "Atajos abierto. iOS no confirma aquí que la automatización terminó." : "No se pudo abrir Atajos."
        }
    }

    private func icon(for capability: NativeCapabilityDescriptor) -> String {
        capability.displayState == "Authorized" ? "checkmark.circle.fill" : "circle"
    }

    private func color(for capability: NativeCapabilityDescriptor) -> Color {
        capability.displayState == "Authorized" ? IysThemePreferences.active.accent : OCColor.textFaint
    }
}

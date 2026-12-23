import SwiftUI

/// "Conectores": the apps and services the assistant can use, each with its switch, and the choice of
/// "Siempre / Preguntar / No" for every tool. Remote MCP servers are added here by their address.
public struct ConnectorsView: View {
    @EnvironmentObject private var assistant: AssistantStore
    @EnvironmentObject private var router: AppShellRouter
    @ObservedObject private var isymcp = ISyMCPStore.shared
    @ObservedObject private var mcp = MCPConnectorStore.shared
    @State private var version = 0
    @State private var showAddMCP = false

    public init() {}

    public var body: some View {
        List {
            Section {
                Text("Apps y servicios que el asistente puede usar. Tú decides qué herramientas y cuándo te pregunta.")
                    .font(.subheadline)
                    .foregroundColor(OCColor.textSecondary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }

            Section("Conectados") {
                if googleConnected {
                    NavigationLink {
                        GoogleConnectorDetailView(version: $version)
                    } label: {
                        ConnectorRow(
                            icon: AnyView(Text("G").font(.headline.weight(.bold)).foregroundColor(.blue)),
                            title: "Google",
                            subtitle: googleSubtitle,
                            connectorID: ToolPolicy.googleID,
                            version: $version
                        )
                    }
                }

                if isymcp.isPaired {
                    NavigationLink {
                        ComputerDetailView(entry: .isymcp, onChanged: { version += 1 })
                    } label: {
                        ConnectorRow(
                            icon: AnyView(Image(systemName: "desktopcomputer")),
                            title: isymcp.displayName,
                            subtitle: isymcp.remoteTools.isEmpty ? "Tu computadora por ISyMCP" : "ISyMCP · \(ToolCount.text(isymcp.remoteTools.count))",
                            connectorID: ToolPolicy.computerID,
                            version: $version
                        )
                    }
                }

                NavigationLink {
                    NativeCapabilitySettingsView()
                } label: {
                    ConnectorRow(
                        icon: AnyView(Image(systemName: "iphone")),
                        title: "Este iPhone",
                        subtitle: "Avisos, atajos y navegador",
                        connectorID: ToolPolicy.iphoneID,
                        version: $version
                    )
                }

                ForEach(mcp.connectors) { connector in
                    NavigationLink {
                        MCPConnectorDetailView(slug: connector.slug, version: $version)
                    } label: {
                        ConnectorRow(
                            icon: AnyView(Image(systemName: "globe")),
                            title: connector.name,
                            subtitle: connector.lastError != nil ? "Necesita atención" : "Servidor MCP · \(ToolCount.text(connector.tools.count))",
                            connectorID: connector.policyID,
                            version: $version
                        )
                    }
                }
            }

            Section {
                if !googleConnected {
                    NavigationLink {
                        GoogleConnectorDetailView(version: $version)
                    } label: {
                        Label("Conectar Google", systemImage: "envelope")
                    }
                    .accessibilityIdentifier("connectors-add-google")
                }
                Button {
                    showAddMCP = true
                } label: {
                    Label("Agregar conector por URL", systemImage: "plus")
                }
                .accessibilityIdentifier("connectors-add-url")
                Button {
                    router.openConnections()
                } label: {
                    Label("Agregar computadora", systemImage: "desktopcomputer")
                }
            } header: {
                Text("Agregar")
            } footer: {
                Text("Cualquier servidor MCP remoto: Linear, GitHub, Notion o el tuyo. Si pide iniciar sesión, se abre su página.")
            }

            let always = ToolPolicy.alwaysAllowedToolNames()
            if !always.isEmpty {
                Section {
                    ForEach(always, id: \.self) { name in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ConnectorToolNames.title(for: name))
                                    .font(.subheadline)
                                    .foregroundColor(OCColor.textPrimary)
                                Text(ConnectorToolNames.connectorName(for: name))
                                    .font(.caption)
                                    .foregroundColor(OCColor.textSecondary)
                            }
                            Spacer()
                            Button("Quitar") {
                                ToolPolicy.setChoice(.ask, for: name)
                                version += 1
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                } header: {
                    Text("Permitidas siempre")
                } footer: {
                    Text("Estas no te preguntan antes. Quita una para que vuelva a preguntarte.")
                }
                .id(version)
            }
        }
        .navigationTitle("Conectores")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showAddMCP) {
            AddMCPConnectorSheet()
        }
        .task {
            if isymcp.isPaired { await isymcp.refresh() }
        }
    }

    private var googleConnected: Bool {
        assistant.enabledServices.contains { assistant.granted($0) }
    }

    private var googleSubtitle: String {
        let services = assistant.enabledServices.filter { assistant.granted($0) }
        if services.isEmpty { return "Sin conectar" }
        return services.prefix(3).map(\.title).joined(separator: ", ") + (services.count > 3 ? " y más" : "")
    }
}

/// "1 herramienta", "23 herramientas".
enum ToolCount {
    static func text(_ count: Int) -> String { count == 1 ? "1 herramienta" : "\(count) herramientas" }
}

/// A connector in the list, with its switch.
struct ConnectorRow: View {
    let icon: AnyView
    let title: String
    let subtitle: String
    let connectorID: String
    @Binding var version: Int

    var body: some View {
        HStack(spacing: OCSpacing.md) {
            icon
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(OCColor.iconPrimary)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 9).fill(OCColor.bgLayer1))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundColor(OCColor.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundColor(OCColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Toggle(title, isOn: Binding(
                get: { _ = version; return ToolPolicy.isConnectorEnabled(connectorID) },
                set: { ToolPolicy.setConnectorEnabled($0, connectorID); version += 1 }
            ))
            .labelsHidden()
            .tint(IysThemePreferences.active.accent)
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("connector-row-\(connectorID)")
    }
}

/// Readable names for a tool and its connector, for the "Permitidas siempre" list.
enum ConnectorToolNames {
    static func title(for toolName: String) -> String {
        if let tool = ISyMCPToolRunner.tool(named: toolName) { return tool.title }
        if let resolved = MCPConnectorStore.resolve(toolName: toolName) { return resolved.1.title ?? resolved.1.name }
        return toolName
    }

    static func connectorName(for toolName: String) -> String {
        let connector = ToolPolicy.connectorID(for: toolName)
        if connector == ToolPolicy.googleID { return "Google" }
        if connector == ToolPolicy.computerID { return ISyMCPStore.cachedDisplayName.capitalizedFirst }
        if connector == ToolPolicy.iphoneID { return "Este iPhone" }
        if let resolved = MCPConnectorStore.resolve(toolName: toolName) { return resolved.0.name }
        return "Asistente"
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Google as a connector: its services and the way to sign in.
struct GoogleConnectorDetailView: View {
    @EnvironmentObject private var assistant: AssistantStore
    @EnvironmentObject private var router: AppShellRouter
    @Binding var version: Int

    var body: some View {
        List {
            Section {
                Toggle("Usar en conversaciones", isOn: Binding(
                    get: { _ = version; return ToolPolicy.isConnectorEnabled(ToolPolicy.googleID) },
                    set: { ToolPolicy.setConnectorEnabled($0, ToolPolicy.googleID); version += 1 }
                ))
                .tint(IysThemePreferences.active.accent)
                if let email = assistant.email {
                    LabeledContent("Cuenta", value: email)
                }
            } footer: {
                Text("Leer tus datos te pide permiso la primera vez, porque lo que lea llega al modelo que elegiste.")
            }
            Section("Servicios") {
                ForEach(GoogleService.allCases, id: \.self) { service in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(service.title).font(.subheadline.weight(.medium))
                            Text(service.detail).font(.caption).foregroundColor(OCColor.textSecondary)
                        }
                        Spacer()
                        if assistant.granted(service) {
                            Image(systemName: "checkmark.circle.fill").foregroundColor(OCColor.success)
                                .accessibilityLabel("Conectado")
                        } else {
                            Button("Conectar") { assistant.authorizeService(service) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            }
            Section {
                Button("Abrir Google") { router.openGoogle() }
            }
        }
        .navigationTitle("Google")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One MCP server: its tools with "Siempre / Preguntar / No", sign-in, and removal.
struct MCPConnectorDetailView: View {
    @ObservedObject private var mcp = MCPConnectorStore.shared
    @Environment(\.dismiss) private var dismiss
    let slug: String
    @Binding var version: Int
    @State private var confirmRemove = false
    @State private var renaming = false
    @State private var newName = ""

    private var connector: MCPConnector? { mcp.connectors.first { $0.slug == slug } }

    var body: some View {
        List {
            if let connector {
                Section {
                    LabeledContent("Dirección", value: URL(string: connector.url)?.host ?? connector.url)
                    Toggle("Usar en conversaciones", isOn: Binding(
                        get: { _ = version; return ToolPolicy.isConnectorEnabled(connector.policyID) },
                        set: { ToolPolicy.setConnectorEnabled($0, connector.policyID); version += 1 }
                    ))
                    .tint(IysThemePreferences.active.accent)
                } footer: {
                    Text("Lo que el asistente mande a este conector sale de tu iPhone hacia ese servicio.")
                }

                if let error = connector.lastError {
                    Section {
                        ConnectionProblemText(message: error, detail: nil)
                        if connector.usesSignIn {
                            Button {
                                Task { await mcp.signIn(slug: slug) }
                            } label: {
                                Label("Iniciar sesión", systemImage: "person.badge.key")
                            }
                        }
                    }
                }

                if mcp.busySlug == slug {
                    Section("Herramientas") {
                        HStack { ProgressView(); Text("Leyendo herramientas…").font(.subheadline) }
                    }
                } else if connector.tools.isEmpty {
                    Section("Herramientas") {
                        Text("Sin herramientas todavía.").font(.footnote).foregroundColor(OCColor.textSecondary)
                    }
                }
                ToolPolicySections(
                    items: connector.tools.map {
                        .init(id: connector.modelToolName($0), title: $0.title ?? $0.name, changesSomething: !$0.readOnly)
                    },
                    changesDetail: "",
                    version: $version
                )

                Section {
                    Button {
                        Task { await mcp.refresh(slug) }
                    } label: {
                        Label("Actualizar herramientas", systemImage: "arrow.clockwise")
                    }
                    if connector.usesSignIn {
                        Button {
                            Task { await mcp.signIn(slug: slug) }
                        } label: {
                            Label("Volver a iniciar sesión", systemImage: "person.badge.key")
                        }
                    }
                    Button("Cambiar nombre") {
                        newName = connector.name
                        renaming = true
                    }
                    Button("Quitar conector", role: .destructive) { confirmRemove = true }
                }
            }
        }
        .navigationTitle(connector?.name ?? "Conector")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Nombre del conector", isPresented: $renaming) {
            TextField("Nombre", text: $newName)
            Button("Guardar") { mcp.rename(slug, to: newName) }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog("¿Quitar este conector?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Quitar", role: .destructive) {
                Task { await mcp.remove(slug); dismiss() }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("También se borra su sesión guardada en este iPhone.")
        }
    }
}

/// Adds an MCP server by its address. A token is optional; most servers open their own sign-in page.
struct AddMCPConnectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var mcp = MCPConnectorStore.shared
    @State private var url = ""
    @State private var name = ""
    @State private var token = ""
    @State private var working = false
    @State private var showToken = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://mcp.ejemplo.com/mcp", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Nombre (opcional)", text: $name)
                } header: {
                    Text("Dirección del servidor MCP")
                } footer: {
                    Text("La encuentras en la documentación del servicio, como \"servidor MCP remoto\".")
                }

                Section {
                    if showToken {
                        SecureField("Token (opcional)", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        Button("Tengo un token de acceso") { showToken = true }
                    }
                } footer: {
                    Text("Se guarda en el llavero de este iPhone y solo se manda a ese servidor.")
                }

                if let message = mcp.message {
                    Section {
                        Text(message).font(.footnote)
                    }
                }
            }
            .onAppear { mcp.message = nil }
            .navigationTitle("Agregar conector")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Agregar") {
                            working = true
                            mcp.message = nil
                            Task {
                                let slug = await mcp.add(url: url, name: name, token: token)
                                working = false
                                // Only the connector just added counts: closing on any other one would hide the error.
                                if let added = mcp.connectors.first(where: { $0.slug == slug }), added.lastError == nil, !added.tools.isEmpty {
                                    dismiss()
                                }
                            }
                        }
                        .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }
}

/// "En esta conversación": the connectors this chat may use, for the + menu.
struct ConversationConnectorsSection: View {
    @EnvironmentObject private var sessionState: ActiveSessionState
    @EnvironmentObject private var router: AppShellRouter
    @ObservedObject private var isymcp = ISyMCPStore.shared
    @ObservedObject private var mcp = MCPConnectorStore.shared
    let close: (@escaping () -> Void) -> Void
    @State private var version = 0

    private var conversationID: String? { sessionState.currentSession?.id }

    private var items: [(id: String, title: String, symbol: String)] {
        var list: [(id: String, title: String, symbol: String)] = [(ToolPolicy.googleID, "Google", "envelope")]
        if isymcp.isPaired { list.append((ToolPolicy.computerID, isymcp.displayName, "desktopcomputer")) }
        list.append((ToolPolicy.iphoneID, "Este iPhone", "iphone"))
        for connector in mcp.connectors { list.append((connector.policyID, connector.name, "globe")) }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OCSpacing.sm) {
            Text(conversationID == nil ? "Conectores" : "En esta conversación")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(OCColor.textSecondary)
            VStack(spacing: 0) {
                ForEach(items, id: \.id) { item in
                    let generalOn = ToolPolicy.isConnectorEnabled(item.id)
                    Toggle(isOn: Binding(
                        get: { _ = version; return ToolPolicy.isConnectorEnabled(item.id, conversationID: conversationID) },
                        set: { on in
                            if let conversationID, generalOn {
                                ToolPolicy.setConnectorEnabled(on, item.id, conversationID: conversationID)
                            } else {
                                ToolPolicy.setConnectorEnabled(on, item.id)
                                if let conversationID { ToolPolicy.setConnectorEnabled(on, item.id, conversationID: conversationID) }
                            }
                            version += 1
                            OCHaptics.selection()
                        }
                    )) {
                        Label(item.title, systemImage: item.symbol)
                            .foregroundColor(OCColor.textPrimary)
                    }
                    .tint(IysThemePreferences.active.accent)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("composer-connector-\(item.id)")
                }
                Button {
                    OCHaptics.light()
                    let router = self.router
                    close { router.openConnectors() }
                } label: {
                    HStack {
                        Label("Administrar conectores", systemImage: "puzzlepiece.extension")
                            .foregroundColor(OCColor.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(OCColor.iconMuted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

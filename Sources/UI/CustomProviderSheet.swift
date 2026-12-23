import SwiftUI

/// Adds or edits a provider that speaks the OpenAI API: its URL, its key and nothing else.
/// Nothing is saved until the server answers with its models (or a model name is typed).
struct CustomProviderSheet: View {
    /// nil adds a new one.
    let existing: CustomModelProvider?
    let onSaved: (CustomModelProvider) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var address: String
    @State private var key = ""
    @State private var model: String
    @State private var hasSavedKey = false
    @State private var isChecking = false
    @State private var errorMessage: String?
    private enum Field { case address, key, name, model }
    @FocusState private var focused: Field?

    init(existing: CustomModelProvider? = nil, onSaved: @escaping (CustomModelProvider) -> Void) {
        self.existing = existing
        self.onSaved = onSaved
        _name = State(initialValue: existing?.name ?? "")
        _address = State(initialValue: existing?.baseURL ?? "")
        _model = State(initialValue: existing?.model ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                // On top: at the bottom the keyboard covered it.
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(OCColor.danger)
                            .accessibilityIdentifier("custom-provider-error")
                    }
                }

                Section {
                    // Verbatim: SwiftUI turned the example into a blue link that looked already typed.
                    TextField("Dirección", text: $address,
                              prompt: Text(verbatim: "https://api.ejemplo.com/v1").foregroundColor(OCColor.textFaint))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused, equals: .address)
                        .accessibilityIdentifier("custom-provider-url")
                    SecureField(keepsSavedKey ? "Clave guardada (pega otra para cambiarla)" : "Clave de API", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused, equals: .key)
                        .accessibilityIdentifier("custom-provider-key")
                } header: {
                    Text("Servidor")
                } footer: {
                    Text("Sirve cualquier API compatible con OpenAI. La clave se guarda en el llavero de este iPhone y solo se manda a ese servidor. Si no pide clave, déjala vacía.")
                }

                Section {
                    TextField("Nombre", text: $name, prompt: Text(suggestedName))
                        .focused($focused, equals: .name)
                        .accessibilityIdentifier("custom-provider-name")
                    TextField("Modelo (opcional)", text: $model)
                        .focused($focused, equals: .model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("La app trae sola la lista de modelos. Escribe uno solo si el servidor no la publica.")
                }
            }
            .disabled(isChecking)
            .navigationTitle(existing == nil ? "Otro proveedor" : "Editar proveedor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isChecking {
                        ProgressView()
                    } else {
                        Button("Guardar") { Task { await checkAndSave() } }
                            .disabled(trimmed(address).isEmpty)
                            .accessibilityIdentifier("custom-provider-save")
                    }
                }
            }
            .task {
                guard let existing, let persistence = try? IOSPersistence() else { return }
                let saved = try? await persistence.loadAPIKey(provider: existing.id)
                hasSavedKey = saved.map { !$0.isEmpty } ?? false
            }
        }
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A saved key belongs to the server it was typed for: it never follows a new address.
    private var keepsSavedKey: Bool {
        guard hasSavedKey, let existing, let url = try? CustomModelProvider.normalizedBaseURL(address) else { return false }
        return Self.origin(url) == Self.origin(existing.baseURL)
    }

    private static func origin(_ text: String) -> String {
        guard let url = URL(string: text) else { return text }
        return "\(url.scheme ?? "")://\(url.host ?? ""):\(url.port ?? -1)".lowercased()
    }

    private var suggestedName: String {
        guard let url = try? CustomModelProvider.normalizedBaseURL(address), let host = URL(string: url)?.host else {
            return "Nombre (opcional)"
        }
        return host
    }

    private func checkAndSave() async {
        focused = nil
        errorMessage = nil
        isChecking = true
        defer { isChecking = false }
        do {
            let url = try CustomModelProvider.normalizedBaseURL(address)
            let persistence = try IOSPersistence()
            let typedKey = trimmed(key)
            let reuse = keepsSavedKey
            var keyToUse = typedKey
            if keyToUse.isEmpty, reuse, let existing {
                keyToUse = try await persistence.loadAPIKey(provider: existing.id) ?? ""
            }

            var provider = existing ?? CustomModelProvider(name: "", baseURL: url)
            provider.baseURL = url
            provider.model = trimmed(model)
            provider.name = trimmed(name).isEmpty ? provider.host : trimmed(name)

            let remote = RemoteModelProvider(id: provider.id, name: provider.name)
            let listed = try await Self.listModels(remote, url: url, key: keyToUse, optional: !provider.model.isEmpty)
            guard !listed.isEmpty || !provider.model.isEmpty else {
                errorMessage = "El servidor respondió, pero no publica sus modelos. Escribe abajo el nombre del que quieres usar."
                return
            }

            if !typedKey.isEmpty {
                try await persistence.saveAPIKey(provider: provider.id, key: typedKey)
            } else if existing != nil, !reuse {
                try? await persistence.deleteAPIKey(provider: provider.id)
            }
            if let existing, Self.origin(existing.baseURL) != Self.origin(url) {
                ModelCatalog.shared.forget(route: provider.id)
            }
            CustomModelProvider.save(provider)
            SandboxModelCatalog.rememberListed(listed, providerID: provider.id)
            OCHaptics.success()
            onSaved(provider)
            dismiss()
        } catch let error as CustomModelProvider.AddressError {
            errorMessage = error.errorDescription
        } catch ModelProviderError.authenticationFailed {
            errorMessage = keyIsEmpty ? "Este servidor pide una clave." : "El servidor rechazó la clave. Revisa que esté completa y activa."
        } catch is URLError {
            errorMessage = "No pude conectar con ese servidor. Revisa la dirección y que esté encendido."
        } catch ModelProviderError.invalidRequest(let detail) where detail.hasPrefix("HTTP 404") {
            errorMessage = "Esa dirección no tiene lista de modelos. Casi siempre termina en /v1. Si es correcta, escribe el nombre del modelo."
        } catch {
            errorMessage = "No pude revisar el servidor: \(error.localizedDescription)"
        }
    }

    private var keyIsEmpty: Bool { trimmed(key).isEmpty && !keepsSavedKey }

    /// With a model name typed, a server without a list is fine; a refused key never is.
    private static func listModels(_ remote: RemoteModelProvider, url: String, key: String, optional: Bool) async throws -> [String] {
        try await remote.configure(ModelConfiguration(apiKey: key, baseURL: url))
        let found = await remote.availableModels
        if !found.isEmpty { return found }
        do {
            return try await remote.listModels()
        } catch let error as ModelProviderError where optional {
            if case .authenticationFailed = error { throw error }
            return []
        }
    }
}

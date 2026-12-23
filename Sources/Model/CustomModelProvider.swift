import Foundation

/// A provider the person adds with a URL: any server that speaks the OpenAI API (Together,
/// Groq, LiteLLM, vLLM, Ollama or LM Studio on their own computer…). Its key lives in the
/// Keychain like every other provider's; this only keeps what is not secret.
public struct CustomModelProvider: Codable, Equatable, Identifiable, Sendable {
    public static let idPrefix = "custom-"
    private static let storageKey = "models.customProviders.v1"

    public let id: String
    public var name: String
    public var baseURL: String
    /// For servers that don't publish their models.
    public var model: String

    public init(id: String = CustomModelProvider.newID(), name: String, baseURL: String, model: String = "") {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.model = model
    }

    public static func newID() -> String {
        idPrefix + UUID().uuidString.prefix(8).lowercased()
    }

    public var host: String { URL(string: baseURL)?.host ?? baseURL }

    var provider: SandboxModelProvider {
        SandboxModelProvider(
            id: id, name: name, description: name == host ? "API compatible con OpenAI" : host,
            keyPlaceholder: "Clave (si la pide)", baseURL: baseURL,
            preferredModels: model.isEmpty ? [] : [model], fallbackModel: model,
            apiKeyURL: nil
        )
    }

    // MARK: Storage

    public static func load(defaults: UserDefaults = .standard) -> [CustomModelProvider] {
        guard let data = defaults.data(forKey: storageKey) else { return [] }
        return (try? JSONDecoder().decode([CustomModelProvider].self, from: data)) ?? []
    }

    public static func save(_ provider: CustomModelProvider, defaults: UserDefaults = .standard) {
        var all = load(defaults: defaults)
        if let index = all.firstIndex(where: { $0.id == provider.id }) {
            all[index] = provider
        } else {
            all.append(provider)
        }
        defaults.set(try? JSONEncoder().encode(all), forKey: storageKey)
    }

    public static func delete(id: String, defaults: UserDefaults = .standard) {
        let left = load(defaults: defaults).filter { $0.id != id }
        defaults.set(try? JSONEncoder().encode(left), forKey: storageKey)
    }

    // MARK: Address

    public enum AddressError: LocalizedError, Equatable {
        case invalid
        case unprotected

        public var errorDescription: String? {
            switch self {
            case .invalid: return "Esa dirección no parece válida. Ejemplo: https://api.ejemplo.com/v1"
            case .unprotected: return "Usa https: con http tu clave viajaría sin protección. http solo se permite en tu propia red."
            }
        }
    }

    /// Accepts what people paste ("api.x.com/v1/", ".../v1/chat/completions") and returns the
    /// base URL. Plain http is only for the person's own network, since the key travels in it.
    public static func normalizedBaseURL(_ raw: String) throws -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AddressError.invalid }
        if !text.contains("://") {
            let host = URL(string: "http://\(text)")?.host ?? ""
            text = (isOwnNetwork(host) ? "http://" : "https://") + text
        }
        while text.hasSuffix("/") { text.removeLast() }
        for ending in ["/chat/completions", "/completions", "/models"] where text.lowercased().hasSuffix(ending) {
            text.removeLast(ending.count)
            break
        }
        while text.hasSuffix("/") { text.removeLast() }
        guard let parts = URLComponents(string: text), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw AddressError.invalid
        }
        switch parts.scheme?.lowercased() {
        case "https": return text
        case "http":
            guard isOwnNetwork(host) else { throw AddressError.unprotected }
            return text
        default: throw AddressError.invalid
        }
    }

    /// This device, the local network (RFC 1918, link-local, .local) and Tailscale.
    static func isOwnNetwork(_ host: String) -> Bool {
        let host = host.lowercased()
        if host == "localhost" || host == "::1" || host == "[::1]" || host.hasSuffix(".local") || host.hasSuffix(".ts.net") {
            return true
        }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = octets.compactMap { UInt8($0) }
        guard octets.count == 4, numbers.count == 4 else { return false }
        switch (numbers[0], numbers[1]) {
        case (127, _), (10, _), (192, 168), (169, 254): return true
        case (172, 16...31), (100, 64...127): return true
        default: return false
        }
    }
}

import Foundation
#if canImport(AuthenticationServices) && canImport(UIKit)
import AuthenticationServices
import UIKit
#endif

/// A remote MCP server the person added by its address.
public struct MCPConnector: Codable, Equatable, Sendable, Identifiable {
    public var id: String { slug }
    public let slug: String
    public var name: String
    public var url: String
    public var tools: [MCPToolInfo]
    public var lastError: String?
    public var usesSignIn: Bool
    public var addedAt: Date

    public var policyID: String { ToolPolicy.mcpPrefix + slug }

    public func modelToolName(_ tool: MCPToolInfo) -> String {
        MCPToolNaming.toolName(connectorSlug: slug, tool: tool.name)
    }
}

/// Tokens of a connector, kept in the Keychain (never in UserDefaults).
struct MCPConnectorAuth: Codable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
    var clientID: String?
    var tokenEndpoint: String?
    var resource: String?

    var isFresh: Bool { expiresAt.map { $0.timeIntervalSinceNow > 60 } ?? true }
}

/// The connectors the person added by URL. Reads are safe from any thread (`UserDefaults` and the Keychain);
/// the screens use the shared observable instance.
@MainActor
public final class MCPConnectorStore: ObservableObject {
    public static let shared = MCPConnectorStore()

    nonisolated static let listKey = "mcp.connectors"
    nonisolated static let redirectURI = "iyscodemovil://oauth/mcp"

    @Published public private(set) var connectors: [MCPConnector] = MCPConnectorStore.load()
    @Published public private(set) var busySlug: String?
    @Published public var message: String?

    #if canImport(AuthenticationServices) && canImport(UIKit)
    private var authSession: ASWebAuthenticationSession?
    private let anchor = AuthAnchor()
    #endif

    public init() {}

    // MARK: Read from anywhere

    public nonisolated static func load(defaults: UserDefaults = .standard) -> [MCPConnector] {
        guard let data = defaults.data(forKey: listKey) else { return [] }
        return (try? JSONDecoder().decode([MCPConnector].self, from: data)) ?? []
    }

    nonisolated static func save(_ list: [MCPConnector], defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: listKey) }
    }

    /// The connector and tool behind a model-facing name (`mcp_linear__create_issue`).
    public nonisolated static func resolve(toolName: String) -> (MCPConnector, MCPToolInfo)? {
        guard let slug = MCPToolNaming.connectorSlug(fromToolName: toolName),
              let connector = load().first(where: { $0.slug == slug }),
              let tool = connector.tools.first(where: { connector.modelToolName($0) == toolName }) else { return nil }
        return (connector, tool)
    }

    nonisolated static func authKey(_ slug: String) -> String { "mcp.connector.\(slug).auth" }

    nonisolated static func loadAuth(_ slug: String) async -> MCPConnectorAuth? {
        guard let json = try? await KeychainHelper.shared.load(key: authKey(slug)),
              let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(MCPConnectorAuth.self, from: data)
    }

    nonisolated static func saveAuth(_ auth: MCPConnectorAuth, slug: String) async {
        guard let data = try? JSONEncoder().encode(auth), let json = String(data: data, encoding: .utf8) else { return }
        try? await KeychainHelper.shared.save(key: authKey(slug), value: json)
    }

    /// A valid access token, refreshed when it expired and a refresh token exists.
    nonisolated static func accessToken(for slug: String) async -> String? {
        guard var auth = await loadAuth(slug) else { return nil }
        if auth.isFresh { return auth.accessToken }
        guard let refresh = auth.refreshToken, let endpoint = auth.tokenEndpoint, let clientID = auth.clientID,
              let tokens = try? await MCPOAuth.refresh(tokenEndpoint: endpoint, refreshToken: refresh, clientID: clientID, resource: auth.resource) else {
            return auth.accessToken
        }
        auth.accessToken = tokens.accessToken
        auth.refreshToken = tokens.refreshToken ?? refresh
        auth.expiresAt = tokens.expiresAt
        await saveAuth(auth, slug: slug)
        return auth.accessToken
    }

    /// Calls one tool of a connector, from the agent.
    public nonisolated static func call(toolName: String, arguments: [String: String]) async throws -> String {
        guard let resolved = resolve(toolName: toolName), let url = URL(string: resolved.0.url) else {
            throw MCPClientError(.server, "Ese conector ya no está en Conectores.")
        }
        let connector = resolved.0
        let tool = resolved.1
        let token = await accessToken(for: connector.slug)
        let client = MCPRemoteClient(endpoint: url, accessToken: token)
        let result = try await client.callTool(tool.name, arguments: tool.typedArguments(arguments))
        return result.isError ? "El conector \(connector.name) respondió con un error:\n\(result.text)" : result.text
    }

    // MARK: Screens

    /// Adds a server by its address. If it asks to sign in, opens the sign-in page; a token typed by the person also works.
    /// An address that is already in the list is tried again instead of being added twice.
    /// Returns the connector's slug, or nil when the address is not valid.
    @discardableResult
    public func add(url raw: String, name: String?, token: String?) async -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", let host = url.host else {
            message = MCPClientError(.badURL, text).errorDescription
            return nil
        }
        if let known = connectors.first(where: { $0.url == url.absoluteString }) {
            return await tryAgain(known, name: name, token: token)
        }
        var slug = MCPToolNaming.slug(from: (name?.isEmpty == false ? name! : host.replacingOccurrences(of: "mcp.", with: "")))
        var n = 2
        let taken = Set(connectors.map(\.slug))
        let base = slug
        while taken.contains(slug) { slug = "\(base)\(n)"; n += 1 }
        let cleanToken = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanToken.isEmpty {
            await Self.saveAuth(MCPConnectorAuth(accessToken: cleanToken), slug: slug)
        }
        var connector = MCPConnector(
            slug: slug,
            name: name?.isEmpty == false ? name! : host,
            url: url.absoluteString,
            tools: [],
            lastError: nil,
            usesSignIn: false,
            addedAt: Date()
        )
        connectors.append(connector)
        Self.save(connectors)
        busySlug = slug
        defer { busySlug = nil }
        do {
            let client = MCPRemoteClient(endpoint: url, accessToken: cleanToken.isEmpty ? nil : cleanToken)
            let tools = try await client.listTools()
            if name?.isEmpty != false, let serverName = await client.serverName, !serverName.isEmpty {
                connector.name = serverName
            }
            connector.tools = tools
            update(connector)
            message = "\(connector.name) quedó conectado con \(tools.count == 1 ? "1 herramienta" : "\(tools.count) herramientas")."
        } catch let error as MCPClientError where error.kind == .needsSignIn {
            connector.usesSignIn = true
            update(connector)
            await signIn(slug: slug, resourceMetadataURL: error.resourceMetadataURL)
        } catch {
            connector.lastError = error.localizedDescription
            update(connector)
            message = error.localizedDescription
        }
        return slug
    }

    /// The person typed the address of a connector they already have: keep it, with the new name or token.
    private func tryAgain(_ connector: MCPConnector, name: String?, token: String?) async -> String {
        let slug = connector.slug
        if let name, !name.isEmpty { rename(slug, to: name) }
        let cleanToken = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanToken.isEmpty {
            await Self.saveAuth(MCPConnectorAuth(accessToken: cleanToken), slug: slug)
        }
        await refresh(slug)
        if let now = connectors.first(where: { $0.slug == slug }), now.lastError != nil {
            if now.usesSignIn && cleanToken.isEmpty { await signIn(slug: slug) } else { message = now.lastError }
        }
        return slug
    }

    /// Reads the server's tools again.
    public func refresh(_ slug: String) async {
        guard var connector = connectors.first(where: { $0.slug == slug }), let url = URL(string: connector.url) else { return }
        busySlug = slug
        defer { busySlug = nil }
        do {
            let client = MCPRemoteClient(endpoint: url, accessToken: await Self.accessToken(for: slug))
            connector.tools = try await client.listTools()
            connector.lastError = nil
            update(connector)
        } catch let error as MCPClientError where error.kind == .needsSignIn {
            connector.usesSignIn = true
            connector.lastError = error.errorDescription
            update(connector)
        } catch {
            connector.lastError = error.localizedDescription
            update(connector)
        }
    }

    public func remove(_ slug: String) async {
        connectors.removeAll { $0.slug == slug }
        Self.save(connectors)
        try? await KeychainHelper.shared.delete(key: Self.authKey(slug))
    }

    public func rename(_ slug: String, to name: String) {
        guard var connector = connectors.first(where: { $0.slug == slug }) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        connector.name = String(clean.prefix(40))
        update(connector)
    }

    private func update(_ connector: MCPConnector) {
        if let i = connectors.firstIndex(where: { $0.slug == connector.slug }) {
            connectors[i] = connector
        }
        Self.save(connectors)
    }

    /// OAuth sign-in in Safari's sheet (PKCE, the server registers this app on the fly), then reads the tools.
    public func signIn(slug: String, resourceMetadataURL: String? = nil) async {
        guard let connector = connectors.first(where: { $0.slug == slug }), let url = URL(string: connector.url) else { return }
        busySlug = slug
        defer { busySlug = nil }
        do {
            let plan = try await MCPOAuth.prepare(serverURL: url, resourceMetadataURL: resourceMetadataURL, redirectURI: Self.redirectURI)
            let callback = try await openSignInPage(plan.authorizeURL)
            let tokens = try await MCPOAuth.finish(plan: plan, callback: callback)
            await Self.saveAuth(MCPConnectorAuth(
                accessToken: tokens.accessToken,
                refreshToken: tokens.refreshToken,
                expiresAt: tokens.expiresAt,
                clientID: plan.clientID,
                tokenEndpoint: plan.tokenEndpoint,
                resource: plan.resource
            ), slug: slug)
            message = nil
            await refresh(slug)
            if let done = connectors.first(where: { $0.slug == slug }), done.lastError == nil {
                message = "\(done.name) quedó conectado con \(done.tools.count == 1 ? "1 herramienta" : "\(done.tools.count) herramientas")."
            }
        } catch {
            if var failed = connectors.first(where: { $0.slug == slug }) {
                failed.lastError = error.localizedDescription
                update(failed)
            }
            message = error.localizedDescription
        }
    }

    private func openSignInPage(_ url: URL) async throws -> URL {
        #if canImport(AuthenticationServices) && canImport(UIKit)
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "iyscodemovil") { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else {
                    continuation.resume(throwing: error ?? MCPClientError(.server, "Se canceló el inicio de sesión."))
                }
            }
            session.presentationContextProvider = anchor
            session.prefersEphemeralWebBrowserSession = false
            authSession = session
            if !session.start() {
                continuation.resume(throwing: MCPClientError(.server, "No pude abrir la página para iniciar sesión."))
            }
        }
        #else
        throw MCPClientError(.server, "Iniciar sesión solo funciona en el iPhone.")
        #endif
    }
}

/// OAuth 2.1 for MCP servers: discovery, dynamic client registration and PKCE.
public enum MCPOAuth {
    public struct Plan: Sendable {
        public let authorizeURL: URL
        public let tokenEndpoint: String
        public let clientID: String
        public let redirectURI: String
        public let verifier: String
        public let state: String
        public let resource: String
    }

    public struct Tokens: Sendable {
        public let accessToken: String
        public let refreshToken: String?
        public let expiresAt: Date?
    }

    static func getJSON(_ url: URL) async throws -> [String: Any] {
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(MCPRemoteClient.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw MCPClientError(.http, url.absoluteString)
        }
        return obj
    }

    /// Where the server says its sign-in lives, per RFC 9728, with the root as fallback.
    static func protectedResourceCandidates(serverURL: URL, hinted: String?) -> [URL] {
        var out: [URL] = []
        if let hinted, let url = URL(string: hinted) { out.append(url) }
        guard var root = URLComponents(url: serverURL, resolvingAgainstBaseURL: false) else { return out }
        let path = root.path == "/" ? "" : root.path
        root.query = nil
        root.fragment = nil
        root.path = "/.well-known/oauth-protected-resource" + path
        if let url = root.url { out.append(url) }
        root.path = "/.well-known/oauth-protected-resource"
        if let url = root.url, !out.contains(url) { out.append(url) }
        return out
    }

    static func authorizationServerCandidates(issuer: URL) -> [URL] {
        guard var c = URLComponents(url: issuer, resolvingAgainstBaseURL: false) else { return [] }
        let path = c.path == "/" ? "" : c.path
        var out: [URL] = []
        for prefix in ["/.well-known/oauth-authorization-server", "/.well-known/openid-configuration"] {
            c.path = prefix + path
            if let url = c.url { out.append(url) }
        }
        if !path.isEmpty, var tail = URLComponents(url: issuer, resolvingAgainstBaseURL: false) {
            tail.path = path + "/.well-known/openid-configuration"
            if let url = tail.url { out.append(url) }
        }
        return out
    }

    public static func prepare(serverURL: URL, resourceMetadataURL: String?, redirectURI: String) async throws -> Plan {
        var issuer: URL?
        var scopes: [String] = []
        for candidate in protectedResourceCandidates(serverURL: serverURL, hinted: resourceMetadataURL) {
            if let meta = try? await getJSON(candidate),
               let server = (meta["authorization_servers"] as? [String])?.first, let url = URL(string: server) {
                issuer = url
                scopes = meta["scopes_supported"] as? [String] ?? []
                break
            }
        }
        // Older servers serve the authorization metadata on their own origin.
        if issuer == nil, var origin = URLComponents(url: serverURL, resolvingAgainstBaseURL: false) {
            origin.path = ""
            origin.query = nil
            issuer = origin.url
        }
        guard let issuer else { throw MCPClientError(.server, "Este conector no dice cómo iniciar sesión.") }
        var asMeta: [String: Any]?
        for candidate in authorizationServerCandidates(issuer: issuer) {
            if let meta = try? await getJSON(candidate) { asMeta = meta; break }
        }
        guard let asMeta,
              let authorize = asMeta["authorization_endpoint"] as? String,
              let token = asMeta["token_endpoint"] as? String else {
            throw MCPClientError(.server, "Este conector no dice cómo iniciar sesión.")
        }
        guard let registration = asMeta["registration_endpoint"] as? String, let regURL = URL(string: registration) else {
            throw MCPClientError(.server, "Este conector no deja registrar apps nuevas. Usa un token en su lugar.")
        }
        let clientID = try await register(at: regURL, redirectURI: redirectURI)
        let verifier = GoogleOAuth.newVerifier()
        let state = UUID().uuidString
        let resource = serverURL.absoluteString
        guard var c = URLComponents(string: authorize) else { throw MCPClientError(.badURL, authorize) }
        var items = c.queryItems ?? []
        items += [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge", value: GoogleOAuth.challenge(verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "resource", value: resource)
        ]
        if !scopes.isEmpty { items.append(URLQueryItem(name: "scope", value: scopes.joined(separator: " "))) }
        c.queryItems = items
        guard let url = c.url else { throw MCPClientError(.badURL, authorize) }
        return Plan(authorizeURL: url, tokenEndpoint: token, clientID: clientID, redirectURI: redirectURI, verifier: verifier, state: state, resource: resource)
    }

    static func register(at url: URL, redirectURI: String) async throws -> String {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "client_name": "iSyCode Móvil",
            "redirect_uris": [redirectURI],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none"
        ])
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = obj["client_id"] as? String, !id.isEmpty else {
            throw MCPClientError(.server, "El conector no aceptó registrar la app.")
        }
        return id
    }

    public static func finish(plan: Plan, callback: URL) async throws -> Tokens {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = items.first(where: { $0.name == "error" })?.value {
            throw MCPClientError(.server, "El inicio de sesión no se completó (\(error)).")
        }
        guard items.first(where: { $0.name == "state" })?.value == plan.state,
              let code = items.first(where: { $0.name == "code" })?.value else {
            throw MCPClientError(.server, "La respuesta del inicio de sesión no coincide. Intenta otra vez.")
        }
        return try await tokenRequest(plan.tokenEndpoint, form: [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": plan.redirectURI,
            "client_id": plan.clientID,
            "code_verifier": plan.verifier,
            "resource": plan.resource
        ])
    }

    static func refresh(tokenEndpoint: String, refreshToken: String, clientID: String, resource: String?) async throws -> Tokens {
        var form = ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID]
        if let resource { form["resource"] = resource }
        return try await tokenRequest(tokenEndpoint, form: form)
    }

    static func formBody(_ form: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let text = form.keys.sorted().map { key in
            let value = form[key] ?? ""
            return "\(key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&")
        return Data(text.utf8)
    }

    static func tokenRequest(_ endpoint: String, form: [String: String]) async throws -> Tokens {
        guard let url = URL(string: endpoint) else { throw MCPClientError(.badURL, endpoint) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = formBody(form)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = obj["access_token"] as? String, !access.isEmpty else {
            throw MCPClientError(.server, "El conector no entregó el acceso.")
        }
        let expires = (obj["expires_in"] as? NSNumber).map { Date().addingTimeInterval($0.doubleValue) }
        return Tokens(accessToken: access, refreshToken: obj["refresh_token"] as? String, expiresAt: expires)
    }
}

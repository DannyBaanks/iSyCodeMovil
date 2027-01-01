import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// `iyscodemovil://ide?server=https%3A%2F%2Fmi-pc.red.ts.net%3A10446&code=123456`, the QR that the
/// IDE shows with `/movil`. Only a private Tailscale address with HTTPS is accepted.
public struct IDELink: Equatable, Sendable {
    public let server: URL
    public let code: String

    public static func parse(_ raw: String) -> IDELink? {
        guard let components = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "iyscodemovil", components.host?.lowercased() == "ide",
              components.path.isEmpty, components.fragment == nil else { return nil }
        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            guard let value = item.value, values.updateValue(value, forKey: item.name) == nil else { return nil }
        }
        guard let server = values["server"].flatMap(address), let code = values["code"], isCode(code) else { return nil }
        return IDELink(server: server, code: code)
    }

    /// Six plain digits; the IDE compares them as they are.
    public static func isCode(_ text: String) -> Bool {
        text.utf8.count == 6 && text.utf8.allSatisfy { (48...57).contains($0) }
    }

    /// The address as the person may type it ("mi-pc.red.ts.net", with or without https and port),
    /// or nil when it is not a computer inside a Tailscale network.
    public static func address(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard var components = URLComponents(string: text), components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(),
              host.hasSuffix(".ts.net"), host.split(separator: ".", omittingEmptySubsequences: false).count >= 4,
              host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
              !host.contains(".."), !host.hasPrefix("."),
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/" else { return nil }
        if let port = components.port, !(1...65535).contains(port) { return nil }
        components.scheme = "https"
        components.host = host
        components.path = ""
        return components.url
    }
}

/// What the phone keeps of a paired IDE. The key goes with it into the Keychain, never elsewhere.
public struct IDEPairing: Codable, Equatable, Sendable {
    public let server: URL
    public let token: String
    public let deviceID: String
    /// "todo" shares the whole IDE; "chat", one conversation.
    public let scope: String
    public let computer: String
    public let version: String

    public var sharesEverything: Bool { scope == "todo" }

    public init(server: URL, token: String, deviceID: String, scope: String, computer: String, version: String) {
        self.server = server
        self.token = token
        self.deviceID = deviceID
        self.scope = scope
        self.computer = computer
        self.version = version
    }
}

public enum IDEError: Error, LocalizedError, Sendable, Equatable {
    /// The IDE's own words, already in plain language.
    case said(Int, String)
    case unreachable
    case notAnIDE

    public var errorDescription: String? {
        switch self {
        case .said(_, let text): return text
        case .unreachable:
            return "No encuentro tu PC. Revisa que Tailscale esté conectado aquí y allá, y que el IDE esté abierto."
        case .notAnIDE:
            return "Esa dirección no es de un IDE de ISyCode. Escribe /movil en la PC y usa lo que aparece ahí."
        }
    }

    /// The IDE no longer knows this phone: only a new code helps.
    public var needsPairing: Bool { if case .said(401, _) = self { return true }; return false }
}

// MARK: - What the IDE tells

public struct IDEFolder: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let path: String
    public let repo: String
    public let current: Bool
    /// "plan" or "coder"
    public let mode: String
}

public struct IDEChat: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let folder: String
    public let title: String
    public let updated: String
    public let model: String
    public let provider: String
    public let branch: String
    public let pr: Int
    public let prState: String
    /// "idle", "running" or "waiting" (for an answer of the person)
    public let status: String

    enum CodingKeys: String, CodingKey {
        case id, folder, title, updated, model, provider, branch, pr, status
        case prState = "pr_state"
    }
}

public struct IDEHome: Codable, Equatable, Sendable {
    public let scope: String
    public let folders: [IDEFolder]
    public let chats: [IDEChat]
    public let rev: String
}

/// A question of the agent that waits on the PC and can be answered from either side.
public struct IDEApproval: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: String
    public let tool: String
    public let title: String
    public let detail: String
    public let path: String
    /// False when the change is too long to be seen whole here: then it is only approved on the PC.
    public let whole: Bool
}

/// One piece of a conversation, in order. Fields that its kind does not use come empty.
public struct IDEBlock: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: String
    public let text: String
    public let files: [String]
    public let when: String
    public let name: String
    public let title: String
    public let summary: String
    public let state: String
    public let output: String
    public let diff: String
    public let path: String
    public let seconds: Double

    enum CodingKeys: String, CodingKey {
        case id, kind, text, files, when, name, title, summary, state, output, diff, path, seconds
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try box.decodeIfPresent(String.self, forKey: key) ?? "" }
        id = try box.decode(String.self, forKey: .id)
        kind = try box.decode(String.self, forKey: .kind)
        self.text = try text(.text)
        files = try box.decodeIfPresent([String].self, forKey: .files) ?? []
        when = try text(.when)
        name = try text(.name)
        title = try text(.title)
        summary = try text(.summary)
        state = try text(.state)
        output = try text(.output)
        diff = try text(.diff)
        path = try text(.path)
        seconds = try box.decodeIfPresent(Double.self, forKey: .seconds) ?? 0
    }

    public init(id: String, kind: String, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
        files = []
        when = ""
        name = ""
        title = ""
        summary = ""
        state = ""
        output = ""
        diff = ""
        path = ""
        seconds = 0
    }
}

/// A photo or a file of this phone, for the agent.
public struct IDEFile: Equatable, Sendable {
    public let name: String
    public let data: Data
    public init(name: String, data: Data) { (self.name, self.data) = (name, data) }
}

/// An answer about one conversation: everything about it, and only the blocks that changed.
public struct IDEPicture: Codable, Equatable, Sendable {
    public let rev: String
    public let same: Bool?
    public let id: String?
    public let title: String?
    public let status: String?
    public let provider: String?
    public let model: String?
    public let mode: String?
    public let doing: String?
    public let approvals: [IDEApproval]?
    public let older: Bool?
    public let order: [String]?
    public let blocks: [IDEBlock]?
}

/// The conversation as the phone holds it. `apply` keeps it equal to the one on the PC.
public struct IDEConversation: Equatable, Sendable {
    public private(set) var rev = ""
    public private(set) var title = ""
    public private(set) var status = ""
    public private(set) var provider = ""
    public private(set) var model = ""
    public private(set) var mode = ""
    public private(set) var doing = ""
    public private(set) var approvals: [IDEApproval] = []
    public private(set) var older = false
    public private(set) var blocks: [IDEBlock] = []

    public init() {}

    public var isBusy: Bool { ["running", "waiting", "stopping"].contains(status) }

    /// False when a block of the order never arrived: the phone must ask for everything again.
    public mutating func apply(_ picture: IDEPicture) -> Bool {
        if picture.same == true { return true }
        var known = Dictionary(blocks.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for block in picture.blocks ?? [] { known[block.id] = block }
        let order = picture.order ?? []
        let next = order.compactMap { known[$0] }
        guard next.count == order.count else {
            self = IDEConversation()
            return false
        }
        rev = picture.rev
        blocks = next
        title = picture.title ?? title
        status = picture.status ?? status
        provider = picture.provider ?? provider
        model = picture.model ?? model
        mode = picture.mode ?? mode
        doing = picture.doing ?? ""
        approvals = picture.approvals ?? []
        older = picture.older ?? false
        return true
    }
}

public struct IDEConnection: Codable, Equatable, Sendable {
    public let name: String
    public let models: [String]
}

public struct IDEGusTasks: Decodable, Sendable {
    public struct Job: Decodable, Sendable, Identifiable {
        public let id, session, task, mode, provider, model, status, result, coordinator: String
    }
    public let tasks: [Job]
}

public struct IDEModels: Codable, Equatable, Sendable {
    public let connections: [IDEConnection]
    public let provider: String
    public let model: String
}

// MARK: - Git

public struct IDEChange: Codable, Equatable, Sendable, Identifiable {
    public let path: String
    public let state: String
    public let chosen: Bool
    public var id: String { path }
}

public struct IDELeftOut: Codable, Equatable, Sendable, Identifiable {
    public let path: String
    public let why: String
    public var id: String { path }
}

public struct IDEBranch: Codable, Equatable, Sendable, Identifiable {
    public let name: String
    public let current: Bool
    public let remote: Bool
    public let ahead: Int?
    public let behind: Int?
    public let when: String
    public let title: String
    /// Open in another folder of the PC: it can't be switched to here.
    public let elsewhere: Bool
    public var id: String { (remote ? "r:" : "l:") + name }
}

public struct IDECommit: Codable, Equatable, Sendable, Identifiable {
    public let sha: String
    public let title: String
    public let author: String
    public let when: String
    public let refs: [String]
    public var id: String { sha }
}

public struct IDEGit: Codable, Equatable, Sendable {
    public let git: Bool
    public let repo: String?
    public let branch: String?
    public let head: String?
    public let ahead: Int?
    public let behind: Int?
    public let published: Bool?
    public let changes: [IDEChange]?
    public let left: [IDELeftOut]?
    public let branches: [IDEBranch]?
    public let commits: [IDECommit]?
    public let saved: Int?
}

public struct IDEReview: Codable, Equatable, Sendable {
    public let branch: String
    public let files: [String]
    public let diff: String
    /// Ties the commit to exactly these changes.
    public let seen: String
}

public struct IDEPull: Codable, Equatable, Sendable, Identifiable {
    public let number: Int
    public let title: String
    public let author: String
    public let draft: Bool
    public let state: String
    public let ci: String
    public let head: String
    public let base: String
    public let updated: String
    public let url: String
    public var id: Int { number }
}

public struct IDEPulls: Codable, Equatable, Sendable {
    public let repo: String
    public let pulls: [IDEPull]
}

public struct IDECheck: Codable, Equatable, Sendable {
    public let name: String
    public let group: String
    public let state: String
}

public struct IDEPullComment: Codable, Equatable, Sendable {
    public let author: String
    public let text: String
    public let when: String
}

public struct IDEPullFile: Codable, Equatable, Sendable {
    public let path: String
    public let additions: Int
    public let deletions: Int
}

public struct IDEPullDetail: Codable, Equatable, Sendable {
    public let number: Int
    public let title: String
    public let author: String
    public let state: String
    public let ci: String
    public let head: String
    public let base: String
    public let url: String
    public let body: String
    public let additions: Int
    public let deletions: Int
    public let checks: [IDECheck]
    public let files: [IDEPullFile]
    public let thread: [IDEPullComment]
}

public struct IDEEntry: Codable, Equatable, Sendable {
    public let name: String
    public let path: String
    public let folder: Bool
    public let size: Int64
}

public struct IDEListing: Codable, Equatable, Sendable {
    public let path: String
    public let entries: [IDEEntry]
    public let more: Bool
}

public struct IDEFileText: Codable, Equatable, Sendable {
    public let path: String
    public let text: String
    public let more: Bool
}

public struct IDEDiff: Codable, Equatable, Sendable { public let diff: String }

// MARK: - Talking to it

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)   // the key of this phone never follows a redirect
    }
}

/// The IDE of one computer. Every write carries an identifier, so a retry after a lost answer
/// never does the same thing twice.
public final class IDEClient: @unchecked Sendable {
    public static let waitSeconds = 25
    public let server: URL
    private let token: String
    private let session: URLSession

    public init(server: URL, token: String) {
        self.server = server
        self.token = token
        session = Self.makeSession()
    }

    deinit { session.invalidateAndCancel() }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    // MARK: pairing

    private struct Hello: Decodable { let app: String; let computer: String; let version: String }
    private struct Paired: Decodable {
        let token: String, deviceID: String, scope: String, computer: String, version: String
        enum CodingKeys: String, CodingKey { case token, scope, computer, version; case deviceID = "device_id" }
    }

    /// The ports where the IDE publishes itself. It takes the first free one.
    private static let ports = Array(10446...10449)

    /// Exchange the code on the PC's screen for a key of this phone. Without a port, looks for the IDE
    /// in the ones it uses.
    public static func pair(server: URL, code: String, deviceName: String) async throws -> IDEPairing {
        guard IDELink.isCode(code) else { throw IDEError.said(422, "El código son seis números.") }
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        let found = try await find(server, session)
        let body = try JSONSerialization.data(withJSONObject: ["code": code, "device_name": deviceName])
        let answer: Paired = try await request(session, found, "v2/pair", token: nil, body: body, seconds: 15)
        guard answer.token.utf8.count >= 32, ["chat", "todo"].contains(answer.scope) else { throw IDEError.notAnIDE }
        return IDEPairing(server: found, token: answer.token, deviceID: answer.deviceID, scope: answer.scope,
                          computer: answer.computer, version: answer.version)
    }

    private static func find(_ server: URL, _ session: URLSession) async throws -> URL {
        var candidates = [server]
        if server.port == nil, server.scheme == "https", var parts = URLComponents(url: server, resolvingAgainstBaseURL: false) {
            candidates = ports.compactMap { parts.port = $0; return parts.url }
        }
        var problem = IDEError.unreachable
        for candidate in candidates {
            do {
                let hello: Hello = try await request(session, candidate, "v2/hello", token: nil, seconds: 6)
                if hello.app == "isycode-ide" { return candidate }
                problem = .notAnIDE
            } catch let error as IDEError {
                if case .said(403, _) = error { throw error }
                if error != .unreachable { problem = error == .notAnIDE ? .notAnIDE : error }
            }
        }
        throw problem
    }

    // MARK: requests

    private struct Refusal: Decodable { let error: String }
    public struct Done: Decodable, Sendable { public init() {} }

    private static func request<T: Decodable>(_ session: URLSession, _ server: URL, _ path: String, _ query: [String: String] = [:],
                                              token: String?, body: Data? = nil, seconds: TimeInterval) async throws -> T {
        guard var parts = URLComponents(url: server, resolvingAgainstBaseURL: false) else { throw IDEError.notAnIDE }
        parts.path = "/" + path
        if !query.isEmpty {
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~/")
            parts.percentEncodedQuery = query.sorted { $0.key < $1.key }.map {
                "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
            }.joined(separator: "&")
        }
        guard let url = parts.url else { throw IDEError.notAnIDE }
        var request = URLRequest(url: url, timeoutInterval: seconds)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw IDEError.unreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw IDEError.notAnIDE }
        guard (200..<300).contains(status) else {
            if let refusal = try? JSONDecoder().decode(Refusal.self, from: data) { throw IDEError.said(status, refusal.error) }
            // Tailscale answers 502 by itself when the IDE is closed.
            throw [502, 503, 504].contains(status) ? IDEError.unreachable : IDEError.notAnIDE
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw IDEError.said(status, "La PC mandó algo que esta app no entiende. Actualiza la app y el IDE.")
        }
    }

    public func get<T: Decodable>(_ path: String, _ query: [String: String] = [:], seconds: TimeInterval = 30) async throws -> T {
        try await Self.request(session, server, "v2/" + path, query, token: token, seconds: seconds)
    }

    /// Tries again with the same identifier when the answer was lost on the way.
    @discardableResult
    public func post<T: Decodable>(_ path: String, _ values: [String: Any], as type: T.Type = Done.self,
                                   seconds: TimeInterval = 30) async throws -> T {
        var values = values
        values["request_id"] = UUID().uuidString
        let body = try JSONSerialization.data(withJSONObject: values)
        for pause in [0.4, 1.2] {
            do {
                return try await Self.request(session, server, "v2/" + path, token: token, body: body, seconds: seconds)
            } catch IDEError.unreachable {
                try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            }
        }
        return try await Self.request(session, server, "v2/" + path, token: token, body: body, seconds: seconds)
    }

    // MARK: conversations

    public func home(since: String = "", wait: Int = 0) async throws -> IDEHome {
        try await get("home", ["since": since, "wait": String(wait)], seconds: TimeInterval(wait + 20))
    }

    public func picture(_ chat: String, since: String = "", wait: Int = 0, turns: Int = 30) async throws -> IDEPicture {
        try await get("chat/" + chat, ["since": since, "wait": String(wait), "turns": String(turns)], seconds: TimeInterval(wait + 20))
    }

    public func models() async throws -> IDEModels { try await get("models") }

    private struct NewChat: Decodable { let id: String }

    /// What the IDE takes with one message.
    public static let mostFiles = 4, heaviest = 8_000_000

    private static func message(_ text: String, _ provider: String, _ model: String, _ files: [IDEFile]) -> [String: Any] {
        ["text": text, "provider": provider, "model": model,
         "files": files.map { ["name": $0.name, "data": $0.data.base64EncodedString()] }]
    }

    public func start(folder: String, text: String, provider: String, model: String, files: [IDEFile] = [], gus: Bool = false) async throws -> String {
        let values = Self.message(text, provider, model, files).merging(["folder": folder]) { $1 }
        return try await post(gus ? "gus/chats" : "chats", values, as: NewChat.self, seconds: files.isEmpty ? 30 : 120).id
    }

    public func send(_ chat: String, text: String, provider: String, model: String, files: [IDEFile] = [], gus: Bool = false) async throws {
        try await post((gus ? "gus/" : "chat/") + chat + "/send", Self.message(text, provider, model, files), seconds: files.isEmpty ? 30 : 120)
    }

    public func delegate(_ approval: String, provider: String, model: String) async throws {
        try await post("approval/" + approval, ["approve": true, "provider": provider, "model": model])
    }

    public func gusTasks(_ folder: String) async throws -> IDEGusTasks {
        try await get("folder/" + folder + "/gus")
    }

    public func stop(_ chat: String) async throws { try await post("chat/\(chat)/stop", [:]) }
    public func rename(_ chat: String, title: String) async throws { try await post("chat/\(chat)/rename", ["title": title]) }
    public func delete(_ chat: String) async throws { try await post("chat/\(chat)/delete", [:]) }
    public func answer(_ approval: String, approve: Bool) async throws { try await post("approval/" + approval, ["approve": approve]) }
    public func setMode(_ folder: String, _ mode: String) async throws { try await post("folder/\(folder)/mode", ["mode": mode]) }
    public func unpair() async throws { try await post("unpair", [:]) }

    // MARK: Git and files

    public func git(_ folder: String) async throws -> IDEGit { try await get("folder/\(folder)/git", seconds: 60) }
    public func diff(_ folder: String, path: String) async throws -> String {
        let answer: IDEDiff = try await get("folder/\(folder)/diff", ["path": path], seconds: 60)
        return answer.diff
    }
    public func commitDiff(_ folder: String, sha: String) async throws -> String {
        let answer: IDEDiff = try await get("folder/\(folder)/commit", ["sha": sha], seconds: 60)
        return answer.diff
    }
    public func review(_ folder: String, paths: [String]) async throws -> IDEReview {
        try await post("folder/\(folder)/review", ["paths": paths], as: IDEReview.self, seconds: 60)
    }
    public func commit(_ folder: String, paths: [String], message: String, seen: String) async throws {
        try await post("folder/\(folder)/commit", ["paths": paths, "message": message, "seen": seen], seconds: 90)
    }
    public func push(_ folder: String, branch: String, head: String) async throws {
        try await post("folder/\(folder)/push", ["branch": branch, "head": head], seconds: 180)
    }
    public func switchBranch(_ folder: String, name: String, create: Bool) async throws {
        try await post("folder/\(folder)/branch", ["name": name, "create": create], seconds: 60)
    }
    public func files(_ folder: String, path: String) async throws -> IDEListing { try await get("folder/\(folder)/files", ["path": path]) }
    public func file(_ folder: String, path: String) async throws -> IDEFileText {
        try await get("folder/\(folder)/file", ["path": path], seconds: 60)
    }
    public func pulls(_ folder: String) async throws -> IDEPulls { try await get("folder/\(folder)/pulls", seconds: 60) }
    public func pull(_ folder: String, number: Int) async throws -> IDEPullDetail {
        try await get("folder/\(folder)/pull", ["number": String(number)], seconds: 60)
    }
}

/// Dates as the IDE writes them, with or without fractions of a second.
public enum IDEDate {
    public static func parse(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

/// The paired IDE: where it is and its key, together in the Keychain.
public actor IDEPairingStore {
    private let keychain = KeychainHelper.shared
    private let key = "iyscodemovil_ide_pairing_v2"

    public init() {}

    public func save(_ pairing: IDEPairing) async throws {
        try await keychain.save(key: key, value: String(decoding: JSONEncoder().encode(pairing), as: UTF8.self))
    }

    public func load() async throws -> IDEPairing? {
        guard let text = try await keychain.load(key: key) else { return nil }
        return try JSONDecoder().decode(IDEPairing.self, from: Data(text.utf8))
    }

    public func clear() async throws {
        if try await keychain.load(key: key) != nil { try await keychain.delete(key: key) }
    }
}

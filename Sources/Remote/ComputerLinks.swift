import Foundation

/// A computer that this iPhone remembers, as the "Tus computadoras" list shows it.
/// Only where it is: its token or password never leaves the Keychain.
public struct StoredComputerLink: Equatable, Sendable, Identifiable {
    public let kind: RemoteBackendType
    public let host: String
    public let port: Int
    public let directory: String
    /// How the computer calls itself, when it said so.
    public let name: String?

    public init(kind: RemoteBackendType, host: String, port: Int, directory: String, name: String? = nil) {
        self.kind = kind
        self.host = host
        self.port = port
        self.directory = directory
        self.name = name
    }

    public var id: String { "\(kind.rawValue):\(host):\(port)" }

    /// The folder's last part ("isymcp"), or nil when the link did not say which folder.
    public var folderName: String? {
        let trimmed = directory.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !trimmed.isEmpty, trimmed != "remote" else { return nil }
        return trimmed.split(separator: "/").last.map(String.init)
    }
}

/// What a pasted or scanned text turned out to be. One "Agregar computadora" flow accepts all of
/// them, so nobody has to know which of the four kinds of link they have in hand.
public enum ComputerLinkKind: Equatable, Sendable {
    /// `iyscodemovil://isymcp?server=…&code=…`, printed by `isymcp phone pair`.
    case isymcp(server: String, code: String)
    /// `iyscodemovil://ide?server=…&code=…`, what the IDE shows with `/movil`.
    case ide(IDELink)
    /// `isysandbox://…`: the agent stays on the iPhone and its tools run in a sandbox on the computer.
    case sandbox
    /// `iyscodemovil://pair?…`, `codex://pair?…`, `grok://pair?…`: an agent that runs on the computer.
    case agent(RemoteBackendType)

    public var displayName: String {
        switch self {
        case .isymcp: return "ISyMCP en tu computadora"
        case .ide: return "ISyCode IDE en tu computadora"
        case .sandbox: return "Carpeta de tu computadora"
        case .agent(let type): return "\(type.displayName) en tu computadora"
        }
    }

    /// Recognizes the link, or returns nil when it is none of ours.
    public static func detect(_ raw: String) -> ComputerLinkKind? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let link = IDELink.parse(text) { return .ide(link) }
        if let pairing = ISyMCPPairingLink.parse(text) {
            return .isymcp(server: pairing.server, code: pairing.code)
        }
        if SandboxPairing.isPairingLink(text) {
            return .sandbox
        }
        if let parsed = try? WorkbenchBackendFactory.parsePairingURL(text) {
            return .agent(parsed.0)
        }
        return nil
    }
}

/// `iyscodemovil://isymcp?server=http%3A%2F%2F100.x.y.z%3A8797&code=ABCD-EFGH`
public struct ISyMCPPairingLink: Equatable, Sendable {
    public let server: String
    public let code: String

    public static func parse(_ raw: String) -> ISyMCPPairingLink? {
        guard let components = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "iyscodemovil",
              components.host?.lowercased() == "isymcp" else { return nil }
        let items = components.queryItems ?? []
        guard let server = items.first(where: { $0.name == "server" })?.value?.trimmingCharacters(in: .whitespaces),
              let code = items.first(where: { $0.name == "code" })?.value?.trimmingCharacters(in: .whitespaces),
              !code.isEmpty,
              let url = URL(string: server),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else { return nil }
        return ISyMCPPairingLink(server: server, code: code)
    }
}

/// Names the person gave their computers ("Laptop de Daniel"), kept on this iPhone only.
public enum ComputerNames {
    private static let key = "computers.customNames"

    public static func name(for id: String, defaults: UserDefaults = .standard) -> String? {
        let all = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        let value = all[id]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty ?? true) ? nil : value
    }

    public static func setName(_ name: String?, for id: String, defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        let clean = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        all[id] = clean.isEmpty ? nil : String(clean.prefix(40))
        defaults.set(all, forKey: key)
    }

    /// The name to show: the one the person chose, the computer's own, or a plain fallback.
    public static func display(id: String, reported: String?, fallback: String, defaults: UserDefaults = .standard) -> String {
        if let custom = name(for: id, defaults: defaults) { return custom }
        if let reported = reported?.trimmingCharacters(in: .whitespacesAndNewlines), !reported.isEmpty { return reported }
        return fallback
    }
}

/// How long ago something happened, in plain Spanish ("hace 5 s", "hace 2 h").
public enum RelativeAgo {
    public static func text(since date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "hace \(max(1, seconds)) s" }
        let minutes = seconds / 60
        if minutes < 60 { return "hace \(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return "hace \(hours) h" }
        return "hace \(hours / 24) d"
    }
}

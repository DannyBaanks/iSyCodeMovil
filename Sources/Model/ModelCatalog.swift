import Foundation

/// What a short test message told us about a model.
public enum ModelCheck: Codable, Equatable, Sendable {
    /// Answers, and accepts tools (computer, files, Gmail…).
    case ok
    /// Answers, but the provider refuses requests that carry tools.
    case chatOnly
    /// Didn't answer in time. It may be busy today, so it is never offered for removal.
    case slow
    case failed(String)

    public var answers: Bool {
        switch self {
        case .ok, .chatOnly: return true
        case .slow, .failed: return false
        }
    }

    public var isBroken: Bool {
        if case .failed = self { return true }
        return false
    }

    public var badge: String {
        switch self {
        case .ok: return "OK"
        case .chatOnly: return "Solo chat"
        case .slow: return "Lento"
        case .failed: return "No sirve"
        }
    }
}

/// Result of one test. `inconclusive` (rate limit, no network) is never saved: it says
/// nothing about the model.
public enum ModelProbeResult: Equatable, Sendable {
    case checked(ModelCheck)
    case inconclusive(String)
}

/// The person's view of each provider's live catalog: which models answered a test and
/// which ones they took off the list. Only model ids and results are kept, never the key.
@MainActor
public final class ModelCatalog: ObservableObject {
    public static let shared = ModelCatalog()

    @Published public private(set) var checks: [String: ModelCheck]
    @Published public private(set) var removed: Set<String>
    /// Models being tested right now.
    @Published public private(set) var testing: Set<String> = []
    /// Why the last round stopped early (rate limit, no network).
    @Published public private(set) var notice: String?

    private let defaults: UserDefaults
    private static let checksKey = "models.checks.v1"
    private static let removedKey = "models.removed.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        checks = defaults.data(forKey: Self.checksKey)
            .flatMap { try? JSONDecoder().decode([String: ModelCheck].self, from: $0) } ?? [:]
        removed = Set(defaults.stringArray(forKey: Self.removedKey) ?? [])
    }

    public nonisolated static func key(route: String?, model: String) -> String {
        "\(route ?? "")|\(model)"
    }

    public func check(route: String?, model: String) -> ModelCheck? {
        checks[Self.key(route: route, model: model)]
    }

    public func isRemoved(route: String?, model: String) -> Bool {
        removed.contains(Self.key(route: route, model: model))
    }

    public func isTesting(route: String?, model: String) -> Bool {
        testing.contains(Self.key(route: route, model: model))
    }

    public func record(_ check: ModelCheck, route: String?, model: String) {
        checks[Self.key(route: route, model: model)] = check
        defaults.set(try? JSONEncoder().encode(checks), forKey: Self.checksKey)
    }

    public func remove(route: String?, model: String) {
        removed.insert(Self.key(route: route, model: model))
        defaults.set(removed.sorted(), forKey: Self.removedKey)
    }

    public func restore(route: String?, model: String) {
        removed.remove(Self.key(route: route, model: model))
        defaults.set(removed.sorted(), forKey: Self.removedKey)
    }

    /// Drops everything known about a provider that was deleted or moved to another server.
    public func forget(route: String) {
        let prefix = Self.key(route: route, model: "")
        checks = checks.filter { !$0.key.hasPrefix(prefix) }
        removed = removed.filter { !$0.hasPrefix(prefix) }
        defaults.set(try? JSONEncoder().encode(checks), forKey: Self.checksKey)
        defaults.set(removed.sorted(), forKey: Self.removedKey)
    }

    /// Tests the models a few at a time and stops at the first rate limit, so a long
    /// catalog never burns the account's quota.
    public func test(
        _ models: [String],
        route: String,
        atOnce: Int = 3,
        using probe: @escaping @Sendable (String) async -> ModelProbeResult
    ) async {
        notice = nil
        var pending = models.filter { !testing.contains(Self.key(route: route, model: $0)) }
        await withTaskGroup(of: (String, ModelProbeResult).self) { group in
            var running = 0
            while true {
                while running < max(1, atOnce), notice == nil, !Task.isCancelled, !pending.isEmpty {
                    let model = pending.removeFirst()
                    testing.insert(Self.key(route: route, model: model))
                    running += 1
                    group.addTask { (model, await probe(model)) }
                }
                guard let (model, result) = await group.next() else { break }
                running -= 1
                testing.remove(Self.key(route: route, model: model))
                switch result {
                case .checked(let check): record(check, route: route, model: model)
                case .inconclusive(let reason): notice = Task.isCancelled ? nil : reason
                }
            }
        }
    }
}

/// Providers list everything they host. Embeddings, safety classifiers, detectors and the
/// like can't hold a conversation, so they start apart and are never sent a test.
public enum ModelKind {
    private static let notChat = [
        "embed", "rerank", "retriev", "nvclip", "guard", "safety", "topic-control", "detector", "gliner", "-pii",
        "decider", "reward", "riva-", "translate", "whisper", "transcribe", "tts", "speech", "realtime",
        "audio", "moderation", "dall-e", "image", "imagen", "veo", "sora", "video", "starcoder", "babbage", "davinci",
        "aqa", "calibration"
    ]

    public static func canChat(_ id: String) -> Bool {
        let lower = id.lowercased()
        return !notChat.contains(where: lower.contains)
    }
}

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public enum MobileHostLiveness: String, Sendable {
    case unknown
    case checking
    case alive
    case unavailable
}

public enum MobileHeartbeatState: String, Sendable {
    case notPaired
    case connecting
    case connected
    case paused
    case unavailable
    case credentialRejected
    case expired
}

@MainActor
public final class MobileHostStore: ObservableObject {
    private enum PairingStorageError: Error, LocalizedError {
        case keychainWriteFailed

        var errorDescription: String? {
            "ISyCode accepted the PIN, but iOS could not store the credential in Keychain. Revoke the issued key on the host before pairing again."
        }
    }

    @Published public private(set) var hostLiveness: MobileHostLiveness = .unknown
    @Published public private(set) var heartbeatState: MobileHeartbeatState = .notPaired {
        didSet {
            switch heartbeatState {
            case .expired, .credentialRejected, .notPaired: ideChat = IDEChatState()
            case .connecting, .paused, .unavailable: ideChat.hide()
            case .connected: break
            }
        }
    }
    @Published public private(set) var credential: MobileHostCredential? {
        didSet { if credential != oldValue { ideChat = IDEChatState() } }
    }
    @Published var ideChat = IDEChatState()
    @Published public private(set) var isPairing = false
    @Published public private(set) var errorMessage: String?

    private let api = MobileHostAPI()
    private let credentialStore = MobileHostCredentialStore()
    private let defaults: UserDefaults
    private var heartbeatTask: Task<Void, Never>?
    private var isAppActive = false
    private var replacingSecret = false

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func restore() async {
        do {
            guard let (savedCredential, _) = try await credentialStore.load() else { return }
            credential = savedCredential
            if let expires = savedCredential.expirationDate, expires <= Date() {
                heartbeatState = .expired
            } else {
                heartbeatState = isAppActive ? .connecting : .paused
                if isAppActive { startHeartbeatLoop() }
            }
        } catch {
            errorMessage = "No se pudo leer la credencial guardada del host en el llavero."
            heartbeatState = .credentialRejected
        }
    }

    public func pair(baseURL: String, code: String) async {
        guard !isPairing else { return }
        isPairing = true
        ideChat.hide()
        errorMessage = nil
        hostLiveness = .checking
        defer { isPairing = false }

        do {
            let normalizedURL = try api.normalizedBaseURL(baseURL)
            try await api.checkHealth(baseURL: normalizedURL.absoluteString)
            hostLiveness = .alive
            let (newCredential, apiKey) = try await api.exchangePairingCode(
                baseURL: normalizedURL.absoluteString,
                code: code,
                deviceName: Self.deviceName
            )
            do {
                // Keychain and metadata are written separately. An older heartbeat
                // must never use the replacement secret with the previous base URL.
                replacingSecret = true
                defer { replacingSecret = false }
                try await credentialStore.save(newCredential, apiKey: apiKey)
            } catch {
                throw PairingStorageError.keychainWriteFailed
            }
            credential = newCredential
            heartbeatState = isAppActive ? .connecting : .paused
            if isAppActive {
                await refreshHostAndHeartbeat()
                startHeartbeatLoop()
            }
        } catch {
            if hostLiveness == .checking { hostLiveness = .unavailable }
            heartbeatState = credential == nil ? .notPaired : heartbeatState
            if case MobileHostAPIError.rejected(let status, _) = error {
                errorMessage = "La PC rechazó la conexión (HTTP \(status)). Verifica el PIN."
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func forgetCredential() async {
        stopHeartbeatLoop()
        do {
            heartbeatState = .paused
            try await credentialStore.clear()
            credential = nil
            heartbeatState = .notPaired
            errorMessage = nil
        } catch {
            heartbeatState = .credentialRejected
            errorMessage = "No se pudo eliminar la credencial del host del llavero."
        }
    }

    public func setAppActive(_ active: Bool) async {
        isAppActive = active
        stopHeartbeatLoop()
        guard active, credential != nil else {
            if credential != nil, heartbeatState != .expired, heartbeatState != .credentialRejected {
                heartbeatState = .paused
            }
            return
        }
        heartbeatState = .connecting
        await refreshHostAndHeartbeat()
        if heartbeatState != .expired && heartbeatState != .credentialRejected {
            startHeartbeatLoop()
        }
    }

    private func startHeartbeatLoop() {
        guard isAppActive, credential != nil,
              heartbeatState != .expired, heartbeatState != .credentialRejected else { return }
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 15_000_000_000)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled, self.isAppActive else { return }
                await self.refreshHostAndHeartbeat()
            }
        }
    }

    private func isCurrent(_ expected: MobileHostCredential) -> Bool {
        !Task.isCancelled && isAppActive && !replacingSecret && credential == expected &&
            heartbeatState != .expired && heartbeatState != .credentialRejected && heartbeatState != .paused
    }

    private func checkedKey(for expected: MobileHostCredential) async throws -> String {
        let saved = try await credentialStore.load()
        guard isCurrent(expected) else { throw CancellationError() }
        guard let (stored, key) = saved, stored == expected, !key.isEmpty else {
            throw MobileHostAPIError.unauthorized
        }
        guard let expiration = expected.expirationDate, expiration > Date() else {
            throw MobileHostAPIError.expiredCredential
        }
        return key
    }

    private func refreshHostAndHeartbeat() async {
        guard let credential else {
            hostLiveness = .unknown
            heartbeatState = .notPaired
            return
        }
        if let expires = credential.expirationDate, expires <= Date() {
            heartbeatState = .expired
            stopHeartbeatLoop()
            return
        }

        do {
            try await api.checkHealth(baseURL: credential.baseURL)
            guard isCurrent(credential) else { return }
            hostLiveness = .alive
        } catch {
            guard isCurrent(credential) else { return }
            hostLiveness = .unavailable
        }

        do {
            let apiKey = try await checkedKey(for: credential)
            guard isCurrent(credential) else { return }
            try await api.sendHeartbeat(
                baseURL: credential.baseURL,
                apiKey: apiKey,
                clientID: clientIdentifier,
                deviceName: Self.deviceName
            )
            guard isCurrent(credential) else { return }
            heartbeatState = .connected
        } catch {
            guard isCurrent(credential) else { return }
            if !handleCredentialError(error) { heartbeatState = .unavailable }
        }
    }

    private func handleCredentialError(_ error: Error) -> Bool {
        switch error {
        case MobileHostAPIError.expiredCredential, MobileHostAPIError.rejected(410, _):
            heartbeatState = .expired
        case MobileHostAPIError.unauthorized, MobileHostAPIError.rejected(401, _):
            heartbeatState = .credentialRejected
        default: return false
        }
        stopHeartbeatLoop()
        return true
    }

    var ideCredential: MobileHostCredential? {
        guard let credential, isAppActive, heartbeatState == .connected, !isPairing,
              credential.scopes.contains("client:heartbeat"),
              credential.scopes.contains("ide:thread") else { return nil }
        return credential
    }

    private func mayUpdateChat(_ expected: MobileHostCredential) -> Bool {
        guard !Task.isCancelled, ideCredential == expected else { return false }
        guard let expiration = expected.expirationDate, expiration > Date() else {
            heartbeatState = .expired
            stopHeartbeatLoop()
            return false
        }
        return true
    }

    func pollIDEChat(for expected: MobileHostCredential) async {
        while mayUpdateChat(expected) {
            do {
                let key = try await checkedKey(for: expected)
                guard mayUpdateChat(expected) else { return }
                let snapshot = try await api.fetchIDEThread(baseURL: expected.baseURL, apiKey: key)
                guard mayUpdateChat(expected) else { return }
                try ideChat.replace(with: snapshot, keyID: expected.keyID)
                if ideChat.delivery == .pending, let proposal = ideChat.proposal {
                    do {
                        let status = try await api.ideMessageStatus(
                            baseURL: expected.baseURL, apiKey: key, requestID: proposal.id
                        )
                        guard mayUpdateChat(expected) else { return }
                        try ideChat.receive(status, id: proposal.id)
                    } catch MobileHostAPIError.rejected(404, _) {
                        guard mayUpdateChat(expected) else { return }
                        ideChat.statusNotFound()
                    }
                }
            } catch {
                guard mayUpdateChat(expected) else { return }
                handleChatFailure(error)
            }
            do { try await Task.sleep(nanoseconds: 2_000_000_000) }
            catch { return }
        }
    }

    func submitIDEProposal() async {
        guard let expected = ideCredential, ideChat.delivery == .sending,
              let proposal = ideChat.proposal else { return }
        do {
            let key = try await checkedKey(for: expected)
            guard mayUpdateChat(expected), ideChat.delivery == .sending,
                  ideChat.proposal?.id == proposal.id else { return }
            let result = try await api.submitIDEMessage(
                baseURL: expected.baseURL, apiKey: key, requestID: proposal.id, text: proposal.text
            )
            guard mayUpdateChat(expected) else { return }
            try ideChat.receive(result, id: proposal.id)
        } catch {
            guard mayUpdateChat(expected) else { return }
            handleChatFailure(error, submission: proposal.id)
        }
    }

    private func handleChatFailure(_ error: Error, submission: UUID? = nil) {
        if handleCredentialError(error) { return }
        ideChat.hide()
        switch error {
        case MobileHostAPIError.rejected(403, _):
            ideChat = IDEChatState()
            ideChat.problem = "Autoriza esta conversación en la PC."
        case MobileHostAPIError.rejected(400, _), MobileHostAPIError.rejected(413, _),
             MobileHostAPIError.rejected(422, _):
            if let submission { try? ideChat.receive("rejected", id: submission) }
            ideChat.problem = "La PC rechazó la solicitud."
        case MobileHostAPIError.rejected(404, _):
            ideChat.problem = "Abre la conversación y autoriza el acceso en la PC."
        case MobileHostAPIError.rejected(409, _):
            ideChat.problem = "Revisa la propuesta pendiente en la PC."
        default:
            ideChat.problem = "No se pudo actualizar el chat. Se volverá a intentar."
        }
    }

    private var clientIdentifier: String {
        let key = "iyscodemovil_mobile_host_v1_client_id"
        if let existing = defaults.string(forKey: key), !existing.isEmpty { return existing }
        let newValue = UUID().uuidString.lowercased()
        defaults.set(newValue, forKey: key)
        return newValue
    }

    private func stopHeartbeatLoop() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
    }

    private static var deviceName: String {
        #if canImport(UIKit)
        UIDevice.current.model
        #else
        "iOS device"
        #endif
    }
}

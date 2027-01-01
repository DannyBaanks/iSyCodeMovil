import Foundation

/// In memory only. An uncertain POST can be retried, but its payload is immutable.
struct IDEChatState {
    struct Proposal {
        let id = UUID()
        let text: String
    }

    enum Delivery { case sending, uncertain, pending, accepted, rejected }

    private(set) var thread: IDEThread?
    private(set) var proposal: Proposal?
    private(set) var delivery: Delivery?
    var draft = ""
    var problem: String?

    var draftProblem: String? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !MobileHostAPI.isValidIDEMessage(draft) else { return nil }
        return "Escribe hasta 4000 caracteres sin comandos ni referencias a archivos."
    }

    var canPropose: Bool {
        thread != nil && proposal == nil && MobileHostAPI.isValidIDEMessage(draft)
    }

    mutating func replace(with snapshot: IDEThread, keyID: String) throws {
        do {
            thread = try snapshot.validated(expectedID: keyID)
            problem = nil
        } catch {
            self = IDEChatState()
            throw error
        }
    }

    mutating func hide() {
        thread = nil
        if delivery == .sending { delivery = .uncertain }
    }

    mutating func beginProposal() {
        guard canPropose else { return }
        proposal = Proposal(text: draft)
        delivery = .sending
        draft = ""
    }

    mutating func retry() {
        guard thread != nil, delivery == .uncertain, proposal != nil else { return }
        delivery = .sending
    }

    mutating func receive(_ result: String, id: UUID) throws {
        guard proposal?.id == id else { return }
        switch result {
        case "pending":
            delivery = .pending
        case "accepted":
            proposal = nil
            delivery = .accepted
        case "rejected":
            draft = proposal?.text ?? ""
            proposal = nil
            delivery = .rejected
        default:
            throw MobileHostAPIError.invalidResponse
        }
    }

    mutating func statusNotFound() {
        if delivery == .pending { delivery = .uncertain }
    }
}

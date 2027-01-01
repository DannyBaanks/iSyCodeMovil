import XCTest
@testable import IysCodeMovilCore

final class IDEChatStateTests: XCTestCase {
    private let empty = IDEThread(id: "key", state: "empty", messages: [])

    func testReplacementsNeverMergeAndForeignThreadsRemoveTheDraft() throws {
        var chat = IDEChatState()
        let message = IDEMessage(id: "1", role: "assistant", text: "[archivo](file:///private)")
        try chat.replace(with: IDEThread(id: "key", state: "running", messages: [message]), keyID: "key")
        XCTAssertEqual(chat.thread?.messages.first?.text, message.text)
        try chat.replace(with: empty, keyID: "key")
        XCTAssertEqual(chat.thread?.messages, [])
        chat.draft = "mensaje local"
        chat.beginProposal()
        XCTAssertThrowsError(try chat.replace(with: empty, keyID: "otra"))
        XCTAssertNil(chat.thread)
        XCTAssertNil(chat.proposal)
        XCTAssertEqual(chat.draft, "")
    }

    func testUncertainSubmissionRetainsExactBytesAndIdentityUntilConfirmed() throws {
        var chat = IDEChatState()
        try chat.replace(with: empty, keyID: "key")
        let text = "  ¿Que\u{301} sigue?\n"
        chat.draft = text
        chat.beginProposal()
        let id = try XCTUnwrap(chat.proposal?.id)
        chat.hide()
        XCTAssertNil(chat.thread)
        chat.retry()
        XCTAssertEqual(chat.delivery, .uncertain)
        try chat.replace(with: empty, keyID: "key")
        chat.retry()
        XCTAssertEqual(chat.delivery, .sending)
        XCTAssertEqual(chat.proposal?.id, id)
        XCTAssertEqual(chat.proposal?.text.utf8.map { $0 }, Array(text.utf8))
        try chat.receive("pending", id: id)
        chat.hide()
        try chat.replace(with: empty, keyID: "key")
        XCTAssertEqual(chat.delivery, .pending)
        try chat.receive("accepted", id: UUID())
        XCTAssertEqual(chat.delivery, .pending)
        try chat.receive("accepted", id: id)
        XCTAssertEqual(chat.delivery, .accepted)
        XCTAssertEqual(chat.thread?.messages, [])
        XCTAssertNil(chat.proposal)
    }

    func testInvalidDraftAndRemoteRejection() throws {
        var chat = IDEChatState()
        try chat.replace(with: empty, keyID: "key")
        for text in [" ", "/accion", "!orden", "@archivo", String(repeating: "a", count: 4001)] {
            chat.draft = text
            chat.beginProposal()
            XCTAssertNil(chat.proposal)
        }
        chat.draft = "prueba"
        chat.beginProposal()
        let id = try XCTUnwrap(chat.proposal?.id)
        try chat.receive("pending", id: id)
        chat.statusNotFound()
        chat.retry()
        XCTAssertEqual(chat.proposal?.id, id)
        try chat.receive("rejected", id: id)
        XCTAssertEqual(chat.draft, "prueba")
        XCTAssertNil(chat.proposal)
    }
}

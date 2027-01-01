import XCTest
@testable import IysCodeMovilCore

final class IDEThreadTests: XCTestCase {
    func testIsolationAndLimits() throws {
        func thread(_ messages: [IDEMessage]) -> IDEThread {
            IDEThread(id: "a", state: "running", messages: messages)
        }
        let message = IDEMessage(id: "1", role: "user", text: "hola")
        XCTAssertEqual(try thread([message]).validated(expectedID: "a"), thread([message]))
        XCTAssertThrowsError(try thread([message]).validated(expectedID: "b"))
        XCTAssertThrowsError(try thread([message, message]).validated(expectedID: nil))
        XCTAssertThrowsError(try thread([.init(id: "1", role: "tool", text: "x")]).validated(expectedID: nil))
        let many = (1...81).map { IDEMessage(id: String($0), role: "assistant", text: "") }
        XCTAssertThrowsError(try thread(many).validated(expectedID: nil))
        let full = String(repeating: "e\u{301}", count: 32_000)
        XCTAssertNoThrow(try thread([.init(id: "2", role: "assistant", text: full)]).validated(expectedID: nil))
        XCTAssertThrowsError(try thread([.init(id: "2", role: "assistant", text: full + "a")]).validated(expectedID: nil))
    }

    func testAssistantMarkdownAndPrivateSuggestionMarker() throws {
        let raw = #"""
        # Informe

        Texto **importante**.

        - Primera prueba
        - Segunda prueba

        | Estado | Resultado |
        |---|---|
        | Chat | ✅ |

        <!--isycode-next:["Sigue","Prueba","Revisa"]-->
        """#
        let safe = try IDEThread(id: "a", state: "completed", messages: [
            .init(id: "1", role: "assistant", text: raw)
        ]).validated(expectedID: "a")
        XCTAssertTrue(safe.messages[0].text.contains("# Informe"))
        XCTAssertTrue(safe.messages[0].text.contains("- Primera prueba"))
        XCTAssertFalse(safe.messages[0].text.contains("isycode-next"))
        XCTAssertEqual(ChatMarkdownParser.parse(safe.messages[0].text), [
            .heading(level: 1, text: "Informe"),
            .paragraph("Texto **importante**."),
            .bullet(indent: 0, text: "Primera prueba"),
            .bullet(indent: 0, text: "Segunda prueba"),
            .table(["| Estado | Resultado |", "|---|---|", "| Chat | ✅ |"])
        ])
    }
}

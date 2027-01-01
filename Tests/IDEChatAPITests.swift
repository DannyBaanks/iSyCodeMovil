import XCTest
@testable import IysCodeMovilCore

final class IDEChatAPITests: XCTestCase {
    func testMessageValidation() {
        for text in [" ", "/run", " !sh", "lee @archivo", "\0", String(repeating: "🙂", count: 4001)] {
            XCTAssertFalse(MobileHostAPI.isValidIDEMessage(text))
        }
        XCTAssertTrue(MobileHostAPI.isValidIDEMessage("Hola, escribe a a@b.com"))
        XCTAssertTrue(MobileHostAPI.isValidIDEMessage(String(repeating: "🙂", count: 4000)))
    }

    func testInterruptedPairingCannotSendTheNewKeyToAnOldHost() throws {
        let old = MobileHostCredential(baseURL: "https://old", keyID: "1", expiresAt: "", scopes: ["client:heartbeat"])
        let new = MobileHostCredential(baseURL: "https://new", keyID: "2", expiresAt: "", scopes: ["ide:thread"])
        let record = try PairedHostSecret(credential: new, apiKey: "example").encoded()
        XCTAssertEqual(try PairedHostSecret.decode(record, for: new), "example")
        XCTAssertThrowsError(try PairedHostSecret.decode(record, for: old))
        XCTAssertThrowsError(try PairedHostSecret.decode("legacy", for: new))
        XCTAssertEqual(try PairedHostSecret.decode("legacy", for: old), "legacy")
    }

    func testHTTPRequiresLoopback() {
        let api = MobileHostAPI()
        XCTAssertNoThrow(try api.normalizedBaseURL("http://127.0.0.1:8766"))
        XCTAssertThrowsError(try api.normalizedBaseURL("http://127.example.org"))
        XCTAssertThrowsError(try api.normalizedBaseURL("https://"))
        XCTAssertThrowsError(try api.normalizedBaseURL("https://host/path%2Fother"))
    }
}

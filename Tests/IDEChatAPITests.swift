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

    func testHTTPRequiresLoopback() {
        let api = MobileHostAPI()
        XCTAssertNoThrow(try api.normalizedBaseURL("http://127.0.0.1:8766"))
        XCTAssertThrowsError(try api.normalizedBaseURL("http://127.example.org"))
        XCTAssertThrowsError(try api.normalizedBaseURL("https://"))
        XCTAssertThrowsError(try api.normalizedBaseURL("https://host/path%2Fother"))
    }
}

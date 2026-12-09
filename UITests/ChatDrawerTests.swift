import XCTest
import UIKit

final class ChatDrawerTests: XCTestCase {
    @MainActor
    func testDrawerPreservesUnsentDraft() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The compact drawer is an iPhone layout.")
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launchArguments = ["--readme-screenshot=assistant"]
        app.launch()

        let composer = app.descendants(matching: .any)["chat-landing-input"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 12))
        composer.tap()
        let draft = "Borrador local"
        composer.typeText(draft)
        XCTAssertEqual(composer.value as? String, draft)
        attachScreen(app, named: "01-borrador")

        let open = app.buttons["chat-open-sidebar"]
        XCTAssertTrue(open.isHittable)
        open.tap()
        let newConversation = app.buttons["sidebar-new-conversation"]
        XCTAssertTrue(newConversation.waitForExistence(timeout: 5))
        XCTAssertTrue(newConversation.isHittable)
        attachScreen(app, named: "02-menu-abierto")

        let close = app.buttons["Cerrar barra lateral"]
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertTrue(open.isHittable)
        XCTAssertFalse(newConversation.isHittable)
        XCTAssertEqual(composer.value as? String, draft)
        attachScreen(app, named: "03-borrador-recuperado")
        #else
        throw XCTSkip("This test runs only on an iPhone simulator.")
        #endif
    }

    @MainActor
    func testHistorySearchFindsConversation() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = XCUIApplication()
        app.launchArguments = ["--readme-screenshot=chat"]
        app.launch()

        let sidebar = app.buttons["chat-open-sidebar"]
        XCTAssertTrue(sidebar.waitForExistence(timeout: 12))
        sidebar.tap()
        let search = app.textFields["sidebar-history-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["sidebar-conversation-readme-session-1"].exists)

        search.tap()
        search.typeText("explorar")
        XCTAssertTrue(app.buttons["sidebar-conversation-readme-session-3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["sidebar-conversation-readme-session-1"].exists)
        #else
        throw XCTSkip("This test runs only on an iPhone simulator.")
        #endif
    }

    @MainActor
    func testChangeProviderFromModelPicker() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--readme-screenshot=chat"]
        app.launch()

        let model = app.buttons["chat-model-picker"]
        XCTAssertTrue(model.waitForExistence(timeout: 12))
        model.tap()
        let changeProvider = app.buttons["model-picker-change-provider"]
        XCTAssertTrue(changeProvider.waitForExistence(timeout: 5))
        changeProvider.tap()

        let cloud = app.buttons["runtime-track-connected"]
        XCTAssertTrue(cloud.waitForExistence(timeout: 5))
        cloud.tap()

        let chooseProvider = app.buttons["runtime-choose-provider"]
        XCTAssertTrue(chooseProvider.waitForExistence(timeout: 5))
        chooseProvider.tap()
        let chatGPT = app.buttons["runtime-provider-chatgpt-oauth"]
        XCTAssertTrue(chatGPT.waitForExistence(timeout: 5))
        chatGPT.tap()
        XCTAssertTrue(app.staticTexts["Iniciar sesión con ChatGPT"].waitForExistence(timeout: 5))
        #else
        throw XCTSkip("This test runs only on an iOS simulator.")
        #endif
    }

    @MainActor
    private func attachScreen(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

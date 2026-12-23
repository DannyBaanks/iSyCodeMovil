import XCTest
@testable import IysCodeMovilCore

final class ConnectorsAndComputersTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "connectors-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: Activity in plain words

    func testActivityShowsTheCommandNotTheScript() throws {
        let item = try XCTUnwrap(ISyMCPActivity(json: [
            "ts": "2026-12-23T03:00:00Z", "action": "shell_exec", "decision": "allow",
            "command": "set -e\numask 077\ncd /home/x && git status --short"
        ]))
        XCTAssertEqual(item.text, "Un agente pudo usar la terminal")
        XCTAssertEqual(item.command, "git status --short")
        let denied = try XCTUnwrap(ISyMCPActivity(json: ["ts": "1", "action": "tui.spawn", "decision": "deny"]))
        XCTAssertEqual(denied.text, "No se permitió usar una consola de agente")
    }

    func testActivityGroupsEqualNeighbours() {
        let rows = ["shell_exec", "shell.start", "phone pair", "shell_exec"].enumerated().compactMap { index, action in
            ISyMCPActivity(json: ["ts": "\(index)", "action": action, "decision": "allow"])
        }
        let grouped = ISyMCPActivity.grouped(rows)
        XCTAssertEqual(grouped.map(\.headline), ["Un agente pudo usar la terminal · 2 veces", "Se emparejó un iPhone", "Un agente pudo usar la terminal"])
    }

    // MARK: Addresses and permission card

    func testTypedAddressTriesHTTPSFirst() {
        XCTAssertEqual(ISyMCPStore.addresses(for: "100.101.102.103").map(\.absoluteString),
                       ["https://100.101.102.103:8797", "http://100.101.102.103:8797"])
        XCTAssertEqual(ISyMCPStore.addresses(for: "http://pc.ts.net:9000").map(\.absoluteString), ["http://pc.ts.net:9000"])
        XCTAssertEqual(ISyMCPStore.addresses(for: "  "), [])
    }

    func testPermissionShowsTheCommandAlone() {
        XCTAssertEqual(HumanConfirmationFormatter.singleValue("command=uptime", key: "command"), "uptime")
        XCTAssertEqual(HumanConfirmationFormatter.singleValue("command=ls -la, src", key: "command"), "ls -la, src")
        // A second argument is never hidden behind the first.
        XCTAssertNil(HumanConfirmationFormatter.singleValue("command=ls, cwd=/etc", key: "command"))
        XCTAssertNil(HumanConfirmationFormatter.singleValue("path=/etc", key: "command"))
    }

    func testRecognizesADenialSavedByAnyVersion() {
        XCTAssertTrue(PermissionDenial.isDenial(PermissionDenial.message))
        XCTAssertTrue(PermissionDenial.isDenial("Permission denied by user"))
        XCTAssertFalse(PermissionDenial.isDenial("Permission denied: /etc/shadow"))
        XCTAssertFalse(PermissionDenial.isDenial(nil))
    }

    func testRestoringTheSavedModelAsksForNothing() {
        XCTAssertTrue(RuntimeReadinessState.checking.needsNoChoice)
        XCTAssertFalse(RuntimeReadinessState.checking.isUsableForChat)
        XCTAssertFalse(RuntimeReadinessState.needsKey.needsNoChoice)
    }

    // MARK: One "Agregar computadora" for every link

    func testDetectsISyMCPLinkWithServerAndCode() throws {
        let link = "iyscodemovil://isymcp?server=http%3A%2F%2F100.101.102.103%3A8797&code=ABCD-EFGH"
        let parsed = try XCTUnwrap(ISyMCPPairingLink.parse(link))
        XCTAssertEqual(parsed.server, "http://100.101.102.103:8797")
        XCTAssertEqual(parsed.code, "ABCD-EFGH")
        XCTAssertEqual(ComputerLinkKind.detect(link), .isymcp(server: parsed.server, code: parsed.code))
    }

    func testRejectsISyMCPLinkWithoutCodeOrWithBadServer() {
        XCTAssertNil(ISyMCPPairingLink.parse("iyscodemovil://isymcp?server=http%3A%2F%2F100.64.0.1%3A8797"))
        XCTAssertNil(ISyMCPPairingLink.parse("iyscodemovil://isymcp?server=file%3A%2F%2F%2Fetc&code=ABCD"))
        XCTAssertNil(ISyMCPPairingLink.parse("https://isymcp?server=http%3A%2F%2F100.64.0.1&code=ABCD"))
    }

    func testDetectsAgentLinksAndIgnoresOtherText() {
        let openCode = "iyscodemovil://pair?host=192.168.1.5&port=4096&username=opencode&password=secret&directory=%2Ftmp"
        XCTAssertEqual(ComputerLinkKind.detect(openCode), .agent(.opencode))
        XCTAssertNil(ComputerLinkKind.detect("hola"))
        XCTAssertNil(ComputerLinkKind.detect("https://example.com"))
        XCTAssertNil(ComputerLinkKind.detect("   "))
    }

    func testComputerNamesPreferTheOneThePersonChose() {
        XCTAssertEqual(ComputerNames.display(id: "isymcp", reported: "danny-pc", fallback: "Tu computadora", defaults: defaults), "danny-pc")
        ComputerNames.setName("Laptop de Daniel", for: "isymcp", defaults: defaults)
        XCTAssertEqual(ComputerNames.display(id: "isymcp", reported: "danny-pc", fallback: "Tu computadora", defaults: defaults), "Laptop de Daniel")
        ComputerNames.setName("  ", for: "isymcp", defaults: defaults)
        XCTAssertEqual(ComputerNames.display(id: "isymcp", reported: nil, fallback: "Tu computadora", defaults: defaults), "Tu computadora")
    }

    func testStoredComputerFolderName() {
        let link = StoredComputerLink(kind: .codex, host: "100.64.0.1", port: 9000, directory: "/home/danny/Development/isymcp/")
        XCTAssertEqual(link.folderName, "isymcp")
        XCTAssertNil(StoredComputerLink(kind: .opencode, host: "h", port: 1, directory: "remote").folderName)
    }

    func testRelativeAgo() {
        let now = Date()
        XCTAssertEqual(RelativeAgo.text(since: now.addingTimeInterval(-5), now: now), "hace 5 s")
        XCTAssertEqual(RelativeAgo.text(since: now.addingTimeInterval(-7_200), now: now), "hace 2 h")
    }

    // MARK: Conectores: what the model may see

    private func tool(_ name: String, everyTime: Bool = false) -> AgentTool {
        AgentTool(name: name, description: name, properties: [:], capabilities: .init(isDestructive: true, requiresApprovalEveryTime: everyTime))
    }

    func testConnectorOfEachKindOfTool() {
        XCTAssertEqual(ToolPolicy.connectorID(for: "gmail.read.inbox"), ToolPolicy.googleID)
        XCTAssertEqual(ToolPolicy.connectorID(for: "isymcp_shell_exec"), ToolPolicy.computerID)
        XCTAssertEqual(ToolPolicy.connectorID(for: "notifications.schedule"), ToolPolicy.iphoneID)
        XCTAssertEqual(ToolPolicy.connectorID(for: "mcp_linear__create_issue"), "mcp:linear")
        XCTAssertNil(ToolPolicy.connectorID(for: "read_file"))
    }

    func testConnectorOffInConversationHidesItsToolsOnlyThere() {
        let tools = [tool("gmail.read.inbox"), tool("read_file"), tool("isymcp_shell_exec")]
        ToolPolicy.setConnectorEnabled(false, ToolPolicy.googleID, conversationID: "chat-1", defaults: defaults)
        XCTAssertEqual(ToolPolicy.filter(tools, conversationID: "chat-1", defaults: defaults).map(\.name), ["read_file", "isymcp_shell_exec"])
        XCTAssertEqual(ToolPolicy.filter(tools, conversationID: "chat-2", defaults: defaults).count, 3)
        XCTAssertTrue(ToolPolicy.isBlocked("gmail.read.inbox", conversationID: "chat-1", defaults: defaults))
    }

    func testConnectorOffEverywhereWinsOverTheConversation() {
        ToolPolicy.setConnectorEnabled(false, ToolPolicy.computerID, defaults: defaults)
        ToolPolicy.setConnectorEnabled(true, ToolPolicy.computerID, conversationID: "chat-1", defaults: defaults)
        XCTAssertTrue(ToolPolicy.isBlocked("isymcp_shell_exec", conversationID: "chat-1", defaults: defaults))
    }

    func testToolSetToNoIsBlockedAndAlwaysSkipsTheCardUnlessItAsksEveryTime() {
        ToolPolicy.setChoice(.never, for: "isymcp_shell_exec", defaults: defaults)
        XCTAssertTrue(ToolPolicy.isBlocked("isymcp_shell_exec", conversationID: nil, defaults: defaults))

        ToolPolicy.setChoice(.always, for: "mcp_linear__create_issue", defaults: defaults)
        ToolPolicy.setChoice(.always, for: "isymcp_respond_task", defaults: defaults)
        let allowed = ToolPolicy.alwaysAllowed(in: [tool("mcp_linear__create_issue"), tool("isymcp_respond_task", everyTime: true)], defaults: defaults)
        XCTAssertEqual(allowed, ["mcp_linear__create_issue"])
        XCTAssertEqual(ToolPolicy.alwaysAllowedToolNames(defaults: defaults), ["isymcp_respond_task", "mcp_linear__create_issue"])

        ToolPolicy.setChoice(.ask, for: "mcp_linear__create_issue", defaults: defaults)
        XCTAssertEqual(ToolPolicy.choice(for: "mcp_linear__create_issue", defaults: defaults), .ask)
    }

    func testMCPToolNamesRoundTrip() {
        let slug = MCPToolNaming.slug(from: "Linear (oficial)")
        XCTAssertEqual(slug, "linear_oficial")
        let name = MCPToolNaming.toolName(connectorSlug: slug, tool: "create issue/v2")
        XCTAssertEqual(name, "mcp_linear_oficial__create_issue_v2")
        XCTAssertEqual(MCPToolNaming.connectorSlug(fromToolName: name), slug)
        XCTAssertLessThanOrEqual(MCPToolNaming.toolName(connectorSlug: slug, tool: String(repeating: "x", count: 100)).count, 64)
    }

    // MARK: MCP over HTTP

    func testReadsResponseFromEventStream() throws {
        let stream = "event: message\r\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\"}\r\n\r\ndata: {\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{\"tools\":[]}}\n\n"
        let message = try MCPRemoteClient.message(withID: 3, in: Data(stream.utf8), contentType: "text/event-stream")
        XCTAssertNotNil(message["result"])
        XCTAssertThrowsError(try MCPRemoteClient.message(withID: 9, in: Data(stream.utf8), contentType: "text/event-stream"))
    }

    func testReadsPlainJSONResponse() throws {
        let body = #"{"jsonrpc":"2.0","id":"1","result":{"protocolVersion":"2025-06-18"}}"#
        let message = try MCPRemoteClient.message(withID: 1, in: Data(body.utf8), contentType: "application/json")
        XCTAssertEqual((message["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")
    }

    func testToolResultTextAndResourceMetadataHeader() {
        let text = MCPRemoteClient.text(from: ["content": [["type": "text", "text": "hola"], ["type": "image", "mimeType": "image/png"]]])
        XCTAssertEqual(text, "hola\n[imagen image/png]")
        XCTAssertEqual(
            MCPRemoteClient.resourceMetadata(fromAuthenticate: #"Bearer error="invalid_token", resource_metadata="https://mcp.x.com/.well-known/oauth-protected-resource""#),
            "https://mcp.x.com/.well-known/oauth-protected-resource"
        )
    }

    func testParsesToolListEntryWithAnnotationsAndTypes() throws {
        let info = try XCTUnwrap(MCPToolInfo(json: [
            "name": "create_issue",
            "description": "Crea un issue",
            "annotations": ["readOnlyHint": false],
            "inputSchema": [
                "type": "object",
                "properties": ["title": ["type": "string"], "priority": ["type": "integer"], "labels": ["type": "array"]],
                "required": ["title"]
            ]
        ]))
        XCTAssertFalse(info.readOnly)
        XCTAssertEqual(info.params.first(where: { $0.name == "title" })?.required, true)
        let typed = info.typedArguments(["title": "Bug", "priority": "2", "labels": "[\"a\"]"])
        XCTAssertEqual(typed["priority"] as? Int, 2)
        XCTAssertEqual(typed["labels"] as? [String], ["a"])
    }

    func testOAuthDiscoveryCandidatesAndFormBody() throws {
        let server = try XCTUnwrap(URL(string: "https://mcp.example.com/v1/mcp"))
        let candidates = MCPOAuth.protectedResourceCandidates(serverURL: server, hinted: nil).map(\.absoluteString)
        XCTAssertEqual(candidates, [
            "https://mcp.example.com/.well-known/oauth-protected-resource/v1/mcp",
            "https://mcp.example.com/.well-known/oauth-protected-resource"
        ])
        let body = String(decoding: MCPOAuth.formBody(["code": "a b&c", "grant_type": "authorization_code"]), as: UTF8.self)
        XCTAssertEqual(body, "code=a%20b%26c&grant_type=authorization_code")
    }

    // MARK: The computer's own tools and requests

    func testComputerToolNamesAndTypedArguments() throws {
        let tool = try XCTUnwrap(ISyMCPRemoteTool(json: [
            "action": "shell.exec", "title": "Correr un comando", "family": "shell", "risk": "change",
            "description": "bash", "params": [["name": "command", "type": "string", "required": true], ["name": "timeout_ms", "type": "number"]]
        ]))
        XCTAssertEqual(tool.toolName, "isymcp_shell_exec")
        XCTAssertTrue(tool.changesSomething)
        XCTAssertEqual(ToolPolicy.connectorID(for: tool.toolName), ToolPolicy.computerID)
        let typed = tool.typedArguments(["command": "git status", "timeout_ms": "5000"])
        XCTAssertEqual(typed["timeout_ms"] as? Int, 5000)
        XCTAssertEqual(typed["command"] as? String, "git status")
    }

    func testPendingRequestReadsAsPlainSpanish() throws {
        let request = try XCTUnwrap(ISyMCPPendingRequest(json: [
            "ts": "2026-12-22T01:00:00.000Z", "cap": "host_shell", "action": "shell_exec", "agent": "claude", "command": "npm test"
        ]))
        XCTAssertEqual(request.headline, "Claude pidió usar la terminal")
        XCTAssertNotNil(request.date)
        XCTAssertNil(ISyMCPPendingRequest(json: ["ts": "x"]))
        let spawn = try XCTUnwrap(ISyMCPPendingRequest(json: ["cap": "agent_spawn", "action": "tui.spawn"]))
        XCTAssertEqual(spawn.headline, "Un agente pidió abrir una consola de agente")
    }
}

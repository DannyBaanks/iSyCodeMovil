import XCTest
@testable import IysCodeMovilCore

final class IDELinkTests: XCTestCase {
    private func link(_ server: String, _ code: String = "012345") -> IDELink? {
        let server = server.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        return IDELink.parse("iyscodemovil://ide?server=\(server)&code=\(code)")
    }

    func testOnlyAPrivateTailscaleAddressPairs() {
        XCTAssertEqual(link("https://pc.red.ts.net:10446")?.server.absoluteString, "https://pc.red.ts.net:10446")
        XCTAssertEqual(link("https://pc.red.ts.net")?.code, "012345")
        for bad in ["http://pc.red.ts.net", "https://pc.red.ts.net.malo.com", "https://malo.com", "https://u:p@pc.red.ts.net",
                    "https://pc.red.ts.net/otra", "https://pc.red.ts.net?x=1", "https://ts.net", "https://red.ts.net", "https://..red.ts.net",
                    "https://pc.red.ts.net@malo.com", "https://100.64.0.1", "ftp://pc.red.ts.net", ""] {
            XCTAssertNil(link(bad), bad)
        }
        for bad in ["12345", "1234567", "12345a", "١٢٣٤٥٦", ""] { XCTAssertNil(link("https://pc.red.ts.net", bad), bad) }
        XCTAssertNil(IDELink.parse("iyscodemovil://ide?server=https%3A%2F%2Fpc.red.ts.net&code=123456&code=654321"))
        XCTAssertNil(IDELink.parse("iyscodemovil://pair?server=https%3A%2F%2Fpc.red.ts.net&code=123456"))
    }

    func testTheAddressAsThePersonTypesIt() {
        XCTAssertEqual(IDELink.address(" PC.Red.ts.net ")?.absoluteString, "https://pc.red.ts.net")
        XCTAssertEqual(IDELink.address("pc.red.ts.net:10447")?.port, 10447)
        XCTAssertNil(IDELink.address("mi pc"))
        XCTAssertNil(IDELink.address("pc.red.ts.net:0"))
    }

    private func picture(_ json: String) throws -> IDEPicture { try JSONDecoder().decode(IDEPicture.self, from: Data(json.utf8)) }

    func testTheConversationFollowsOnlyWhatChanged() throws {
        var chat = IDEConversation()
        XCTAssertTrue(chat.apply(try picture(#"{"rev":"a-1","title":"T","status":"running","order":["m1","t.0"],"blocks":[{"id":"m1","kind":"user","text":"hola","files":[],"when":""},{"id":"t.0","kind":"text","text":"ho"}]}"#)))
        XCTAssertTrue(chat.isBusy)
        XCTAssertTrue(chat.apply(try picture(#"{"rev":"a-2","status":"completed","order":["m1","t.0","t.1"],"blocks":[{"id":"t.0","kind":"text","text":"hola"},{"id":"t.1","kind":"tool","name":"edit","title":"Editar","state":"ok","seconds":1}]}"#)))
        XCTAssertEqual(chat.blocks.map(\.text), ["hola", "hola", ""])
        XCTAssertEqual(chat.title, "T")
        XCTAssertFalse(chat.isBusy)
        XCTAssertTrue(chat.apply(try picture(#"{"rev":"a-2","same":true}"#)))
        XCTAssertEqual(chat.blocks.count, 3)
        // A block that was never received: start again instead of showing a hole.
        XCTAssertFalse(chat.apply(try picture(#"{"rev":"a-9","order":["m1","zz"],"blocks":[]}"#)))
        XCTAssertEqual(chat, IDEConversation())
    }

    func testPatches() {
        let patch = """
        diff --git a/uno.py b/uno.py
        index 1..2 100644
        --- a/uno.py
        +++ b/uno.py
        @@ -1,3 +1,3 @@ def a():
         a
        --- viejo
        +++ nuevo
         c
        diff --git a/dos.txt b/dos.txt
        new file mode 100644
        --- /dev/null
        +++ b/dos.txt
        @@ -0,0 +1 @@
        +hola
        \\ No newline at end of file
        """
        let files = PatchFile.parse(patch)
        XCTAssertEqual(files.map(\.name), ["uno.py", "dos.txt"])
        XCTAssertEqual(files[0].lines.map(\.text), ["@@ -1,3 +1,3 @@ def a():", "a", "-- viejo", "++ nuevo", "c"])
        XCTAssertEqual(files[0].lines.map(\.number), [nil, 1, 2, 2, 3])
        XCTAssertEqual([files[0].added, files[0].removed, files[1].added], [1, 1, 1])
        let edit = PatchFile.parse("@@ -4,2 +4,2 @@\n-x\n+y\n z")
        XCTAssertEqual(edit.count, 1)
        XCTAssertEqual(edit[0].name, "")
        XCTAssertEqual(edit[0].lines.map(\.kind), [.hunk, .delete, .add, .context])
        XCTAssertEqual(PatchFile.parse(""), [])
        XCTAssertEqual(PatchFile.parse("--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b\n--- a/y\n+++ b/y\n@@ -1 +1 @@\n-c\n+d").map(\.name), ["x", "y"])
    }

    func testCodeColors() {
        func pieces(_ code: String, _ language: String) -> [String] {
            let text = Array(code.unicodeScalars)
            return CodeTokens.scan(code, language: language).map { "\($0.kind) \(String(String.UnicodeScalarView(text[$0.range])))" }
        }
        XCTAssertEqual(pieces("let x = \"é \\\" // no\" // sí", "swift"), ["keyword let", "string \"é \\\" // no\"", "comment // sí"])
        XCTAssertEqual(pieces("x = '''a\n# b''' # c", "python"), ["string '''a\n# b'''", "comment # c"])
        XCTAssertEqual(pieces("curl http://a#b", "bash"), [])
        XCTAssertEqual(pieces("\"\\", "c"), ["string \"\\"])
        XCTAssertEqual(pieces("let a = 1", "no existe"), [])
        XCTAssertEqual(pieces(String(repeating: "let ", count: 6000), "swift"), [])
    }
}

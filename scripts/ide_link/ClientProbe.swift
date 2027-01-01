import Foundation

/// The phone's real client against the IDE's real service. `test_ide_link.py` plays the person at the PC.
@main struct IDELinkProbe {
    static func tell(_ words: String) -> String {
        print(words)
        fflush(stdout)
        return readLine() ?? ""
    }

    static func until(_ what: String, _ check: () async throws -> Bool) async throws {
        for _ in 0..<80 {
            if try await check() { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        fatalError("No pasó: \(what)")
    }

    static func main() async throws {
        let server = URL(string: CommandLine.arguments[1])!

        // A wrong code first, then the good one; the same code does not pair twice.
        let code = tell("code")
        do {
            _ = try await IDEClient.pair(server: server, code: code == "000000" ? "000001" : "000000", deviceName: "iPhone")
            fatalError("Un código equivocado entró")
        } catch IDEError.said(401, let text) { precondition(text.contains("código")) }
        let pairing = try await IDEClient.pair(server: server, code: code, deviceName: "iPhone de prueba")
        precondition(pairing.sharesEverything && !pairing.computer.isEmpty)
        do {
            _ = try await IDEClient.pair(server: server, code: code, deviceName: "otro")
            fatalError("El código sirvió dos veces")
        } catch IDEError.said(410, _) {}
        let client = IDEClient(server: server, token: pairing.token)

        // Everything that is open on the PC, and a notice as soon as it changes.
        let home = try await client.home()
        precondition(home.folders.count == 2 && home.scope == "todo")
        let folder = home.folders.first { $0.current }!
        async let news = client.home(since: home.rev, wait: 20)
        let chat = try await client.start(folder: folder.id, text: "Hola & adiós = ¿100%? ñ 🙂", provider: "", model: "")
        let later = try await news
        precondition(later.rev != home.rev && later.chats.contains { $0.id == chat })

        // The running turn, as it grows.
        _ = tell("live " + chat)
        var conversation = IDEConversation()
        try await until("la respuesta a medias") {
            _ = conversation.apply(try await client.picture(chat, since: conversation.rev, wait: 2))
            return conversation.blocks.last?.text == "Voy por" && conversation.isBusy
        }
        precondition(conversation.blocks.first?.text == "Hola & adiós = ¿100%? ñ 🙂")
        _ = tell("grow")
        try await until("lo que siguió") {
            _ = conversation.apply(try await client.picture(chat, since: conversation.rev, wait: 2))
            return conversation.approvals.count == 1 && conversation.status == "waiting"
        }
        precondition(conversation.blocks.contains { $0.kind == "tool" && $0.state == "running" })
        let question = conversation.approvals[0]
        precondition(question.whole && question.detail.contains("+nuevo"))
        try await client.answer(question.id, approve: true)
        do {
            try await client.answer(question.id, approve: true)
            fatalError("Se contestó dos veces")
        } catch IDEError.said(410, _) {}
        try await client.stop(chat)
        try await client.send(chat, text: "Delega la revisión", provider: "jefe", model: "gus/v1", gus: true)
        let jobs = try await client.gusTasks(folder.id)
        precondition(jobs.tasks.isEmpty)
        do {
            try await client.answer("gus1", approve: true)
            fatalError("Se delegó sin modelo")
        } catch IDEError.said(422, _) {}
        try await client.delegate("gus1", provider: "equipo", model: "dev/v3")
        do {
            try await client.delegate("gus1", provider: "equipo", model: "dev/v3")
            fatalError("Se reutilizó la selección")
        } catch IDEError.said(410, _) {}
        try await client.stop(chat)
        try await client.rename(chat, title: "Otro título")

        // Git, for real: read, review, a stale review, commit, branch.
        var git = try await client.git(folder.id)
        precondition(git.git && git.branch == "main" && git.repo == "")
        precondition(git.changes!.map(\.path) == ["carpeta ñ/uno & dos.txt", "nuevo.py"])
        let diff = try await client.diff(folder.id, path: "carpeta ñ/uno & dos.txt")
        precondition(PatchFile.parse(diff).first?.added == 1)
        let old = try await client.review(folder.id, paths: ["nuevo.py"])
        _ = tell("touch")
        do {
            try await client.commit(folder.id, paths: old.files, message: "viejo", seen: old.seen)
            fatalError("Entró un cambio que nadie vio")
        } catch IDEError.said(409, _) {}
        let review = try await client.review(folder.id, paths: git.changes!.map(\.path))
        precondition(PatchFile.parse(review.diff).count == 2)
        try await client.commit(folder.id, paths: review.files, message: "Desde el iPhone", seen: review.seen)
        try await client.switchBranch(folder.id, name: "desde-el-cel", create: true)
        git = try await client.git(folder.id)
        precondition(git.changes!.isEmpty && git.branch == "desde-el-cel" && git.commits!.first?.title == "Desde el iPhone")
        let commit = PatchFile.parse(try await client.commitDiff(folder.id, sha: git.commits![0].sha))
        precondition(Set(commit.map(\.name)).count == 2, "\(commit.map(\.name))")

        // Files of the project, and none of its keys.
        let listing = try await client.files(folder.id, path: "")
        precondition(listing.entries.map(\.name).contains("nuevo.py") && !listing.entries.map(\.name).contains(".env"))
        let text = try await client.file(folder.id, path: "nuevo.py")
        precondition(text.text.contains("print"))
        do {
            _ = try await client.file(folder.id, path: ".env")
            fatalError("Se leyó un archivo de claves")
        } catch IDEError.said(403, _) {}

        // The person takes this phone out: nothing more comes, not even what it was waiting for.
        async let waiting = client.home(since: try await client.home().rev, wait: 20)
        _ = tell("revoke")
        do {
            _ = try await waiting
            fatalError("Un teléfono quitado siguió recibiendo")
        } catch let error as IDEError { precondition(error.needsPairing) }

        // The IDE is closed.
        _ = tell("close")
        do {
            _ = try await client.home()
            fatalError("Contestó un IDE cerrado")
        } catch IDEError.unreachable {
        } catch IDEError.said(503, _) {}   // it was still saying goodbye
        _ = tell("open")
        try await probeEngine(server, tell)
        print("bien")
    }
}

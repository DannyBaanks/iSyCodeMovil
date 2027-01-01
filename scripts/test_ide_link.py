"""Run the app's real IDE client against the IDE's real service, with real Git, on an ephemeral port.

usage: python scripts/test_ide_link.py <checkout of ISyCode>
"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def git(folder, *words):
    subprocess.run(["git", "-C", str(folder), "-c", "user.name=Prueba", "-c", "user.email=prueba@example.com", *words],
                   check=True, capture_output=True)


class Desk:
    """The window, reduced to what the phone asks of it."""

    def __init__(self, folders):
        self.folders_, self.running, self.asks = folders, {}, []
        self.modes, self.model = {}, ""

    def folders(self):
        from core.conversations import ConversationStore
        return [{"path": str(f), "label": f.name, "repo": "", "current": f == self.folders_[0], "mode": self.mode(str(f)),
                 "sessions": ConversationStore(f).list(), "running": {s for p, s in self.running if p == str(f)}} for f in self.folders_]

    def mode(self, folder):
        return self.modes.get(folder, "coder")

    def set_mode(self, folder, mode):
        self.modes[folder] = mode

    def live(self, folder, session):
        return self.running.get((folder, session))

    def present(self, name, _arguments, _result):
        return {"title": name, "summary": name}

    def approvals(self):
        return list(self.asks)

    def answer(self, identifier, approve):
        assert approve is True
        self.asks = [item for item in self.asks if item["id"] != identifier]
        return True

    def choose_delegate(self, identifier, pair):
        assert identifier == "gus1" and pair == ("equipo", "dev/v3")
        self.asks.clear()
        return True

    def send(self, folder, session, text, provider, model, files=(), *, gus=False):
        if text == "Delega la revisión":
            assert gus and (provider, model) == ("jefe", "gus/v1")
            self.asks.append({"id": "gus1", "folder": folder, "session": session, "kind": "gus_model",
                              "tool": "user.ask", "path": "", "title": "GUS", "detail": "revisa esta tarea"})
        from core.conversations import ConversationStore
        if (folder, session) in self.running:
            self.running[(folder, session)]["queued"].append(text)
            return session
        self.model = f"{provider} {model}"
        assert [(name, len(raw)) for name, raw in files] in ([], [("foto.jpg", 700_000)])
        session = session or ConversationStore(folder).create(title=text[:30])
        self.running[(folder, session)] = {"turn": "", "prompt": text, "items": [("text", ["Voy por"])], "doing": "Escribiendo",
                                           "stopping": False, "queued": []}
        return session

    def stop(self, folder, session):
        self.running.pop((folder, session))

    def rename(self, folder, session, title):
        from core.conversations import ConversationStore
        ConversationStore(folder).rename(session, title)

    def busy(self, _folder):
        return ""

    def git_changed(self, _folder):
        pass


def run(desktop):
    sys.path.insert(0, str(desktop / "ide"))
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        os.environ.update(HOME=str(tmp), ISYCODE_IDE_HOME=str(tmp / "ide"), XDG_CONFIG_HOME=str(tmp / "config"),
                          GIT_AUTHOR_NAME="Prueba", GIT_AUTHOR_EMAIL="prueba@example.com",
                          GIT_COMMITTER_NAME="Prueba", GIT_COMMITTER_EMAIL="prueba@example.com")
        from core.conversations import ConversationStore
        from core.mobile_api import MobileApi
        from core.mobile_link import MobileLink

        one, two = tmp / "uno", tmp / "dos"
        (one / "carpeta ñ").mkdir(parents=True)
        two.mkdir()
        git(one, "init", "-q", "-b", "main")
        (one / "carpeta ñ/uno & dos.txt").write_text("a\n")
        (one / ".gitignore").write_text(".isycode-ide/\n.env\n")
        git(one, "add", ".")
        git(one, "commit", "-qm", "Primero")
        (one / "carpeta ñ/uno & dos.txt").write_text("a\nb\n")
        (one / "nuevo.py").write_text("print('hola')\n")
        (one / ".env").write_text("CLAVE=1\n")

        target = tmp / "probe"
        here = ROOT / "scripts/ide_link"
        swiftc = ["swiftc", "-swift-version", "5", "-suppress-warnings", "-module-cache-path", str(tmp / "cache")]
        subprocess.run([*swiftc, "-emit-module", "-emit-library", "-static", "-module-name", "SwiftUI", "-o", str(tmp / "libSwiftUI.a"),
                        str(here / "SwiftUIStandIn.swift")], check=True, cwd=tmp)
        sources = ["Persistence/KeychainHelper.swift", "Remote/IDELink.swift", "Remote/UnifiedPatch.swift", "Remote/CodexPairing.swift",
                   "Remote/GrokPairing.swift", "UI/Models.swift", "Backend/WorkbenchBackend.swift",
                   "Backend/Remote/RemoteBackend.swift", "Backend/Remote/ISyCodeIDEBackend.swift"]
        subprocess.run([*swiftc, "-I", str(tmp), "-L", str(tmp), *[str(ROOT / "Sources" / path) for path in sources],
                        *[str(here / name) for name in ("AppStandIn.swift", "ClientProbe.swift", "EngineProbe.swift")],
                        "-lSwiftUI", "-o", str(target)], check=True)

        desk = Desk([one, two])
        link = MobileLink(MobileApi(desk), owner=None, version="prueba")
        link.start(port=0)
        port = link.port
        try:
            with subprocess.Popen([str(target), f"http://127.0.0.1:{link.port}"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  text=True) as probe:
                session = ""
                for line in probe.stdout:
                    word, _, rest = line.strip().partition(" ")
                    answer = "ok"
                    if word == "code":
                        answer = link.offer("todo")
                    elif word == "live":
                        session = rest.partition(".")[2]
                    elif word == "grow":
                        live = desk.running[(str(one), session)]
                        live["items"].append(("tool_call", {"id": "1", "tool": "edit", "arguments": {"path": "x.py", "old": "", "new": "nuevo"}}))
                        desk.asks.append({"id": "q1", "folder": str(one), "session": session, "kind": "files", "tool": "edit", "path": "x.py",
                                          "title": "Editar x.py", "detail": "@@ -0,0 +1 @@\n+nuevo"})
                        link.touch()
                    elif word == "touch":
                        (one / "nuevo.py").write_text("print('hola')\nprint('otra')\n")
                    elif word == "revoke":
                        link.revoke(link.devices.all()[0]["id"])
                    elif word in {"close", "down"}:
                        link.stop()
                    elif word == "open":
                        desk.asks.clear()
                        link.start(port)
                    elif word == "model":
                        answer = desk.model
                    elif word == "mode":
                        answer = desk.modes[str(two)]
                    elif word == "ask":
                        place = next(iter(desk.running))
                        desk.asks.append({"id": "q2", "folder": place[0], "session": place[1], "kind": "command", "tool": "bash", "path": "",
                                          "title": "Ejecutar comando", "detail": "$ ls"})
                        link.touch()
                    elif word == "answered":
                        desk.asks.clear()
                        link.touch()
                    elif word == "end":
                        place = next(iter(desk.running))
                        desk.stop(*place)
                        link.touch()
                    elif word == "up":
                        store = ConversationStore(place[0])
                        store.append_response(place[1], store.begin(place[1], "otra", "p", "m", "protocol"), "Mientras no estabas")
                        link.start(port)
                    elif word == "other":
                        session = next(row["id"] for row in ConversationStore(one).list())
                        desk.send(str(one), session, "otra cosa", "p", "m")
                        desk.asks.append({"id": "q3", "folder": str(one), "session": session, "kind": "command", "tool": "bash", "path": "",
                                          "title": "Ejecutar comando", "detail": "$ ls"})
                        link.touch()
                    elif word == "bien":
                        break
                    else:
                        raise SystemExit("El teléfono dijo: " + line)
                    print(answer, file=probe.stdin, flush=True)
                probe.stdin.close()
                assert probe.wait(timeout=20) == 0, "El cliente del teléfono falló."
        finally:
            link.stop()
    print("El cliente de la app y el servicio del IDE se entienden.")


if __name__ == "__main__":
    run(Path(sys.argv[1]).resolve())

"""Run the real Swift HTTP client against the desktop host on an ephemeral port."""
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def run(desktop):
    sys.path.insert(0, str(desktop / "ide"))
    from core.conversations import ConversationStore
    from core.mobile_share import MobileShare

    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp) / "probe"
        subprocess.run(["swiftc", "-swift-version", "5", "-module-cache-path", tmp + "/cache",
                        *[ROOT / "Sources" / path for path in (
                            "Persistence/KeychainHelper.swift", "Remote/MobileHostAPI.swift",
                            "Remote/IDEChatAPI.swift", "Remote/IDEThread.swift")],
                        ROOT / "scripts/IDEChatProbe.swift", "-o", target], check=True)
        store = ConversationStore(tmp)
        store.create_seeded([{"role": "user", "content": "privado"}])
        session = store.create()
        turn = store.begin(session, "pregunta", "p", "m", "protocol")
        store.append_response(session, turn, "hol")
        host = MobileShare(store, session)
        host.start(port=0)
        try:
            with subprocess.Popen([target, f"http://127.0.0.1:{host.port}"],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as probe:
                def advance(event, reply="ok"):
                    assert probe.stdout.readline().strip() == event
                    print(reply, file=probe.stdin, flush=True)

                try:
                    advance("ready", host.pin)
                    assert probe.stdout.readline().strip() == "waiting"
                    assert host.authorize()
                    print("ok", file=probe.stdin, flush=True)
                    assert probe.stdout.readline().strip() == "partial"
                    store.append_response(session, turn, "a")
                    store.finish(turn, "completed")
                    print("ok", file=probe.stdin, flush=True)
                    assert probe.stdout.readline().strip() == "pending"
                    key, text = host.inbox.pending()
                    assert text == "Desde el móvil"
                    assert host.inbox.decide(key, True)
                    print("ok", file=probe.stdin, flush=True)
                    assert probe.wait(timeout=15) == 0
                    assert host.inbox.pending() is None
                    assert len(store.transcript(session)) == 2
                finally:
                    probe.stdin.close()
        finally:
            host.close()


if __name__ == "__main__":
    run(Path(sys.argv[1]).resolve())

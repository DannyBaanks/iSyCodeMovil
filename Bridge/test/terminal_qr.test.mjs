import assert from "node:assert/strict";
import test from "node:test";
import { qrMatrix, terminalQr } from "../bin/terminal_qr.mjs";

test("the QR is square and has the three finder patterns", () => {
    const m = qrMatrix("iyscodemovil://pair?host=100.64.0.1&port=4096&username=iyscode&password=x&directory=%2Ftmp");
    const n = m.length;
    assert.ok(n >= 21);
    assert.ok(m.every((row) => row.length === n));
    for (const [r, c] of [[0, 0], [0, n - 7], [n - 7, 0]]) {
        assert.equal(m[r][c], true);
        assert.equal(m[r + 3][c + 3], true);
        assert.equal(m[r + 1][c + 1], false);
    }
});

test("the terminal QR packs two rows per line on a white background", () => {
    const text = "codex://pair?host=100.64.0.1&port=9000";
    const n = qrMatrix(text).length;
    const lines = terminalQr(text, 2).split("\n");
    assert.equal(lines.length, Math.ceil((n + 4) / 2));
    assert.ok(lines[0].startsWith("\x1b[47m\x1b[30m"));
});

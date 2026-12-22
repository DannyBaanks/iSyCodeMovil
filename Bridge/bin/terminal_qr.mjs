// Prints a pairing link as a QR code in the terminal, so the iPhone can scan it
// (Tus computadoras > Agregar computadora) instead of pasting the link.
import qrcode from "../vendor/qrcode-generator.mjs";

/** QR modules for `text`: true = dark. */
export function qrMatrix(text) {
    const q = qrcode(0, "M");
    q.addData(text, "Byte");
    q.make();
    const n = q.getModuleCount();
    return Array.from({ length: n }, (_, r) => Array.from({ length: n }, (_, c) => q.isDark(r, c)));
}

/**
 * Two module rows per text line with half blocks, on an explicit white background,
 * so it scans on light and dark terminals alike.
 */
export function terminalQr(text, quiet = 2) {
    const m = qrMatrix(text);
    const n = m.length;
    const dark = (r, c) => r >= 0 && c >= 0 && r < n && c < n && m[r][c];
    const lines = [];
    for (let r = -quiet; r < n + quiet; r += 2) {
        let line = "\x1b[47m\x1b[30m";
        for (let c = -quiet; c < n + quiet; c++) {
            const top = dark(r, c);
            const bottom = dark(r + 1, c);
            line += top && bottom ? "█" : top ? "▀" : bottom ? "▄" : " ";
        }
        lines.push(`${line}\x1b[0m`);
    }
    return lines.join("\n");
}

/** Prints the QR and the link. `ISYCODE_NO_QR=1` prints only the link. */
export function printPairing(link, env = process.env) {
    console.log("");
    if (env.ISYCODE_NO_QR !== "1") {
        console.log("scan it in the iPhone app (Tus computadoras > Agregar computadora):");
        console.log("");
        console.log(terminalQr(link));
        console.log("");
        console.log("or paste this link:");
    } else {
        console.log("paste this into the iPhone app:");
    }
    console.log("");
    console.log(link);
}

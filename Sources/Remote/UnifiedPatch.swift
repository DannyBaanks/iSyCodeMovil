import Foundation

/// One line of a patch, with the number that it has in the file (the new one, or the old one when it was removed).
public struct PatchLine: Equatable, Sendable, Identifiable {
    public enum Kind: Sendable { case context, add, delete, hunk }
    public let id: Int
    public let kind: Kind
    public let number: Int?
    public let text: String
}

/// A file of a unified diff. A patch that only brings its hunks (an edit of the agent) is one file without a name.
public struct PatchFile: Equatable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let lines: [PatchLine]
    public var added: Int { lines.filter { $0.kind == .add }.count }
    public var removed: Int { lines.filter { $0.kind == .delete }.count }

    public static func parse(_ patch: String) -> [PatchFile] {
        var files: [PatchFile] = []
        var name = "", lines: [PatchLine] = [], inHunk = false, old = 0, new = 0, number = 0, oldLeft = 0, newLeft = 0

        func close() {
            if !lines.isEmpty || !name.isEmpty { files.append(PatchFile(id: files.count, name: name, lines: lines)) }
            name = ""
            lines = []
            inHunk = false
        }
        func add(_ kind: PatchLine.Kind, _ at: Int?, _ text: Substring) {
            lines.append(PatchLine(id: number, kind: kind, number: at, text: String(text)))
            number += 1
        }
        for raw in patch.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            // Inside a hunk the counts say where it ends: a removed line that reads "-- a" is not a header.
            if inHunk, oldLeft > 0 || newLeft > 0 || line.hasPrefix("\\") {
                if line.hasPrefix("+") { add(.add, new, line.dropFirst()); new += 1; newLeft -= 1; continue }
                if line.hasPrefix("-") { add(.delete, old, line.dropFirst()); old += 1; oldLeft -= 1; continue }
                if line.hasPrefix("\\") { continue }
                if line.hasPrefix(" ") || line.isEmpty {
                    add(.context, new, line.dropFirst())
                    old += 1; new += 1; oldLeft -= 1; newLeft -= 1
                    continue
                }
            }
            if line.hasPrefix("diff --git ") {
                close()
                name = header(line)
            } else if line.hasPrefix("@@"), let start = starts(line) {
                inHunk = true
                (old, oldLeft, new, newLeft) = start
                add(.hunk, nil, line)
            } else if line.hasPrefix("+++ ") {
                let path = line.dropFirst(4)
                if path != "/dev/null" { name = clean(path) }
            } else if line.hasPrefix("--- ") {
                if name.isEmpty || inHunk {
                    if inHunk { close() }
                    name = clean(line.dropFirst(4))
                }
            }
        }
        close()
        return files
    }

    private static func header(_ line: Substring) -> String {
        line.range(of: " b/", options: .backwards).map { String(line[$0.upperBound...]) } ?? ""
    }

    private static func clean(_ path: Substring) -> String {
        var path = path.split(separator: "\t").first ?? path
        if path.hasPrefix("a/") || path.hasPrefix("b/") { path = path.dropFirst(2) }
        return String(path)
    }

    /// "@@ -12,7 +12,9 @@" → (12, 7, 12, 9)
    private static func starts(_ line: Substring) -> (Int, Int, Int, Int)? {
        let parts = line.split(separator: " ")
        guard parts.count >= 3, parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else { return nil }
        func pair(_ text: Substring) -> (Int, Int)? {
            let numbers = text.dropFirst().split(separator: ",")
            guard let first = numbers.first.flatMap({ Int($0) }) else { return nil }
            return (first, numbers.count > 1 ? Int(numbers[1]) ?? 1 : 1)
        }
        guard let old = pair(parts[1]), let new = pair(parts[2]) else { return nil }
        return (old.0, old.1, new.0, new.1)
    }
}

import Foundation

/// The pieces of a code snippet that are worth a color. Small on purpose: it reads the languages that
/// people see in this chat well enough, in one pass, and anything it doesn't know stays plain.
public enum CodeTokens {
    public enum Kind: Sendable, Equatable { case comment, string, keyword, number, type, added, removed }
    public struct Token: Equatable, Sendable {
        public let kind: Kind
        /// Offsets in Unicode scalars of the text.
        public let range: Range<Int>
    }

    /// Longer snippets stay plain: coloring them would be felt while scrolling.
    public static let limit = 20_000

    private struct Grammar {
        var line: [String] = ["//"]
        var block: (String, String)? = ("/*", "*/")
        var quotes: Set<Character> = ["\"", "'", "`"]
        var triple = false
        var words: Set<String> = []
        var caseless = false
        var types = true
    }

    private static func words(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }

    private static let c = words("auto break case catch class const constexpr continue default delete do else enum extern false for goto if inline int long float double char bool void namespace new nullptr operator private protected public return short signed sizeof static struct switch template this throw true try typedef typename union unsigned using virtual volatile while NULL")
    private static let grammars: [String: Grammar] = {
        let script = Grammar(words: words("abstract any as async await boolean break case catch class const constructor continue debugger declare default delete do else enum export extends false finally for from function get if implements import in instanceof interface let new null number of private protected public readonly return set static string super switch this throw true try type typeof undefined var void while yield"))
        let java = Grammar(words: words("abstract boolean break byte case catch char class const continue data default do double else enum extends false final finally float for fun if implements import in int interface is lateinit long native new null object open override package private protected public return sealed short static super suspend switch this throw throws true try val var void when while"))
        let go = Grammar(words: words("any bool break case chan const continue default defer else error fallthrough false for func go goto if import int interface map nil package range return select string struct switch true type uint var byte"))
        let rust = Grammar(quotes: ["\""], words: words("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while"))
        let zig = Grammar(block: nil, quotes: ["\"", "'"], words: words("align and anytype async await bool break catch comptime const continue defer else enum errdefer error export extern false fn for if inline null opaque or orelse packed pub return struct switch test threadlocal true try type u8 u16 u32 u64 usize i32 i64 f32 f64 undefined union unreachable usingnamespace var void volatile while"))
        let swift = Grammar(quotes: ["\""], triple: true, words: words("actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough false fileprivate final for func guard if import in indirect init inout internal is lazy let mutating nil nonisolated open operator override private protocol public repeat rethrows return self Self some static struct subscript super switch throw throws true try typealias var weak where while"))
        let python = Grammar(line: ["#"], block: nil, quotes: ["\"", "'"], triple: true, words: words("and as assert async await break case class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return self True try while with yield"))
        let shell = Grammar(line: ["#"], block: nil, quotes: ["\"", "'"], words: words("case cd do done echo elif else esac exit export fi for function if in local read return set shift source sudo then trap unset while"), types: false)
        let config = Grammar(line: ["#"], block: nil, quotes: ["\"", "'"], words: words("true false null yes no on off"), types: false)
        let sql = Grammar(line: ["--"], quotes: ["'", "\""], words: words("add all alter and as asc between by case check column constraint count create cross database default delete desc distinct drop else end exists foreign from full group having if in index inner insert into is join key left like limit not null offset on or order outer primary references returning right select set table then union unique update values view when where with"), caseless: true, types: false)
        let lua = Grammar(line: ["--"], block: ("--[[", "]]"), quotes: ["\"", "'"], words: words("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"))
        let css = Grammar(line: [], words: words("important inherit initial none auto"), types: false)
        let json = Grammar(line: [], block: nil, quotes: ["\""], words: words("true false null"), types: false)
        let markup = Grammar(line: [], block: ("<!--", "-->"), quotes: ["\"", "'"], types: false)
        return ["js": script, "javascript": script, "ts": script, "typescript": script, "jsx": script, "tsx": script, "mjs": script,
                "java": java, "kotlin": java, "kt": java, "cs": java, "csharp": java, "dart": java, "go": go, "golang": go,
                "rust": rust, "rs": rust, "zig": zig, "swift": swift, "python": python, "py": python, "gdscript": python, "gd": python,
                "bash": shell, "sh": shell, "shell": shell, "zsh": shell, "fish": shell, "console": shell, "dockerfile": shell, "makefile": shell,
                "yaml": config, "yml": config, "toml": config, "ini": config, "env": config, "conf": config,
                "sql": sql, "lua": lua, "css": css, "scss": css, "json": json, "jsonc": json, "html": markup, "xml": markup, "svg": markup,
                "c": Grammar(quotes: ["\"", "'"], words: c), "cpp": Grammar(quotes: ["\"", "'"], words: c), "c++": Grammar(quotes: ["\"", "'"], words: c),
                "h": Grammar(quotes: ["\"", "'"], words: c), "hpp": Grammar(quotes: ["\"", "'"], words: c), "objc": Grammar(quotes: ["\"", "'"], words: c)]
    }()

    public static func knows(_ language: String) -> Bool { language.lowercased() == "diff" || grammars[language.lowercased()] != nil }

    public static func scan(_ code: String, language: String) -> [Token] {
        let language = language.lowercased()
        let text = Array(code.unicodeScalars)
        guard text.count <= limit else { return [] }
        if language == "diff" || language == "patch" { return patch(text) }
        guard let grammar = grammars[language] else { return [] }

        var tokens: [Token] = [], at = 0
        func starts(_ mark: String, _ place: Int) -> Bool {
            let mark = Array(mark.unicodeScalars)
            return !mark.isEmpty && place + mark.count <= text.count && Array(text[place..<place + mark.count]) == mark
        }
        func lineEnd(_ place: Int) -> Int { text[place...].firstIndex(of: "\n") ?? text.count }
        func isWord(_ scalar: Unicode.Scalar) -> Bool { scalar == "_" || scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) }

        while at < text.count {
            let here = text[at]
            if let (open, close) = grammar.block, starts(open, at) {
                var end = at + open.unicodeScalars.count
                while end < text.count, !starts(close, end) { end += 1 }
                end = min(text.count, end + close.unicodeScalars.count)
                tokens.append(Token(kind: .comment, range: at..<end))
                at = end
            } else if grammar.line.contains(where: { starts($0, at) }),
                      here != "#" || at == 0 || text[at - 1].properties.isWhitespace {
                let end = lineEnd(at)
                tokens.append(Token(kind: .comment, range: at..<end))
                at = end
            } else if grammar.quotes.contains(Character(here)) {
                let quote = String(Character(here))
                let long = grammar.triple && starts(quote + quote + quote, at)
                var end = at + (long ? 3 : 1)
                while end < text.count {
                    if text[end] == "\\" { end += 2; continue }
                    if long ? starts(quote + quote + quote, end) : text[end] == here { end += long ? 3 : 1; break }
                    if !long, text[end] == "\n", here != "`" { break }   // an apostrophe, not a string
                    end += 1
                }
                end = min(end, text.count)
                tokens.append(Token(kind: .string, range: at..<end))
                at = end
            } else if ("0"..."9").contains(here) {
                var end = at
                while end < text.count, isWord(text[end]) || text[end] == "." { end += 1 }
                tokens.append(Token(kind: .number, range: at..<end))
                at = end
            } else if isWord(here) {
                var end = at
                while end < text.count, isWord(text[end]) { end += 1 }
                let word = String(String.UnicodeScalarView(text[at..<end]))
                if grammar.words.contains(grammar.caseless ? word.lowercased() : word) {
                    tokens.append(Token(kind: .keyword, range: at..<end))
                } else if grammar.types, ("A"..."Z").contains(here), word.count > 1, word.contains(where: \.isLowercase) {
                    tokens.append(Token(kind: .type, range: at..<end))
                }
                at = end
            } else {
                at += 1
            }
        }
        return tokens
    }

    private static func patch(_ text: [Unicode.Scalar]) -> [Token] {
        var tokens: [Token] = [], at = 0
        while at < text.count {
            let end = text[at...].firstIndex(of: "\n") ?? text.count
            switch text[at] {
            case "+" where end > at: tokens.append(Token(kind: .added, range: at..<end))
            case "-" where end > at: tokens.append(Token(kind: .removed, range: at..<end))
            case "@": tokens.append(Token(kind: .comment, range: at..<end))
            default: break
            }
            at = end + 1
        }
        return tokens
    }
}

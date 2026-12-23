import SwiftUI

/// The one place the model is shown and changed, centered in the navigation bar like the
/// Claude and ChatGPT apps ("iSyCode ⌄"). It replaces the "Configurar asistente" pill,
/// the chip under the composer and the "Modelo" rows that used to repeat it.
public struct ModelTitleButton: View {
    let title: String
    /// Shown under the title only when it asks for attention (no model yet, waiting
    /// for a permission, disconnected). Calm states stay out of the header.
    let status: String?
    let statusTint: Color?
    let action: () -> Void

    public init(title: String, status: String? = nil, statusTint: Color? = nil, action: @escaping () -> Void) {
        self.title = title
        self.status = status
        self.statusTint = statusTint
        self.action = action
    }

    public var body: some View {
        Button {
            OCHaptics.selection()
            action()
        } label: {
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundColor(OCColor.textPrimary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(OCColor.textFaint)
                        .accessibilityHidden(true)
                }
                if let status, !status.isEmpty {
                    HStack(spacing: 4) {
                        if let statusTint {
                            Circle()
                                .fill(statusTint)
                                .frame(width: 6, height: 6)
                                .accessibilityHidden(true)
                        }
                        Text(status)
                            .font(OCTypography.navSubtitle)
                            .foregroundColor(OCColor.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Cambia el modelo que responde")
        .accessibilityIdentifier("model-title-selector")
    }

    private var accessibilityText: String {
        if let status, !status.isEmpty { return "Modelo: \(title). \(status)" }
        return "Modelo: \(title)"
    }
}

/// A short, human name for whoever answers: the model's own name when there is one,
/// without the "proveedor/" prefix that API ids carry.
public enum ModelDisplayName {
    /// For the header: "Nemotron 3 Ultra". The size stays only when the name is too short
    /// to tell two models apart without it ("Gemma 3 12B").
    public static func short(_ raw: String?) -> String? {
        guard let raw, !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        var words = friendly(raw).split(separator: " ").map(String.init)
        if words.count >= 4 { words.removeAll(where: isSize) }
        return words.joined(separator: " ")
    }

    /// "nvidia/nemotron-3-ultra-550b-a55b" → "Nemotron 3 Ultra 550B". Names that already have
    /// spaces were written for people and stay as they are.
    public static func friendly(_ raw: String) -> String {
        let last = raw.split(separator: "/").last.map(String.init) ?? raw
        guard !last.contains(" ") else { return last }
        // OpenRouter variants: "modelo:free".
        let pieces = last.split(separator: ":", maxSplits: 1).map(String.init)
        var words: [String] = []
        for token in (pieces.first ?? last).split(separator: "-").map(String.init) {
            // Active experts ("a55b") only matter to whoever serves the model.
            if token.range(of: #"^a\d+(\.\d+)?b$"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            // Every chat model is instruction-tuned; "it" only adds noise.
            if token.lowercased() == "it" { continue }
            let word = displayWord(token)
            // "GPT-6", "GLM-5.3": the brand and its version read as one word.
            if let previous = words.last, ["GPT", "GLM"].contains(previous), token.first?.isNumber == true {
                words[words.count - 1] = "\(previous)-\(word)"
            } else {
                words.append(word)
            }
        }
        let name = words.isEmpty ? last : words.joined(separator: " ")
        return pieces.count > 1 ? "\(name) (\(pieces[1]))" : name
    }

    private static func isSize(_ word: String) -> Bool {
        word.range(of: #"^\d+(\.\d+)?[BMT]$"#, options: .regularExpression) != nil
    }

    private static func displayWord(_ token: String) -> String {
        let known = ["gpt": "GPT", "glm": "GLM", "vl": "VL", "oss": "OSS", "ai": "AI", "xs": "XS", "minimax": "MiniMax",
                     "deepseek": "DeepSeek", "chatgpt": "ChatGPT", "vlm": "VLM"]
        if let word = known[token.lowercased()] { return word }
        // "550b", and "e4b" (effective size) in small models.
        if isSize(token.uppercased()) || token.range(of: #"^[eE]\d+[bB]$"#, options: .regularExpression) != nil {
            return token.uppercased()
        }
        return token.prefix(1).uppercased() + token.dropFirst()
    }
}

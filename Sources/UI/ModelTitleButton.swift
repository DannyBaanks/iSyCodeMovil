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
    public static func short(_ raw: String?) -> String? {
        guard let raw, !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let last = raw.split(separator: "/").last.map(String.init) ?? raw
        return last
    }
}

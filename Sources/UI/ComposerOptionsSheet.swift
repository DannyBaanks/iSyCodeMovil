import SwiftUI

struct ComposerOptionsButton: View {
    @ObservedObject var coordinator: MultimodalComposerCoordinator
    @Binding var agentMode: AgentMode
    @Binding var flowMode: Bool
    let availableModes: [AgentMode]
    let modelName: String?
    let onModelTap: () -> Void

    @State private var showSheet = false
    /// A picker can't open while the sheet is still on screen: the choice runs after it closes.
    @State private var pendingAction: (() -> Void)?

    var body: some View {
        Button {
            OCHaptics.light()
            showSheet = true
        } label: {
            Image(systemName: "plus")
                .font(.body.weight(.semibold))
                .foregroundColor(OCColor.iconPrimary)
                .frame(width: 36, height: 36)
                .background(Circle().fill(OCColor.bgLayer1))
                .overlay(Circle().stroke(OCColor.borderMuted, lineWidth: 1))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Adjuntar y opciones del chat")
        .accessibilityIdentifier("composer-plus-button")
        .sheet(isPresented: $showSheet, onDismiss: {
            let action = pendingAction
            pendingAction = nil
            action?()
        }) {
            ComposerOptionsSheet(
                agentMode: $agentMode,
                flowMode: $flowMode,
                availableModes: availableModes,
                modelName: modelName,
                onModelTap: onModelTap,
                pick: { action in
                    pendingAction = action
                    showSheet = false
                },
                coordinator: coordinator
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

private struct ComposerOptionsSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var agentMode: AgentMode
    @Binding var flowMode: Bool
    let availableModes: [AgentMode]
    let modelName: String?
    let onModelTap: () -> Void
    let pick: (@escaping () -> Void) -> Void
    let coordinator: MultimodalComposerCoordinator
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showMore = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OCSpacing.xl) {
                VStack(alignment: .leading, spacing: OCSpacing.sm) {
                    sectionTitle("Adjuntar")
                    attachTiles
                }

                VStack(alignment: .leading, spacing: OCSpacing.md) {
                    sectionTitle("Opciones del chat")
                    optionRow(title: "Proveedor y modelo", detail: modelName ?? "Elegir", symbol: "cpu") {
                        pick(onModelTap)
                    }

                    if availableModes.count > 1 {
                        Text("Modo del agente")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(OCColor.textPrimary)
                        OCFlowLayout(spacing: OCSpacing.sm, lineSpacing: OCSpacing.xs) {
                            ForEach(availableModes.filter { $0 != .custom || agentMode == .custom }) { mode in
                                Button {
                                    guard mode != agentMode else { return }
                                    OCHaptics.selection()
                                    agentMode = mode
                                } label: {
                                    HStack(spacing: OCSpacing.xs) {
                                        if agentMode == mode {
                                            Image(systemName: "checkmark").accessibilityHidden(true)
                                        }
                                        Text(mode.displayName)
                                    }
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, OCSpacing.md)
                                    .padding(.vertical, OCSpacing.xs)
                                    .background(Capsule().fill(agentMode == mode ? OCColor.agentBuildSoft : OCColor.bgLayer1))
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(agentMode == mode ? .isSelected : [])
                                .accessibilityIdentifier("composer-mode-\(mode.rawValue)")
                            }
                        }
                        Text(agentMode.description)
                            .font(.footnote)
                            .foregroundColor(OCColor.textSecondary)
                    }
                    Toggle(isOn: $flowMode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Confirmaciones automáticas (Flow)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(OCColor.textPrimary)
                            Text("Aprueba acciones de rutina durante el turno. Las acciones sensibles aún requieren permiso.")
                                .font(.caption)
                                .foregroundColor(OCColor.textSecondary)
                        }
                    }
                    .tint(IysThemePreferences.active.accent)
                    .onChange(of: flowMode) { _ in OCHaptics.selection() }
                    .animation(reduceMotion ? nil : OCMotion.expoOut(), value: flowMode)
                }

                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        OCHaptics.selection()
                        withAnimation(reduceMotion ? nil : OCMotion.smooth) { showMore.toggle() }
                    } label: {
                        HStack {
                            sectionTitle("Más herramientas")
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(OCColor.iconMuted)
                                .rotationEffect(.degrees(showMore ? 180 : 0))
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(showMore ? "Ocultar" : "Mostrar video, audio, archivos del proyecto, aprender acción y Llavero")

                    if showMore {
                        VStack(spacing: 0) {
                            optionRow(title: "Video de la Fototeca", symbol: "video") { pick { coordinator.showVideoPicker = true } }
                            optionRow(title: "Audio existente", symbol: "waveform") { pick { coordinator.showAudioImporter = true } }
                            optionRow(title: "Archivos del proyecto", symbol: "doc.text.magnifyingglass") { pick { coordinator.showWorkspaceSheet = true } }
                            optionRow(title: "Aprender una acción", symbol: "record.circle") {
                                pick { NotificationCenter.default.post(name: .openLearnActionSheet, object: nil) }
                            }
                            optionRow(title: "Llavero de contraseñas", symbol: "key.fill") {
                                pick { NotificationCenter.default.post(name: .openSecretVaultSheet, object: nil) }
                            }
                        }
                        .ocBlurReplaceTransition()
                    }
                }
            }
            .padding(.horizontal, OCSpacing.xl)
            .padding(.top, OCSpacing.xxl)
            .padding(.bottom, OCSpacing.xl)
        }
        .background(OCColor.bgDeep.ignoresSafeArea())
    }

    @ViewBuilder private var attachTiles: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading) {
                optionRow(title: "Fotos", symbol: "photo") { pick { coordinator.showPhotosPicker = true } }
                optionRow(title: "Cámara", symbol: "camera") { pick { coordinator.openCamera() } }
                optionRow(title: "Archivo", symbol: "folder") { pick { coordinator.showFileImporter = true } }
            }
        } else {
            attachmentGrid
        }
    }

    private var attachmentGrid: some View {
        HStack(spacing: OCSpacing.md) {
            attachTile("Fotos", symbol: "photo.on.rectangle.angled") { coordinator.showPhotosPicker = true }
            attachTile("Cámara", symbol: "camera") { coordinator.openCamera() }
            attachTile("Archivo", symbol: "folder") { coordinator.showFileImporter = true }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func attachTile(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            OCHaptics.light()
            pick(action)
        } label: {
            VStack(spacing: OCSpacing.sm) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundColor(IysThemePreferences.active.accent)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundColor(OCColor.textPrimary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, OCSpacing.lg)
            .background(OCColor.bgLayer1)
            .clipShape(RoundedRectangle(cornerRadius: OCRadius.r14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(OCInteractiveButtonStyle())
    }

    private func optionRow(title: String, detail: String? = nil, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            OCHaptics.light()
            action()
        } label: {
            HStack(spacing: OCSpacing.md) {
                Image(systemName: symbol)
                    .font(.subheadline)
                    .foregroundColor(OCColor.iconPrimary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(OCColor.textPrimary)
                    if let detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundColor(OCColor.textSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: OCSpacing.sm)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(OCColor.iconMuted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundColor(OCColor.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }
}

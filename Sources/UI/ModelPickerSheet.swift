import SwiftUI

// MARK: - Model Picker Sheet

/// Every model the provider publishes today. A short test marks the ones that answer, and
/// the person takes off the rest; what they take off can always come back.
public struct ModelPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: WorkbenchStore
    @ObservedObject private var catalog = ModelCatalog.shared
    @Binding var selectedModel: ModelInfo?
    let models: [ModelInfo]
    @State private var searchText = ""
    @State private var reasoningEffort: ReasoningEffort = ReasoningEffortSetting.current
    @State private var showHidden = false
    @State private var confirmTestAll = false
    @State private var testRound: Task<Void, Never>?

    /// Above this many, a round is long (and some providers charge for it): ask first.
    private static let quietRoundLimit = 30

    public init(selectedModel: Binding<ModelInfo?>, models: [ModelInfo] = []) {
        self._selectedModel = selectedModel
        self.models = models
    }

    public var body: some View {
        NavigationStack {
            Group {
                if visibleModels.isEmpty && hiddenModels.isEmpty {
                    modelEmptyState
                } else {
                    List {
                        if searchText.isEmpty, store.ide == nil { reasoningSection }
                        ForEach(providers, id: \.self) { provider in
                            providerSection(provider)
                        }
                        if !hiddenModels.isEmpty { hiddenSection }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .refreshable { await store.refreshModelCatalog() }
                }
            }
            .background(OCColor.bgDeep)
            .navigationTitle("Modelo")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar modelos")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                        .accessibilityIdentifier("model-picker-close")
                }
            }
            .confirmationDialog(
                "¿Probar \(testable.count) modelos?",
                isPresented: $confirmTestAll,
                titleVisibility: .visible
            ) {
                Button("Probar todos") { startTest(testable) }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Manda un mensaje corto a cada uno. Si tu proveedor cobra por uso, también cobra estos.")
            }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: reasoningEffort) { ReasoningEffortSetting.current = $0 }
        .task { await store.refreshModelCatalog() }
        .onDisappear { testRound?.cancel() }
    }

    // MARK: Sections

    private var reasoningSection: some View {
        Section {
            Picker("Razonamiento", selection: $reasoningEffort) {
                ForEach(ReasoningEffort.allCases, id: \.self) { effort in
                    Text(effort.displayName).tag(effort)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Razonamiento")
                .font(OCTypography.sectionLabel)
                .foregroundColor(OCColor.textFaint)
                .textCase(nil)
        } footer: {
            Text("Más razonamiento tarda más. En Auto decide el modelo.")
        }
    }

    private func providerSection(_ provider: String) -> some View {
        let rows = visibleModels.filter { $0.provider == provider }
        let canTest = rows.contains(where: isTestable)
        return Section {
            ForEach(rows) { model in
                row(model)
            }
            if canTest, searchText.isEmpty, !failedModels.isEmpty, catalog.testing.isEmpty {
                Button {
                    withAnimation { failedModels.forEach(remove) }
                } label: {
                    Label(failedModels.count == 1 ? "Quitar el que no sirve" : "Quitar los \(failedModels.count) que no sirven",
                          systemImage: "trash")
                        .font(.system(size: 14, weight: .medium))
                }
                .accessibilityIdentifier("models-remove-failed")
            }
        } header: {
            HStack {
                Text(provider)
                    .font(OCTypography.sectionLabel)
                    .foregroundColor(OCColor.textFaint)
                Spacer()
                if canTest { testButton }
            }
            .textCase(nil)
        } footer: {
            if canTest {
                Text(catalog.notice ?? "Probar manda un mensaje corto a cada modelo. Desliza uno para quitarlo.")
            }
        }
    }

    @ViewBuilder private var testButton: some View {
        if catalog.testing.isEmpty {
            Button("Probar modelos") {
                if testable.count > Self.quietRoundLimit { confirmTestAll = true } else { startTest(testable) }
            }
            .font(.system(size: 13, weight: .semibold))
            .accessibilityIdentifier("models-test-all")
        } else {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Button("Detener") { testRound?.cancel() }
                    .font(.system(size: 13, weight: .semibold))
            }
        }
    }

    private var hiddenSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showHidden) {
                ForEach(hiddenModels) { model in
                    HStack(spacing: OCSpacing.base) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.name)
                                .font(.system(size: 14))
                                .foregroundColor(OCColor.textSecondary)
                            Text(isRemoved(model) ? "Lo quitaste" : "No es para chatear")
                                .font(OCTypography.meta)
                                .foregroundColor(OCColor.textFaint)
                        }
                        Spacer()
                        if isRemoved(model) {
                            Button("Recuperar") {
                                withAnimation { catalog.restore(route: model.route, model: model.apiModelId ?? "") }
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .buttonStyle(.borderless)
                        }
                    }
                }
            } label: {
                Text("Fuera de la lista (\(hiddenModels.count))")
                    .font(.system(size: 14))
                    .foregroundColor(OCColor.textSecondary)
            }
            .accessibilityIdentifier("models-hidden")
        }
    }

    private func row(_ model: ModelInfo) -> some View {
        let isSelected = selectedModel.map { matches($0, model) } ?? false
        return ModelPickerRow(
            model: model,
            isSelected: isSelected,
            check: catalog.check(route: model.route, model: model.apiModelId ?? ""),
            isTesting: catalog.isTesting(route: model.route, model: model.apiModelId ?? "")
        ) {
            selectedModel = model
            dismiss()
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if !isSelected {
                // The app's tint would paint it white on white.
                Button("Quitar", role: .destructive) { remove(model) }.tint(OCColor.danger)
            }
            if isTestable(model) {
                Button("Probar") { startTest([model]) }.tint(OCColor.info)
            }
        }
        .contextMenu {
            if isTestable(model) {
                Button { startTest([model]) } label: { Label("Probar", systemImage: "checkmark.bubble") }
            }
            if !isSelected {
                Button(role: .destructive) { remove(model) } label: { Label("Quitar de la lista", systemImage: "trash") }
            }
        }
    }

    private var modelEmptyState: some View {
        VStack(spacing: OCSpacing.lg) {
            Image(systemName: searchText.isEmpty ? "cpu" : "magnifyingglass")
                .font(.system(size: 25, weight: .medium))
                .foregroundColor(IysThemePreferences.active.accent)
                .frame(width: 54, height: 54)
                .background(IysThemePreferences.active.accent.opacity(0.12))
                .clipShape(OCRoundedRect(OCRadius.r14))

            VStack(spacing: OCSpacing.xs) {
                Text(searchText.isEmpty ? "Lo elige tu computadora" : "Sin resultados")
                    .font(OCTypography.bodyStrong)
                    .foregroundColor(OCColor.textPrimary)
                Text(searchText.isEmpty
                    ? "Este chat usa el modelo configurado allá y no publicó otros para elegir."
                    : "Prueba con otro nombre de modelo o proveedor.")
                    .font(OCTypography.meta)
                    .foregroundColor(OCColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(OCSpacing.huge)
        .background(OCColor.bgDeep)
    }

    // MARK: Actions

    private func startTest(_ models: [ModelInfo]) {
        OCHaptics.light()
        testRound?.cancel()
        testRound = Task { await store.testModels(models) }
    }

    private func remove(_ model: ModelInfo) {
        guard let id = model.apiModelId else { return }
        catalog.remove(route: model.route, model: id)
    }

    // MARK: Lists

    private func matches(_ lhs: ModelInfo, _ rhs: ModelInfo) -> Bool {
        lhs.id == rhs.id || (lhs.apiModelId != nil && lhs.apiModelId == rhs.apiModelId
            && (lhs.route ?? lhs.provider) == (rhs.route ?? rhs.provider))
    }

    private func isRemoved(_ model: ModelInfo) -> Bool {
        catalog.isRemoved(route: model.route, model: model.apiModelId ?? "")
    }

    private func isTestable(_ model: ModelInfo) -> Bool {
        model.route != nil && model.route == store.testableProviderID
    }

    /// The model in use always shows, whatever its name or the person's list say.
    private func isHidden(_ model: ModelInfo) -> Bool {
        if let selectedModel, matches(selectedModel, model) { return false }
        return isRemoved(model) || !ModelKind.canChat(model.apiModelId ?? "")
    }

    private var candidates: [ModelInfo] {
        var all = models.filter { $0.apiModelId != nil }
        if let selectedModel, selectedModel.apiModelId != nil, !all.contains(where: { matches($0, selectedModel) }) {
            all.append(selectedModel)
        }
        if !searchText.isEmpty {
            all = all.filter { model in
                [model.name, model.provider, model.apiModelId ?? ""].contains { $0.localizedCaseInsensitiveContains(searchText) }
            }
        }
        return all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var visibleModels: [ModelInfo] { candidates.filter { !isHidden($0) } }
    private var hiddenModels: [ModelInfo] { candidates.filter(isHidden) }
    private var testable: [ModelInfo] { visibleModels.filter(isTestable) }

    private var failedModels: [ModelInfo] {
        testable.filter { model in
            if let selectedModel, matches(selectedModel, model) { return false }
            return catalog.check(route: model.route, model: model.apiModelId ?? "")?.isBroken == true
        }
    }

    /// The provider in use goes first, so its models are on screen when the sheet opens.
    private var providers: [String] {
        let names = Set(visibleModels.map(\.provider))
        return names.sorted { lhs, rhs in
            let current = selectedModel?.provider
            if (lhs == current) != (rhs == current) { return lhs == current }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
    }
}

public struct ModelPickerRow: View {
    let model: ModelInfo
    let isSelected: Bool
    let check: ModelCheck?
    let isTesting: Bool
    let onTap: () -> Void

    public init(model: ModelInfo, isSelected: Bool, check: ModelCheck? = nil, isTesting: Bool = false, onTap: @escaping () -> Void) {
        self.model = model
        self.isSelected = isSelected
        self.check = check
        self.isTesting = isTesting
        self.onTap = onTap
    }

    public var body: some View {
        Button(action: onTap) {
            HStack(spacing: OCSpacing.base) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(OCColor.textPrimary)
                    if let detail {
                        Text(detail)
                            .font(OCTypography.meta)
                            .foregroundColor(OCColor.textFaint)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: OCSpacing.xs)

                if isTesting {
                    ProgressView().controlSize(.small)
                } else if let check {
                    Text(check.badge)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(tint(for: check))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(tint(for: check).opacity(0.14)))
                }

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(OCColor.agentBuild)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Why it failed, or the exact id the provider uses.
    private var detail: String? {
        if case .failed(let reason) = check { return reason }
        if check == .slow { return "No contestó a tiempo. Puedes probarlo otra vez." }
        if model.isLocal { return "En este iPhone" }
        return model.apiModelId == model.name ? nil : model.apiModelId
    }

    private func tint(for check: ModelCheck) -> Color {
        switch check {
        case .ok: return OCColor.success
        case .chatOnly, .slow: return OCColor.warning
        case .failed: return OCColor.danger
        }
    }
}

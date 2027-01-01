import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Git of the folder of this conversation, as the IDE has it: what changed, the branches, what was
/// done and the pull requests. A commit is only made of changes that were read here first.
struct IDEGitView: View {
    enum Part: String, CaseIterable, Identifiable {
        case changes = "Cambios", branches = "Ramas", history = "Historial", pulls = "PR"
        var id: String { rawValue }
    }

    @EnvironmentObject private var store: WorkbenchStore
    @EnvironmentObject private var sessionState: ActiveSessionState
    @State private var part = Part.changes
    @State private var git: IDEGit?
    @State private var problem: String?
    @State private var loading = false
    @State private var picked: Set<String> = []
    @State private var reviewing: IDEReview?
    @State private var file: DiffPage?
    @State private var working: String?
    @State private var notice: String?
    @State private var askPush = false
    @State private var switchTo: IDEBranch?
    @State private var newBranch = false
    @State private var branchName = ""
    @State private var pulls: [IDEPull]?
    @State private var pull: IDEPull?

    private var ide: ISyCodeIDEBackend? { store.ide }
    private var folder: String? { ide?.folderOfCurrent }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("Parte", selection: $part) {
                ForEach(Part.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, OCSpacing.contentMargin)
            .padding(.bottom, OCSpacing.sm)
            content
        }
        .task(id: folder) { await load(first: true) }
        .onChange(of: sessionState.isProcessing) { busy in if !busy { Task { await load() } } }
        .onChange(of: part) { if $0 == .pulls, pulls == nil { Task { await loadPulls() } } }
        .sheet(item: $file) { DiffPageView(page: $0) }
        .sheet(item: Binding(get: { reviewing.map(ReviewBox.init) }, set: { reviewing = $0?.review })) { box in
            IDECommitSheet(review: box.review) { message in try await commit(box.review, message) }
        }
        .sheet(item: $pull) { item in
            if let ide, let folder { IDEPullView(client: ide.client, folder: folder, pull: item) }
        }
        .confirmationDialog("¿Subir a GitHub?", isPresented: $askPush, titleVisibility: .visible) {
            Button("Subir \(git?.branch ?? "")") { Task { await push() } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se sube la rama \(git?.branch ?? "") a \(git?.repo ?? ""). Otras personas con acceso la podrán ver.")
        }
        .confirmationDialog("¿Cambiar de rama?", isPresented: Binding(get: { switchTo != nil }, set: { if !$0 { switchTo = nil } }),
                            titleVisibility: .visible, presenting: switchTo) { branch in
            Button("Cambiar a \(branch.name)") { Task { await change(branch.name, create: false) } }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("Cambia los archivos de la carpeta en tu PC. Lo que no has guardado en un commit se conserva, y si estorba Git no cambia nada.")
        }
        .alert("Rama nueva", isPresented: $newBranch) {
            TextField("nombre-de-la-rama", text: $branchName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Crear") { Task { await change(branchName, create: true) } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Parte de donde estás ahora, y la carpeta se queda en ella.")
        }
    }

    private struct ReviewBox: Identifiable { let review: IDEReview; var id: String { review.seen } }

    // MARK: top

    @ViewBuilder private var header: some View {
        if let git, git.git {
            VStack(alignment: .leading, spacing: OCSpacing.sm) {
                HStack(spacing: OCSpacing.sm) {
                    Image(systemName: "arrow.triangle.branch").foregroundColor(OCColor.agentBuild).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(git.branch?.isEmpty == false ? git.branch! : "Sin rama")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(OCColor.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(position(git))
                            .font(.caption)
                            .foregroundColor(OCColor.textFaint)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if canPush(git) {
                        Button { askPush = true } label: {
                            Label(git.published == true ? "Subir" : "Publicar", systemImage: "arrow.up")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .foregroundColor(OCColor.onAccent)
                        .controlSize(.small)
                        .disabled(working != nil)
                        .accessibilityIdentifier("ide-git-push")
                    }
                }
                if let working {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(working).font(.footnote).foregroundColor(OCColor.textSecondary)
                    }
                } else if let notice {
                    Label(notice, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundColor(OCColor.success)
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundColor(OCColor.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, OCSpacing.contentMargin)
            .padding(.vertical, OCSpacing.sm)
        }
    }

    private func position(_ git: IDEGit) -> String {
        var words: [String] = []
        if let repo = git.repo, !repo.isEmpty { words.append(repo) } else { words.append("Solo en tu PC") }
        if git.published == false, git.repo?.isEmpty == false { words.append("rama sin publicar") }
        if let ahead = git.ahead, ahead > 0 { words.append(ahead == 1 ? "1 commit por subir" : "\(ahead) commits por subir") }
        if let behind = git.behind, behind > 0 { words.append(behind == 1 ? "1 por bajar" : "\(behind) por bajar") }
        if words.count == 1, git.published == true { words.append("al día") }
        return words.joined(separator: " · ")
    }

    private func canPush(_ git: IDEGit) -> Bool {
        guard git.repo?.isEmpty == false, git.branch?.isEmpty == false, git.head?.isEmpty == false else { return false }
        return git.published == false || (git.ahead ?? 0) > 0
    }

    // MARK: parts

    @ViewBuilder private var content: some View {
        if let git {
            if !git.git {
                empty("Esta carpeta no usa Git", "Inícialo en la PC para llevar aquí sus cambios.", "folder")
            } else {
                switch part {
                case .changes: changes(git)
                case .branches: branches(git)
                case .history: history(git)
                case .pulls: pullList(git)
                }
            }
        } else if let problem {
            VStack(spacing: OCSpacing.md) {
                Text(problem).font(.subheadline).foregroundColor(OCColor.textSecondary).multilineTextAlignment(.center)
                Button("Reintentar") { Task { await load(first: true) } }.buttonStyle(.bordered)
            }
            .padding(OCSpacing.huge)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("Leyendo Git…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func changes(_ git: IDEGit) -> some View {
        let rows = git.changes ?? []
        return VStack(spacing: 0) {
            if rows.isEmpty, (git.left ?? []).isEmpty {
                empty("Sin cambios", "Todo lo de esta carpeta ya está en un commit.", "checkmark.seal")
            } else {
                List {
                    Section {
                        ForEach(rows) { change in changeRow(change) }
                    } header: {
                        HStack {
                            Text(rows.count == 1 ? "1 archivo" : "\(rows.count) archivos")
                            Spacer()
                            Button(picked.count == rows.count ? "Ninguno" : "Todos") {
                                picked = picked.count == rows.count ? [] : Set(rows.map(\.path))
                            }
                            .font(.footnote)
                        }
                        .textCase(nil)
                    }
                    if let left = git.left, !left.isEmpty {
                        Section {
                            ForEach(left) { item in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.path).font(.footnote).foregroundColor(OCColor.textSecondary).lineLimit(1).truncationMode(.middle)
                                    Text(item.why).font(.caption).foregroundColor(OCColor.textFaint)
                                }
                            }
                        } header: {
                            Text("Fuera del commit").textCase(nil)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .refreshable { await load() }

                Button { Task { await review() } } label: {
                    Text(picked.isEmpty ? "Elige archivos" : "Revisar \(picked.count) y hacer commit")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                }
                .buttonStyle(.borderedProminent)
                .foregroundColor(OCColor.onAccent)
                .disabled(picked.isEmpty || working != nil)
                .padding(.horizontal, OCSpacing.contentMargin)
                .padding(.vertical, OCSpacing.sm)
                .accessibilityIdentifier("ide-git-review")
            }
        }
    }

    private func changeRow(_ change: IDEChange) -> some View {
        HStack(spacing: OCSpacing.sm) {
            Button {
                OCHaptics.selection()
                if picked.contains(change.path) { picked.remove(change.path) } else { picked.insert(change.path) }
            } label: {
                Image(systemName: picked.contains(change.path) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(picked.contains(change.path) ? OCColor.agentBuild : OCColor.iconMuted)
                    .frame(width: 36, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(picked.contains(change.path) ? "Quitar \(change.path)" : "Incluir \(change.path)")
            Button { Task { await open(change.path) } } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(change.path.split(separator: "/").last.map(String.init) ?? change.path)
                            .font(.subheadline)
                            .foregroundColor(OCColor.textPrimary)
                            .lineLimit(1)
                        Text(change.path.contains("/") ? "\(change.state) · \(change.path)" : change.state)
                            .font(.caption)
                            .foregroundColor(OCColor.textFaint)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundColor(OCColor.iconMuted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Ver el cambio")
        }
    }

    private func branches(_ git: IDEGit) -> some View {
        List {
            Section {
                Button { branchName = ""; newBranch = true } label: { Label("Rama nueva", systemImage: "plus") }
                    .disabled(working != nil)
            }
            Section {
                ForEach((git.branches ?? []).filter { !$0.remote }) { branchRow($0) }
            } header: { Text("En tu PC").textCase(nil) }
            let remote = (git.branches ?? []).filter(\.remote)
            if !remote.isEmpty {
                Section {
                    ForEach(remote) { branchRow($0) }
                } header: { Text("En GitHub").textCase(nil) }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await load() }
    }

    private func branchRow(_ branch: IDEBranch) -> some View {
        Button { if !branch.current, !branch.elsewhere, !branch.remote { switchTo = branch } } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(branch.name)
                        .font(.subheadline.weight(branch.current ? .semibold : .regular))
                        .foregroundColor(OCColor.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text([IDEText.ago(branch.when), branch.title].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundColor(OCColor.textFaint)
                        .lineLimit(1)
                    if branch.elsewhere {
                        Text("Abierta en otra carpeta de la PC").font(.caption).foregroundColor(OCColor.textSecondary)
                    }
                }
                Spacer(minLength: 4)
                if branch.current {
                    Image(systemName: "checkmark").foregroundColor(OCColor.agentBuild).accessibilityLabel("Rama actual")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working != nil)
    }

    private func history(_ git: IDEGit) -> some View {
        List(git.commits ?? []) { commit in
            Button { Task { await open(commit) } } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(commit.title).font(.subheadline).foregroundColor(OCColor.textPrimary).lineLimit(2)
                    HStack(spacing: 6) {
                        Text(String(commit.sha.prefix(7))).font(.caption.monospaced())
                        Text([commit.author, IDEText.ago(commit.when)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption)
                    }
                    .foregroundColor(OCColor.textFaint)
                    if !commit.refs.isEmpty {
                        Text(commit.refs.joined(separator: "  "))
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(OCColor.agentBuild)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await load() }
    }

    @ViewBuilder private func pullList(_ git: IDEGit) -> some View {
        if git.repo?.isEmpty != false {
            empty("Sin GitHub", "Esta carpeta no está conectada a un repositorio de GitHub.", "icloud.slash")
        } else if let pulls {
            if pulls.isEmpty {
                empty("Sin PR abiertos", "Cuando abras uno en \(git.repo ?? "GitHub") aparece aquí, con sus pruebas.", "arrow.triangle.pull")
            } else {
                List(pulls) { item in
                    Button { pull = item } label: { IDEPullRow(pull: item) }.buttonStyle(.plain)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .refreshable { await loadPulls() }
            }
        } else {
            ProgressView("Leyendo GitHub…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func empty(_ title: String, _ text: String, _ symbol: String) -> some View {
        VStack(spacing: OCSpacing.md) {
            Image(systemName: symbol).font(.system(size: 38, weight: .light)).foregroundColor(OCColor.iconMuted).accessibilityHidden(true)
            Text(title).font(.headline).foregroundColor(OCColor.textPrimary)
            Text(text).font(.subheadline).foregroundColor(OCColor.textSecondary).multilineTextAlignment(.center)
        }
        .padding(OCSpacing.huge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: work

    private func load(first: Bool = false) async {
        guard let ide, let folder, !loading else { return }
        loading = true
        defer { loading = false }
        if first { git = nil; pulls = nil; picked = [] }
        do {
            let found = try await ide.client.git(folder)
            guard self.folder == folder else { return }
            let before = Set((git?.changes ?? []).map(\.path))
            let now = Set((found.changes ?? []).map(\.path))
            // What the person took out stays out; what is new enters as the IDE suggests.
            picked = git == nil ? Set((found.changes ?? []).filter(\.chosen).map(\.path))
                : picked.intersection(now).union((found.changes ?? []).filter { $0.chosen && !before.contains($0.path) }.map(\.path))
            git = found
            problem = nil
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    private func loadPulls() async {
        guard let ide, let folder else { return }
        do {
            pulls = try await ide.client.pulls(folder).pulls
            problem = nil
        } catch is CancellationError {
        } catch {
            pulls = pulls ?? []
            problem = error.localizedDescription
        }
    }

    private func act(_ words: String, done: String?, _ action: () async throws -> Void) async {
        working = words
        notice = nil
        problem = nil
        defer { working = nil }
        do {
            try await action()
            notice = done
            OCHaptics.done()
            await load()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func open(_ path: String) async {
        guard let ide, let folder else { return }
        await peek("Leyendo el cambio…") {
            file = DiffPage(title: path.split(separator: "/").last.map(String.init) ?? path, detail: path,
                            diff: try await ide.client.diff(folder, path: path))
        }
    }

    private func open(_ commit: IDECommit) async {
        guard let ide, let folder else { return }
        await peek("Leyendo el commit…") {
            file = DiffPage(title: String(commit.sha.prefix(7)), detail: commit.title, diff: try await ide.client.commitDiff(folder, sha: commit.sha))
        }
    }

    private func peek(_ words: String, _ action: () async throws -> Void) async {
        working = words
        defer { working = nil }
        do {
            try await action()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private func review() async {
        guard let ide, let folder else { return }
        await peek("Juntando los cambios…") { reviewing = try await ide.client.review(folder, paths: picked.sorted()) }
    }

    private func commit(_ review: IDEReview, _ message: String) async throws {
        guard let ide, let folder else { throw IDEError.unreachable }
        try await ide.client.commit(folder, paths: review.files, message: message, seen: review.seen)
        picked = []
        notice = "Commit hecho en \(review.branch)."
        problem = nil
        OCHaptics.done()
        await load()
    }

    private func push() async {
        guard let ide, let folder, let branch = git?.branch, let head = git?.head else { return }
        await act("Subiendo \(branch)…", done: "\(branch) ya está en GitHub.") { try await ide.client.push(folder, branch: branch, head: head) }
    }

    private func change(_ name: String, create: Bool) async {
        guard let ide, let folder, !name.isEmpty else { return }
        await act(create ? "Creando \(name)…" : "Cambiando a \(name)…", done: "Estás en \(name).") {
            try await ide.client.switchBranch(folder, name: name, create: create)
        }
    }
}

// MARK: - Commit

/// Everything that the commit will hold, read before it is made.
struct IDECommitSheet: View {
    @Environment(\.dismiss) private var dismiss
    let review: IDEReview
    let commit: (String) async throws -> Void
    @State private var message = ""
    @State private var working = false
    @State private var problem: String?
    @FocusState private var writing: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: OCSpacing.sm) {
                    TextField("Qué hace este commit", text: $message, axis: .vertical)
                        .focused($writing)
                        .lineLimit(1...5)
                        .padding(12)
                        .background(OCColor.bgLayer1)
                        .clipShape(OCRoundedRect(OCRadius.r12))
                        .accessibilityIdentifier("ide-commit-message")
                    Text("En la rama \(review.branch), con \(review.files.count == 1 ? "1 archivo" : "\(review.files.count) archivos"). Se queda en tu PC hasta que lo subas.")
                        .font(.caption)
                        .foregroundColor(OCColor.textFaint)
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.circle").font(.footnote).foregroundColor(OCColor.danger)
                    }
                }
                .padding(OCSpacing.contentMargin)
                Divider()
                UnifiedDiffView(diff: review.diff)
            }
            .background(OCColor.bgDeep)
            .navigationTitle("Revisar y hacer commit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Commit") { Task { await send() } }
                            .fontWeight(.semibold)
                            .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("ide-commit-send")
                    }
                }
            }
        }
        .interactiveDismissDisabled(working || !message.isEmpty)
    }

    private func send() async {
        writing = false
        working = true
        defer { working = false }
        do {
            try await commit(message.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

// MARK: - Diff

struct DiffPage: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let diff: String
}

struct DiffPageView: View {
    @Environment(\.dismiss) private var dismiss
    let page: DiffPage

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(page.detail)
                    .font(.footnote)
                    .foregroundColor(OCColor.textSecondary)
                    .lineLimit(2)
                    .padding(.horizontal, OCSpacing.contentMargin)
                    .padding(.vertical, OCSpacing.sm)
                Divider()
                UnifiedDiffView(diff: page.diff)
            }
            .background(OCColor.bgDeep)
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
    }
}

/// A unified diff with its files apart, line numbers and long lines that wrap instead of hiding.
struct UnifiedDiffView: View {
    let files: [PatchFile]

    init(diff: String) { files = PatchFile.parse(diff) }

    var body: some View {
        if files.isEmpty {
            Text("Aquí no hay líneas que mostrar: cambió el nombre, los permisos o un archivo que no es de texto.")
                .font(.subheadline)
                .foregroundColor(OCColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(OCSpacing.huge)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(files) { file in
                        Section {
                            ForEach(file.lines) { PatchLineView(line: $0) }
                        } header: {
                            if !file.name.isEmpty {
                                HStack {
                                    Text(file.name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    Text("+\(file.added)").foregroundColor(OCColor.diffAddFg)
                                    Text("−\(file.removed)").foregroundColor(OCColor.diffDeleteFg)
                                }
                                .font(.caption.weight(.semibold).monospaced())
                                .foregroundColor(OCColor.textPrimary)
                                .padding(.horizontal, OCSpacing.base)
                                .padding(.vertical, 7)
                                .background(OCColor.bgLayer1)
                            }
                        }
                    }
                }
                .padding(.bottom, OCSpacing.xl)
            }
            .textSelection(.enabled)
        }
    }
}

struct PatchLineView: View {
    let line: PatchLine

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(line.number.map(String.init) ?? "")
                .font(.caption2.monospaced())
                .foregroundColor(OCColor.textFaint)
                .frame(width: 34, alignment: .trailing)
                .accessibilityHidden(true)
            Text(line.kind == .hunk ? line.text : (line.kind == .add ? "+" : line.kind == .delete ? "−" : " ") + line.text)
                .font(.caption.monospaced())
                .foregroundColor(color)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, line.kind == .hunk ? 5 : 1)
        .padding(.trailing, 6)
        .background(background)
    }

    private var color: Color {
        switch line.kind {
        case .add: return OCColor.diffAddFg
        case .delete: return OCColor.diffDeleteFg
        case .hunk: return OCColor.textFaint
        case .context: return OCColor.textPrimary
        }
    }

    private var background: Color {
        switch line.kind {
        case .add: return OCColor.diffAddBg
        case .delete: return OCColor.diffDeleteBg
        default: return .clear
        }
    }
}

// MARK: - Pull requests

struct IDEPullRow: View {
    let pull: IDEPull

    var body: some View {
        HStack(alignment: .top, spacing: OCSpacing.sm) {
            Image(systemName: IDEText.symbol(pull.ci))
                .foregroundColor(IDEText.tint(pull.ci))
                .padding(.top, 2)
                .accessibilityLabel(IDEText.checks(pull.ci))
            VStack(alignment: .leading, spacing: 2) {
                Text(pull.title).font(.subheadline).foregroundColor(OCColor.textPrimary).lineLimit(2)
                Text(["#\(pull.number)", pull.draft ? "borrador" : "", pull.head, IDEText.ago(pull.updated)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundColor(OCColor.textFaint)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct IDEPullView: View {
    @Environment(\.dismiss) private var dismiss
    let client: IDEClient
    let folder: String
    let pull: IDEPull
    @State private var detail: IDEPullDetail?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(pull.title).font(.headline).foregroundColor(OCColor.textPrimary)
                    Text("\(pull.author) · \(pull.head) → \(pull.base)").font(.footnote).foregroundColor(OCColor.textSecondary)
                    if let url = URL(string: pull.url), url.scheme == "https", url.host == "github.com" {
                        Link(destination: url) { Label("Abrir en GitHub", systemImage: "arrow.up.right.square") }
                    }
                }
                if let detail {
                    if !detail.checks.isEmpty {
                        Section {
                            ForEach(Array(detail.checks.enumerated()), id: \.offset) { _, check in
                                HStack(spacing: OCSpacing.sm) {
                                    Image(systemName: IDEText.symbol(check.state)).foregroundColor(IDEText.tint(check.state))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(check.name).font(.subheadline).foregroundColor(OCColor.textPrimary)
                                        if !check.group.isEmpty { Text(check.group).font(.caption).foregroundColor(OCColor.textFaint) }
                                    }
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityValue(IDEText.checks(check.state))
                            }
                        } header: { Text("Pruebas").textCase(nil) }
                    }
                    if !detail.body.isEmpty {
                        Section { ChatMarkdownPlain(text: detail.body) } header: { Text("Descripción").textCase(nil) }
                    }
                    if !detail.files.isEmpty {
                        Section {
                            ForEach(Array(detail.files.enumerated()), id: \.offset) { _, file in
                                HStack {
                                    Text(file.path).font(.footnote).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    Text("+\(file.additions)").foregroundColor(OCColor.diffAddFg)
                                    Text("−\(file.deletions)").foregroundColor(OCColor.diffDeleteFg)
                                }
                                .font(.caption.monospaced())
                            }
                        } header: { Text("\(detail.files.count) archivos · +\(detail.additions) −\(detail.deletions)").textCase(nil) }
                    }
                    if !detail.thread.isEmpty {
                        Section {
                            ForEach(Array(detail.thread.enumerated()), id: \.offset) { _, item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(item.author) · \(IDEText.ago(item.when))").font(.caption.weight(.semibold)).foregroundColor(OCColor.textSecondary)
                                    ChatMarkdownPlain(text: item.text)
                                }
                            }
                        } header: { Text("Conversación").textCase(nil) }
                    }
                } else if let problem {
                    Section { Label(problem, systemImage: "exclamationmark.circle").font(.footnote) }
                } else {
                    Section { HStack { Spacer(); ProgressView(); Spacer() } }
                }
            }
            .navigationTitle("PR #\(pull.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
            .task { await load() }
            .refreshable { await load() }
        }
    }

    private func load() async {
        do {
            detail = try await client.pull(folder, number: pull.number)
            problem = nil
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Words and marks of Git that several views share.
enum IDEText {
    static func ago(_ when: String) -> String { IDEDate.parse(when).map { RelativeAgo.text(since: $0) } ?? when }

    static func checks(_ state: String) -> String {
        switch state.uppercased() {
        case "SUCCESS", "OK": return "Pruebas bien"
        case "FAILURE", "ERROR", "TIMED_OUT", "ERR": return "Pruebas con fallas"
        case "PENDING", "EXPECTED", "IN_PROGRESS", "QUEUED", "WAITING", "RUN": return "Pruebas corriendo"
        default: return "Sin pruebas"
        }
    }

    static func symbol(_ state: String) -> String {
        switch checks(state) {
        case "Pruebas bien": return "checkmark.circle.fill"
        case "Pruebas con fallas": return "xmark.circle.fill"
        case "Pruebas corriendo": return "clock.fill"
        default: return "circle.dashed"
        }
    }

    static func tint(_ state: String) -> Color {
        switch checks(state) {
        case "Pruebas bien": return OCColor.success
        case "Pruebas con fallas": return OCColor.danger
        case "Pruebas corriendo": return OCColor.warning
        default: return OCColor.iconMuted
        }
    }
}

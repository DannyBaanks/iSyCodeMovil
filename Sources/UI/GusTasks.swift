import SwiftUI

struct GusModelChoice: View {
    @EnvironmentObject private var store: WorkbenchStore
    @EnvironmentObject private var session: ActiveSessionState
    let question: IDEApproval
    let client: IDEClient
    @State private var catalog: [IDEConnection] = []
    @State private var provider = ""
    @State private var model = ""
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Encargo") {
                    Text(verbatim: question.detail).textSelection(.enabled)
                }
                Section("¿Quién hace esta tarea?") {
                    Picker("Proveedor", selection: $provider) {
                        Text("Elige uno").tag("")
                        ForEach(catalog, id: \.name) { Text(verbatim: $0.name).tag($0.name) }
                    }
                    .onChange(of: provider) { _ in model = "" }
                    Picker("Modelo", selection: $model) {
                        Text("Elige uno").tag("")
                        ForEach(catalog.first { $0.name == provider }?.models ?? [], id: \.self) {
                            Text(verbatim: $0).tag($0)
                        }
                    }
                    .disabled(provider.isEmpty)
                    if !model.isEmpty { Text(verbatim: model).font(.footnote.monospaced()) }
                }
                if !error.isEmpty { Text(error).foregroundColor(OCColor.danger) }
                if !question.whole { Text("Abre el encargo completo en la PC antes de aprobarlo.") }
                Button("Aceptar y enviar") { answer(true) }
                    .disabled(!question.whole || provider.isEmpty || model.isEmpty)
                Button("Rechazar", role: .destructive) { answer(false) }
            }
            .disabled(busy)
            .navigationTitle("Delegar con GUS")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                do {
                    catalog = try await client.models().connections.filter { !$0.models.isEmpty }
                    if catalog.isEmpty { error = "Configura una conexión en la PC." }
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    private func answer(_ accept: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if accept {
                    try await client.delegate(question.id, provider: provider, model: model)
                } else {
                    try await client.answer(question.id, approve: false)
                }
                PermissionNotifier.shared.clear(requestID: question.id)
                if session.pendingPermission?.permissionRequestId == question.id { session.pendingPermission = nil }
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct GusTaskList: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Environment(\.dismiss) private var dismiss
    let ide: ISyCodeIDEBackend
    @State private var jobs: [IDEGusTasks.Job] = []
    @State private var problem = ""
    @State private var loaded = false
    private let labels = ["waiting":"Elige modelo", "running":"En curso", "queued":"En cola",
                          "done":"Entregada", "cancelled":"Detenida", "rejected":"Rechazada",
                          "failed":"Falló", "timeout":"Tiempo agotado", "budget":"Límite alcanzado",
                          "interrupted":"Interrumpida"]

    var body: some View {
        NavigationStack {
            List {
                if !problem.isEmpty { Text(problem).foregroundColor(OCColor.danger) }
                if jobs.isEmpty && loaded {
                    Text("Activa GUS en el chat y escribe tu objetivo. Los encargos de esta carpeta aparecerán aquí.")
                }
                ForEach(jobs) { job in
                    Section {
                        Label(labels[job.status] ?? job.status, systemImage: job.status == "done" ? "checkmark.circle" : "circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(job.status == "waiting" ? OCColor.warning : OCColor.agentBuild)
                        Text(verbatim: job.task)
                        if !job.model.isEmpty {
                            Text(verbatim: job.provider + " · " + job.model + " · " + job.mode.uppercased())
                                .font(.footnote.monospaced())
                        }
                        if !job.result.isEmpty {
                            DisclosureGroup("Resultado") { Text(verbatim: job.result).textSelection(.enabled) }
                        }
                        Button("Abrir conversación") {
                            if let chat = store.sessions.first(where: { $0.id == job.session }) {
                                dismiss()
                                Task { await store.selectSession(chat) }
                            } else { problem = "La conversación ya no está en la lista del IDE." }
                        }
                    } header: { Text(verbatim: "GUS · " + job.coordinator) }
                }
            }
            .navigationTitle("Tareas de GUS")
            .toolbar { Button("Listo") { dismiss() } }
            .refreshable { await load() }
            .task {
                while !Task.isCancelled {
                    await load()
                    do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
                }
            }
        }
    }

    private func load() async {
        guard let folder = ide.folderOfCurrent else { problem = "Abre una carpeta del IDE."; return }
        do {
            jobs = try await ide.client.gusTasks(folder).tasks
            loaded = true
            problem = ""
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

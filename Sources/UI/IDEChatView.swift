import SwiftUI

struct IDEChatView: View {
    @EnvironmentObject private var host: MobileHostStore
    @Environment(\.scenePhase) private var phase

    private var activeCredential: MobileHostCredential? {
        phase == .active ? host.ideCredential : nil
    }

    var body: some View {
        Group {
            if let credential = activeCredential {
                if let thread = host.ideChat.thread {
                    conversation(thread)
                        .safeAreaInset(edge: .bottom) { composer }
                } else {
                    waitingForApproval(credential)
                }
            } else if phase == .active {
                connection
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OCColor.bgDeep.ignoresSafeArea())
        .navigationTitle("Chat del IDE")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if activeCredential != nil {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        connection.navigationTitle("Conexión con la PC")
                    } label: {
                        Image(systemName: "desktopcomputer")
                    }
                    .accessibilityLabel("Gestionar conexión con la PC")
                }
            }
        }
        .task(id: activeCredential) {
            guard let credential = activeCredential else { return }
            await host.pollIDEChat(for: credential)
        }
        .task(id: host.ideChat.delivery == .sending ? host.ideChat.proposal?.id : nil) {
            guard activeCredential != nil else { return }
            await host.submitIDEProposal()
        }
        .onChange(of: phase) { if $0 != .active { host.ideChat.hide() } }
        .onDisappear { host.ideChat.hide() }
        .privacySensitive()
    }

    private func waitingForApproval(_ credential: MobileHostCredential) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Confirma el vínculo en la PC", systemImage: "desktopcomputer")
                    .font(.headline)
                Text("Compara este Key ID con el que aparece en el IDE. Solo si coinciden, pulsa «Compartir este chat» en la PC.")
                Text(verbatim: credential.keyID)
                    .font(.body.monospaced())
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OCColor.bgLayer1, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("ide-chat-key-id")
                HStack {
                    ProgressView()
                    Text(host.ideChat.problem ?? "Buscando la conversación autorizada…")
                        .font(.subheadline)
                        .foregroundColor(OCColor.textSecondary)
                }
            }
            .padding()
        }
    }

    private var connection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(connectionHelp)
                    .font(.subheadline)
                    .foregroundColor(OCColor.textSecondary)
                MobileHostPairingSection()
            }
            .padding()
        }
    }

    private var connectionHelp: String {
        guard let credential = host.credential else {
            return "En la PC, abre «Compartir chat con iPhone…». Usa el PIN del diálogo y la dirección HTTPS privada que configuraste para el puerto local 8766 del IDE. Después confirma el vínculo en la PC."
        }
        if host.heartbeatState == .credentialRejected || host.heartbeatState == .expired ||
            !credential.scopes.contains("ide:thread") || !credential.scopes.contains("client:heartbeat") {
            return "Este vínculo no da acceso al chat. En la PC, abre «Compartir chat con iPhone…». Usa «Cambiar PIN» en este iPhone y confirma el vínculo en la PC."
        }
        return host.heartbeatState == .unavailable
            ? "No hay conexión. Comprueba que el IDE esté abierto y la PC tenga red."
            : "Solo puedes ver la conversación autorizada en la PC."
    }

    private func conversation(_ thread: IDEThread) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if thread.messages.isEmpty {
                        Text("Todavía no hay mensajes en esta conversación.")
                            .foregroundColor(OCColor.textSecondary)
                    }
                    ForEach(thread.messages, id: \.id) { message in
                        let user = message.role == "user"
                        VStack(alignment: .leading, spacing: 6) {
                            Text(user ? "Tú" : "Asistente")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(OCColor.textSecondary)
                            if user {
                                Text(verbatim: message.text)
                                    .font(.body)
                                    .foregroundColor(OCColor.textPrimary)
                                    .textSelection(.enabled)
                            } else {
                                IDEChatMarkdown(message: message)
                            }
                        }
                        .padding(user ? 12 : 0)
                        .background(user ? OCColor.bgLayer1 : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                        .frame(maxWidth: .infinity, alignment: user ? .trailing : .leading)
                    }
                    Text(threadStatus(thread.state))
                        .font(.footnote)
                        .foregroundColor(OCColor.textSecondary)
                        .id("ide-chat-bottom")
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { reader.scrollTo("ide-chat-bottom", anchor: .bottom) }
            .onChange(of: thread.messages.last?.id) { _ in
                reader.scrollTo("ide-chat-bottom", anchor: .bottom)
            }
        }
    }

    private func threadStatus(_ state: String) -> String {
        switch state {
        case "running": return "El asistente está respondiendo…"
        case "failed": return "La respuesta falló en la PC."
        case "interrupted": return "La respuesta se interrumpió."
        case "cancelled": return "Respuesta cancelada."
        default: return "Al día con la PC"
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let proposal = host.ideChat.proposal {
                Text(verbatim: proposal.text)
                    .lineLimit(3)
                if host.ideChat.delivery == .uncertain {
                    Button("Reintentar la misma propuesta") { host.ideChat.retry() }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
            } else {
                TextField("Proponer un mensaje", text: $host.ideChat.draft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(12)
                    .background(OCColor.bgDeep, in: RoundedRectangle(cornerRadius: 12))
                Button("Proponer a la PC") { host.ideChat.beginProposal() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!host.ideChat.canPropose)
                    .accessibilityIdentifier("ide-chat-propose")
            }
            Text(host.ideChat.draftProblem ?? deliveryHelp)
                .font(.footnote)
                .foregroundColor(OCColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(OCColor.bgLayer1)
    }

    private var deliveryHelp: String {
        if host.ideChat.delivery == .accepted && !host.ideChat.draft.isEmpty {
            return "Al aceptarla en la PC, se copiará al borrador para que la envíes allí."
        }
        switch host.ideChat.delivery {
        case .sending: return "Enviando propuesta a la PC…"
        case .uncertain: return "No se pudo confirmar si la PC recibió la propuesta."
        case .pending: return "Esperando que aceptes o rechaces la propuesta en la PC."
        case .accepted: return "Copiada al borrador de la PC. Falta enviarla desde allí."
        case .rejected: return "La PC rechazó la propuesta. Puedes editarla."
        case nil: return "Revisa la propuesta en la PC. Si la aceptas, se copiará al borrador para que la envíes allí."
        }
    }
}

/// Reuses the app's block parser so streamed paragraphs, lists, tables and code
/// keep their structure in the remote IDE conversation too.
private struct IDEChatMarkdown: View, Equatable {
    let message: IDEMessage

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.message == rhs.message }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(ChatMarkdownParser.cachedParse(message.text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let value): inline(value)
                case .heading(let level, let value):
                    inline(value).font(.system(size: level <= 1 ? 20 : level == 2 ? 18 : 16, weight: .semibold))
                case .bullet(let indent, let value):
                    HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•"); inline(value) }
                        .padding(.leading, CGFloat(indent) * 14)
                case .numbered(let indent, let number, let value):
                    HStack(alignment: .firstTextBaseline, spacing: 8) { Text("\(number)."); inline(value) }
                        .padding(.leading, CGFloat(indent) * 14)
                case .quote(let value):
                    inline(value).foregroundColor(OCColor.textSecondary)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) { Rectangle().fill(OCColor.borderBase).frame(width: 3) }
                case .code(let language, let value):
                    VStack(alignment: .leading, spacing: 5) {
                        if !language.isEmpty { Text(language).font(.caption2).foregroundColor(OCColor.textFaint) }
                        Text(verbatim: value).font(.system(size: 13, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10).background(OCColor.bgDeep, in: RoundedRectangle(cornerRadius: 9))
                case .table(let rows):
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            let cells = row.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                                .components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                            if !cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0 == "-" || $0 == ":" }) }) {
                                HStack(alignment: .top, spacing: 10) {
                                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                                        inline(cell).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .padding(.vertical, 3)
                                .overlay(alignment: .bottom) { Rectangle().fill(OCColor.borderMuted).frame(height: 0.5) }
                            }
                        }
                    }
                    .padding(8).background(OCColor.bgLayer1, in: RoundedRectangle(cornerRadius: 8))
                case .rule: Divider().overlay(OCColor.borderBase)
                }
            }
        }
        .font(.body)
        .foregroundColor(OCColor.textPrimary)
        .textSelection(.enabled)
    }

    private func inline(_ value: String) -> some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: value, options: options)) ?? AttributedString(value))
            .lineSpacing(3)
    }
}

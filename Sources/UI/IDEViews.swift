import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(VisionKit) && canImport(UIKit)
import VisionKit
#endif

// MARK: - Connecting

/// "Conectar mi PC": the six digits that the IDE shows with `/movil`, or its QR. The address is only
/// asked the first time, and the QR already carries it.
struct ConnectIDEView: View {
    @EnvironmentObject private var store: WorkbenchStore
    let done: () -> Void
    @State private var code = ""
    @State private var address = WorkbenchStore.knownIDEAddress?.absoluteString ?? ""
    @State private var editsAddress = WorkbenchStore.knownIDEAddress == nil
    @State private var working = false
    @State private var problem: String?
    @State private var scanning = false
    @FocusState private var writing: Bool

    private var server: URL? { IDELink.address(address) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OCSpacing.xl) {
                VStack(alignment: .leading, spacing: OCSpacing.sm) {
                    Text("En ISyCode IDE escribe")
                        .font(.subheadline)
                        .foregroundColor(OCColor.textSecondary)
                    HStack(spacing: OCSpacing.sm) {
                        command("/movil", "esta conversación")
                        command("/movil todo", "todo el IDE")
                    }
                }

                VStack(alignment: .leading, spacing: OCSpacing.sm) {
                    Text("Pon aquí el código")
                        .font(.subheadline)
                        .foregroundColor(OCColor.textSecondary)
                    digits
                }

                if editsAddress {
                    VStack(alignment: .leading, spacing: OCSpacing.xs) {
                        Text("Dirección de tu PC")
                            .font(.subheadline)
                            .foregroundColor(OCColor.textSecondary)
                        TextField("mi-pc.mi-red.ts.net", text: $address)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .padding(12)
                            .background(OCColor.bgLayer1)
                            .clipShape(OCRoundedRect(OCRadius.r12))
                            .onSubmit { Task { await connect() } }
                            .accessibilityIdentifier("ide-address")
                        Text("Aparece debajo del código. Solo la escribes esta vez, y con el QR ni eso.")
                            .font(.caption)
                            .foregroundColor(OCColor.textFaint)
                    }
                } else if let host = server?.host {
                    HStack {
                        Label(host.split(separator: ".").first.map(String.init) ?? host, systemImage: "desktopcomputer")
                            .font(.footnote)
                            .foregroundColor(OCColor.textSecondary)
                        Spacer()
                        Button("Es otra PC") { editsAddress = true }.font(.footnote)
                    }
                }

                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundColor(OCColor.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ide-problem")
                }

                Button { Task { await connect() } } label: {
                    HStack(spacing: 8) {
                        if working { ProgressView().tint(OCColor.onAccent) }
                        Text(working ? "Conectando…" : "Conectar").font(.body.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                }
                .buttonStyle(.borderedProminent)
                .foregroundColor(OCColor.onAccent)
                .disabled(working || !IDELink.isCode(code) || server == nil)
                .accessibilityIdentifier("ide-connect")

                Button { writing = false; scanning = true } label: {
                    Label("Escanear el QR", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity).frame(height: 44)
                }
                .buttonStyle(.bordered)
                .disabled(working)

                Text("Tu iPhone y tu PC se hablan por tu red de Tailscale, sin pasar por internet abierto. Puedes quitar este teléfono desde la PC cuando quieras.")
                    .font(.caption)
                    .foregroundColor(OCColor.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(OCSpacing.contentMargin)
        }
        .background(OCColor.bgDeep.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Conectar mi PC")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !editsAddress { writing = true } }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                ScanIDESheet { link in
                    scanning = false
                    address = link.server.absoluteString
                    code = link.code
                    Task { await connect() }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { scanning = false } } }
            }
        }
    }

    private func command(_ text: String, _ what: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.body.weight(.semibold).monospaced()).foregroundColor(OCColor.textPrimary)
            Text(what).font(.caption).foregroundColor(OCColor.textFaint)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OCColor.bgLayer1)
        .clipShape(OCRoundedRect(OCRadius.r12))
        .accessibilityElement(children: .combine)
    }

    /// One real text field under six boxes: the keyboard, paste and VoiceOver work as in any field.
    private var digits: some View {
        let shown = Array(code)
        return HStack(spacing: 8) {
            ForEach(0..<6, id: \.self) { index in
                Text(index < shown.count ? String(shown[index]) : "")
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundColor(OCColor.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(OCColor.bgLayer1)
                    .clipShape(OCRoundedRect(OCRadius.r12))
                    .overlay(OCRoundedRect(OCRadius.r12).stroke(writing && index == min(shown.count, 5) ? OCColor.agentBuild : OCColor.borderMuted,
                                                               lineWidth: writing && index == min(shown.count, 5) ? 2 : 1))
            }
        }
        .accessibilityHidden(true)
        .overlay {
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($writing)
                .foregroundColor(.clear)
                .tint(.clear)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .accessibilityLabel("Código de seis números")
                .accessibilityIdentifier("ide-code")
                .onChange(of: code) { text in
                    let clean = String(text.filter { $0.isASCII && $0.isNumber }.prefix(6))
                    if clean != text { code = clean; return }
                    problem = nil
                    if clean.count == 6, server != nil, !editsAddress { Task { await connect() } }
                }
        }
    }

    private func connect() async {
        guard !working, let server, IDELink.isCode(code) else { return }
        working = true
        writing = false
        problem = nil
        defer { working = false }
        do {
            try await store.pairIDE(server: server, code: code)
            OCHaptics.done()
            done()
        } catch {
            problem = error.localizedDescription
            code = ""
            OCHaptics.attention()
        }
    }
}

/// The camera, looking for the QR of the IDE and nothing else.
private struct ScanIDESheet: View {
    let found: (IDELink) -> Void
    @State private var access = CameraAccess.current
    @State private var problem: String?
    @State private var handled = false

    var body: some View {
        VStack(spacing: OCSpacing.lg) {
            camera
            Text(problem ?? "Apunta al código que aparece en tu PC con /movil.")
                .font(.subheadline)
                .foregroundColor(problem == nil ? OCColor.textSecondary : OCColor.danger)
                .multilineTextAlignment(.center)
        }
        .padding(OCSpacing.contentMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OCColor.bgDeep.ignoresSafeArea())
        .navigationTitle("Escanear")
        .navigationBarTitleDisplayMode(.inline)
        .task { if access == .notAsked { access = await CameraAccess.request() } }
    }

    @ViewBuilder private var camera: some View {
        #if canImport(VisionKit) && canImport(UIKit)
        if access == .denied {
            VStack(spacing: 10) {
                Text("iSyCode no tiene permiso para usar la cámara. Actívalo en Ajustes, o escribe el código.")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                Button("Abrir Ajustes") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        } else if access == .allowed, DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
            QRCodeScannerView { value in
                guard !handled else { return }
                if let link = IDELink.parse(value) {
                    handled = true
                    OCHaptics.light()
                    found(link)
                } else {
                    problem = "Ese código no es de ISyCode IDE."
                }
            }
            .frame(height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .accessibilityLabel("Cámara para escanear el código de la PC")
        } else if access == .notAsked {
            ProgressView().frame(maxWidth: .infinity, minHeight: 260)
        } else {
            Text("La cámara no está disponible. Escribe el código.").frame(maxWidth: .infinity, minHeight: 120)
        }
        #else
        Text("La cámara no está disponible. Escribe el código.")
        #endif
    }
}

// MARK: - Questions of the agent

/// What the agent asks on the PC, with the whole change in view. The phone answers once: nothing here
/// gives it a lasting permission.
struct IDEApprovalView: View {
    let approval: IDEApproval
    let onAllow: () -> Void
    let onDeny: () -> Void
    @State private var answered = false

    private var isCommand: Bool { approval.kind == "command" || approval.kind == "bash" }
    private var hasDiff: Bool { approval.detail.contains("\n@@ ") || approval.detail.hasPrefix("@@ ") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: OCSpacing.base) {
                Image(systemName: isCommand ? "terminal" : hasDiff ? "pencil.line" : "hand.raised")
                    .font(.title3)
                    .foregroundColor(OCColor.warning)
                    .frame(width: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(approval.title)
                        .font(.headline)
                        .foregroundColor(OCColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !approval.path.isEmpty {
                        Text(approval.path).font(.footnote).foregroundColor(OCColor.textSecondary).lineLimit(2).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(OCSpacing.contentMargin)
            .padding(.top, OCSpacing.sm)

            Divider()
            if hasDiff {
                UnifiedDiffView(diff: approval.detail)
            } else {
                ScrollView {
                    Text(isCommand ? CodeColors.paint(approval.detail, language: "bash") : AttributedString(approval.detail))
                        .font(.footnote.monospaced())
                        .foregroundColor(OCColor.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(OCSpacing.contentMargin)
                }
            }
            Divider()

            VStack(spacing: OCSpacing.sm) {
                if !approval.whole {
                    Text("Es muy largo para verlo completo aquí. Apruébalo en la PC.")
                        .font(.footnote)
                        .foregroundColor(OCColor.textSecondary)
                }
                HStack(spacing: OCSpacing.base) {
                    Button { answer(onDeny) } label: {
                        Text("No").font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 48)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("permission-deny")
                    Button { answer(onAllow) } label: {
                        Text("Permitir una vez").font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundColor(OCColor.onAccent)
                    .disabled(!approval.whole)
                    .accessibilityIdentifier("permission-allow-once")
                }
                .disabled(answered)
            }
            .padding(OCSpacing.contentMargin)
        }
        .background(OCColor.bgDeep.ignoresSafeArea())
        .onChange(of: approval.id) { _ in answered = false }
    }

    private func answer(_ action: () -> Void) {
        answered = true
        OCHaptics.selection()
        action()
        // If the answer could not be sent the question is still here, and it can be answered again.
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            answered = false
        }
    }
}

/// Another conversation that stopped to ask something.
struct IDEWaitingBanner: View {
    let title: String
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: OCSpacing.base) {
            Image(systemName: "hand.raised.fill").foregroundColor(OCColor.warning).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Espera tu permiso").font(.footnote.weight(.semibold)).foregroundColor(OCColor.textPrimary)
                Text(title).font(.caption).foregroundColor(OCColor.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Ver", action: open).font(.footnote.weight(.semibold)).buttonStyle(.bordered).controlSize(.small)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundColor(OCColor.iconMuted).frame(width: 32, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ocultar el aviso")
        }
        .padding(.leading, OCSpacing.contentMargin)
        .padding(.trailing, OCSpacing.xs)
        .background(OCColor.warning.opacity(0.10))
        .overlay(alignment: .bottom) { Rectangle().fill(OCColor.warning.opacity(0.3)).frame(height: 0.5) }
    }
}

struct OlderTurnsButton: View {
    let load: () async -> Void
    @State private var working = false

    var body: some View {
        Button {
            guard !working else { return }
            working = true
            Task {
                await load()
                working = false
            }
        } label: {
            HStack(spacing: 8) {
                if working { ProgressView().controlSize(.small) }
                Text(working ? "Trayendo lo anterior…" : "Ver lo anterior").font(.footnote.weight(.semibold))
            }
            .foregroundColor(OCColor.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat-older")
    }
}

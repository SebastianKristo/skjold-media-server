import SwiftUI

/// First-run screen: enter the server address or pick one found with Bonjour.
struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?
    @State private var browser = ServerBrowser()

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                header

                VStack(alignment: .leading, spacing: 12) {
                    Text("Serveradresse")
                        .font(.headline)
                    TextField("Serveradresse", text: $address, prompt: Text("192.168.1.10:7979 eller skjold.eksempel.no"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        #endif
                        .submitLabel(.go)
                        .onSubmit { connect(address) }
                        #if !os(tvOS)
                        .textFieldStyle(.plain)
                        .padding(12)
                        .skjoldGlass(cornerRadius: 12)
                        #endif

                    Text("Standardporten er 7979. Bruk https-adressen fra Cloudflare for tilgang utenfor hjemmet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    connect(address)
                } label: {
                    HStack {
                        if isConnecting { ProgressView().smallControlSize() }
                        Text(isConnecting ? "Kobler til …" : "Koble til")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .skjoldPrimaryButton()
                .largeControlSize()
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || isConnecting)

                if !browser.servers.isEmpty {
                    discovered
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24)
            .padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Koble til")
        .inlineNavigationTitle()
        .onAppear {
            if address.isEmpty, let current = model.serverURL { address = current.absoluteString }
            browser.start()
        }
        .onDisappear { browser.stop() }
    }

    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text("Velkommen til Skjold")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
            Text("Koble til din egen Skjold-server på hjemmenettet eller via internett.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var discovered: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Funnet på nettverket")
                .font(.headline)
            ForEach(browser.servers) { server in
                Button {
                    if let url = server.url { connect(url.absoluteString) }
                } label: {
                    HStack {
                        Image(systemName: "server.rack")
                        VStack(alignment: .leading) {
                            Text(server.name).font(.body.weight(.medium))
                            Text(server.url?.absoluteString ?? "Finner adresse …")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .contentShape(Rectangle())
                }
                #if os(tvOS)
                .buttonStyle(.bordered)
                #else
                .buttonStyle(.plain)
                .skjoldGlass(cornerRadius: 12)
                #endif
                .disabled(server.url == nil || isConnecting)
            }
        }
    }

    private func connect(_ input: String) {
        guard !isConnecting else { return }
        errorMessage = nil
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                try await model.connect(to: input)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

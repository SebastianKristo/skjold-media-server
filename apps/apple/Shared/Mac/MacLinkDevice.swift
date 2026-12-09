#if os(macOS)
import SwiftUI

// «Koble til en enhet» på Mac som siden på web (web/src/pages/LinkDevicePage.tsx, linkdevice.css): et kort med
// lenkemerket og tittelen, et stort kodefelt, så enheten som ber om innlogging med «Avvis» / «Godkjenn» og
// nedtelling, og til slutt utfallet med «Koble til en annen enhet». Ingen skjema i systemstil og ikke glass.

/// Feltene i `GET /api/auth/device/:code` som `DeviceLoginInfo` ikke har.
private struct MacDeviceLoginExtras: Decodable {
    var status: String?
    var displayCode: String?
    var expiresAt: String?
}

struct MacLinkDeviceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var initialCode: String?

    private enum Busy { case lookup, approve, deny }
    private enum Outcome { case approved, denied }

    @State private var code = ""
    @State private var device: DeviceLoginInfo?
    @State private var extras: MacDeviceLoginExtras?
    @State private var busy: Busy?
    @State private var error: String?
    @State private var outcome: Outcome?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Image(systemName: "link")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(WebUI.accent)
                    .frame(width: 52, height: 52)
                    .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.accentSoft))
                    .accessibilityHidden(true)
                Spacer()
                WebIconButton(systemImage: "xmark", label: "Lukk", size: 32, iconSize: 13) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            Text("Koble til en enhet")
                .font(.web(WebUI.fsTitle, .bold))
                .tracking(-0.5)
            if let outcome, let device {
                result(outcome, device)
            } else if let device {
                confirm(device)
            } else {
                entry
            }
        }
        .padding(32)
        .frame(width: 480)
        .background(WebUI.surfacePop)
        .task {
            let start = clean(initialCode ?? "")
            code = start
            if start.count == 6 { await lookup() } else { focused = true }
        }
    }

    // MARK: Koden

    private var entry: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Skriv inn koden som vises på TV-en, telefonen eller nettleseren du vil logge inn.")
                .font(.web(WebUI.fsBody))
                .foregroundStyle(WebUI.text2)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            TextField("", text: Binding(get: { pretty(code) }, set: { code = clean($0); error = nil }),
                      prompt: Text("K7Q-4MX").foregroundStyle(WebUI.text3))
                .textFieldStyle(.plain)
                .focused($focused)
                .multilineTextAlignment(.center)
                .font(.webMono(40))
                .tracking(5)
                .autocorrectionDisabled()
                .foregroundStyle(WebUI.text)
                .padding(.vertical, 14)
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.fill))
                .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous)
                    .strokeBorder(error != nil ? WebUI.danger : focused ? WebUI.accent : WebUI.line, lineWidth: 1))
                .background(RoundedRectangle(cornerRadius: WebUI.rLG + 3, style: .continuous)
                    .stroke(focused && error == nil ? WebUI.accentSoft : .clear, lineWidth: 3)
                    .padding(-1.5))
                .onSubmit { submit() }
                .accessibilityLabel("Kode")
            if let error { WebErrorLine(text: error) }
            Button { submit() } label: {
                Group {
                    if busy == .lookup { ProgressView().controlSize(.small) } else { Text("Fortsett") }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.webPrimary)
            .disabled(code.count != 6 || busy != nil)
            Text("Tips: Skann QR-koden på enheten med kameraet på telefonen – da åpnes denne siden med koden fylt inn.")
                .font(.web(WebUI.fsSmall))
                .foregroundStyle(WebUI.text3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Enheten

    private func confirm(_ device: DeviceLoginInfo) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            lead(Text("Vil du logge inn denne enheten som ") + Text(username).foregroundColor(WebUI.text).bold() + Text("?"))
            HStack(spacing: 16) {
                Image(systemName: device.symbol)
                    .font(.system(size: 24))
                    .frame(width: 52, height: 52)
                    .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.fillHover))
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.deviceName.isEmpty ? "Ukjent enhet" : device.deviceName)
                        .font(.web(WebUI.fsHeadline, .semibold))
                        .lineLimit(1)
                    Text([device.typeLabel.isEmpty ? "Ukjent type" : device.typeLabel, device.ip.map { "IP \($0)" }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.web(WebUI.fsControl))
                        .foregroundStyle(WebUI.text2)
                    (Text("Kode ") + Text(extras?.displayCode ?? DeviceCode.display(device.code)).font(.webMono(WebUI.fsControl))
                        + Text(" · startet \(MacRelative.text(device.createdAt) ?? "nå")"))
                        .font(.web(WebUI.fsControl))
                        .foregroundStyle(WebUI.text2)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.fill))
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = secondsLeft(at: context.date)
                VStack(alignment: .leading, spacing: 16) {
                    if let left {
                        Text(left <= 0 ? "Koden er utløpt." : String(format: "Utløper om %d:%02d", left / 60, left % 60))
                            .font(.web(WebUI.fsBody))
                            .monospacedDigit()
                            .foregroundStyle(left <= 0 ? WebUI.danger : WebUI.text2)
                    }
                    if let error { WebErrorLine(text: error) }
                    Text("Godkjenn bare hvis du selv startet innloggingen på enheten. Den får tilgang til kontoen din.")
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.text3)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Button { Task { await decide(approve: false) } } label: {
                            Group { if busy == .deny { ProgressView().controlSize(.small) } else { Text("Avvis") } }
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.web)
                        Button { Task { await decide(approve: true) } } label: {
                            Group { if busy == .approve { ProgressView().controlSize(.small) } else { Text("Godkjenn") } }
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.webPrimary)
                        .keyboardShortcut(.defaultAction)
                    }
                    .disabled(busy != nil || (left ?? 1) <= 0)
                }
            }
            Button("Skriv inn en annen kode") { reset() }
                .buttonStyle(.webGhost)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Utfallet

    private func result(_ outcome: Outcome, _ device: DeviceLoginInfo) -> some View {
        VStack(spacing: 16) {
            Image(systemName: outcome == .approved ? "checkmark" : "xmark")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(outcome == .approved ? WebUI.success : WebUI.danger)
                .frame(width: 64, height: 64)
                .background(Circle().fill((outcome == .approved ? WebUI.success : WebUI.danger).opacity(0.16)))
            Group {
                if outcome == .approved {
                    lead(Text(device.deviceName).foregroundColor(WebUI.text).bold() + Text(" logges nå inn som ")
                         + Text(username).foregroundColor(WebUI.text).bold() + Text("."))
                } else {
                    lead(Text("Innloggingen på ") + Text(device.deviceName).foregroundColor(WebUI.text).bold() + Text(" ble avvist."))
                }
            }
            .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Koble til en annen enhet") { reset() }
                    .buttonStyle(.web)
                Button("Ferdig") { dismiss() }
                    .buttonStyle(.webPrimary)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func lead(_ text: Text) -> some View {
        text
            .font(.web(WebUI.fsBody))
            .foregroundStyle(WebUI.text2)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Logikk

    private var username: String { model.user?.username ?? "deg" }

    /// Bare gyldige kodetegn, høyst 6.
    private func clean(_ value: String) -> String {
        String(DeviceCode.normalize(value).filter { DeviceCode.alphabet.contains($0) }.prefix(6))
    }

    private func pretty(_ value: String) -> String {
        value.count > 3 ? String(value.prefix(3)) + "-" + String(value.dropFirst(3)) : value
    }

    private func secondsLeft(at now: Date) -> Int? {
        guard let raw = extras?.expiresAt, let expires = MacRelative.parse(raw) else { return nil }
        return max(0, Int(expires.timeIntervalSince(now)))
    }

    private func submit() {
        guard code.count == 6 else {
            error = "Koden har 6 tegn, f.eks. K7Q-4MX."
            return
        }
        Task { await lookup() }
    }

    private func lookup() async {
        busy = .lookup
        error = nil
        defer { busy = nil }
        do {
            let data = try await model.api.data("GET", "/api/auth/device/\(APIClient.pathComponent(code))")
            let decoder = JSONDecoder()
            let info = try decoder.decode(DeviceLoginInfo.self, from: data)
            let more = try? decoder.decode(MacDeviceLoginExtras.self, from: data)
            if let status = more?.status, status != "pending" {
                throw MacLinkError(message: status == "approved" ? "Enheten er allerede godkjent." : "Koden er avvist.")
            }
            extras = more
            device = info
        } catch APIError.notFound {
            device = nil
            error = "Fant ingen innlogging med den koden. Sjekk at den er skrevet riktig."
        } catch {
            device = nil
            self.error = error.localizedDescription
        }
    }

    private func decide(approve: Bool) async {
        guard let device else { return }
        busy = approve ? .approve : .deny
        error = nil
        defer { busy = nil }
        do {
            if approve {
                try await model.api.approveDeviceLogin(code: device.code.isEmpty ? code : device.code)
            } else {
                try await model.api.denyDeviceLogin(code: device.code.isEmpty ? code : device.code)
            }
            outcome = approve ? .approved : .denied
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func reset() {
        outcome = nil
        device = nil
        extras = nil
        code = ""
        error = nil
        focused = true
    }
}

private struct MacLinkError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
#endif

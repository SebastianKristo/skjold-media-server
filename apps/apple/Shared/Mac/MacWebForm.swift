#if os(macOS)
import SwiftUI

// Skjemakomponentene fra webklienten i Mac-stil (eierens beslutning 9.12.2026: Mac-appen har samme design, menyer og
// oppsett som nettversjonen – ingen Liquid Glass, ingen iOS-skjemaer). Verdiene følger components.css og settings.css:
// `.aswitch`, `.aselect`, `.a-seg`, `.afield`, `.apill`, `.adot`, `.asave` (lagrelinjen) og `.modal` (dialogene).

// MARK: - Bryter (.aswitch)

/// 44 × 26, grå flate med tynn ramme når den er av, aksent med hvit knott når den er på.
struct WebSwitch: View {
    @Binding var isOn: Bool
    var label: String = ""
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? WebUI.accentBase : WebUI.surface3)
                    .overlay(Capsule().strokeBorder(isOn ? Color.clear : WebUI.lineStrong, lineWidth: 1))
                Circle()
                    .fill(isOn ? Color.white : Color(macHex: 0xCFCCC5))
                    .frame(width: 20, height: 20)
                    .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                    .padding(3)
            }
            .frame(width: 44, height: 26)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "På" : "Av")
        .accessibilityAddTraits(.isToggle)
    }
}

// MARK: - Nedtrekk (.aselect)

/// Knapp med verdien og en gull pil; valgene vises i en meny med hake ved det valgte.
struct WebSelect<Value: Hashable>: View {
    let label: String
    @Binding var value: Value
    let options: [(value: Value, label: String)]
    var minWidth: CGFloat = 220
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button {
                    value = option.value
                } label: {
                    if option.value == value {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 12) {
                Text(current)
                    .font(.web(WebUI.fsControl))
                    .foregroundStyle(WebUI.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(WebUI.accentBase)
            }
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .frame(minWidth: minWidth)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.surface3))
            .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
                .strokeBorder(hovering ? Color.white.opacity(0.22) : WebUI.lineStrong, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .skjoldPlainButton()
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 && isEnabled }
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(label)
        .help(label)
    }

    private var current: String {
        options.first { $0.value == value }?.label ?? ""
    }
}

// MARK: - Segmenter (.a-seg)

/// Valgt = lys flate med mørk tekst.
struct WebSeg<Value: Hashable>: View {
    @Binding var value: Value
    let options: [(value: Value, label: String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let on = option.value == value
                Button { value = option.value } label: {
                    Text(option.label)
                        .font(.web(WebUI.fsSmall, on ? .semibold : .medium))
                        .foregroundStyle(on ? WebUI.bg : WebUI.text2)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous).fill(on ? WebUI.text : Color.clear))
                        .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.fill))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
        .fixedSize()
    }
}

// MARK: - Tekstfelt (.afield)

/// 38 høyt, grå flate, tynn ramme og aksentring ved fokus; rød ramme når feltet er ugyldig. Passordfelt har et øye.
struct WebTextField: View {
    let label: String
    @Binding var text: String
    var prompt: String? = nil
    var secure = false
    var invalid = false
    /// nil = fyller bredden.
    var width: CGFloat? = 280
    var mono = false
    var onSubmit: (() -> Void)? = nil
    @FocusState private var focused: Bool
    @State private var reveal = false

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if secure && !reveal {
                    SecureField(label, text: $text, prompt: promptText)
                } else {
                    TextField(label, text: $text, prompt: promptText)
                }
            }
            .textFieldStyle(.plain)
            .labelsHidden()
            .font(mono ? .webMono(WebUI.fsSmall) : .web(WebUI.fsControl))
            .foregroundStyle(WebUI.text)
            .focused($focused)
            .onSubmit { onSubmit?() }
            .padding(.horizontal, 12)
            if secure {
                Button { reveal.toggle() } label: {
                    Image(systemName: reveal ? "eye.slash" : "eye")
                        .font(.system(size: 13))
                        .foregroundStyle(WebUI.text3)
                        .frame(width: 34, height: 38)
                        .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .help(reveal ? "Skjul passordet" : "Vis passordet")
            }
        }
        .frame(height: 38)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.surface3))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).strokeBorder(border, lineWidth: 1))
        .background(
            RoundedRectangle(cornerRadius: WebUI.rMD + 3, style: .continuous)
                .stroke(ring, lineWidth: 3)
                .padding(-2)
        )
        .animation(.easeOut(duration: 0.15), value: focused)
        .accessibilityLabel(label)
    }

    private var promptText: Text? {
        prompt.map { Text($0).foregroundStyle(WebUI.text3) }
    }

    private var border: Color {
        if invalid { return WebUI.danger }
        return focused ? WebUI.accentBase : WebUI.lineStrong
    }

    private var ring: Color {
        if invalid { return WebUI.danger.opacity(0.14) }
        return focused ? WebUI.accentBase.opacity(0.14) : .clear
    }
}

// MARK: - Piller og prikker (.apill, .adot)

struct MacAPill: View {
    enum Tone { case plain, gold, green, amber, red, blue }
    let text: String
    var tone: Tone = .plain
    var mono = false

    var body: some View {
        Text(text)
            .font(mono ? .webMono(WebUI.fsCaption) : .web(WebUI.fsCaption, .medium))
            .tracking(mono ? 0.5 : 0)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(background))
    }

    private var foreground: Color {
        switch tone {
        case .plain: WebUI.text2
        case .gold: WebUI.accentLight
        case .green: WebUI.success
        case .amber: WebUI.warning
        case .red: WebUI.danger
        case .blue: WebUI.info
        }
    }

    private var background: Color {
        switch tone {
        case .plain: WebUI.fill
        case .gold: WebUI.accentBase.opacity(0.14)
        case .green: WebUI.success.opacity(0.12)
        case .amber: WebUI.warning.opacity(0.14)
        case .red: WebUI.danger.opacity(0.13)
        case .blue: WebUI.info.opacity(0.13)
        }
    }
}

struct MacDot: View {
    enum Tone { case none, green, amber, red }
    var tone: Tone = .none

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch tone {
        case .none: WebUI.text3
        case .green: WebUI.success
        case .amber: WebUI.warning
        case .red: WebUI.danger
        }
    }
}

/// «Kontoen»-pillen ved innstillinger som lagres på kontoen (følger deg til appene).
struct MacAccountPill: View {
    var body: some View { MacAPill(text: "Kontoen") }
}

// MARK: - Lagrelinjen (.asave)

/// Et skjema med utkast: endringene lagres først når du trykker «Lagre endringer» i linjen nederst (som `SaveBar`).
@MainActor
protocol MacDraftForm: AnyObject {
    var isDirty: Bool { get }
    var isSaving: Bool { get }
    func save() async
    func discard()
}

/// Skjemaet på siden som vises nå. Innstillingssiden viser lagrelinjen når det har ulagrede endringer.
@MainActor
@Observable
final class MacSaveBarHost {
    var form: (any MacDraftForm)?
}

extension View {
    /// Kobler et utkastskjema til lagrelinjen mens siden vises.
    func macDraftForm(_ form: any MacDraftForm) -> some View {
        modifier(MacDraftFormModifier(form: form))
    }
}

private struct MacDraftFormModifier: ViewModifier {
    @Environment(MacSaveBarHost.self) private var host
    let form: any MacDraftForm

    func body(content: Content) -> some View {
        content
            .onAppear { host.form = form }
            .onDisappear {
                if let current = host.form, current === form { host.form = nil }
            }
    }
}

struct MacSaveBar: View {
    @Environment(MacSaveBarHost.self) private var host

    var body: some View {
        if let form = host.form, form.isDirty {
            HStack(spacing: 16) {
                HStack(spacing: 12) {
                    MacDot(tone: .amber)
                    Text("Du har ulagrede endringer").font(.web(WebUI.fsControl, .medium))
                }
                Spacer(minLength: 16)
                Button("Forkast") { form.discard() }
                    .buttonStyle(.webGhost)
                    .disabled(form.isSaving)
                Button(form.isSaving ? "Lagrer …" : "Lagre endringer") { Task { await form.save() } }
                    .buttonStyle(.webPrimary)
                    .disabled(form.isSaving)
                    .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.vertical, 10)
            .padding(.leading, 20)
            .padding(.trailing, 10)
            .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous)
                .fill(Color(.sRGB, red: 22 / 255, green: 22 / 255, blue: 24 / 255, opacity: 0.97)))
            .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous)
                .strokeBorder(WebUI.accentBase.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 20, y: 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Ulagrede endringer")
        }
    }
}

// MARK: - Dialog (.modal)

/// Webdialogen: tittel (med gull ikon) og lukkeknapp øverst, innholdet, og knappene nederst bak en tynn strek.
struct WebDialog<Content: View, Footer: View>: View {
    let title: String
    var systemImage: String?
    var width: CGFloat
    let onClose: () -> Void
    let content: Content
    let footer: Footer
    private let hasFooter: Bool

    init(_ title: String, systemImage: String? = nil, width: CGFloat = 420, onClose: @escaping () -> Void,
         @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.systemImage = systemImage
        self.width = width
        self.onClose = onClose
        self.content = content()
        self.footer = footer()
        hasFooter = true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if let systemImage {
                    Image(systemName: systemImage).foregroundStyle(WebUI.accent)
                }
                Text(title)
                    .font(.web(WebUI.fsSubtitle, .bold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                WebIconButton(systemImage: "xmark", label: "Lukk", size: 32, iconSize: 13) { onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.leading, 24)
            .padding(.trailing, 16)
            .padding(.top, 16)
            .padding(.bottom, 8)
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 24)
            if hasFooter {
                Divider().overlay(WebUI.line)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    footer
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
        }
        .frame(width: width)
        .background(WebUI.surfacePop)
    }
}

extension WebDialog where Footer == EmptyView {
    init(_ title: String, systemImage: String? = nil, width: CGFloat = 420, onClose: @escaping () -> Void,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.width = width
        self.onClose = onClose
        self.content = content()
        self.footer = EmptyView()
        hasFooter = false
    }
}

/// `.field`: etikett over et felt, med hint under.
struct WebFieldGroup<Content: View>: View {
    let label: String
    var hint: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.web(WebUI.fsSmall, .medium)).foregroundStyle(WebUI.text2)
            content
            if let hint {
                Text(hint).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Rød feillinje med ⓘ (`.a-error` / `.form__error`).
struct WebErrorLine: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "info.circle")
            .font(.web(WebUI.fsSmall))
            .foregroundStyle(WebUI.danger)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif

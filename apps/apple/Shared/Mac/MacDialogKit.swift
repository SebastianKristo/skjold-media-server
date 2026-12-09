#if os(macOS)
import SwiftUI

// Byggeklossene til dialogene på Mac, som webens `.modal`, `.field`, `.input` og `.switch` (components.css,
// metaeditor.css). Mac-appen følger webklienten uten Liquid Glass (eierens beslutning 9.12.2026), så alt her er
// flate fyll med 1 px kant i webens tokens (`WebUI`).

// MARK: - Dialogen (.modal)

/// `.modal`: tittel (med ikon i aksentfarge) og ✕ øverst, innholdet i midten og knappene nederst til høyre over en
/// tynn linje. Flaten er `--surface-pop`. ✕ og Esc lukker.
struct MacDialogShell<Content: View, Footer: View>: View {
    let title: String
    var systemImage: String?
    var width: CGFloat
    var height: CGFloat?
    /// Linje under tittelen (`.meta-modal .modal__header`).
    var headerDivider: Bool
    let onClose: () -> Void
    let content: Content
    let footer: Footer

    init(title: String, systemImage: String? = nil, width: CGFloat = 760, height: CGFloat? = nil, headerDivider: Bool = false,
         onClose: @escaping () -> Void, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.systemImage = systemImage
        self.width = width
        self.height = height
        self.headerDivider = headerDivider
        self.onClose = onClose
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: height == nil ? nil : CGFloat.infinity, alignment: .topLeading)
            if Footer.self != EmptyView.self {
                HStack(spacing: 8) { footer }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .overlay(alignment: .top) { Rectangle().fill(WebUI.line).frame(height: 1) }
            }
        }
        .frame(width: width, height: height)
        .foregroundStyle(WebUI.text)
        .background(WebUI.surfacePop)
        .presentationBackground(WebUI.surfacePop)
        .environment(\.colorScheme, .dark)
        .tint(WebUI.accent)
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(WebUI.accent)
            }
            Text(title)
                .font(.web(WebUI.fsSubtitle, .bold))
                .tracking(-0.2)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 12)
            WebIconButton(systemImage: "xmark", label: "Lukk", size: 40, iconSize: 16, action: onClose)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.leading, 24)
        .padding(.trailing, 16)
        .padding(.top, 16)
        .padding(.bottom, headerDivider ? 12 : 8)
        .overlay(alignment: .bottom) {
            if headerDivider { Rectangle().fill(WebUI.line).frame(height: 1) }
        }
    }
}

extension MacDialogShell where Footer == EmptyView {
    init(title: String, systemImage: String? = nil, width: CGFloat = 760, height: CGFloat? = nil, headerDivider: Bool = false,
         onClose: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(title: title, systemImage: systemImage, width: width, height: height, headerDivider: headerDivider,
                  onClose: onClose, content: content, footer: { EmptyView() })
    }
}

extension View {
    /// `.modal__body`: 8 over, 24 på sidene og under.
    func macDialogBody() -> some View {
        padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 24)
    }
}

// MARK: - Felt (.field, .input)

/// `.field__label`: liten etikett over feltet.
struct MacDialogLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.web(WebUI.fsSmall, .medium))
            .foregroundStyle(WebUI.text2)
    }
}

/// `.input`: 38 høyt (32 med `small`), `--surface-3` med `--line-strong`, aksentkant og myk ring ved fokus, rød kant
/// når verdien er ugyldig. `multiline` er `textarea`.
struct MacDialogField: View {
    var placeholder: String = ""
    @Binding var text: String
    var multiline = false
    var small = false
    var invalid = false
    var mono = false
    var centered = false
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
        field
            .textFieldStyle(.plain)
            .font(mono ? .webMono(WebUI.fsControl, medium: false) : .web(WebUI.fsControl))
            .foregroundStyle(WebUI.text)
            .multilineTextAlignment(centered ? .center : .leading)
            .focused($focused)
            .onSubmit(onSubmit)
            .padding(.horizontal, small ? 10 : 12)
            .background(shape.fill(WebUI.surface3))
            .overlay(shape.strokeBorder(invalid ? WebUI.danger : (focused ? WebUI.accent : WebUI.lineStrong), lineWidth: 1))
            .background(shape.stroke(WebUI.accentSoft, lineWidth: focused ? 6 : 0))
            .animation(.easeOut(duration: 0.14), value: focused)
    }

    @ViewBuilder
    private var field: some View {
        if multiline {
            TextField("", text: $text, prompt: Text(placeholder), axis: .vertical)
                .lineLimit(7...16)
                .padding(.vertical, 10)
        } else {
            TextField("", text: $text, prompt: Text(placeholder))
                .frame(height: small ? 32 : 38)
        }
    }
}

/// `.switch`: bryteren i aksentfarge.
struct MacDialogSwitch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(label, isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(WebUI.accentBase)
            .accessibilityLabel(label)
    }
}

/// `.pill`: mono-versaler i en kapsel, `accent` = `.pill--accent`.
struct MacDialogPill: View {
    let text: String
    var accent = false

    var body: some View {
        Text(text.uppercased())
            .font(.webMono(WebUI.fsLabel))
            .tracking(0.7)
            .lineLimit(1)
            .foregroundStyle(accent ? WebUI.accent : WebUI.text)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(accent ? WebUI.accentSoft : WebUI.fillHover))
    }
}

/// `.meta-lock`: hengelåsen foran et felt. Låst = feltet overskrives ikke når metadata oppdateres.
struct MacDialogLock: View {
    let label: String
    let locked: Bool
    var disabled = false
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            Image(systemName: locked ? "lock.fill" : "lock.open")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(locked ? WebUI.accent : (hovering ? WebUI.text : WebUI.text3))
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous)
                    .fill(locked ? WebUI.accentSoft : (hovering ? WebUI.fill : .clear)))
                .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .disabled(disabled)
        .opacity(disabled ? 0.6 : 1)
        .onHover { hovering = $0 && !disabled }
        .help(locked ? "Låst: overskrives ikke ved oppdatering. Klikk for å låse opp." : "Ulåst: kan oppdateres fra metadata-kildene. Klikk for å låse.")
        .accessibilityLabel(locked ? "\(label) er låst – klikk for å låse opp" : "Lås \(label)")
    }
}

/// `.meta-row`: lås til venstre, etikett, felt og hjelpetekst til høyre.
struct MacDialogFieldRow<Content: View>: View {
    let label: String
    var locked: Bool?
    var lockDisabled = false
    var onToggleLock: () -> Void = {}
    var hint: String?
    let content: Content

    init(_ label: String, locked: Bool? = nil, lockDisabled: Bool = false, onToggleLock: @escaping () -> Void = {},
         hint: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.locked = locked
        self.lockDisabled = lockDisabled
        self.onToggleLock = onToggleLock
        self.hint = hint
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if let locked {
                    MacDialogLock(label: label, locked: locked, disabled: lockDisabled, toggle: onToggleLock)
                } else {
                    Color.clear.frame(width: 32, height: 32)
                }
            }
            .frame(width: 36)
            .padding(.top, 22)
            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                    .font(.web(WebUI.fsSmall, .medium))
                    .foregroundStyle(WebUI.text2)
                content
                if let hint {
                    Text(hint)
                        .font(.web(WebUI.fsCaption))
                        .foregroundStyle(WebUI.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// `.meta-chips`: brikker med ✕ og et felt for nye (Enter eller komma legger til, ⌫ i tomt felt fjerner den siste).
struct MacDialogChips: View {
    let label: String
    @Binding var values: [String]
    let placeholder: String
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
        MacFlowLayout(spacing: 6) {
            ForEach(values, id: \.self) { value in
                chip(value)
            }
            TextField("", text: Binding(get: { draft }, set: { new in
                if new.contains(",") { add(new) } else { draft = new }
            }), prompt: Text(values.isEmpty ? placeholder : "Legg til …"))
                .textFieldStyle(.plain)
                .font(.web(WebUI.fsControl))
                .frame(width: 170, height: 30)
                .focused($focused)
                .onSubmit { add(draft) }
                .onKeyPress(.delete) {
                    guard draft.isEmpty, !values.isEmpty else { return .ignored }
                    values.removeLast()
                    return .handled
                }
                .accessibilityLabel("Legg til \(label.lowercased())")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(shape.fill(WebUI.fill))
        .overlay(shape.strokeBorder(focused ? WebUI.accent : WebUI.line, lineWidth: 1))
        .background(shape.stroke(WebUI.accentSoft, lineWidth: focused ? 6 : 0))
        .contentShape(shape)
        .onTapGesture { focused = true }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { add(draft) }
        }
        .animation(.easeOut(duration: 0.14), value: focused)
    }

    private func chip(_ value: String) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.web(WebUI.fsSmall, .medium))
                .lineLimit(1)
            Button {
                values.removeAll { $0 == value }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(WebUI.text2)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .skjoldPlainButton()
            .accessibilityLabel("Fjern \(value)")
        }
        .padding(.leading, 11)
        .padding(.trailing, 4)
        .frame(height: 28)
        .background(Capsule().fill(WebUI.fillHover))
    }

    private func add(_ raw: String) {
        let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        draft = ""
        guard !parts.isEmpty else { return }
        var lower = Set(values.map { $0.lowercased() })
        var next = values
        for part in parts where !lower.contains(part.lowercased()) {
            next.append(part)
            lower.insert(part.lowercased())
        }
        if next != values { values = next }
    }
}

/// `.meta-stars`: fellesskapets vurdering 0–10, vist som 0–5 stjerner med halve. Klikk på venstre halvdel av en stjerne
/// gir en halv.
struct MacDialogStarRating: View {
    @Binding var value: Double?

    var body: some View {
        let stars = (value ?? 0) / 2
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { n in
                    let symbol = stars >= Double(n) ? "star.fill" : (stars >= Double(n) - 0.5 ? "star.leadinghalf.filled" : "star")
                    Image(systemName: symbol)
                        .font(.system(size: 22))
                        .foregroundStyle(stars >= Double(n) - 0.5 ? WebUI.accent : WebUI.text3)
                        .frame(width: 28, height: 28)
                        .overlay {
                            HStack(spacing: 0) {
                                Color.clear.contentShape(Rectangle()).onTapGesture { set(Double(n) - 0.5) }
                                Color.clear.contentShape(Rectangle()).onTapGesture { set(Double(n)) }
                            }
                        }
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Vurdering")
            .accessibilityValue(value == nil ? "Ingen vurdering" : "\(MediaInfoFormat.number(stars, digits: 1)) av 5 stjerner")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: set(min(5, stars + 0.5))
                case .decrement: set(max(0, stars - 0.5))
                @unknown default: break
                }
            }
            Text(value.map { "\(MediaInfoFormat.number($0, digits: 1)) / 10" } ?? "–")
                .font(.webMono(WebUI.fsSmall, medium: false))
                .foregroundStyle(WebUI.text2)
            if value != nil {
                Button("Fjern") { value = nil }
                    .buttonStyle(WebButtonStyle(height: 32))
            }
        }
    }

    private func set(_ stars: Double) {
        value = max(0, min(10, (stars * 2).rounded()))
    }
}

/// Nedtrekksvalg i feltstil (`select.input`).
struct MacDialogSelect<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var small = false
    var label = ""

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button {
                    selection = option.0
                } label: {
                    if option.0 == selection {
                        Label(option.1, systemImage: "checkmark")
                    } else {
                        Text(option.1)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(options.first { $0.0 == selection }?.1 ?? "")
                    .font(.web(WebUI.fsControl))
                    .foregroundStyle(WebUI.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(WebUI.text2)
            }
            .padding(.horizontal, small ? 10 : 12)
            .frame(height: small ? 32 : 38)
            .background(shape.fill(WebUI.surface3))
            .overlay(shape.strokeBorder(WebUI.lineStrong, lineWidth: 1))
            .contentShape(shape)
        }
        .menuStyle(.button)
        .skjoldPlainButton()
        .menuIndicator(.hidden)
        .accessibilityLabel(label)
    }
}
#endif

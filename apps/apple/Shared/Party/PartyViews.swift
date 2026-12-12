#if !os(tvOS)
import SwiftUI

// «Se sammen» på iPhone, iPad og Mac: startsiden (Start en visning / Bli med / tre steg) og rommet (det som vises, forslag
// og stemmer, søk, invitasjon med kode og delingslenke, hvem som er med). Samme innhold og tekster som web/src/pages/PartyPage.tsx.

struct PartyScreen: View {
    @Environment(AppModel.self) private var model
    /// Vist som ark (iPhone): «Ferdig» lukker det.
    var onDone: (() -> Void)?

    private var session: PartySession { PartySession.shared }

    var body: some View {
        ScrollView {
            Group {
                if let reason = session.gone {
                    PartyGoneView(title: "Rommet er stengt", text: reason) { session.dismissGone() }
                } else if session.code != nil {
                    if session.room != nil {
                        PartyRoomView()
                    } else {
                        ProgressView().controlSize(.large).frame(maxWidth: .infinity, minHeight: 320)
                    }
                } else {
                    PartyStartView()
                }
            }
            .partyWide()
            .frame(maxWidth: 1060)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 48)
        }
        .scrollDismissesKeyboard(.interactively)
        .skjoldSoftScrollEdge()
        .background { canvas }
        .navigationTitle("Se sammen")
        .inlineNavigationTitle()
        .environment(\.colorScheme, .dark)
        .toolbar {
            if let onDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ferdig", action: onDone)
                }
            }
        }
        .alert("Se sammen", isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })) {
            Button("OK", role: .cancel) { session.notice = nil }
        } message: {
            Text(session.notice ?? "")
        }
        .animation(Motion.respecting(Motion.standard, reduceMotion: Motion.prefersReducedMotion), value: session.code)
    }

    private var horizontalPadding: CGFloat {
        #if os(iOS)
        PhoneMetrics.gutter
        #else
        32
        #endif
    }

    @ViewBuilder
    private var canvas: some View {
        #if os(iOS)
        PhoneCanvas()
        #else
        Theme.background.ignoresSafeArea()
        #endif
    }
}

/// Bred visning (iPad, Mac): to kolonner i rommet og kortene side om side.
private struct PartyWideKey: EnvironmentKey { static let defaultValue = false }

private extension View {
    func partyWide() -> some View { modifier(PartyWideModifier()) }
}

private struct PartyWideModifier: ViewModifier {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    func body(content: Content) -> some View {
        #if os(iOS)
        content.environment(\.partyWide, sizeClass == .regular)
        #else
        content.environment(\.partyWide, true)
        #endif
    }
}

private extension EnvironmentValues {
    var partyWide: Bool {
        get { self[PartyWideKey.self] }
        set { self[PartyWideKey.self] = newValue }
    }
}

/// Glasskort med avrundede hjørner.
private struct PartyCard<Content: View>: View {
    var padding: CGFloat = 22
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .skjoldGlass(.regular, cornerRadius: 24)
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1)
            }
    }
}

private struct PartyCardIcon: View {
    let systemImage: String
    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Brand.goldLight)
            .frame(width: 44, height: 44)
            .skjoldGlass(.clear, in: Circle(), tint: Brand.gold.opacity(0.14))
            .accessibilityHidden(true)
    }
}

// MARK: - Start

struct PartyStartView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mode: PartyMode = .host
    @State private var creating = false
    @State private var code = ""
    @State private var joining = false
    @State private var joinError: String?
    @State private var mine: [PartyRoom] = []
    @FocusState private var codeFocused: Bool

    private var session: PartySession { PartySession.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 10) {
                PartyEyebrow(text: "Se sammen")
                Text("Se sammen, uansett hvor dere er.")
                    .font(.sora(34, .semibold, relativeTo: .largeTitle))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Åpne et rom, del koden, og alle spiller av samtidig. Verten velger hva som vises, eller hele rommet stemmer.")
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .skjoldAppear()

            if !mine.isEmpty {
                VStack(spacing: 10) {
                    ForEach(mine) { room in
                        Button { session.enter(room) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.2.fill").foregroundStyle(Brand.goldLight)
                                (Text("Du er med i rommet ") + Text(room.code).font(.plexMono(15, medium: true))
                                 + Text(room.item.map { " – \($0.mainTitle)" } ?? ""))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                Spacer(minLength: 8)
                                Text("Gå til rommet").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.goldLight)
                                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Brand.goldLight)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 14)
                            .skjoldGlass(.clear, cornerRadius: 18, tint: Brand.gold.opacity(0.1), interactive: true)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .transition(.opacity)
            }

            cards

            steps
        }
        .task { mine = await session.myRooms() }
        .animation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion), value: mine.count)
        .animation(Motion.respecting(Motion.quick, reduceMotion: reduceMotion), value: joinError)
    }

    @Environment(\.partyWide) private var wide

    @ViewBuilder
    private var cards: some View {
        if wide {
            HStack(alignment: .top, spacing: 20) {
                startCard
                joinCard
            }
        } else {
            VStack(spacing: 18) {
                startCard
                joinCard
            }
        }
    }

    private var startCard: some View {
        PartyCard {
            PartyCardIcon(systemImage: "sparkles")
            Text("Start en visning")
                .font(.sora(22, .semibold, relativeTo: .title2))
                .foregroundStyle(.white)
            Text("Åpne et tomt rom nå og velg hva dere skal se når folk har kommet.")
                .foregroundStyle(.white.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                modeTile(.host)
                modeTile(.vote)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Hvem velger")
            OnboardingPrimaryButton(title: "Lag rom", isLoading: creating) {
                Task { await create() }
            }
            Text("Vet du allerede hva du vil se? Åpne siden for filmen eller serien og velg ")
                .foregroundStyle(.white.opacity(0.5))
            + Text("Start «Se sammen» med denne").foregroundStyle(.white.opacity(0.8)).bold()
            + Text(" i menyen.").foregroundStyle(.white.opacity(0.5))
        }
        .font(.subheadline)
    }

    private func modeTile(_ value: PartyMode) -> some View {
        let on = mode == value
        return Button { mode = value } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: value.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(on ? Brand.goldLight : .white.opacity(0.75))
                    Spacer()
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(on ? Brand.goldLight : .white.opacity(0.3))
                        .contentTransition(.symbolEffect(.replace))
                }
                Text(value.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Text(value.subtitle).font(.caption).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .skjoldGlass(.clear, cornerRadius: 16, tint: on ? Brand.gold.opacity(0.16) : Color.white.opacity(0.04), interactive: true)
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(on ? Brand.goldLight.opacity(0.7) : Color.white.opacity(0.1), lineWidth: on ? 1.5 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(value.title)
        .accessibilityHint(value.subtitle)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    private var joinCard: some View {
        PartyCard {
            PartyCardIcon(systemImage: "ticket")
            Text("Bli med")
                .font(.sora(22, .semibold, relativeTo: .title2))
                .foregroundStyle(.white)
            Text("Har du fått en kode fra verten? Skriv den inn her. Invitasjonslenker åpner rommet direkte.")
                .foregroundStyle(.white.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true)
            OnboardingFieldBox(isError: joinError != nil) {
                OnboardingFieldRow(systemImage: "number") {
                    TextField("ABCD1234", text: Binding(get: { code }, set: { code = PartyCode.clean($0); joinError = nil }))
                        .font(.plexMono(20, medium: true))
                        .tracking(3)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.characters)
                        .keyboardType(.asciiCapable)
                        #endif
                        .focused($codeFocused)
                        .submitLabel(.join)
                        .onSubmit { Task { await join() } }
                        .accessibilityLabel("Romkode, åtte tegn")
                } trailing: {
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in
                            let found = PartyCode.extract(from: strings.first ?? "")
                            code = found
                            joinError = found.count == PartyCode.length ? nil : "Fant ingen kode på åtte tegn i utklippstavlen"
                        }
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonBorderShape(.capsule)
                    .tint(Color.white.opacity(0.2))
                    #if os(iOS)
                    .controlSize(.small)
                    #endif
                }
            }
            if let joinError {
                OnboardingErrorRow(message: joinError)
            }
            Button {
                Task { await join() }
            } label: {
                ZStack {
                    Text("Bli med").opacity(joining ? 0 : 1)
                    if joining { ProgressView().tint(.white) }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PartyButtonStyle(kind: .glass))
            .disabled(code.count != PartyCode.length || joining)
        }
        .font(.subheadline)
    }

    private var steps: some View {
        let list: [(String, String)] = [
            ("Åpne et rom", "Lag et her, eller start fra en hvilken som helst film eller episode."),
            ("Del koden", "Send invitasjonslenken eller den åtte tegn lange koden."),
            ("Se samtidig", "Spill av, pause og spol sammen."),
        ]
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(list.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 14) {
                    Text("\(index + 1)")
                        .font(.plexMono(15, medium: true))
                        .foregroundStyle(.black)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Brand.goldLight))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.0).font(.headline).foregroundStyle(.white)
                        Text(step.1).font(.subheadline).foregroundStyle(.white.opacity(0.62))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 6)
    }

    private func create() async {
        creating = true
        defer { creating = false }
        do {
            try await session.create(mode: mode)
        } catch {
            session.notice = error.localizedDescription
        }
    }

    private func join() async {
        guard code.count == PartyCode.length, !joining else { return }
        joining = true
        defer { joining = false }
        do {
            try await session.join(code)
            code = ""
            codeFocused = false
        } catch {
            joinError = error.localizedDescription
        }
    }
}

// MARK: - Rommet

struct PartyRoomView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.partyWide) private var wide
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var busy: String?
    @State private var confirmEnd = false

    private var session: PartySession { PartySession.shared }

    var body: some View {
        if let room = session.room {
            VStack(alignment: .leading, spacing: 24) {
                header(room)
                if wide {
                    HStack(alignment: .top, spacing: 24) {
                        main(room).frame(maxWidth: .infinity)
                        side(room).frame(width: 340)
                    }
                } else {
                    main(room)
                    side(room)
                }
            }
            .onAppear { session.visibleRoomViews += 1 }
            .onDisappear { session.visibleRoomViews -= 1 }
            .animation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion), value: room.item?.id)
            .animation(Motion.respecting(Motion.fade, reduceMotion: reduceMotion), value: room.suggestions.map(\.id))
            .confirmationDialog("Avslutte visningen for alle i rommet?", isPresented: $confirmEnd, titleVisibility: .visible) {
                Button("Avslutt for alle", role: .destructive) {
                    Task {
                        do { try await session.end() } catch { session.notice = error.localizedDescription }
                    }
                }
                Button("Avbryt", role: .cancel) {}
            }
        }
    }

    private func header(_ room: PartyRoom) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PartyEyebrow(text: "Se sammen · \(room.isVote ? "Alle stemmer" : "Verten velger")")
            Text(room.item?.mainTitle ?? "Velg hva dere skal se")
                .font(.sora(32, .semibold, relativeTo: .largeTitle))
                .foregroundStyle(.white)
                .contentTransition(.opacity)
                .fixedSize(horizontal: false, vertical: true)
            Text(PartyText.lead(room))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Hovedkolonnen

    @ViewBuilder
    private func main(_ room: PartyRoom) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            if let item = room.item {
                nowShowing(item, room: room)
            } else {
                PartyCard {
                    HStack(spacing: 14) {
                        Image(systemName: "film").font(.title2).foregroundStyle(.white.opacity(0.6))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(room.canPick ? "Velg hva dere skal se" : "Venter på verten").font(.headline).foregroundStyle(.white)
                            Text(room.isHost ? "Søk under. Du kan bytte når som helst."
                                 : room.isVote ? "Søk under og foreslå noe – så stemmer rommet."
                                 : "\(room.host?.name ?? "Verten") velger snart.")
                                .font(.subheadline).foregroundStyle(.white.opacity(0.62))
                        }
                    }
                }
            }
            if room.isVote { suggestions(room) }
            if room.canPick {
                PartyPicker(label: room.isVote ? "Foreslå" : (room.item == nil ? "Velg" : "Bytt"))
            }
        }
    }

    private func nowShowing(_ item: PartyItem, room: PartyRoom) -> some View {
        let following = PlayerController.active?.partySync?.code == room.code && PlayerController.active?.itemId == item.id
        return VStack(alignment: .leading, spacing: 0) {
            ArtworkView(url: model.api.imageURL(item.wideImage, width: ImageWidth.backdrop), aspectRatio: 16 / 9, cornerRadius: 0,
                        placeholderSymbol: "film")
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .topLeading) {
                    Text(PartyText.status(room))
                        .font(.plexMono(12, medium: true))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .skjoldGlass(.clear, in: Capsule(), tint: room.playback.playing ? Brand.gold.opacity(0.35) : Color.black.opacity(0.3))
                        .padding(14)
                }
            VStack(alignment: .leading, spacing: 6) {
                Text(item.mainTitle).font(.title3.weight(.bold)).foregroundStyle(.white)
                if !item.line.isEmpty {
                    Text(item.line).font(.subheadline).foregroundStyle(.white.opacity(0.65))
                }
                HStack(spacing: 12) {
                    if room.started {
                        Button { session.watch() } label: {
                            Label(following ? "Åpne spilleren" : "Se med", systemImage: "play.fill")
                        }
                        .buttonStyle(PartyButtonStyle(kind: .white))
                    } else if room.isHost {
                        Button { act("start") { try await session.startPlayback(position: 0) } } label: {
                            Label("Start", systemImage: "play.fill")
                        }
                        .buttonStyle(PartyButtonStyle(kind: .white))
                        .disabled(busy == "start")
                    } else {
                        Label("Venter på at verten starter …", systemImage: "hourglass")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .padding(.top, 8)
            }
            .padding(18)
        }
        .skjoldGlass(.regular, cornerRadius: 24)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1) }
        .transition(.opacity)
    }

    // MARK: Forslag

    private func suggestions(_ room: PartyRoom) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Forslag").font(.sora(20, .semibold)).foregroundStyle(.white)
                Spacer()
                if room.isHost, !room.suggestions.isEmpty {
                    Button("Start lederen") { act("winner") { try await session.startLeader() } }
                        .buttonStyle(PartyButtonStyle(kind: .glass, compact: true))
                        .disabled(busy == "winner")
                }
            }
            Text("Én stemme hver. \(room.majority) av \(room.members.count) stemmer starter forslaget.")
                .font(.footnote).foregroundStyle(.white.opacity(0.55))
            if room.suggestions.isEmpty {
                Text("Ingen forslag ennå.").font(.subheadline).foregroundStyle(.white.opacity(0.5))
            }
            ForEach(room.suggestions) { suggestion in
                suggestionRow(suggestion, room: room)
                    .transition(.opacity)
            }
        }
    }

    private func suggestionRow(_ s: PartySuggestion, room: PartyRoom) -> some View {
        HStack(spacing: 14) {
            ArtworkView(url: model.api.imageURL(s.item.posterImage, width: ImageWidth.poster), aspectRatio: 2 / 3, cornerRadius: 8)
                .frame(width: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(s.item.mainTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Text(s.item.line).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.14))
                            Capsule().fill(Brand.goldLight)
                                .frame(width: geo.size.width * CGFloat(s.votes.count) / CGFloat(max(1, room.members.count)))
                        }
                    }
                    .frame(height: 5)
                    Text(PartyText.votes(s.votes.count)).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(s.votes.count) av \(room.members.count) stemmer")
            }
            Button {
                act("vote:\(s.id)") { try await session.vote(s) }
            } label: {
                Label(s.mine ? "Stemt" : "Stem", systemImage: s.mine ? "checkmark" : "hand.thumbsup")
            }
            .buttonStyle(PartyButtonStyle(kind: s.mine ? .white : .glass, compact: true))
            .disabled(busy == "vote:\(s.id)")
            if room.isHost || s.by == room.you {
                Button {
                    act("rm:\(s.id)") { try await session.removeSuggestion(s) }
                } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).frame(width: 30, height: 30)
                }
                .skjoldPlainButton()
                .foregroundStyle(.white.opacity(0.6))
                .accessibilityLabel("Fjern forslaget \(s.item.mainTitle)")
            }
        }
        .padding(12)
        .skjoldGlass(.clear, cornerRadius: 18, tint: s.mine ? Brand.gold.opacity(0.1) : Color.white.opacity(0.03))
    }

    // MARK: Sidekolonnen

    private func side(_ room: PartyRoom) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            PartyCard {
                Text("Romkode").font(.plexMono(12, medium: true)).foregroundStyle(.white.opacity(0.6))
                Text(PartyCode.spaced(room.code))
                    .font(.plexMono(34, medium: true))
                    .foregroundStyle(Brand.goldLight)
                    .textSelection(.enabled)
                    .accessibilityLabel("Romkode \(room.code.map(String.init).joined(separator: " "))")
                HStack(spacing: 10) {
                    if let url = session.inviteURL(room.code) {
                        ShareLink(item: url, subject: Text("Se sammen"),
                                  message: Text("Bli med og se sammen i Skjold Media. Koden er \(room.code).")) {
                            Label("Del invitasjon", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(PartyButtonStyle(kind: .white, compact: true))
                    }
                    Button {
                        PartyPasteboard.copy(room.code)
                        session.notice = "Koden er kopiert"
                    } label: {
                        Label("Kopier kode", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(PartyButtonStyle(kind: .glass, compact: true))
                }
            }

            PartyCard {
                HStack {
                    Text("I rommet").font(.sora(18, .semibold)).foregroundStyle(.white)
                    Text("\(room.members.count)").font(.plexMono(13, medium: true)).foregroundStyle(.white.opacity(0.6))
                }
                ForEach(room.members) { member in
                    memberRow(member, room: room)
                }
            }

            HStack(spacing: 10) {
                Button("Forlat rommet") { Task { await session.leave() } }
                    .buttonStyle(PartyButtonStyle(kind: .glass, compact: true))
                if room.isHost {
                    Button("Avslutt for alle") { confirmEnd = true }
                        .buttonStyle(PartyButtonStyle(kind: .danger, compact: true))
                }
            }
            Text("Alle strømmer i sin egen kvalitet – bare tidslinjen deles.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    private func memberRow(_ member: PartyMember, room: PartyRoom) -> some View {
        HStack(spacing: 12) {
            PartyAvatar(member: member, size: 34)
            Text(member.name + (member.id == room.you ? " (deg)" : ""))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 6)
            if member.isHost {
                Label("Vert", systemImage: "crown.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Brand.goldLight)
            }
            if !member.online {
                Text("Borte").font(.caption).foregroundStyle(.white.opacity(0.45))
            }
            if room.isHost, !member.isHost {
                #if os(macOS)
                // Mac: webmenyen (MacWebMenu.swift), ikke systemmenyen
                MacWebMenu(alignment: .trailing) {
                    MacMenuItem("Gjør til vert", systemImage: "crown") { act("host:\(member.id)") { try await session.makeHost(member) } }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 28, height: 28)
                }
                .foregroundStyle(.white.opacity(0.6))
                .accessibilityLabel("Valg for \(member.name)")
                #else
                Menu {
                    Button { act("host:\(member.id)") { try await session.makeHost(member) } } label: {
                        Label("Gjør til vert", systemImage: "crown")
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 28, height: 28)
                }
                .menuStyle(.button)
                .skjoldPlainButton()
                .foregroundStyle(.white.opacity(0.6))
                .accessibilityLabel("Valg for \(member.name)")
                #endif
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func act(_ key: String, _ work: @escaping () async throws -> Void) {
        busy = key
        Task {
            do { try await work() } catch { session.notice = error.localizedDescription }
            busy = nil
        }
    }
}

// MARK: - Søk

/// Søker i biblioteket etter en film eller episode (serier bruker neste episode).
struct PartyPicker: View {
    @Environment(AppModel.self) private var model
    let label: String
    @State private var query = ""
    @State private var results: [ItemSummary]?
    @State private var loading = false
    @State private var busy: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(label == "Foreslå" ? "Foreslå noe" : "Finn noe å se").font(.sora(20, .semibold)).foregroundStyle(.white)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.55))
                TextField("Søk etter film eller serie", text: $query)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .foregroundStyle(.white)
                if loading { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            .skjoldGlass(.clear, in: Capsule(), tint: Color.white.opacity(0.06))
            .overlay { Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1) }

            if let results, results.isEmpty, !loading {
                Text("Fant ingenting som passer «\(query.trimmingCharacters(in: .whitespaces))».")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.55))
            }
            ForEach(results ?? []) { item in
                HStack(spacing: 14) {
                    ArtworkView(url: model.api.imageURL(item.posterUrl ?? item.thumbUrl, width: ImageWidth.poster), aspectRatio: 2 / 3,
                                cornerRadius: 8, placeholderSymbol: item.type == .movie ? "film" : "tv")
                        .frame(width: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(PartyText.title(item)).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(PartyText.line(item)).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button {
                        Task { await pick(item) }
                    } label: {
                        ZStack {
                            Text(label).opacity(busy == item.id ? 0 : 1)
                            if busy == item.id { ProgressView().controlSize(.small) }
                        }
                    }
                    .buttonStyle(PartyButtonStyle(kind: .glass, compact: true))
                    .disabled(busy != nil)
                }
            }
        }
        .task(id: query) { await search() }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else {
            results = nil
            loading = false
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        loading = true
        defer { loading = false }
        do {
            let r = try await model.api.search(text)
            guard !Task.isCancelled else { return }
            results = Array((r.movies + r.shows + r.episodes).prefix(18))
        } catch {
            if !Task.isCancelled { results = [] }
        }
    }

    private func pick(_ item: ItemSummary) async {
        busy = item.id
        defer { busy = nil }
        do {
            try await PartySession.shared.pick(item)
            query = ""
            results = nil
        } catch {
            PartySession.shared.notice = error.localizedDescription
        }
    }
}

// MARK: - Stengt

struct PartyGoneView: View {
    let title: String
    let text: String
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            PartyCardIcon(systemImage: "person.2.slash")
            Text(title).font(.sora(24, .semibold)).foregroundStyle(.white)
            Text(text).foregroundStyle(.white.opacity(0.68)).multilineTextAlignment(.center)
            Button("Til «Se sammen»", action: onBack)
                .buttonStyle(PartyButtonStyle(kind: .white))
        }
        .padding(30)
        .frame(maxWidth: 460)
        .skjoldGlass(.regular, cornerRadius: 28)
        .frame(maxWidth: .infinity, minHeight: 360)
    }
}

// MARK: - Brikken i spilleren (iPhone, iPad, Mac)

/// «Se sammen»-brikken: kode, hvem som ser på og hvor i takt vi er. Trykk for detaljer, «Til rommet» og «Slutt å følge».
struct PartyPlayerChip: View {
    let sync: PartyPlayerSync
    let controller: PlayerController
    /// Lukk spilleren og vis rommet.
    var onRoom: () -> Void
    @State private var open = false

    var body: some View {
        if let room = sync.room {
            Button { open.toggle() } label: {
                HStack(spacing: 8) {
                    PartySyncDot(state: sync.state)
                    Text("Se sammen").font(.system(size: 14, weight: .semibold))
                    PartyAvatarStack(members: room.members, size: 22)
                }
                .foregroundStyle(.white)
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .frame(height: 36)
                .skjoldGlass(.clear, in: Capsule(), tint: Color.black.opacity(0.35), interactive: true)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Se sammen, \(PartyText.people(room.members.count)), \(sync.state.label)")
            .popover(isPresented: $open) {
                panel(room)
                    #if os(iOS)
                    .presentationCompactAdaptation(.popover)
                    #endif
            }
        }
    }

    private func panel(_ room: PartyRoom) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(PartyCode.spaced(room.code)).font(.plexMono(18, medium: true)).foregroundStyle(Brand.goldLight)
                Spacer()
                HStack(spacing: 6) {
                    PartySyncDot(state: sync.state)
                    Text(sync.state.label).font(.caption.weight(.semibold))
                }
            }
            Text(sync.rule).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(room.members) { member in
                    HStack(spacing: 10) {
                        PartyAvatar(member: member, size: 26)
                        Text(member.id == room.you ? "\(member.name) (deg)" : member.name).font(.subheadline).lineLimit(1)
                        Spacer(minLength: 4)
                        if member.isHost { Image(systemName: "crown.fill").font(.caption).foregroundStyle(Brand.goldLight) }
                        if !member.online { Text("Borte").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            HStack(spacing: 10) {
                Button {
                    open = false
                    onRoom()
                } label: {
                    Label("Til rommet", systemImage: "person.2")
                }
                .buttonStyle(PartyButtonStyle(kind: .white, compact: true))
                Button("Slutt å følge") {
                    open = false
                    controller.partyEnded("Du følger ikke lenger rommet")
                }
                .buttonStyle(PartyButtonStyle(kind: .glass, compact: true))
            }
        }
        .padding(18)
        .frame(width: 320)
        .environment(\.colorScheme, .dark)
        .environment(controller.model)
    }
}

// MARK: - Visning av «Se sammen» (ark på iPhone, lenker)

/// Ark på iPhone, og «Bli med» fra en lenke (`skjold://party?code=…`).
struct PartyPresenter: ViewModifier {
    @Environment(AppModel.self) private var model

    private var session: PartySession { PartySession.shared }

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .sheet(isPresented: Binding(get: { session.isPresented }, set: { session.isPresented = $0 })) {
                NavigationStack {
                    PartyScreen { session.isPresented = false }
                }
                .environment(model)
                .tint(Theme.accent)
                .presentationDragIndicator(.visible)
            }
            #endif
            .onChange(of: session.pendingJoinCode, initial: true) { _, code in
                guard let code else { return }
                session.pendingJoinCode = nil
                Task {
                    do { try await session.join(code) } catch { session.notice = error.localizedDescription }
                    session.show()
                }
            }
    }
}
#endif

#if os(tvOS)
import SwiftUI

// «Se sammen» på Apple TV: store fokusflater for «Lag rom» / «Bli med», koden skrives med Siri Remote (egen tegnrad med
// bare kodetegnene, eller systemtastaturet i feltet), og i rommet en QR-kode som telefoner kan skanne for å åpne
// invitasjonen på nettet. Rommet er laget for avstand: stor kode, det som vises, forslag som plakater og hvem som er med.

struct TVPartyScreen: View {
    @Environment(AppModel.self) private var model
    private var session: PartySession { PartySession.shared }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            Group {
                if let reason = session.gone {
                    TVPartyGone(text: reason) { session.dismissGone() }
                } else if session.code != nil {
                    if session.room != nil { TVPartyRoom() } else { LoadingView().frame(height: 600) }
                } else {
                    TVPartyStart()
                }
            }
            .padding(.top, TVChrome.barHeight + 30)
            .padding(.bottom, 90)
        }
        .scrollClipDisabled()
        .background {
            ZStack {
                Brand.background
                RadialGradient(colors: [Color(red: 0.24, green: 0.22, blue: 0.55).opacity(0.35), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 1100)
                RadialGradient(colors: [Brand.gold.opacity(0.16), .clear], center: .topTrailing, startRadius: 0, endRadius: 1000)
            }
            .ignoresSafeArea()
        }
        .alert("Se sammen", isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })) {
            Button("OK", role: .cancel) { session.notice = nil }
        } message: {
            Text(session.notice ?? "")
        }
    }
}

// MARK: - Stiler

/// Stor flis: glass i ro, hvit med svart tekst i fokus.
struct TVPartyTileStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, selected: selected)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .fill(isFocused ? Color.white : Color.clear)
                }
                .skjoldGlass(.clear, cornerRadius: 34, tint: selected && !isFocused ? Brand.gold.opacity(0.18) : Color.white.opacity(0.06))
                .overlay {
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .stroke(selected && !isFocused ? Brand.goldLight.opacity(0.8) : Color.white.opacity(isFocused ? 0 : 0.1),
                                lineWidth: selected ? 3 : 1)
                }
                .scaleEffect(configuration.isPressed ? 0.98 : (isFocused && !reduceMotion ? 1.04 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.45 : 0), radius: 26, y: 14)
                .animation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion), value: isFocused)
                .contentShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        }
    }
}

/// Kapsel: glass i ro, hvit i fokus (røde bokstaver for «Avslutt for alle»).
struct TVPartyCapsuleStyle: ButtonStyle {
    var danger = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, danger: danger)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let danger: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(isFocused ? (danger ? Color(red: 0.8, green: 0.15, blue: 0.12) : .black)
                                 : (danger ? OnboardingPalette.errorRed : .white))
                .padding(.horizontal, 34)
                .frame(height: 66)
                .background(Capsule().fill(isFocused ? Color.white : Color.clear))
                .skjoldGlass(.clear, in: Capsule(), tint: Color.white.opacity(0.08), interactive: true)
                .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.06 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 16, y: 8)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(.spring(duration: 0.25), value: isFocused)
                .contentShape(Capsule())
        }
    }
}

// MARK: - Start

private struct TVPartyStart: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mode: PartyMode = .host
    @State private var creating = false
    @State private var joining = false
    @State private var showJoin = false
    @State private var code = ""
    @State private var joinError: String?
    @State private var mine: [PartyRoom] = []
    @FocusState private var focus: String?

    private var session: PartySession { PartySession.shared }
    private static let keys: [String] = "ABCDEFGHJKMNPQRSTUVWXYZ23456789".map { String($0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            VStack(alignment: .leading, spacing: 14) {
                PartyEyebrow(text: "Se sammen", size: 20)
                Text("Se sammen, uansett hvor dere er.")
                    .font(.sora(58, .semibold))
                    .foregroundStyle(.white)
                Text("Åpne et rom, del koden, og alle spiller av samtidig – på TV, telefon, nettbrett og Mac.")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .tvGutter()

            if !mine.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(mine) { room in
                        Button { session.enter(room) } label: {
                            HStack(spacing: 20) {
                                Image(systemName: "person.2.fill")
                                Text("Du er med i rommet \(PartyCode.spaced(room.code))\(room.item.map { " – \($0.mainTitle)" } ?? "")")
                                    .lineLimit(1)
                                Spacer(minLength: 10)
                                Text("Gå til rommet")
                                Image(systemName: "chevron.right")
                            }
                            .font(.system(size: 26, weight: .semibold))
                            .padding(.horizontal, 30)
                            .padding(.vertical, 22)
                        }
                        .buttonStyle(TVPartyTileStyle())
                    }
                }
                .tvGutter()
                .focusSection()
            }

            if showJoin {
                joinPanel
                    .transition(.opacity)
            } else {
                startTiles
                    .transition(.opacity)
            }

            steps.tvGutter()
        }
        .animation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion), value: showJoin)
        .task { mine = await session.myRooms() }
    }

    // MARK: Lag rom / Bli med

    private var startTiles: some View {
        VStack(alignment: .leading, spacing: 30) {
            HStack(spacing: 30) {
                Text("Hvem velger?")
                    .font(.plexMono(22, medium: true))
                    .foregroundStyle(.white.opacity(0.6))
                modeChip(.host)
                modeChip(.vote)
            }
            .focusSection()

            HStack(alignment: .top, spacing: 40) {
                Button {
                    Task { await create() }
                } label: {
                    tileLabel(symbol: "sparkles", title: "Lag rom",
                              text: "\(mode.title): \(mode.subtitle) Del koden etterpå.", busy: creating)
                }
                .buttonStyle(TVPartyTileStyle())
                .focused($focus, equals: "create")
                .disabled(creating)

                Button {
                    showJoin = true
                    focus = "key-A"
                } label: {
                    tileLabel(symbol: "ticket", title: "Bli med",
                              text: "Skriv inn koden på åtte tegn med fjernkontrollen.", busy: false)
                }
                .buttonStyle(TVPartyTileStyle())
                .focused($focus, equals: "join")
            }
            .focusSection()
        }
        .tvGutter()
        .defaultFocus($focus, "create")
    }

    private func modeChip(_ value: PartyMode) -> some View {
        Button { mode = value } label: {
            HStack(spacing: 14) {
                Image(systemName: value.symbol)
                Text(value.title)
                if mode == value { Image(systemName: "checkmark") }
            }
            .font(.system(size: 26, weight: .semibold))
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
        .buttonStyle(TVPartyTileStyle(selected: mode == value))
        .fixedSize()
        .accessibilityAddTraits(mode == value ? [.isSelected] : [])
    }

    private func tileLabel(symbol: String, title: String, text: String, busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 54, weight: .semibold))
            HStack(spacing: 16) {
                Text(title).font(.sora(44, .semibold))
                if busy { ProgressView() }
            }
            Text(text)
                .font(.system(size: 25, weight: .medium))
                .opacity(0.7)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
        .padding(44)
        .frame(maxWidth: .infinity, minHeight: 340, alignment: .topLeading)
    }

    // MARK: Koden

    private var joinPanel: some View {
        VStack(alignment: .leading, spacing: 30) {
            HStack(spacing: 18) {
                ForEach(0..<PartyCode.length, id: \.self) { index in
                    let chars = Array(code)
                    let char = index < chars.count ? String(chars[index]) : ""
                    Text(char)
                        .font(.plexMono(64, medium: true))
                        .foregroundStyle(.white)
                        .frame(width: 96, height: 120)
                        .background {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Color.white.opacity(index == chars.count ? 0.16 : 0.06))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(joinError != nil ? OnboardingPalette.errorRed.opacity(0.7)
                                        : (index == chars.count ? Brand.goldLight : Color.white.opacity(0.14)),
                                        lineWidth: index == chars.count ? 3 : 1)
                        }
                    if index == 3 { Spacer().frame(width: 18) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(code.isEmpty ? "Romkode, tom" : "Romkode \(code.map(String.init).joined(separator: " "))")

            if let joinError {
                OnboardingErrorRow(message: joinError)
                    .font(.system(size: 24, weight: .medium))
            }

            // Bare tegnene en kode kan ha – raskt med Siri Remote.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Self.keys, id: \.self) { key in
                        Button { type(key) } label: {
                            Text(key).font(.plexMono(30, medium: true)).frame(width: 56, height: 66)
                        }
                        .buttonStyle(TVPartyKeyStyle())
                        .focused($focus, equals: "key-\(key)")
                    }
                    Button { if !code.isEmpty { code.removeLast(); joinError = nil } } label: {
                        Image(systemName: "delete.left").font(.system(size: 28, weight: .semibold)).frame(width: 90, height: 66)
                    }
                    .buttonStyle(TVPartyKeyStyle())
                    .accessibilityLabel("Slett")
                }
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
            .focusSection()

            HStack(spacing: 24) {
                // Systemtastaturet (og diktering) for dem som foretrekker det.
                TextField("Eller skriv med tastaturet", text: Binding(get: { code }, set: { code = PartyCode.extract(from: $0); joinError = nil }))
                    .font(.system(size: 28, weight: .medium))
                    .autocorrectionDisabled()
                    .frame(width: 560)
                    .onSubmit { Task { await join() } }
                Button {
                    Task { await join() }
                } label: {
                    HStack(spacing: 14) {
                        if joining { ProgressView() }
                        Text("Bli med")
                    }
                    .font(.system(size: 28, weight: .bold))
                }
                .buttonStyle(TVPlayCapsuleStyle())
                .disabled(code.count != PartyCode.length || joining)
                .focused($focus, equals: "go")
                Button("Avbryt") {
                    showJoin = false
                    code = ""
                    joinError = nil
                    focus = "join"
                }
                .buttonStyle(TVPartyCapsuleStyle())
            }
            .focusSection()

            Text("Koden står i rommet hos verten – på TV-en, telefonen eller i nettleseren.")
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .tvGutter()
        .onExitCommand {
            showJoin = false
            focus = "join"
        }
    }

    private var steps: some View {
        let list: [(String, String)] = [
            ("Åpne et rom", "Lag et her, eller start fra en film eller episode."),
            ("Del koden", "Vis koden eller QR-koden, eller send lenken."),
            ("Se samtidig", "Spill av, pause og spol sammen."),
        ]
        return HStack(alignment: .top, spacing: 40) {
            ForEach(Array(list.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 20) {
                    Text("\(index + 1)")
                        .font(.plexMono(26, medium: true))
                        .foregroundStyle(.black)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Brand.goldLight))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(step.0).font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                        Text(step.1).font(.system(size: 23, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func type(_ key: String) {
        guard code.count < PartyCode.length else { return }
        code += key
        joinError = nil
        if code.count == PartyCode.length {
            focus = "go"
            Task { await join() }
        }
    }

    private func create() async {
        creating = true
        defer { creating = false }
        do { try await session.create(mode: mode) } catch { session.notice = error.localizedDescription }
    }

    private func join() async {
        guard code.count == PartyCode.length, !joining else { return }
        joining = true
        defer { joining = false }
        do {
            try await session.join(code)
        } catch {
            joinError = error.localizedDescription
        }
    }
}

/// Tast i kodetastaturet: glass i ro, hvit i fokus.
private struct TVPartyKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isFocused ? Color.white : Color.white.opacity(0.07)))
                .scaleEffect(configuration.isPressed ? 0.94 : (isFocused ? 1.15 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 10, y: 6)
                .animation(.spring(duration: 0.2), value: isFocused)
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

// MARK: - Rommet

private struct TVPartyRoom: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var busy: String?
    @State private var showPicker = false
    @State private var confirmEnd = false
    @State private var hostCandidate: PartyMember?
    @State private var qr: CGImage?
    @FocusState private var focus: String?

    private var session: PartySession { PartySession.shared }

    var body: some View {
        if let room = session.room {
            VStack(alignment: .leading, spacing: 40) {
                header(room).tvGutter()
                HStack(alignment: .top, spacing: 60) {
                    main(room)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .focusSection()
                    side(room)
                        .frame(width: 560)
                        .focusSection()
                }
                .tvGutter()
            }
            .onAppear { session.visibleRoomViews += 1 }
            .onDisappear { session.visibleRoomViews -= 1 }
            .task(id: room.code) {
                qr = session.inviteURL(room.code).flatMap { QRCodeRenderer.image(for: $0.absoluteString) }
            }
            .animation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion), value: room.item?.id)
            .animation(Motion.respecting(Motion.fade, reduceMotion: reduceMotion), value: room.suggestions.map(\.id))
            .fullScreenCover(isPresented: $showPicker) {
                TVPartyPicker(label: room.isVote ? "Foreslå" : "Velg") { showPicker = false }
                    .environment(model)
            }
            .confirmationDialog("Avslutte visningen for alle i rommet?", isPresented: $confirmEnd, titleVisibility: .visible) {
                Button("Avslutt for alle", role: .destructive) {
                    Task { do { try await session.end() } catch { session.notice = error.localizedDescription } }
                }
                Button("Avbryt", role: .cancel) {}
            }
            .confirmationDialog(hostCandidate.map { "Gjøre \($0.name) til vert?" } ?? "",
                                isPresented: Binding(get: { hostCandidate != nil }, set: { if !$0 { hostCandidate = nil } }),
                                titleVisibility: .visible) {
                Button("Gjør til vert") {
                    if let member = hostCandidate { act("host") { try await session.makeHost(member) } }
                    hostCandidate = nil
                }
                Button("Avbryt", role: .cancel) { hostCandidate = nil }
            }
        }
    }

    private func header(_ room: PartyRoom) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            PartyEyebrow(text: "Se sammen · \(room.isVote ? "Alle stemmer" : "Verten velger")", size: 20)
            Text(room.item?.mainTitle ?? "Velg hva dere skal se")
                .font(.sora(56, .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(PartyText.lead(room))
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
        }
    }

    // MARK: Hovedkolonnen

    @ViewBuilder
    private func main(_ room: PartyRoom) -> some View {
        VStack(alignment: .leading, spacing: 40) {
            if let item = room.item {
                VStack(alignment: .leading, spacing: 24) {
                    ArtworkView(url: model.api.imageURL(item.wideImage, width: ImageWidth.backdrop), aspectRatio: 16 / 9,
                                cornerRadius: 30, placeholderSymbol: "film")
                        .frame(maxWidth: 980)
                        .overlay(alignment: .topLeading) {
                            Text(PartyText.status(room))
                                .font(.plexMono(20, medium: true))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 8)
                                .skjoldGlass(.clear, in: Capsule(), tint: room.playback.playing ? Brand.gold.opacity(0.4) : Color.black.opacity(0.35))
                                .padding(22)
                        }
                    if !item.line.isEmpty {
                        Text(item.line).font(.system(size: 26, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                    }
                    actions(room)
                }
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: "film").font(.system(size: 50)).foregroundStyle(.white.opacity(0.5))
                    Text(room.canPick ? "Velg hva dere skal se" : "Venter på verten")
                        .font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                    Text(room.isHost ? "Velg en tittel – du kan bytte når som helst."
                         : room.isVote ? "Foreslå noe, så stemmer rommet."
                         : "\(room.host?.name ?? "Verten") velger snart.")
                        .font(.system(size: 25, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    actions(room)
                }
                .padding(40)
                .frame(maxWidth: 980, alignment: .leading)
                .skjoldGlass(.regular, cornerRadius: 30)
            }
            if room.isVote { suggestions(room) }
        }
    }

    private func actions(_ room: PartyRoom) -> some View {
        HStack(spacing: 24) {
            if room.item != nil {
                if room.started {
                    Button { session.watch() } label: {
                        Label("Se med", systemImage: "play.fill").font(.system(size: 28, weight: .bold))
                    }
                    .buttonStyle(TVPlayCapsuleStyle())
                    .focused($focus, equals: "watch")
                } else if room.isHost {
                    Button { act("start") { try await session.startPlayback(position: 0) } } label: {
                        Label("Start", systemImage: "play.fill").font(.system(size: 28, weight: .bold))
                    }
                    .buttonStyle(TVPlayCapsuleStyle())
                    .disabled(busy == "start")
                    .focused($focus, equals: "watch")
                } else {
                    Label("Venter på at verten starter …", systemImage: "hourglass")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            if room.canPick {
                Button { showPicker = true } label: {
                    Label(room.isVote ? "Foreslå" : (room.item == nil ? "Velg tittel" : "Bytt tittel"), systemImage: "magnifyingglass")
                }
                .buttonStyle(TVPartyCapsuleStyle())
                .focused($focus, equals: "pick")
            }
        }
        .defaultFocus($focus, room.item != nil && (room.started || room.isHost) ? "watch" : "pick")
    }

    private func suggestions(_ room: PartyRoom) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 30) {
                Text("Forslag").font(.sora(34, .semibold)).foregroundStyle(.white)
                Text("Én stemme hver. \(room.majority) av \(room.members.count) stemmer starter forslaget.")
                    .font(.system(size: 23, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                Spacer()
                if room.isHost, !room.suggestions.isEmpty {
                    Button("Start lederen") { act("winner") { try await session.startLeader() } }
                        .buttonStyle(TVPartyCapsuleStyle())
                }
            }
            if room.suggestions.isEmpty {
                Text("Ingen forslag ennå.").font(.system(size: 25, weight: .medium)).foregroundStyle(.white.opacity(0.5))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 36) {
                        ForEach(room.suggestions) { s in
                            suggestionCard(s, room: room)
                        }
                    }
                    .padding(.vertical, 24)
                }
                .scrollClipDisabled()
            }
        }
    }

    private func suggestionCard(_ s: PartySuggestion, room: PartyRoom) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                act("vote:\(s.id)") { try await session.vote(s) }
            } label: {
                RemoteImage(url: model.api.imageURL(s.item.posterImage, width: ImageWidth.poster), placeholderSymbol: "film")
                    .aspectRatio(2 / 3, contentMode: .fill)
                    .frame(width: 220, height: 330)
                    .clipped()
                    .overlay(alignment: .topTrailing) {
                        if s.mine {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(Brand.goldLight)
                                .padding(12)
                        }
                    }
            }
            .buttonStyle(.card)
            .contextMenu {
                Button(s.mine ? "Ta tilbake stemmen" : "Stem") { act("vote:\(s.id)") { try await session.vote(s) } }
                if room.isHost || s.by == room.you {
                    Button("Fjern forslaget", role: .destructive) { act("rm:\(s.id)") { try await session.removeSuggestion(s) } }
                }
            }
            .accessibilityLabel("\(s.item.mainTitle), \(PartyText.votes(s.votes.count))\(s.mine ? ", du har stemt" : "")")
            Text(s.item.mainTitle).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            HStack(spacing: 10) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.15))
                        Capsule().fill(Brand.goldLight)
                            .frame(width: geo.size.width * CGFloat(s.votes.count) / CGFloat(max(1, room.members.count)))
                    }
                }
                .frame(height: 6)
                Text(PartyText.votes(s.votes.count)).font(.system(size: 20, weight: .semibold).monospacedDigit())
                    .foregroundStyle(s.mine ? Brand.goldLight : .white.opacity(0.7))
            }
            .accessibilityHidden(true)
        }
        .frame(width: 220)
    }

    // MARK: Sidekolonnen

    private func side(_ room: PartyRoom) -> some View {
        VStack(alignment: .leading, spacing: 30) {
            VStack(alignment: .leading, spacing: 18) {
                Text("ROMKODE").font(.plexMono(20, medium: true)).tracking(2).foregroundStyle(.white.opacity(0.6))
                Text(PartyCode.spaced(room.code))
                    .font(.plexMono(68, medium: true))
                    .foregroundStyle(Brand.goldLight)
                    .accessibilityLabel("Romkode \(room.code.map(String.init).joined(separator: " "))")
                HStack(alignment: .center, spacing: 24) {
                    QRCodeCard(image: qr, size: 200)
                        .accessibilityLabel("QR-kode for å bli med i rommet")
                    Text("Skann med telefonen for å bli med fra nettleseren, eller skriv koden i Skjold-appen.")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(34)
            .frame(maxWidth: .infinity, alignment: .leading)
            .skjoldGlass(.regular, cornerRadius: 32)

            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Text("I rommet").font(.sora(30, .semibold)).foregroundStyle(.white)
                    Text("\(room.members.count)").font(.plexMono(24, medium: true)).foregroundStyle(.white.opacity(0.6))
                }
                ForEach(room.members) { member in
                    if room.isHost, !member.isHost {
                        Button { hostCandidate = member } label: { memberRow(member, room: room) }
                            .buttonStyle(TVTextButtonStyle())
                            .accessibilityHint("Gjør til vert")
                    } else {
                        memberRow(member, room: room).padding(.horizontal, 20).padding(.vertical, 10)
                    }
                }
            }

            HStack(spacing: 20) {
                Button("Forlat rommet") { Task { await session.leave() } }
                    .buttonStyle(TVPartyCapsuleStyle())
                if room.isHost {
                    Button("Avslutt for alle") { confirmEnd = true }
                        .buttonStyle(TVPartyCapsuleStyle(danger: true))
                }
            }
            Text("Alle strømmer i sin egen kvalitet – bare tidslinjen deles.")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
        }
    }

    private func memberRow(_ member: PartyMember, room: PartyRoom) -> some View {
        HStack(spacing: 18) {
            PartyAvatar(member: member, size: 52)
            Text(member.name + (member.id == room.you ? " (deg)" : ""))
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 8)
            if member.isHost {
                Label("Vert", systemImage: "crown.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Brand.goldLight)
            }
            if !member.online {
                Text("Borte").font(.system(size: 22, weight: .medium)).foregroundStyle(.white.opacity(0.45))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func act(_ key: String, _ work: @escaping () async throws -> Void) {
        busy = key
        Task {
            do { try await work() } catch { session.notice = error.localizedDescription }
            busy = nil
        }
    }
}

// MARK: - Velg tittel

/// Fullskjerm søk med systemtastaturet; plakatene er fokusflater.
private struct TVPartyPicker: View {
    @Environment(AppModel.self) private var model
    let label: String
    let onDone: () -> Void
    @State private var query = ""
    @State private var results: [ItemSummary] = []
    @State private var loading = false
    @State private var busy: String?
    @State private var error: String?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 34) {
                Text(label == "Foreslå" ? "Foreslå noe" : "Finn noe å se")
                    .font(.sora(52, .semibold))
                    .foregroundStyle(.white)
                HStack(spacing: 24) {
                    TextField("Søk etter film eller serie", text: $query)
                        .font(.system(size: 30, weight: .medium))
                        .autocorrectionDisabled()
                        .frame(maxWidth: 900)
                    if loading { ProgressView() }
                    Spacer()
                    Button("Lukk", action: onDone).buttonStyle(TVPartyCapsuleStyle())
                }
                .focusSection()
                if let error { OnboardingErrorRow(message: error).font(.system(size: 24)) }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(240), spacing: 44), count: 6), alignment: .leading, spacing: 50) {
                    ForEach(results) { item in
                        VStack(alignment: .leading, spacing: 12) {
                            Button {
                                Task { await pick(item) }
                            } label: {
                                RemoteImage(url: model.api.imageURL(item.posterUrl ?? item.thumbUrl, width: ImageWidth.poster),
                                            placeholderSymbol: item.type == .movie ? "film" : "tv")
                                    .aspectRatio(2 / 3, contentMode: .fill)
                                    .frame(width: 240, height: 360)
                                    .clipped()
                                    .overlay {
                                        if busy == item.id { ProgressView().scaleEffect(1.5) }
                                    }
                            }
                            .buttonStyle(.card)
                            .disabled(busy != nil)
                            Text(PartyText.title(item)).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(PartyText.line(item)).font(.system(size: 19, weight: .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        }
                    }
                }
                .focusSection()
                if !loading, results.isEmpty, query.trimmingCharacters(in: .whitespaces).count >= 2 {
                    Text("Fant ingenting som passer «\(query)».").font(.system(size: 26)).foregroundStyle(.white.opacity(0.55))
                }
            }
            .padding(.horizontal, 90)
            .padding(.vertical, 60)
        }
        .scrollClipDisabled()
        .background(Brand.background.ignoresSafeArea())
        .task(id: query) { await search() }
        .onExitCommand(perform: onDone)
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { results = []; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        loading = true
        defer { loading = false }
        if let r = try? await model.api.search(text), !Task.isCancelled {
            results = Array((r.movies + r.shows + r.episodes).prefix(30))
        }
    }

    private func pick(_ item: ItemSummary) async {
        busy = item.id
        defer { busy = nil }
        do {
            try await PartySession.shared.pick(item)
            onDone()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Stengt

private struct TVPartyGone: View {
    let text: String
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 26) {
            Image(systemName: "person.2.slash").font(.system(size: 64)).foregroundStyle(Brand.goldLight)
            Text("Rommet er stengt").font(.sora(52, .semibold)).foregroundStyle(.white)
            Text(text).font(.system(size: 28, weight: .medium)).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
            Button("Til «Se sammen»", action: onBack)
                .buttonStyle(TVPartyCapsuleStyle())
        }
        .padding(60)
        .frame(maxWidth: 900)
        .skjoldGlass(.regular, cornerRadius: 40)
        .frame(maxWidth: .infinity, minHeight: 700)
    }
}

// MARK: - Merket i spilleren

/// «Se sammen» øverst i Apple TV-spilleren: kode, hvem som ser på og hvor i takt vi er. Ikke fokuserbart – det vises en
/// stund etter hver endring og mens videoen står på pause.
struct TVPartyPlayerBadge: View {
    let sync: PartyPlayerSync
    let isPaused: Bool
    @State private var visible = true
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        if let room = sync.room {
            VStack(alignment: .trailing, spacing: 10) {
                HStack(spacing: 14) {
                    PartySyncDot(state: sync.state, size: 14)
                    Text("Se sammen").font(.system(size: 24, weight: .semibold))
                    Text(PartyCode.spaced(room.code)).font(.plexMono(22, medium: true)).foregroundStyle(Brand.goldLight)
                    PartyAvatarStack(members: room.members, size: 38)
                }
                .padding(.leading, 22)
                .padding(.trailing, 10)
                .frame(height: 58)
                .skjoldGlass(.clear, in: Capsule(), tint: Color.black.opacity(0.4))
                if visible {
                    Text("\(sync.state.label) · \(sync.locked ? "Verten styrer avspillingen" : (sync.isHost ? "Du er verten" : "Alle kan styre"))")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.trailing, 12)
                        .transition(.opacity)
                }
            }
            .foregroundStyle(.white)
            .opacity(visible || isPaused ? 1 : 0.0)
            .animation(Motion.fade, value: visible)
            .onAppear { flash() }
            .onChange(of: sync.state) { _, _ in flash() }
            .onChange(of: room.members.count) { _, _ in flash() }
            .accessibilityElement(children: .combine)
        }
    }

    private func flash() {
        visible = true
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            visible = false
        }
    }
}
#endif

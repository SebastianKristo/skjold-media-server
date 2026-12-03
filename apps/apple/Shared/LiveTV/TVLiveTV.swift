#if os(tvOS)
import SwiftUI

// Direkte-TV på Apple TV – samme funksjoner som web (web/src/pages/LiveTvPage.tsx), laget for fjernkontrollen:
// • «Nå»: kanalkort (logo, programmet som går nå med fremdrift, neste program). Klikk = se kanalen; hold inne = meny
//   med «Om programmet» og neste program.
// • «TV-guide»: kanalene som rader og et vindu på 2½ time bortover, med «nå»-strek. Fokus flyttes med retningstastene;
//   høyre fra siste program (eller venstre fra første) flytter vinduet en halvtime. Klikk på et program åpner detaljene
//   («Se nå», «Ta opp»); klikk på kanalen til venstre starter den.
// • Spilleren (LivePlayer.swift): opp/ned bytter kanal.
// «Opptak» har egen rad i sidemenyen (LiveRecordingsView).

private enum TVLiveMode: String, CaseIterable, Identifiable {
    case now, guide
    var id: String { rawValue }
    var title: String { self == .now ? "Nå" : "TV-guide" }
}

struct TVLiveTVView: View {
    @Environment(AppModel.self) private var model
    /// Testkroken `-SkjoldOpen livetv:guide` leses uten å brukes opp: tvOS kan lage siden mer enn én gang.
    @State private var mode: TVLiveMode = LaunchHook.liveTVRequest == "guide" ? .guide : .now
    @State private var channels: [LiveChannel]?
    @State private var error: String?
    @State private var playing: LivePlayRequest?
    @State private var selection: LiveProgramSelection?

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            header
            switch mode {
            case .now: AnyView(nowGrid)
            case .guide:
                AnyView(TVLiveGuide(onProgram: { program, channel in
                    selection = LiveProgramSelection(program: program, channel: channel)
                }, onPlay: { channel in
                    playing = LivePlayRequest(channelId: channel.id)
                }))
            }
        }
        .padding(.top, TVChrome.barHeight + 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                Brand.background
                RadialGradient(colors: [Brand.gold.opacity(0.10), .clear], center: .topTrailing, startRadius: 0, endRadius: 1200)
            }
            .ignoresSafeArea()
        }
        .task {
            while !Task.isCancelled {
                do {
                    channels = try await model.api.liveChannels()
                    error = nil
                } catch {
                    if !(error is CancellationError) { self.error = error.localizedDescription }
                }
                await openLaunchTarget()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .fullScreenCover(item: $playing) { request in
            LivePlayerView(channelId: request.channelId, channels: channels ?? [], api: model.api, quality: model.preferredQuality)
                .environment(model)
        }
        .sheet(item: $selection) { chosen in
            TVLiveProgramView(selection: chosen) { channelId in
                selection = nil
                playing = LivePlayRequest(channelId: channelId)
            }
            .environment(model)
        }
    }

    private func openLaunchTarget() async {
        guard let target = LaunchHook.takeLiveTVTarget() else { return }
        switch target {
        case "spill":
            if let first = channels?.first { playing = LivePlayRequest(channelId: first.id) }
        case "program":
            if let first = channels?.first(where: { $0.now != nil }), let now = first.now {
                selection = LiveProgramSelection(program: now, channel: first)
            }
        default: break
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 24) {
            Text("Direkte-TV")
                .font(.sora(52, .semibold))
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            // Valgene rett etter tittelen (oppe til høyre står «DEMO»-pillen i demoen)
            HStack(spacing: 6) {
                ForEach(TVLiveMode.allCases) { option in
                    Button { mode = option } label: { Text(option.title) }
                        .buttonStyle(TVPillButtonStyle(isSelected: mode == option, fontSize: 22))
                }
            }
            .padding(6)
            .skjoldGlass(in: Capsule())
            Spacer()
            if let name = model.serverInfo?.name {
                Text(name)
                    .font(.plexMono(20, medium: true))
                    .foregroundStyle(Brand.goldLight.opacity(0.8))
                    .padding(.trailing, model.isDemo ? 140 : 0)
            }
        }
        .tvGutter()
        .focusSection()
    }

    @ViewBuilder
    private var nowGrid: some View {
        if let channels {
            if channels.isEmpty {
                ContentUnavailableView("Ingen kanaler ennå", systemImage: "tv",
                                       description: Text(model.user?.isAdmin == true
                                                          ? "Legg til kanaler under Administrer server › Direkte-TV i nettleseren."
                                                          : "Administratoren av serveren har ikke lagt til TV-kanaler."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 40, alignment: .top), count: 3), spacing: 44) {
                        ForEach(channels) { channel in
                            TVLiveChannelCard(channel: channel,
                                              onPlay: { playing = LivePlayRequest(channelId: channel.id) },
                                              onProgram: { selection = LiveProgramSelection(program: $0, channel: channel) })
                        }
                    }
                    .tvGutter()
                    .padding(.vertical, 30)
                }
                .scrollClipDisabled()
            }
        } else if let error {
            Text(error).font(.system(size: 29)).foregroundStyle(.white.opacity(0.7)).tvGutter()
        } else {
            LoadingView()
        }
    }
}

/// Kanalkortet på Apple TV: løftes i fokus (`.card`).
private struct TVLiveChannelCard: View {
    let channel: LiveChannel
    let onPlay: () -> Void
    let onProgram: (LiveProgram) -> Void
    @State private var now = Date()

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    LiveChannelChip(chip: channel.chip, height: 58)
                    if let number = channel.number {
                        Text("\(number)").font(.system(size: 24, weight: .semibold).monospacedDigit()).opacity(0.5)
                    }
                    Text(channel.name).font(.system(size: 27, weight: .semibold)).lineLimit(1)
                    if channel.now?.recording != nil { LiveRecDot(size: 14) }
                    Spacer(minLength: 0)
                    if let geo = channel.geoLabel { LivePill(text: geo, size: 18) }
                }
                Text(channel.now?.title ?? "Ingen programinformasjon")
                    .font(.system(size: 31, weight: .semibold))
                    .lineLimit(1)
                    .padding(.top, 4)
                if let current = channel.now {
                    Text([current.span, current.episodeTitle].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 23).monospacedDigit())
                        .opacity(0.6)
                        .lineLimit(1)
                    LiveProgressBar(value: current.progress(at: now), height: 5)
                } else {
                    Spacer(minLength: 0)
                }
                Text(channel.next.map { "Neste \(LiveTime.clock($0.start)): \($0.title)" } ?? " ")
                    .font(.system(size: 22, weight: .medium))
                    .opacity(0.5)
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(26)
            .frame(maxWidth: .infinity, minHeight: 250, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.card)
        .contextMenu {
            Button(action: onPlay) { Label("Se \(channel.name)", systemImage: "play.fill") }
            if let current = channel.now {
                Button { onProgram(current) } label: { Label("Om programmet", systemImage: "info.circle") }
            }
            if let next = channel.next {
                Button { onProgram(next) } label: { Label("Neste: \(next.title)", systemImage: "clock") }
            }
        }
        .accessibilityLabel("Se \(channel.name)\(channel.now.map { ": \($0.title)" } ?? "")")
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                now = Date()
            }
        }
    }
}

// MARK: - TV-guide

private struct TVLiveGuide: View {
    @Environment(AppModel.self) private var model
    let onProgram: (LiveProgram, LiveChannel) -> Void
    let onPlay: (LiveChannel) -> Void
    @State private var day = 0
    @State private var guide: LiveGuide?
    @State private var error: String?
    @State private var windowStart = TVLiveGuide.initialWindow(day: 0)
    @State private var now = Date()
    @FocusState private var focused: String?

    /// Vinduet som vises: 2½ time.
    private static let windowMinutes: Double = 150
    private static let sideW: CGFloat = 300
    private static let laneW: CGFloat = 1370
    private static let rowH: CGFloat = 96
    private static var px: CGFloat { laneW / CGFloat(windowMinutes) }
    private static let hours: Double = 27

    private var dayStart: Date {
        LiveTime.calendar.date(byAdding: .day, value: day, to: LiveTime.startOfDay()) ?? LiveTime.startOfDay()
    }
    private var windowEnd: Date { windowStart.addingTimeInterval(Self.windowMinutes * 60) }

    /// I dag: en halvtime før nå (rundet ned til halvtimen); andre dager kl. 18.
    static func initialWindow(day: Int) -> Date {
        let start = LiveTime.calendar.date(byAdding: .day, value: day, to: LiveTime.startOfDay()) ?? LiveTime.startOfDay()
        guard day == 0 else { return start.addingTimeInterval(18 * 3600) }
        let minutes = floor(Date().addingTimeInterval(-1800).timeIntervalSince(start) / 1800) * 1800
        return start.addingTimeInterval(max(0, minutes))
    }

    private func x(_ date: Date) -> CGFloat { CGFloat(date.timeIntervalSince(windowStart) / 60) * Self.px }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            toolbar
            timeRow
            if let guide {
                if guide.channels.isEmpty {
                    Text("Ingen kanaler ennå.").font(.system(size: 29)).foregroundStyle(.white.opacity(0.7)).tvGutter()
                } else {
                    AnyView(rows(guide))
                }
            } else if let error {
                Text(error).font(.system(size: 29)).foregroundStyle(.white.opacity(0.7)).tvGutter()
            } else {
                LoadingView()
            }
        }
        .task(id: day) {
            guide = nil
            windowStart = Self.initialWindow(day: day)
            do {
                guide = try await model.api.liveGuide(from: dayStart, to: dayStart.addingTimeInterval(Self.hours * 3600))
                error = nil
            } catch {
                if !(error is CancellationError) { self.error = error.localizedDescription }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            ForEach(0..<7, id: \.self) { index in
                let date = LiveTime.calendar.date(byAdding: .day, value: index, to: LiveTime.startOfDay()) ?? Date()
                Button { day = index } label: { Text(LiveTime.dayLabel(index, date)) }
                    .buttonStyle(TVPillButtonStyle(isSelected: day == index, fontSize: 21))
                    .accessibilityLabel(LiveTime.long(date))
            }
            Spacer(minLength: 20)
            Button { shift(-30) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(TVCircleButtonStyle(size: 60))
                .accessibilityLabel("Tidligere")
            Button {
                if day != 0 { day = 0 } else { windowStart = Self.initialWindow(day: 0) }
            } label: { Label("Nå", systemImage: "clock") }
                .buttonStyle(TVPillButtonStyle(isSelected: false, fontSize: 21))
            Button { shift(30) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(TVCircleButtonStyle(size: 60))
                .accessibilityLabel("Senere")
        }
        .tvGutter()
        .focusSection()
    }

    private var timeRow: some View {
        let slots = (0...Int(Self.windowMinutes / 30)).map { windowStart.addingTimeInterval(Double($0) * 1800) }
        let nowX = now >= windowStart && now < windowEnd ? x(now) : nil
        return ZStack(alignment: .leading) {
            Text(LiveTime.long(windowStart))
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: Self.sideW, alignment: .leading)
            ForEach(slots.dropLast(), id: \.self) { slot in
                Text(LiveTime.clock(slot))
                    .font(.system(size: 22, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.leading, Self.sideW + 12 + x(slot) + 8)
            }
            if let nowX {
                Text(LiveTime.clock(now))
                    .font(.system(size: 19, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Brand.goldLight))
                    .padding(.leading, Self.sideW + 12 + nowX - 30)
            }
        }
        .frame(height: 36)
        .tvGutter()
    }

    private func rows(_ guide: LiveGuide) -> some View {
        let byChannel = Dictionary(grouping: guide.programs, by: \.channelId)
        let nowX = now >= windowStart && now < windowEnd ? x(now) : nil
        return ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(guide.channels) { channel in
                    row(channel, programs: byChannel[channel.id] ?? [])
                }
            }
            .overlay(alignment: .topLeading) {
                if let nowX {
                    Rectangle()
                        .fill(Brand.goldLight)
                        .frame(width: 3)
                        .padding(.leading, Self.sideW + 12 + nowX - 1)
                        .allowsHitTesting(false)
                }
            }
            .tvGutter()
            .padding(.vertical, 16)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    private func visible(_ programs: [LiveProgram]) -> [LiveProgram] {
        programs.filter { $0.end > windowStart && $0.start < windowEnd }.sorted { $0.start < $1.start }
    }

    private func row(_ channel: LiveChannel, programs: [LiveProgram]) -> some View {
        let shown = visible(programs)
        return HStack(spacing: 12) {
            Button { onPlay(channel) } label: {
                HStack(spacing: 14) {
                    Text(channel.number.map(String.init) ?? "")
                        .font(.system(size: 22, weight: .semibold).monospacedDigit())
                        .opacity(0.5)
                        .frame(width: 40, alignment: .trailing)
                    LiveChannelChip(chip: channel.chip, height: 50)
                    Text(channel.name).font(.system(size: 22, weight: .semibold)).lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(width: Self.sideW, height: Self.rowH)
            }
            .buttonStyle(LiveRowButtonStyle(cornerRadius: 18))
            .focused($focused, equals: "ch-\(channel.id)")
            .accessibilityLabel("Se \(channel.numberedName)")
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.03))
                    .frame(width: Self.laneW, height: Self.rowH)
                if shown.isEmpty {
                    Text("Ingen programinformasjon")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.4))
                        .padding(.leading, 20)
                        .frame(height: Self.rowH)
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, program in
                    let s = max(program.start, windowStart)
                    let e = min(program.end, windowEnd)
                    Button { onProgram(program, channel) } label: {
                        TVGuideCellContent(program: program, now: now)
                            .frame(width: max(24, x(e) - x(s) - 6), height: Self.rowH)
                    }
                    .buttonStyle(TVGuideCellStyle(airing: program.isAiring(at: now), past: program.hasEnded(at: now),
                                                  recording: program.recording != nil))
                    .focused($focused, equals: program.id)
                    .onMoveCommand { direction in
                        if direction == .right, index == shown.count - 1 { edge(+30, row: programs, last: true) }
                        if direction == .left, index == 0, windowStart > dayStart { edge(-30, row: programs, last: false) }
                    }
                    .padding(.leading, x(s) + 3)
                }
            }
            .frame(width: Self.laneW, height: Self.rowH, alignment: .topLeading)
        }
    }

    /// Flytter vinduet en halvtime når fokus er på kanten, og setter fokus på programmet på samme kant i den nye visningen.
    private func edge(_ minutes: Double, row programs: [LiveProgram], last: Bool) {
        shift(minutes)
        let now = visible(programs)
        if let target = last ? now.last : now.first {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                focused = target.id
            }
        }
    }

    private func shift(_ minutes: Double) {
        let lower = dayStart
        let upper = dayStart.addingTimeInterval(Self.hours * 3600 - Self.windowMinutes * 60)
        let next = windowStart.addingTimeInterval(minutes * 60)
        withAnimation(.snappy) { windowStart = min(max(next, lower), upper) }
    }
}

/// Innholdet i en rute i TV-guiden.
private struct TVGuideCellContent: View {
    let program: LiveProgram
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if program.recording != nil { LiveRecDot(size: 12) }
                Text(program.title).font(.system(size: 24, weight: .semibold)).lineLimit(1)
            }
            Text(program.span).font(.system(size: 19).monospacedDigit()).opacity(0.6).lineLimit(1)
            Spacer(minLength: 0)
            if program.isAiring(at: now) {
                LiveProgressBar(value: program.progress(at: now), height: 4)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Ruten: lysere når programmet går, dempet når det er over; hvit med svart tekst i fokus.
private struct TVGuideCellStyle: ButtonStyle {
    let airing: Bool
    let past: Bool
    let recording: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, airing: airing, past: past, recording: recording)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let airing: Bool
        let past: Bool
        let recording: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isFocused ? Color.white : Color.white.opacity(airing ? 0.16 : 0.07))
                }
                .overlay {
                    if recording && !isFocused {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LiveColor.live.opacity(0.7), lineWidth: 2)
                    }
                }
                .opacity(past && !isFocused ? 0.5 : 1)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.05 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 16, y: 8)
                .zIndex(isFocused ? 1 : 0)
                .animation(.spring(duration: 0.22), value: isFocused)
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

// MARK: - Programdetaljer

/// Programdetaljene på Apple TV: kanal, tid, beskrivelse, merker, «Se nå» (når programmet går) og «Ta opp».
private struct TVLiveProgramView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let selection: LiveProgramSelection
    let onPlay: (String) -> Void
    @State private var program: LiveProgram

    init(selection: LiveProgramSelection, onPlay: @escaping (String) -> Void) {
        self.selection = selection
        self.onPlay = onPlay
        _program = State(initialValue: selection.program)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let channel = selection.channel {
                HStack(spacing: 16) {
                    LiveChannelChip(chip: channel.chip, height: 56)
                    Text(channel.numberedName).font(.system(size: 29, weight: .semibold))
                    if let geo = channel.geoLabel { LivePill(text: geo, size: 19) }
                }
            }
            Text(program.title)
                .font(.sora(56, .semibold))
                .lineLimit(2)
            HStack(spacing: 16) {
                Text("\(LiveTime.long(program.start)) · \(program.span)")
                    .font(.system(size: 27, weight: .medium).monospacedDigit())
                    .opacity(0.7)
                if program.isAiring() { LiveBadge(text: "NÅ", size: 20) }
            }
            if program.isAiring() {
                LiveProgressBar(value: program.progress(), height: 6).frame(maxWidth: 900)
            }
            if let episode = program.episodeTitle, !episode.isEmpty {
                Text(episode).font(.system(size: 31, weight: .semibold))
            }
            if let overview = program.overview, !overview.isEmpty {
                Text(overview)
                    .font(.system(size: 27))
                    .opacity(0.8)
                    .lineLimit(5)
                    .frame(maxWidth: 1300, alignment: .leading)
            }
            if !program.tags.isEmpty {
                HStack(spacing: 10) {
                    ForEach(program.tags.prefix(8), id: \.self) { LivePill(text: $0, size: 19) }
                }
            }
            HStack(spacing: 20) {
                if program.isAiring() {
                    Button {
                        onPlay(selection.channel?.id ?? program.channelId)
                    } label: {
                        Label("Se nå", systemImage: "play.fill").font(.system(size: 29, weight: .semibold))
                    }
                    .buttonStyle(TVPlayCapsuleStyle())
                    .prefersDefaultFocus(true, in: scope)
                }
                Button("Lukk") { dismiss() }
                    .buttonStyle(TVPillButtonStyle(isSelected: false, fontSize: 24))
            }
            .padding(.top, 8)
            .focusSection()
            LiveRecordActions(program: program) { program = $0 }
                .focusSection()
        }
        .foregroundStyle(.white)
        .padding(80)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .focusScope(scope)
        .background {
            ZStack {
                Brand.background.opacity(0.92)
                RadialGradient(colors: [Brand.gold.opacity(0.12), .clear], center: .topLeading, startRadius: 0, endRadius: 1300)
            }
            .ignoresSafeArea()
        }
        .task {
            guard !program.placeholder, var full = try? await model.api.liveProgram(program.id) else { return }
            if full.recording == nil { full.recording = program.recording }
            program = full
        }
    }

    @Namespace private var scope
}
#endif

#if os(iOS)
import SwiftUI

// Direkte-TV på iPhone og iPad – en kopi av nettversjonen (web/src/pages/LiveTvPage.tsx):
// • «Nå»: kanalkort med kanalens egen logo på bakgrunnen serveren har valgt, programmet som går nå med fremdrift, og
//   neste program (trykk for detaljer).
// • «TV-guide»: kanalene som rader og tiden bortover i halvtimer, «nå»-strek, dagvelger for i dag + 6 dager, og
//   programdetaljer med «Se nå» og «Ta opp» når man trykker på et program.
// • «Opptak»: Planlagt / Tar opp nå / Ferdige og seriene (ikke for barneprofiler).
// iPad: egen fane i systemets fanelinje øverst (PadTabs.swift). iPhone: «Direkte-TV» i profilmenyen åpner siden som et ark.

enum LiveTVMode: String, CaseIterable, Identifiable {
    case now, guide, rec
    var id: String { rawValue }
    var title: String {
        switch self {
        case .now: "Nå"
        case .guide: "TV-guide"
        case .rec: "Opptak"
        }
    }
}

struct LiveTVScreen: View {
    @Environment(AppModel.self) private var model
    @State private var mode: LiveTVMode = .now
    @State private var channels: [LiveChannel]?
    @State private var error: String?
    @State private var playing: LivePlayRequest?
    @State private var selection: LiveProgramSelection?

    private var modes: [LiveTVMode] {
        model.user?.isKid == true ? [.now, .guide] : LiveTVMode.allCases
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            switch mode {
            case .now: AnyView(nowList)
            case .guide:
                AnyView(LiveGuideGrid(onProgram: { program, channel in
                    selection = LiveProgramSelection(program: program, channel: channel)
                }))
            case .rec: AnyView(LiveRecordingsView())
            }
        }
        .padding(.top, PhoneMetrics.regular ? 8 : 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { PhoneCanvas() }
        .preferredColorScheme(.dark)
        .task {
            while !Task.isCancelled {
                do {
                    channels = try await model.api.liveChannels()
                    error = nil
                } catch {
                    if !(error is CancellationError) { self.error = error.localizedDescription }
                }
                await openLaunchTarget()
                // Nytt program begynner: hent nå/neste på nytt
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .fullScreenCover(item: $playing) { request in
            LivePlayerView(channelId: request.channelId, channels: channels ?? [], api: model.api, quality: model.preferredQuality)
                .environment(model)
        }
        .sheet(item: $selection) { chosen in
            LiveProgramSheet(selection: chosen) { channelId in
                selection = nil
                playing = LivePlayRequest(channelId: channelId)
            }
            .environment(model)
        }
    }

    /// Testkroken (`-SkjoldOpen livetv:…`, LaunchHook.swift): velger visningen eller åpner spilleren / et program.
    private func openLaunchTarget() async {
        guard let target = LaunchHook.takeLiveTVTarget() else { return }
        switch target {
        case "guide": mode = .guide
        case "opptak": mode = .rec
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
        VStack(alignment: .leading, spacing: 12) {
            PhoneTitle(title: "Direkte-TV", subtitle: model.serverInfo?.name)
            PillPicker(options: modes, selection: $mode, title: \.title)
                .padding(4)
                .skjoldGlass(in: Capsule(), interactive: true)
                .fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, PhoneMetrics.gutter)
    }

    // MARK: Nå

    @ViewBuilder
    private var nowList: some View {
        if let channels {
            if channels.isEmpty {
                LiveEmptyChannels()
            } else {
                ScrollView(.vertical) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: PhoneMetrics.regular ? 330 : 300), spacing: 14, alignment: .top)],
                              spacing: 14) {
                        ForEach(channels) { channel in
                            LiveNowTile(channel: channel,
                                        onPlay: { playing = LivePlayRequest(channelId: channel.id) },
                                        onProgram: { selection = LiveProgramSelection(program: $0, channel: channel) })
                        }
                    }
                    .padding(.horizontal, PhoneMetrics.gutter)
                    .padding(.bottom, 32)
                }
                .scrollContentBackground(.hidden)
            }
        } else if let error {
            ErrorStateView(message: error)
        } else {
            LoadingView()
        }
    }
}

/// «Ingen kanaler ennå» (administratoren legger dem til i nettleseren).
struct LiveEmptyChannels: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Ingen kanaler ennå", systemImage: "tv")
        } description: {
            Text(model.user?.isAdmin == true
                 ? "Velg lovlige gratiskanaler eller legg til en egen kilde under Administrer server › Direkte-TV i nettleseren."
                 : "Administratoren av serveren har ikke lagt til TV-kanaler.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Kanalkortet i «Nå»: logo, nummer og navn, programmet som går nå med tid og fremdrift, og «Neste».
struct LiveNowTile: View {
    @Environment(AppModel.self) private var model
    let channel: LiveChannel
    let onPlay: () -> Void
    let onProgram: (LiveProgram) -> Void
    @State private var now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onPlay) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        LiveChannelChip(chip: channel.chip, height: 36)
                        if let number = channel.number {
                            Text("\(number)").font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.5))
                        }
                        Text(channel.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        if let geo = channel.geoLabel { LivePill(text: geo) }
                        if channel.now?.recording != nil { LiveRecDot() }
                        Spacer(minLength: 4)
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 32, height: 32)
                            .skjoldGlass(.clear, in: Circle())
                    }
                    Text(channel.now?.title ?? "Ingen programinformasjon")
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                        .padding(.top, 2)
                    if let current = channel.now {
                        Text([current.span, current.episodeTitle].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                        LiveProgressBar(value: current.progress(at: now))
                            .padding(.top, 2)
                    }
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Se \(channel.name)\(channel.now.map { ": \($0.title)" } ?? "")")
            if let next = channel.next {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                Button { onProgram(next) } label: {
                    HStack(spacing: 8) {
                        Text("Neste \(LiveTime.clock(next.start))")
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.5))
                        Text(next.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).opacity(0.4)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contextMenu {
            if let current = channel.now {
                Button { onProgram(current) } label: { Label("Om programmet", systemImage: "info.circle") }
            }
            Button(action: onPlay) { Label("Se \(channel.name)", systemImage: "play.fill") }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                now = Date()
            }
        }
    }
}

// MARK: - TV-guide

/// Rutenettet: kanalene som rader (fast til venstre), tiden bortover (fast øverst), «nå»-strek og dagvelger.
struct LiveGuideGrid: View {
    @Environment(AppModel.self) private var model
    let onProgram: (LiveProgram, LiveChannel) -> Void
    @State private var day = 0
    @State private var guide: LiveGuide?
    @State private var error: String?
    @State private var now = Date()
    @State private var offset: CGPoint = .zero
    @State private var scrollRequest = 0

    private var px: CGFloat { PhoneMetrics.regular ? 4 : 3 }
    private var rowH: CGFloat { PhoneMetrics.regular ? 64 : 58 }
    private var sideW: CGFloat { PhoneMetrics.regular ? 176 : 86 }
    private let headerH: CGFloat = 32
    /// Dagen fra 00:00 til 03:00 neste natt (sene programmer), som web.
    private let hours: Double = 27

    private var dayStart: Date {
        LiveTime.calendar.date(byAdding: .day, value: day, to: LiveTime.startOfDay()) ?? LiveTime.startOfDay()
    }
    private var dayEnd: Date { dayStart.addingTimeInterval(hours * 3600) }
    private var width: CGFloat { CGFloat(hours * 60) * px }

    private func x(_ date: Date) -> CGFloat { CGFloat(date.timeIntervalSince(dayStart) / 60) * px }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toolbar
            if let guide {
                if guide.channels.isEmpty {
                    LiveEmptyChannels()
                } else {
                    AnyView(grid(guide))
                }
            } else if let error {
                Text(error).foregroundStyle(.white.opacity(0.7)).padding(PhoneMetrics.gutter)
                Spacer()
            } else {
                LoadingView()
            }
        }
        .task(id: day) {
            guide = nil
            do {
                guide = try await model.api.liveGuide(from: dayStart, to: dayEnd)
                error = nil
                scrollRequest += 1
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
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { index in
                        let date = LiveTime.calendar.date(byAdding: .day, value: index, to: LiveTime.startOfDay()) ?? Date()
                        Button { day = index } label: {
                            Text(LiveTime.dayLabel(index, date))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(day == index ? Color.black : Color.white.opacity(0.85))
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(Capsule().fill(day == index ? Color.white : Color.white.opacity(0.08)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(LiveTime.long(date))
                        .accessibilityAddTraits(day == index ? .isSelected : [])
                    }
                }
                .padding(.horizontal, PhoneMetrics.gutter)
            }
            .fixedSize(horizontal: false, vertical: true)
            Button {
                if day != 0 { day = 0 } else { scrollRequest += 1 }
            } label: {
                Label("Nå", systemImage: "clock")
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .skjoldGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.trailing, PhoneMetrics.gutter)
        }
    }

    /// Hvor guiden skal stå når den åpnes: i dag ved «nå» (en halvtime før), andre dager kl. 18.
    private var anchorX: CGFloat {
        let target = day == 0 ? Date() : dayStart.addingTimeInterval(18 * 3600)
        return max(0, x(target) - 30 * px)
    }

    private func grid(_ guide: LiveGuide) -> some View {
        let byChannel = Dictionary(grouping: guide.programs, by: \.channelId)
        let height = headerH + rowH * CGFloat(guide.channels.count)
        let nowX: CGFloat? = (now >= dayStart && now < dayEnd) ? x(now) : nil
        return ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical], showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(width: 1, height: 1).id("anchor").padding(.leading, anchorX)
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: headerH)
                        ForEach(guide.channels) { channel in
                            HStack(spacing: 0) {
                                Color.clear.frame(width: sideW)
                                lane(channel, programs: byChannel[channel.id] ?? [])
                            }
                            .frame(height: rowH)
                        }
                    }
                    if let nowX {
                        Rectangle()
                            .fill(Brand.goldLight)
                            .frame(width: 2, height: rowH * CGFloat(guide.channels.count))
                            .padding(.leading, sideW + nowX - 1)
                            .padding(.top, headerH)
                            .allowsHitTesting(false)
                    }
                    channelColumn(guide.channels)
                        .offset(x: max(0, offset.x))
                    timeHeader(nowX: nowX)
                        .offset(y: max(0, offset.y))
                    // Hjørnet over kanalkolonnen: dagen
                    Text(LiveTime.dayLabel(day, dayStart))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: sideW, height: headerH)
                        .background(Self.surface)
                        .offset(x: max(0, offset.x), y: max(0, offset.y))
                }
                .frame(width: sideW + width, height: height, alignment: .topLeading)
            }
            .modifier(LiveScrollOffsetReader(offset: $offset))
            .modifier(LiveGuideScroller(x: anchorX, request: scrollRequest) {
                // iOS 17: via ScrollViewReader
                proxy.scrollTo("anchor", anchor: .topLeading)
            })
        }
    }

    private static let surface = Color(white: 0.085)

    private func channelColumn(_ channels: [LiveChannel]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: headerH)
            ForEach(channels) { channel in
                HStack(spacing: 8) {
                    Text(channel.number.map(String.init) ?? "")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(width: 22, alignment: .trailing)
                    LiveChannelChip(chip: channel.chip, height: PhoneMetrics.regular ? 30 : 28)
                    if PhoneMetrics.regular {
                        Text(channel.name).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .padding(.leading, 4)
                .frame(width: sideW, height: rowH)
                .background(Self.surface)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
                .overlay(alignment: .trailing) { Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1) }
                .accessibilityLabel(channel.numberedName)
            }
        }
    }

    private func timeHeader(nowX: CGFloat?) -> some View {
        let slots = (0..<Int(hours * 2)).map { dayStart.addingTimeInterval(Double($0) * 1800) }
        return ZStack(alignment: .topLeading) {
            Self.surface.frame(width: sideW + width, height: headerH)
            ForEach(slots, id: \.self) { slot in
                let hour = LiveTime.calendar.component(.minute, from: slot) == 0
                Text(LiveTime.clock(slot))
                    .font(.system(size: 12, weight: hour ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(.white.opacity(hour ? 0.75 : 0.45))
                    .padding(.leading, sideW + x(slot) + 6)
                    .frame(height: headerH)
            }
            if let nowX {
                Text(LiveTime.clock(now))
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Brand.goldLight))
                    .padding(.leading, max(0, sideW + nowX - 20))
                    .frame(height: headerH)
            }
        }
        .frame(width: sideW + width, height: headerH, alignment: .topLeading)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }

    private func lane(_ channel: LiveChannel, programs: [LiveProgram]) -> some View {
        let visible = programs.filter { $0.end > dayStart && $0.start < dayEnd }
        return ZStack(alignment: .topLeading) {
            Color.clear.frame(width: width, height: rowH)
            ForEach(visible) { program in
                let s = max(program.start, dayStart)
                let e = min(program.end, dayEnd)
                Button { onProgram(program, channel) } label: {
                    LiveGuideCell(program: program, now: now)
                }
                .buttonStyle(.plain)
                .frame(width: max(4, x(e) - x(s) - 2), height: rowH - 6)
                .padding(.leading, x(s) + 1)
                .padding(.top, 3)
            }
        }
        .frame(width: width, height: rowH, alignment: .topLeading)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1) }
    }
}

/// Ett program i rutenettet: tittel og tid; det som går nå er lysere og har fremdrift, det som er over er dempet.
struct LiveGuideCell: View {
    let program: LiveProgram
    let now: Date

    var body: some View {
        let airing = program.isAiring(at: now)
        let past = program.hasEnded(at: now)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if program.recording != nil { LiveRecDot(size: 7) }
                Text(program.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            Text(program.span)
                .font(.system(size: 11).monospacedDigit())
                .opacity(0.6)
                .lineLimit(1)
            Spacer(minLength: 0)
            if airing {
                LiveProgressBar(value: program.progress(at: now), height: 2)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(airing ? 0.15 : (program.placeholder ? 0.03 : 0.07)))
        )
        .overlay {
            if program.recording != nil {
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(LiveColor.live.opacity(0.6), lineWidth: 1)
            }
        }
        .opacity(past ? 0.5 : 1)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Ruller guiden til «nå» (eller kl. 18) når den åpnes og ved «Nå». iOS 18: `ScrollPosition`; iOS 17: ScrollViewReader.
private struct LiveGuideScroller: ViewModifier {
    let x: CGFloat
    let request: Int
    let fallback: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.modifier(LiveGuideScrollPosition(x: x, request: request))
        } else {
            content.task(id: request) {
                try? await Task.sleep(for: .milliseconds(300))
                fallback()
            }
        }
    }
}

@available(iOS 18, *)
private struct LiveGuideScrollPosition: ViewModifier {
    let x: CGFloat
    let request: Int
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .task(id: request) {
                try? await Task.sleep(for: .milliseconds(150))
                withAnimation(request > 1 ? .snappy : nil) { position.scrollTo(point: CGPoint(x: x, y: 0)) }
            }
    }
}

/// Leser hvor langt guiden er rullet (iOS 18), så kanalkolonnen og tidslinjen står fast. iOS 17: de ruller med.
private struct LiveScrollOffsetReader: ViewModifier {
    @Binding var offset: CGPoint

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollGeometryChange(for: CGPoint.self) { geometry in
                CGPoint(x: geometry.contentOffset.x + geometry.contentInsets.leading,
                        y: geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, value in
                offset = value
            }
        } else {
            content
        }
    }
}

// MARK: - Programdetaljer

/// Programdetaljene: kanal, tid, «NÅ», beskrivelse, merker, «Ta opp» og «Se nå» når programmet går.
struct LiveProgramSheet: View {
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
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    if let channel = selection.channel {
                        LiveChannelChip(chip: channel.chip, height: 28)
                        Text(channel.numberedName).font(.system(size: 15, weight: .semibold))
                        if let geo = channel.geoLabel { LivePill(text: geo) }
                    }
                    Spacer()
                    GlassIconButton(systemImage: "xmark", label: "Lukk", size: 34) { dismiss() }
                }
                Text(program.title)
                    .font(.sora(26, .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Text("\(LiveTime.long(program.start)) · \(program.span)")
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                    if program.isAiring() { LiveBadge(text: "NÅ", size: 11) }
                }
                if program.isAiring() { LiveProgressBar(value: program.progress()) }
                if let episode = program.episodeTitle, !episode.isEmpty {
                    Text(episode).font(.system(size: 16, weight: .semibold))
                }
                if let overview = program.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !program.tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(program.tags, id: \.self) { LivePill(text: $0, size: 12) }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                LiveRecordActions(program: program) { program = $0 }
                HStack(spacing: 12) {
                    if program.isAiring() {
                        Button {
                            onPlay(selection.channel?.id ?? program.channelId)
                        } label: {
                            Label("Se nå", systemImage: "play.fill").font(.system(size: 16, weight: .semibold))
                        }
                        .skjoldPrimaryButton()
                        .largeControlSize()
                    }
                    Button("Lukk") { dismiss() }
                        .skjoldSecondaryButton()
                        .largeControlSize()
                }
                .padding(.top, 4)
            }
            .foregroundStyle(.white)
            .padding(22)
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(.ultraThinMaterial)
        .preferredColorScheme(.dark)
        .task {
            // Detaljene (beskrivelsen kan mangle i listene)
            guard !program.placeholder, var full = try? await model.api.liveProgram(program.id) else { return }
            if full.recording == nil { full.recording = program.recording }
            program = full
        }
    }
}
#endif

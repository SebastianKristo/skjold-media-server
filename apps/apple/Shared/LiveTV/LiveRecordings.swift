#if os(iOS) || os(tvOS)
import SwiftUI

// Opptak (DVR) på iPhone, iPad og Apple TV – som web (web/src/pages/Recordings.tsx, docs/DIREKTE-TV.md § Opptak):
// «Ta opp dette programmet» og «Ta opp serien» (bare nye, behold de siste N, slett etter X dager) i programdetaljene og
// spilleren, og opptakslisten med Planlagt / Tar opp nå / Ferdige og seriene som tas opp. Ferdige opptak ligger i
// biblioteket «Opptak» og spilles som vanlige titler. Barneprofiler kan ikke ta opp (serveren svarer 403).

private let keepCounts = [0, 3, 5, 10, 20]
private let keepDaysOptions = [0, 7, 14, 30, 90]

/// «Ta opp dette programmet» / «Ta opp serien». Vises ikke for barneprofiler, plassholdere og programmer som er over.
struct LiveRecordActions: View {
    @Environment(AppModel.self) private var model
    let program: LiveProgram
    var onChanged: (LiveProgram) -> Void = { _ in }
    @State private var busy = false
    @State private var series = false
    @State private var newOnly = true
    @State private var keepCount = 0
    @State private var keepDays = 0
    @State private var mark: String?
    @State private var error: String?

    var body: some View {
        if model.canRecordLiveTV, program.canRecord(isKid: model.user?.isKid == true) {
            if let mark = mark ?? program.recording {
                HStack(spacing: 10) {
                    LiveRecDot(size: Self.font * 0.6)
                    Text(mark == "series" ? "Serien tas opp" : "Programmet tas opp")
                        .font(.system(size: Self.font, weight: .semibold))
                }
                .foregroundStyle(.white)
                .accessibilityElement(children: .combine)
            } else {
                AnyView(actions)
            }
        }
    }

    #if os(tvOS)
    static let font: CGFloat = 26
    #else
    static let font: CGFloat = 15
    #endif

    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                secondary("Ta opp dette programmet", "record.circle") { Task { await record(series: false) } }
                secondary(series ? "Skjul serievalg" : "Ta opp serien", "square.stack") {
                    withAnimation(.snappy) { series.toggle() }
                }
            }
            if series {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Alle sendinger av «\(program.title)» på denne kanalen.")
                        .font(.system(size: Self.font * 0.9))
                        .foregroundStyle(.white.opacity(0.7))
                    Toggle("Bare nye episoder (ikke reprise)", isOn: $newOnly)
                        .font(.system(size: Self.font))
                    HStack(spacing: 16) {
                        Picker("Behold", selection: $keepCount) {
                            ForEach(keepCounts, id: \.self) { n in
                                Text(n == 0 ? "Behold alle" : "Behold de siste \(n)").tag(n)
                            }
                        }
                        .pickerStyle(.menu)
                        Picker("Slett etter", selection: $keepDays) {
                            ForEach(keepDaysOptions, id: \.self) { n in
                                Text(n == 0 ? "Slett aldri" : "Slett etter \(n) dager").tag(n)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    primary(busy ? "Lagrer …" : "Ta opp serien") { Task { await record(series: true) } }
                }
                .padding(Self.font * 0.9)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
                .transition(.opacity)
            }
            if let error {
                Label(error, systemImage: "info.circle")
                    .font(.system(size: Self.font * 0.9, weight: .medium))
                    .foregroundStyle(Color(red: 1, green: 0.4, blue: 0.36))
            }
        }
        .disabled(busy)
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func secondary(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        Button(action: action) { Label(title, systemImage: symbol) }
            .buttonStyle(TVPillButtonStyle(isSelected: false, fontSize: 23))
        #else
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 14, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .skjoldGlass(in: Capsule(), interactive: true)
        }
        .skjoldPlainButton()
        #endif
    }

    @ViewBuilder
    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        Button(action: action) { Text(title).font(.system(size: 26, weight: .semibold)) }
            .buttonStyle(TVPlayCapsuleStyle())
        #else
        // Hvit kapsel (DESIGN.md: hvit = hovedhandling som ikke er avspilling)
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 20)
                .frame(height: 42)
                .background(Capsule().fill(Color.white))
        }
        .skjoldPlainButton()
        #endif
    }

    private func record(series asSeries: Bool) async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            _ = try await model.api.liveRecord(programId: program.id, series: asSeries, newOnly: newOnly,
                                               keepCount: keepCount == 0 ? nil : keepCount,
                                               keepDays: keepDays == 0 ? nil : keepDays)
            let value = asSeries ? "series" : "program"
            mark = value
            series = false
            var changed = program
            changed.recording = value
            onChanged(changed)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// «Ta opp» fra spilleren: programmet som går nå, med de samme valgene.
struct LiveRecordSheet: View {
    @Environment(\.dismiss) private var dismiss
    let program: LiveProgram
    var onChanged: (LiveProgram) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Ta opp")
                    .font(.system(size: LiveRecordActions.font * 0.8, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(Brand.goldLight)
                Spacer()
                #if os(iOS)
                GlassIconButton(systemImage: "xmark", label: "Lukk", size: 34) { dismiss() }
                #endif
            }
            Text(program.title)
                .font(.sora(LiveRecordActions.font * 1.6, .semibold))
            Text([program.span, program.episodeTitle].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: LiveRecordActions.font).monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
            LiveRecordActions(program: program, onChanged: onChanged)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(LiveRecordActions.font * 1.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationBackground(.ultraThinMaterial)
        #else
        .frame(width: 1100)
        #endif
        .preferredColorScheme(.dark)
    }
}

// MARK: - Opptakslisten

private enum RecordingsTab: String, CaseIterable, Identifiable {
    case scheduled, recording, done
    var id: String { rawValue }
    var title: String {
        switch self {
        case .scheduled: "Planlagt"
        case .recording: "Tar opp nå"
        case .done: "Ferdige"
        }
    }
}

/// Opptakene: Planlagt / Tar opp nå / Ferdige, seriene som tas opp og diskplassen. Oppdateres hvert 15. sekund.
struct LiveRecordingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.navigate) private var navigate
    @State private var data: LiveRecordingsOverview?
    @State private var error: String?
    @State private var tab: RecordingsTab = .scheduled
    @State private var chosen: LiveRecording?
    @State private var chosenRule: LiveRecordingRule?
    /// Apple TV: overskrift og plass til sidemenyen.
    var tvHeader = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: Self.spacing) {
                #if os(tvOS)
                if tvHeader {
                    Text("Opptak")
                        .font(.sora(52, .semibold))
                        .foregroundStyle(.white)
                        .padding(.top, TVChrome.barHeight)
                        .accessibilityAddTraits(.isHeader)
                }
                #endif
                if model.user?.isKid == true {
                    message("Barneprofiler kan ikke ta opp.", symbol: "record.circle")
                } else if let data {
                    AnyView(content(data))
                } else if let error {
                    message(error, symbol: "exclamationmark.triangle")
                } else {
                    LoadingView().frame(height: 240)
                }
            }
            .padding(.horizontal, Self.gutter)
            #if os(tvOS)
            .padding(.leading, tvHeader ? TVChrome.rail - TVChrome.gutter : 0)
            #endif
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .task {
            guard model.user?.isKid != true else { return }
            while !Task.isCancelled {
                do {
                    data = try await model.api.liveRecordings()
                    error = nil
                } catch {
                    if !(error is CancellationError) { self.error = error.localizedDescription }
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .confirmationDialog(chosen?.title ?? "", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                            titleVisibility: .visible, presenting: chosen) { recording in
            actions(for: recording)
        } message: { recording in
            Text("\(recording.channelName) · \(recording.when)")
        }
        .confirmationDialog(chosenRule?.title ?? "", isPresented: Binding(get: { chosenRule != nil }, set: { if !$0 { chosenRule = nil } }),
                            titleVisibility: .visible, presenting: chosenRule) { rule in
            Button("Stopp serien", role: .destructive) {
                act { try await model.api.liveDeleteRule(rule.id) }
            }
            Button("Avbryt", role: .cancel) {}
        } message: { _ in
            Text("Planlagte opptak fjernes. Ferdige opptak blir liggende.")
        }
    }

    #if os(tvOS)
    static let spacing: CGFloat = 26
    static let gutter: CGFloat = TVChrome.gutter
    static let font: CGFloat = 27
    #else
    static let spacing: CGFloat = 14
    static var gutter: CGFloat { PhoneMetrics.gutter }
    static let font: CGFloat = 15
    #endif

    private func groups(_ data: LiveRecordingsOverview) -> [RecordingsTab: [LiveRecording]] {
        let list = data.recordings
        return [
            .scheduled: list.filter { $0.status == "scheduled" }.sorted { $0.start < $1.start },
            .recording: list.filter { $0.status == "recording" },
            .done: list.filter { ["done", "failed", "cancelled"].contains($0.status) }.sorted { $0.start > $1.start },
        ]
    }

    @ViewBuilder
    private func content(_ data: LiveRecordingsOverview) -> some View {
        let grouped = groups(data)
        tabBar(grouped)
        if let disk = data.diskText {
            Label(disk, systemImage: "internaldrive")
                .font(.system(size: Self.font * 0.85, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
        }
        let shown = grouped[tab] ?? []
        if shown.isEmpty {
            message(emptyText, symbol: tab == .recording ? "record.circle" : "tray")
        } else {
            ForEach(shown) { recording in
                row(recording)
            }
        }
        if !data.rules.isEmpty {
            Text("Serier som tas opp")
                .font(.sora(Self.font * 1.3, .semibold))
                .foregroundStyle(.white)
                .padding(.top, Self.spacing)
            ForEach(data.rules) { rule in
                ruleRow(rule)
            }
        }
    }

    private var emptyText: String {
        switch tab {
        case .scheduled: "Ingen planlagte opptak. Velg «Ta opp» i TV-guiden eller i spilleren."
        case .recording: "Ingenting tas opp akkurat nå."
        case .done: "Ingen ferdige opptak ennå."
        }
    }

    private func tabBar(_ groups: [RecordingsTab: [LiveRecording]]) -> some View {
        HStack(spacing: 6) {
            ForEach(RecordingsTab.allCases) { option in
                let count = groups[option]?.count ?? 0
                Button {
                    withAnimation(.snappy) { tab = option }
                } label: {
                    HStack(spacing: 6) {
                        Text(option.title)
                        if count > 0 { Text("\(count)").monospacedDigit().opacity(0.6) }
                        if option == .recording, count > 0 { LiveRecDot(size: Self.font * 0.5) }
                    }
                    #if os(iOS)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tab == option ? Color.black : Color.white.opacity(0.85))
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background { if tab == option { Capsule().fill(Color.white) } }
                    .contentShape(Capsule())
                    #endif
                }
                #if os(tvOS)
                .buttonStyle(TVPillButtonStyle(isSelected: tab == option, fontSize: 22))
                #else
                .skjoldPlainButton()
                #endif
            }
        }
        .padding(4)
        .skjoldGlass(in: Capsule())
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func row(_ recording: LiveRecording) -> some View {
        Button { chosen = recording } label: {
            HStack(spacing: Self.font * 0.8) {
                LiveChannelChip(chip: recording.chip, height: Self.font * 2.4)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        if recording.status == "recording" { LiveRecDot(size: Self.font * 0.55) }
                        Text(recording.title).font(.system(size: Self.font, weight: .semibold)).lineLimit(1)
                    }
                    if let episode = recording.episodeTitle, !episode.isEmpty {
                        Text(episode).font(.system(size: Self.font * 0.9)).opacity(0.75).lineLimit(1)
                    }
                    Text("\(recording.channelName) · \(recording.when)")
                        .font(.system(size: Self.font * 0.85).monospacedDigit())
                        .opacity(0.6)
                        .lineLimit(1)
                    if let error = recording.error, recording.status == "failed" {
                        Text(error).font(.system(size: Self.font * 0.85)).foregroundStyle(LiveColor.live).lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(recording.statusText)
                        .font(.system(size: Self.font * 0.8, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(statusColor(recording.status).opacity(0.25)))
                    if let size = recording.size, size > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                            .font(.system(size: Self.font * 0.75).monospacedDigit())
                            .opacity(0.55)
                    }
                }
            }
            .padding(Self.font * 0.8)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        #if os(tvOS)
        .buttonStyle(LiveRowButtonStyle())
        #else
        .skjoldPlainButton()
        .foregroundStyle(.white)
        #endif
    }

    private func ruleRow(_ rule: LiveRecordingRule) -> some View {
        Button { chosenRule = rule } label: {
            HStack(spacing: Self.font * 0.8) {
                LiveChannelChip(chip: rule.chip, height: Self.font * 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(rule.title).font(.system(size: Self.font, weight: .semibold)).lineLimit(1)
                    Text("\(rule.channelName) · \(rule.summary)")
                        .font(.system(size: Self.font * 0.85))
                        .opacity(0.6)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "square.stack").opacity(0.6)
            }
            .padding(Self.font * 0.8)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        #if os(tvOS)
        .buttonStyle(LiveRowButtonStyle())
        #else
        .skjoldPlainButton()
        .foregroundStyle(.white)
        #endif
    }

    @ViewBuilder
    private func actions(for recording: LiveRecording) -> some View {
        if recording.status == "done", let itemId = recording.itemId {
            Button("Spill av") { model.play(itemId) }
            Button("Vis i biblioteket") { navigate(.item(itemId)) }
        }
        if recording.status == "scheduled" {
            Button("Avbryt opptaket", role: .destructive) {
                act { try await model.api.liveCancelRecording(recording.id) }
            }
        }
        if recording.status == "recording" {
            Button("Stopp opptaket", role: .destructive) {
                act { try await model.api.liveCancelRecording(recording.id) }
            }
        }
        if ["done", "failed", "cancelled"].contains(recording.status) {
            Button("Slett opptaket", role: .destructive) {
                act { try await model.api.liveDeleteRecording(recording.id) }
            }
        }
        Button("Lukk", role: .cancel) {}
    }

    private func act(_ work: @escaping () async throws -> LiveRecordingsOverview) {
        Task {
            do {
                data = try await work()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "recording": LiveColor.live
        case "done": Theme.played
        case "failed": Color.orange
        default: Color.white
        }
    }

    private func message(_ text: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
            Text(text)
        }
        .font(.system(size: Self.font, weight: .medium))
        .foregroundStyle(.white.opacity(0.65))
        .padding(.vertical, Self.spacing * 2)
        .frame(maxWidth: .infinity)
    }
}
#endif

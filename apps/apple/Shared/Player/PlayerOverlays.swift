import SwiftUI

/// Custom caption renderer for side-loaded WebVTT (AVPlayer cannot side-load VTT into non-HLS assets),
/// plus transient status / error messages. Never intercepts touches.
struct SubtitleOverlayView: View {
    let controller: PlayerController

    var body: some View {
        GeometryReader { geo in
            let fontSize = max(15, min(geo.size.width, geo.size.height * 1.78) * Self.scale)
            ZStack {
                if let error = controller.errorMessage {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(Theme.accent)
                        Text("Kan ikke spille av")
                            .font(.headline)
                        Text(error)
                            .font(.callout)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .frame(maxWidth: 480)
                    .skjoldGlass(cornerRadius: Theme.sheetRadius)
                    .environment(\.colorScheme, .dark)
                }

                VStack {
                    Spacer()
                    if let text = controller.currentSubtitleText {
                        Text(text)
                            .font(.system(size: fontSize, weight: .medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineSpacing(2)
                            .padding(.horizontal, fontSize * 0.45)
                            .padding(.vertical, fontSize * 0.18)
                            .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .shadow(color: .black.opacity(0.4), radius: 2)
                            .frame(maxWidth: geo.size.width * 0.86)
                            .accessibilityLabel(text)
                    }
                }
                .padding(.bottom, geo.size.height * Self.bottomInset)
                .frame(maxWidth: .infinity)

                if let status = controller.statusMessage {
                    VStack {
                        Text(status)
                            .font(.callout.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .skjoldGlass(.clear, in: Capsule())
                            .environment(\.colorScheme, .dark)
                        Spacer()
                    }
                    .padding(.top, geo.size.height * 0.08)
                    .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.easeInOut(duration: 0.2), value: controller.statusMessage)
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    #if os(tvOS)
    private static let scale: CGFloat = 0.034
    private static let bottomInset: CGFloat = 0.09
    #else
    private static let scale: CGFloat = 0.038
    private static let bottomInset: CGFloat = 0.07
    #endif
}

/// Track / offset / quality picker used on iOS (sheet fallback) and macOS (popover).
struct PlayerOptionsView: View {
    @Environment(AppModel.self) private var model
    let controller: PlayerController
    var onDone: (() -> Void)?

    var body: some View {
        List {
            Section("Undertekster") {
                optionRow("Av", selected: controller.selectedSubtitle == nil) { controller.selectSubtitle(nil) }
                ForEach(controller.subtitleTracks) { track in
                    optionRow(track.displayName, selected: controller.selectedSubtitle?.id == track.id) {
                        controller.selectSubtitle(track)
                    }
                }
                if !controller.isOffline {
                    NavigationLink {
                        SubtitleSearchView(controller: controller)
                    } label: {
                        Label("Søk etter undertekster …", systemImage: "magnifyingglass")
                    }
                }
            }

            if controller.selectedSubtitle?.textBased == true {
                Section {
                    HStack(spacing: 8) {
                        offsetButton("−1 s", -1)
                        offsetButton("−0,1 s", -0.1)
                        Spacer(minLength: 0)
                        Text(Format.offset(controller.subtitleOffset))
                            .font(.body.monospacedDigit())
                        Spacer(minLength: 0)
                        offsetButton("+0,1 s", 0.1)
                        offsetButton("+1 s", 1)
                    }
                    Button("Nullstill") { controller.resetSubtitleOffset() }
                        .disabled(controller.subtitleOffset == 0)
                    if !controller.isOffline {
                        Button("Lagre forskyvning på serveren") { controller.saveSubtitleOffset() }
                            .disabled(controller.subtitleOffset == 0)
                    }
                } header: {
                    Text("Forskyvning")
                } footer: {
                    Text("Positiv verdi viser teksten senere, negativ tidligere.")
                }
            }

            if !controller.isOffline, !controller.audioTracks.isEmpty {
                Section("Lyd") {
                    ForEach(controller.audioTracks) { track in
                        optionRow(track.displayName, selected: controller.selectedAudioIndex == track.index) {
                            controller.selectAudio(track.index)
                        }
                    }
                }
            }

            if !controller.isOffline {
                Section("Kvalitet") {
                    ForEach(model.qualities) { quality in
                        optionRow(quality.label, selected: controller.quality == quality.id) {
                            controller.selectQuality(quality.id)
                        }
                    }
                }
                if let info = controller.info {
                    Section("Avspilling") {
                        LabeledContent("Metode", value: info.methodLabel)
                        ForEach(info.transcodeReasons, id: \.self) { reason in
                            Text(reason).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Section {
                    Label("Spiller av nedlastet fil", systemImage: "arrow.down.circle.fill")
                }
            }
        }
        .skjoldGlassListBackground()
        .navigationTitle("Lyd og undertekster")
        .inlineNavigationTitle()
        .toolbar {
            if let onDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ferdig", action: onDone)
                }
            }
        }
    }

    private func optionRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(Color.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.accent)
                        .fontWeight(.semibold)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func offsetButton(_ title: String, _ delta: Double) -> some View {
        Button(title) { controller.adjustSubtitleOffset(by: delta) }
            .buttonStyle(.bordered)
            .font(.caption.monospacedDigit())
    }
}

/// Online subtitle search (OpenSubtitles etc. via the server).
struct SubtitleSearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let controller: PlayerController

    @State private var languages = ""
    @State private var results: [SubtitleSearchResult] = []
    @State private var isSearching = false
    @State private var downloadingId: String?
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                TextField("Språk", text: $languages, prompt: Text("nor,eng"))
                    .autocorrectionDisabled()
                    .onSubmit { Task { await search() } }
                Button {
                    Task { await search() }
                } label: {
                    HStack {
                        Text("Søk")
                        if isSearching { Spacer(); ProgressView() }
                    }
                }
                .disabled(isSearching)
            } footer: {
                Text("Språkkoder (ISO 639-2), kommaseparert.")
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
            if !results.isEmpty {
                Section("Treff") {
                    ForEach(results) { result in
                        Button {
                            Task { await download(result) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(result.release ?? result.fileName ?? "Ukjent utgivelse")
                                        .font(.callout)
                                        .foregroundStyle(Color.primary)
                                        .lineLimit(2)
                                    Text(detailLine(result))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if downloadingId == result.id { ProgressView() }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(downloadingId != nil)
                    }
                }
            }
        }
        .navigationTitle("Søk etter undertekster")
        .inlineNavigationTitle()
        .task {
            if languages.isEmpty {
                languages = [model.preferences.subtitleLanguage ?? "nor", "eng"].uniqued().joined(separator: ",")
                await search()
            }
        }
    }

    private func detailLine(_ result: SubtitleSearchResult) -> String {
        var parts = [Lang.name(result.language), result.provider]
        if let downloads = result.downloads { parts.append("\(downloads) nedlastinger") }
        if result.hearingImpaired { parts.append("Hørselshemmede") }
        return parts.joined(separator: " · ")
    }

    private func search() async {
        let list = languages.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        do {
            results = try await controller.searchSubtitles(languages: list)
            if results.isEmpty { errorMessage = "Fant ingen undertekster." }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func download(_ result: SubtitleSearchResult) async {
        downloadingId = result.id
        defer { downloadingId = nil }
        do {
            try await controller.downloadSubtitle(result)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

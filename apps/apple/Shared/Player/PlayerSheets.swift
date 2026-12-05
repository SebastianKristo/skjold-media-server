#if os(iOS)
import SwiftUI

/// Pages of the player's bottom card (iPhone / iPad): «Innstillinger» with Kvalitet / Undertekster / Lyd /
/// Avspillingsalternativer, and «Undertekster» on its own (the captions button).
enum PlayerSheetPage: Hashable {
    case settings, quality, subtitles, audio, options

    var title: String {
        switch self {
        case .settings: "Innstillinger"
        case .quality: "Kvalitet"
        case .subtitles: "Undertekster"
        case .audio: "Lyd"
        case .options: "Avspillingsalternativer"
        }
    }
}

/// Black card at the bottom centre of the player with a grab handle, a centred title and large rows; radio buttons
/// (Skjold gold) for choices. Drag down or tap outside to close; sub-pages get a back chevron.
struct PlayerSheetCard: View {
    @Environment(AppModel.self) private var model
    let controller: PlayerController
    let root: PlayerSheetPage
    let onClose: () -> Void

    @State private var stack: [PlayerSheetPage] = []
    @State private var dragY: CGFloat = 0
    @State private var showSearch = false

    private var current: PlayerSheetPage { stack.last ?? root }

    /// Høyden listen kan bruke: på en liggende iPhone er skjermen bare ~390 pt, så kortet må krympe (før gikk
    /// tittelen og toppen av listen ut over skjermkanten).
    @State private var listMaxHeight: CGFloat = 430
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var compactHeight: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
                .accessibilityLabel("Lukk")
                .accessibilityAddTraits(.isButton)

            card
                .frame(maxWidth: 560)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                .offset(y: max(0, dragY))
                .gesture(
                    DragGesture()
                        .onChanged { dragY = $0.translation.height }
                        .onEnded { value in
                            if value.translation.height > 90 { onClose() } else { withAnimation(.spring(duration: 0.3)) { dragY = 0 } }
                        }
                )
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            // Plass til håndtak, tittel og marger (~130 pt liggende, ~150 pt stående)
            listMaxHeight = max(140, min(430, height - (compactHeight ? 120 : 160)))
        }
        .sheet(isPresented: $showSearch) {
            NavigationStack { SubtitleSearchView(controller: controller) }
                .environment(model)
                .tint(Theme.accent)
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(0.3))
                .frame(width: 50, height: 5)
                .padding(.top, 8)
            ZStack {
                if !stack.isEmpty {
                    HStack {
                        Button { withAnimation(.easeInOut(duration: 0.2)) { _ = stack.popLast() } } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 19, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .skjoldPlainButton()
                        .accessibilityLabel("Tilbake")
                        Spacer()
                    }
                }
                Text(current.title)
                    .font(.system(size: 22, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(minHeight: compactHeight ? 36 : 44)
            .padding(.horizontal, 10)
            .padding(.top, compactHeight ? 4 : 12)
            .padding(.bottom, compactHeight ? 2 : 8)

            ScrollView {
                VStack(spacing: 0) { rows(current) }
                    .padding(.horizontal, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: listMaxHeight)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, compactHeight ? 10 : 20)
        }
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(Color.black))
        .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.4), radius: 24, y: 6)
    }

    // MARK: Pages

    @ViewBuilder
    private func rows(_ page: PlayerSheetPage) -> some View {
        switch page {
        case .settings:
            if !controller.isOffline {
                navRow("Kvalitet", value: qualityLabel) { push(.quality) }
            }
            navRow("Undertekster", value: controller.selectedSubtitle?.displayName ?? "Av") { push(.subtitles) }
            if !controller.isOffline, !controller.audioTracks.isEmpty {
                navRow("Lyd", value: audioLabel) { push(.audio) }
            }
            navRow("Avspillingsalternativer", value: nil) { push(.options) }

        case .quality:
            ForEach(model.qualities) { quality in
                radioRow(quality.label, selected: controller.quality == quality.id) { controller.selectQuality(quality.id) }
            }

        case .subtitles:
            radioRow("Av", selected: controller.selectedSubtitle == nil) { controller.selectSubtitle(nil) }
            ForEach(controller.subtitleTracks) { track in
                radioRow(track.displayName, selected: controller.selectedSubtitle?.id == track.id) { controller.selectSubtitle(track) }
            }
            if controller.selectedSubtitle?.textBased == true {
                offsetRow
            }
            if !controller.isOffline {
                navRow("Finn undertekster", value: nil, chevron: false) { showSearch = true }
            }

        case .audio:
            ForEach(controller.audioTracks) { track in
                radioRow(track.displayName, selected: controller.selectedAudioIndex == track.index) { controller.selectAudio(track.index) }
            }

        case .options:
            if let info = controller.info {
                valueRow("Avspilling", value: info.methodLabel)
                ForEach(info.transcodeReasons, id: \.self) { reason in
                    Text(reason)
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
            } else if controller.isOffline {
                valueRow("Avspilling", value: "Nedlastet fil")
            }
            // Opptak med reklamepauser: «Hopp automatisk over reklame»
            if controller.timelineSegments.contains(where: { $0.type == .commercial }) {
                navRow("Hopp automatisk over reklame", value: model.preferences.autoSkipCommercials ? "På" : "Av", chevron: false) {
                    model.updatePreferences { $0.autoSkipCommercials.toggle() }
                }
            }
            if controller.selectedSubtitle?.textBased == true {
                offsetRow
                if !controller.isOffline, controller.subtitleOffset != 0 {
                    navRow("Lagre forskyvning på serveren", value: nil, chevron: false) { controller.saveSubtitleOffset() }
                }
            }
        }
    }

    private var qualityLabel: String {
        model.qualities.first(where: { $0.id == controller.quality })?.label ?? "Opprinnelig"
    }

    private var audioLabel: String {
        controller.audioTracks.first(where: { $0.index == controller.selectedAudioIndex })?.displayName
            ?? controller.audioTracks.first?.displayName ?? ""
    }

    private func push(_ page: PlayerSheetPage) {
        withAnimation(.easeInOut(duration: 0.2)) { stack.append(page) }
    }

    // MARK: Rows

    private func navRow(_ title: String, value: String?, chevron: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title).font(.system(size: 18))
                Spacer(minLength: 12)
                if let value {
                    Text(value)
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: compactHeight ? 44 : 54)
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .accessibilityValue(value ?? "")
    }

    private func valueRow(_ title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 18))
            Spacer(minLength: 12)
            Text(value).font(.system(size: 18)).foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal, 12)
        .frame(minHeight: compactHeight ? 44 : 54)
        .accessibilityElement(children: .combine)
    }

    private func radioRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 18))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 12)
                ZStack {
                    Circle().fill(Color.white.opacity(0.08))
                    Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 2)
                    if selected {
                        Circle().fill(Theme.accent).frame(width: 15, height: 15)
                    }
                }
                .frame(width: 27, height: 27)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: compactHeight ? 44 : 54)
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// «Forskyvning  −1 s  −0,1 s  +0,3 s  +0,1 s  +1 s»
    private var offsetRow: some View {
        HStack(spacing: 8) {
            Text("Forskyvning").font(.system(size: 18))
            Spacer(minLength: 8)
            offsetButton("−1", -1)
            offsetButton("−0,1", -0.1)
            Text(Format.offset(controller.subtitleOffset))
                .font(.system(size: 17).monospacedDigit())
                .frame(minWidth: 64)
                .onTapGesture { controller.resetSubtitleOffset() }
                .accessibilityHint("Trykk for å nullstille")
            offsetButton("+0,1", 0.1)
            offsetButton("+1", 1)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: compactHeight ? 44 : 54)
    }

    private func offsetButton(_ title: String, _ delta: Double) -> some View {
        Button { controller.adjustSubtitleOffset(by: delta) } label: {
            Text(title)
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .frame(minWidth: 44, minHeight: 32)
                .background(Capsule().fill(Color.white.opacity(0.12)))
        }
        .skjoldPlainButton()
        .accessibilityLabel("\(title) sekund")
    }
}
#endif

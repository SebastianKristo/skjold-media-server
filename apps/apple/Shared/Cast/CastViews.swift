#if os(iOS)
import SwiftUI
import UIKit
#if canImport(GoogleCast)
import GoogleCast
#endif

// MARK: - Cast button

/// Google Cast button. Our own SwiftUI button instead of GCKUICastButton: Google's button hides itself until a device
/// has been found, which left an invisible gap in the header (owner 30.11.2026: «skal vise både AirPlay og
/// Chromecast»). This one is always visible, opens Google's device list (starting discovery, which also asks for local
/// network access the first time) and turns gold while casting. Nothing is shown when the SDK isn't linked.
struct CastButton: View {
    var tint: UIColor = .white
    @State private var cast = CastManager.shared

    var body: some View {
        if cast.isSupported {
            Button { cast.presentDevicePicker() } label: {
                CastGlyph(connected: cast.isConnected)
                    .foregroundStyle(cast.isConnected ? Theme.accent : Color(uiColor: tint))
                    .frame(width: 24, height: 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .skjoldPlainButton()
            .accessibilityLabel(cast.isConnected ? "Caster til TV" : "Cast til TV")
            .accessibilityHint("Velg en Chromecast")
        }
    }
}

/// The cast symbol: a screen whose lower left corner sends waves; filled while connected.
struct CastGlyph: View {
    var connected: Bool

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            var frame = Path()
            frame.move(to: p(3, 7.5))
            frame.addLine(to: p(3, 6))
            frame.addQuadCurve(to: p(5, 4), control: p(3, 4))
            frame.addLine(to: p(19, 4))
            frame.addQuadCurve(to: p(21, 6), control: p(21, 4))
            frame.addLine(to: p(21, 18))
            frame.addQuadCurve(to: p(19, 20), control: p(21, 20))
            frame.addLine(to: p(13.5, 20))
            let stroke = StrokeStyle(lineWidth: 2 * s, lineCap: .round, lineJoin: .round)
            ctx.stroke(frame, with: .foreground, style: stroke)
            if connected {
                var fill = Path(roundedRect: CGRect(x: 6.5 * s, y: 7.5 * s, width: 11 * s, height: 9 * s), cornerRadius: 1 * s)
                fill.closeSubpath()
                ctx.fill(fill, with: .foreground)
            }
            var w1 = Path()
            w1.addArc(center: p(3, 20), radius: 8.5 * s, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            ctx.stroke(w1, with: .foreground, style: stroke)
            var w2 = Path()
            w2.addArc(center: p(3, 20), radius: 4.5 * s, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            ctx.stroke(w2, with: .foreground, style: stroke)
            ctx.fill(Path(ellipseIn: CGRect(x: 1.6 * s, y: 18.6 * s, width: 2.8 * s, height: 2.8 * s)), with: .foreground)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Mini-controller (above the tab bar)

/// Bottom inset of every tab: the glass mini-controller while casting, or «Fortsett på telefonen» after it ended.
struct CastMiniPlayerSlot: View {
    @State private var cast = CastManager.shared

    var body: some View {
        if cast.showsMiniPlayer {
            Group {
                if let current = cast.current, cast.isConnected {
                    CastMiniPlayer(cast: cast, entry: current)
                } else if let offer = cast.resumeOffer {
                    CastResumeBanner(cast: cast, offer: offer)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private struct CastMiniPlayer: View {
    @Environment(AppModel.self) private var model
    let cast: CastManager
    let entry: CastQueueEntry

    var body: some View {
        HStack(spacing: 12) {
            Button { cast.showExpanded = true } label: {
                HStack(spacing: 12) {
                    RemoteImage(url: model.api.imageURL(entry.imagePath, width: ImageWidth.thumb), placeholderSymbol: "tv")
                        .frame(width: 64, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.showTitle ?? entry.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .skjoldPlainButton()
            .accessibilityLabel("Åpne castekontroller")
            .accessibilityValue(subtitle)

            Button { cast.togglePlayPause() } label: {
                Image(systemName: cast.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .skjoldPlainButton()
            .accessibilityLabel(cast.isPaused ? "Spill av" : "Pause")
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) {
            if cast.duration > 0 {
                GeometryReader { geo in
                    Capsule().fill(Theme.accent)
                        .frame(width: geo.size.width * min(max(cast.position / cast.duration, 0), 1), height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 18)
            }
        }
        .skjoldGlass(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
        .environment(\.colorScheme, .dark)
    }

    private var subtitle: String {
        let what = entry.code.map { "\($0) · \(entry.title)" } ?? (entry.showTitle == nil ? "" : entry.title)
        let device = cast.deviceName.map { "på \($0)" } ?? "på TV"
        return [what.isEmpty ? nil : what, device].compactMap { $0 }.joined(separator: " – ")
    }
}

private struct CastResumeBanner: View {
    let cast: CastManager
    let offer: CastResumeOffer

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "iphone")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Casting avsluttet")
                    .font(.subheadline.weight(.semibold))
                Text(offer.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { cast.resumeOnPhone() } label: {
                Text("Fortsett på telefonen")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color.white))
            }
            .skjoldPlainButton()
            Button { withAnimation { cast.resumeOffer = nil } } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .skjoldPlainButton()
            .accessibilityLabel("Lukk")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .skjoldGlass(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Expanded controller (sheet)

struct CastExpandedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var cast = CastManager.shared
    @State private var scrub: Double?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    if let entry = cast.current {
                        header(entry)
                        timeline
                        transport
                        trackPickers(entry)
                        volume
                        upNext
                    } else {
                        ContentUnavailableView("Ingenting spilles", systemImage: "tv",
                                               description: Text("Velg en film eller episode og trykk Spill av."))
                    }
                    if let error = cast.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.accent)
                    }
                    Button(role: .destructive) { cast.stopCasting() } label: {
                        Label("Stopp casting", systemImage: "stop.circle")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .skjoldSecondaryButton()
                    .largeControlSize()
                }
                .padding(20)
            }
            .navigationTitle(cast.deviceName.map { "Caster til \($0)" } ?? "Caster til TV")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    CastButton(tint: UIColor(Theme.accent)).frame(width: 30, height: 30)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ferdig") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
    }

    private func header(_ entry: CastQueueEntry) -> some View {
        VStack(spacing: 14) {
            RemoteImage(url: model.api.imageURL(entry.imagePath, width: ImageWidth.backdrop), placeholderSymbol: "tv")
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Theme.sheetRadius, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    Label(cast.deviceName ?? "TV", systemImage: "tv.and.mediabox")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .skjoldGlass(.clear, in: Capsule())
                        .padding(10)
                }
            VStack(spacing: 4) {
                Text(entry.showTitle ?? entry.title)
                    .font(.sora(22, .semibold, relativeTo: .title2))
                    .multilineTextAlignment(.center)
                if entry.showTitle != nil {
                    Text([entry.code, entry.title].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    private var timeline: some View {
        let duration = max(cast.duration, 1)
        let time = scrub ?? cast.position
        return VStack(spacing: 4) {
            PlayerScrubber(value: min(max(time / duration, 0), 1)) { fraction in
                scrub = fraction * duration
            } onEnded: { fraction in
                cast.seek(to: fraction * duration)
                scrub = nil
            }
            HStack {
                Text(Format.clock(time)).monospacedDigit()
                Spacer()
                Text("-" + Format.clock(max(0, duration - time))).monospacedDigit()
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        GlassGroup(spacing: 22) {
            HStack(spacing: 22) {
                GlassIconButton(systemImage: "gobackward.10", label: "Tilbake 10 sekunder", size: 54) { cast.skip(by: -10) }
                GlassIconButton(systemImage: cast.isPaused ? "play.fill" : "pause.fill", label: cast.isPaused ? "Spill av" : "Pause",
                                size: 72, tint: Theme.accent) { cast.togglePlayPause() }
                GlassIconButton(systemImage: "goforward.10", label: "Frem 10 sekunder", size: 54) { cast.skip(by: 10) }
                GlassIconButton(systemImage: "forward.end.fill", label: "Neste episode", size: 54) { cast.playNext() }
                    .disabled(cast.upNext.isEmpty)
                    .opacity(cast.upNext.isEmpty ? 0.45 : 1)
            }
        }
        .overlay {
            if cast.playerState == .loading || cast.playerState == .buffering {
                ProgressView().tint(.white).offset(y: 56)
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func trackPickers(_ entry: CastQueueEntry) -> some View {
        HStack(spacing: 12) {
            Menu {
                Button { cast.selectSubtitle(nil) } label: {
                    if cast.activeSubtitleId == nil { Label("Av", systemImage: "checkmark") } else { Text("Av") }
                }
                ForEach(entry.subtitleTracks) { track in
                    Button { cast.selectSubtitle(track) } label: {
                        let selected = cast.activeSubtitleId == track.id || (!track.textBased && entry.subtitleChoice == track.id)
                        if selected { Label(track.displayName, systemImage: "checkmark") } else { Text(track.displayName) }
                    }
                }
            } label: {
                pickerLabel("captions.bubble", title: "Undertekster",
                            value: entry.subtitleTracks.first { $0.id == (cast.activeSubtitleId ?? entry.subtitleChoice) }?.displayName ?? "Av")
            }
            Menu {
                ForEach(entry.audioTracks) { track in
                    Button { cast.selectAudio(track.index) } label: {
                        if entry.audioIndex == track.index { Label(track.displayName, systemImage: "checkmark") } else { Text(track.displayName) }
                    }
                }
            } label: {
                pickerLabel("waveform", title: "Lyd",
                            value: entry.audioTracks.first { $0.index == entry.audioIndex }.map { Lang.name($0.language) } ?? "Standard")
            }
            .disabled(entry.audioTracks.count < 2)
        }
    }

    private func pickerLabel(_ symbol: String, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .skjoldGlass(.regular, cornerRadius: 16, interactive: true)
    }

    private var volume: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(cast.volume) }, set: { cast.setVolume(Float($0)) }), in: 0...1)
                .accessibilityLabel("Volum på TV-en")
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .skjoldGlass(.regular, cornerRadius: 16)
    }

    @ViewBuilder
    private var upNext: some View {
        let next = cast.upNext
        if !next.isEmpty || cast.isBuildingQueue {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Neste episode").font(.headline)
                    Spacer()
                    if cast.isBuildingQueue { ProgressView().controlSize(.small) }
                }
                ForEach(next) { entry in
                    Button { cast.jump(to: entry) } label: {
                        HStack(spacing: 12) {
                            RemoteImage(url: model.api.imageURL(entry.imagePath, width: ImageWidth.thumb), placeholderSymbol: "tv")
                                .frame(width: 96, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                if let code = entry.code {
                                    Text(code).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                                }
                                Text(entry.title).font(.subheadline.weight(.medium)).lineLimit(2)
                                if entry.duration > 0 {
                                    Text("\(Int((entry.duration / 60).rounded())) min").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.circle").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .skjoldPlainButton()
                    .accessibilityHint("Spiller denne episoden på TV-en")
                }
            }
            .padding(14)
            .skjoldGlass(.regular, cornerRadius: Theme.sheetRadius)
        }
    }
}

// MARK: - Detail view action

/// «Cast» in the detail page's action row: the cast button inside Skjold's round glass icon.
struct CastActionButton: View {
    var compact: Bool
    /// Samme størrelse som de andre runde knappene på detaljsiden (46 pt på iPad), så teksten står på linje.
    var circle: CGFloat = 52
    var labelWidth: CGFloat = 92
    /// iPad: Plex-målene (mørk sirkel, 10 pt ned til teksten, tekst 13 pt grå). Ellers som før.
    var pad = false
    @State private var cast = CastManager.shared

    var body: some View {
        VStack(spacing: pad ? 10 : 8) {
            ZStack {
                Circle().fill(Color.clear)
                    .frame(width: circle, height: circle)
                    .skjoldGlass(.clear, in: Circle(),
                                 tint: cast.isConnected ? Theme.accent.opacity(0.35) : (pad ? Color.black.opacity(0.35) : Color.white.opacity(0.10)),
                                 interactive: true)
                // The whole circle is the button (the glyph is drawn 24 pt in the middle)
                CastButton(tint: cast.isConnected ? UIColor(Theme.accent) : .white)
                    .frame(width: circle, height: circle)
            }
            Text(cast.isConnected ? (cast.deviceName ?? "Caster") : "Cast")
                .font(pad ? .system(size: 13, weight: .regular) : .caption.weight(.medium))
                .foregroundStyle(.white.opacity(pad ? 0.6 : 0.7))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                // Mobil: kan krympe, så raden får plass på skjermen (se DetailView.actionCaption)
                .frame(maxWidth: compact ? 70 : nil)
                .frame(width: compact ? nil : labelWidth)
        }
        .frame(maxWidth: compact ? .infinity : nil)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - «Spilles på …» (AirPlay)

/// Shown in the custom player while AirPlay plays the video on a TV: artwork, a big AirPlay glyph and the device name.
struct ExternalPlaybackView: View {
    @Environment(AppModel.self) private var model
    let controller: PlayerController

    var body: some View {
        ZStack {
            RemoteImage(url: model.api.imageURL(controller.artworkPath, width: ImageWidth.backdrop), placeholderSymbol: nil)
                .blur(radius: 28)
                .opacity(0.55)
                .ignoresSafeArea()
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "airplayvideo")
                    .font(.system(size: 64, weight: .regular))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 128, height: 128)
                    .skjoldGlass(.clear, in: Circle())
                Text("Spilles på \(controller.externalDeviceName ?? "Apple TV")")
                    .font(.sora(20, .semibold, relativeTo: .title3))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Text("Telefonen er fjernkontrollen. Undertekster vises på TV-en.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            .padding(32)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
#endif

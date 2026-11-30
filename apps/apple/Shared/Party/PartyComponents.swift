import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// Byggeklosser for «Se sammen» på alle Apple-enhetene: avatarer, sync-prikken, knapper og tekstene for roller og status.

/// Medlemmets bilde / emoji / forbokstav (samme som profilene).
struct PartyAvatar: View {
    let member: PartyMember
    var size: CGFloat = 28

    var body: some View {
        ProfileAvatarView(name: member.name, avatarUrl: member.avatarUrl, avatar: member.avatar, size: size)
            .opacity(member.online ? 1 : 0.45)
    }
}

/// Opptil fire avatarer som overlapper, og «+N».
struct PartyAvatarStack: View {
    let members: [PartyMember]
    var size: CGFloat = 22
    var limit = 4

    var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(members.prefix(limit)) { member in
                PartyAvatar(member: member, size: size)
                    .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: max(1, size / 14)))
            }
            if members.count > limit {
                Text("+\(members.count - limit)")
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Circle().fill(Color.white.opacity(0.2)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Grønn = i takt, gull = tar igjen, hvit = pause, grå = venter.
struct PartySyncDot: View {
    let state: PartyPlayerSync.SyncState
    var size: CGFloat = 9
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay {
                if state == .catching, !reduceMotion {
                    Circle().stroke(color.opacity(0.6), lineWidth: 2)
                        .scaleEffect(pulse ? 2.2 : 1)
                        .opacity(pulse ? 0 : 1)
                        .onAppear {
                            withAnimation(.easeOut(duration: 1.1).repeatForever(autoreverses: false)) { pulse = true }
                        }
                        .onDisappear { pulse = false }
                }
            }
            .animation(Motion.respecting(Motion.quick, reduceMotion: reduceMotion), value: state)
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch state {
        case .synced: Color(red: 0.36, green: 0.84, blue: 0.5)
        case .catching: Brand.goldLight
        case .paused: Color.white.opacity(0.85)
        case .waiting: Color.white.opacity(0.4)
        }
    }
}

/// Liten «SE SAMMEN · …»-overskrift i IBM Plex Mono.
struct PartyEyebrow: View {
    let text: String
    var size: CGFloat = 12

    var body: some View {
        Text(text.uppercased())
            .font(.plexMono(size, medium: true))
            .tracking(size * 0.14)
            .foregroundStyle(Brand.goldLight)
    }
}

enum PartyText {
    /// Ingressen i rommet etter rolle og modus (som på nettet).
    static func lead(_ room: PartyRoom) -> String {
        if room.isHost {
            if room.isVote { return "Du er verten. Alle kan foreslå og stemme – du kan starte forslaget som leder når som helst." }
            return room.started ? "Du er verten. Avspilling, pause og spoling gjelder for alle."
                : "Du er verten. Velg en tittel og trykk Start når alle er klare."
        }
        if room.isVote { return "Foreslå noe eller stem på et forslag. Får ett forslag flertall, starter det for alle." }
        return "\(room.host?.name ?? "Verten") velger hva dere ser og styrer avspillingen."
    }

    static func status(_ room: PartyRoom) -> String {
        room.started ? (room.playback.playing ? "Spilles nå" : "På pause") : "Klar"
    }

    static func votes(_ n: Int) -> String { n == 1 ? "1 stemme" : "\(n) stemmer" }

    static func people(_ n: Int) -> String { n == 1 ? "1 person" : "\(n) personer" }

    /// Linjen under et søketreff.
    static func line(_ item: ItemSummary) -> String {
        switch item.type {
        case .episode:
            return [Format.episodeCode(season: item.seasonNumber, episode: item.episodeNumber), item.title.isEmpty ? nil : item.title]
                .compactMap { $0 }.joined(separator: " · ")
        case .show: return "Serie – neste episode"
        case .season: return "Sesong – første episode"
        default: return [item.year.map(String.init), Format.runtime(item.runtime)].compactMap { $0 }.joined(separator: " · ")
        }
    }

    static func title(_ item: ItemSummary) -> String {
        item.type == .episode ? (item.showTitle ?? item.title) : item.title
    }
}

/// Kopierer tekst til utklippstavlen.
enum PartyPasteboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

/// Kapselknapp: hvit (hovedvalg), glass (andre valg) eller rød (avslutt).
struct PartyButtonStyle: ButtonStyle {
    enum Kind { case white, glass, danger }
    var kind: Kind = .glass
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, kind: kind, compact: compact)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let label = configuration.label
                .font(.system(size: compact ? 14 : 16, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, compact ? 14 : 20)
                .frame(minHeight: compact ? 34 : 46)
            Group {
                switch kind {
                case .white:
                    label.foregroundStyle(.black)
                        .background(Capsule().fill(Color(white: 0.95)))
                case .glass:
                    label.foregroundStyle(.white)
                        .skjoldGlass(.clear, in: Capsule(), tint: Color.white.opacity(0.1), interactive: true)
                        .overlay { Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1) }
                case .danger:
                    label.foregroundStyle(OnboardingPalette.errorRed)
                        .skjoldGlass(.clear, in: Capsule(), tint: OnboardingPalette.errorRed.opacity(0.12), interactive: true)
                        .overlay { Capsule().stroke(OnboardingPalette.errorRed.opacity(0.4), lineWidth: 1) }
                }
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.88 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
        }
    }
}

/// «Start «Se sammen» med denne» i kortmenyer og på detaljsiden. Er jeg allerede i et rom der jeg kan velge,
/// velges (eller foreslås) tittelen der i stedet.
struct PartyMenuButton: View {
    let item: ItemSummary

    var body: some View {
        let session = PartySession.shared
        if let room = session.room, session.gone == nil, room.canPick {
            Button {
                Task {
                    do {
                        try await session.pick(item)
                        session.show()
                    } catch {
                        session.notice = error.localizedDescription
                    }
                }
            } label: {
                Label(room.isVote ? "Foreslå i «Se sammen»" : "Vis i «Se sammen»", systemImage: "person.2")
            }
        } else {
            Button {
                Task { await session.start(with: item) }
            } label: {
                Label("Start «Se sammen» med denne", systemImage: "person.2")
            }
        }
    }
}

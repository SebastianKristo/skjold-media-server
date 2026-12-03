#if os(iOS)
import SwiftUI

// Aktivitetsringen i toppfeltet (PhoneHeaderActions), panelet (popover på iPad, ark på iPhone), meldingene øverst og
// «Skann bibliotekfiler» i bibliotekets meny. Bare for administratorer, ikke i demoen. Dataene: ActivityModel.swift.
// Typene holdes grunne med vilje: små egne visninger i stedet for lange kjeder med modifikatorer.

/// Ringen blant knappene øverst. Rolig ikon når ingenting skjer, ring med fremdrift (eller som går rundt) når noe kjører.
struct ActivityRingButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isAdmin && !model.isDemo {
            ActivityRingButtonContent()
        }
    }
}

private struct ActivityRingButtonContent: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    private var center: ActivityCenter { ActivityCenter.shared }

    var body: some View {
        let running = center.runningCount
        Button { open = true } label: {
            ActivityRingIcon(busy: running > 0, progress: center.ringProgress)
                .frame(width: PhoneMetrics.regular ? 40 : 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(running > 0 ? "Aktivitet – \(running) \(running == 1 ? "oppgave kjører" : "oppgaver kjører")" : "Aktivitet")
        .popover(isPresented: $open) {
            ActivityPanel { open = false }
                .environment(model)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// Ikonet med ringen rundt.
private struct ActivityRingIcon: View {
    let busy: Bool
    let progress: Double?

    var body: some View {
        ZStack {
            if busy {
                ActivityRing(progress: progress, size: 30, lineWidth: 2.5)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: busy ? 14 : 19, weight: .semibold))
                .foregroundStyle(busy ? Theme.accent : Color.primary)
        }
        .animation(.spring(duration: 0.35), value: busy)
    }
}

/// Fremdriftsring: en bue som fyller seg (kjent fremdrift) eller en bue som går rundt (ukjent).
struct ActivityRing: View {
    let progress: Double?
    var size: CGFloat = 20
    var lineWidth: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.16), lineWidth: lineWidth)
            if let progress {
                ActivityArc(fraction: min(1, max(0.02, progress)), lineWidth: lineWidth)
                    .animation(.easeInOut(duration: 0.4), value: progress)
            } else {
                ActivitySpinner(lineWidth: lineWidth)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct ActivityArc: View {
    let fraction: Double
    let lineWidth: CGFloat

    var body: some View {
        Circle()
            .trim(from: 0, to: fraction)
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(-90))
    }
}

private struct ActivitySpinner: View {
    let lineWidth: CGFloat

    var body: some View {
        TimelineView(.animation) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1
            ActivityArc(fraction: 0.28, lineWidth: lineWidth)
                .rotationEffect(.degrees(turn * 360))
        }
    }
}

// MARK: - Panelet

/// «Aktivitet»: det som kjører («Skanner Serier:» / «Fant: The Blacklist · S11 E3», prosent og en liten ring), ferdige
/// skanninger med resultatet («Serier: 3 nye (…)», «Ingen nye filer») og «Skann alle biblioteker».
struct ActivityPanel: View {
    @Environment(AppModel.self) private var model
    let close: () -> Void

    private var center: ActivityCenter { ActivityCenter.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ActivityPanelHeader(server: model.serverInfo?.name)
            ScrollView {
                ActivityPanelList(active: center.activeTasks, results: center.recentResults, loaded: center.hasLoaded)
            }
            .scrollBounceBehavior(.basedOnSize)
            ActivityScanAllButton()
        }
        .padding(18)
        .frame(minWidth: 320, idealWidth: 380, maxWidth: 420)
        .onAppear { center.panelOpened() }
        .onDisappear { center.panelClosed() }
    }
}

private struct ActivityPanelHeader: View {
    let server: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Aktivitet")
                .font(.sora(22, .semibold, relativeTo: .title2))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let server, !server.isEmpty {
                Text(server)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct ActivityPanelList: View {
    let active: [ActivityTask]
    let results: [ActivityTask]
    let loaded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !loaded {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
            } else if active.isEmpty && results.isEmpty {
                Text("Ingenting kjører akkurat nå.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
            ForEach(active) { task in
                ActivityTaskRow(task: task)
            }
            ForEach(results) { task in
                ActivityResultRow(task: task)
            }
        }
    }
}

/// «Skanner Serier:» over «Fant: The Blacklist · S11 E3», prosent og ringen til høyre.
private struct ActivityTaskRow: View {
    let task: ActivityTask

    var body: some View {
        HStack(spacing: 12) {
            ActivityRowText(label: task.displayLabel, detail: task.item, queued: task.isWaiting)
            Spacer(minLength: 8)
            if task.isRunning {
                if task.progress > 0 {
                    Text("\(Int((min(1, task.progress) * 100).rounded())) %")
                        .font(.plexMono(13, medium: true))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ActivityRing(progress: task.knownProgress, size: 20, lineWidth: 2.5)
            }
        }
        .modifier(ActivityRowBackground())
        .accessibilityElement(children: .combine)
    }
}

/// Ferdig skanning: «Skanning ferdig:» over «Serier: 3 nye (…)» eller «Ingen nye filer».
private struct ActivityResultRow: View {
    let task: ActivityTask

    var body: some View {
        HStack(spacing: 12) {
            ActivityRowText(label: task.displayLabel, detail: task.result, queued: false)
            Spacer(minLength: 8)
            Image(systemName: task.isFailed ? "xmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(task.isFailed ? Color.red : Theme.accent)
        }
        .modifier(ActivityRowBackground())
        .accessibilityElement(children: .combine)
    }
}

private struct ActivityRowText: View {
    let label: String
    let detail: String?
    let queued: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let detail, !detail.isEmpty {
                Text("\(label):")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(detail)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(3)
            } else {
                Text(label)
                    .font(.subheadline.weight(.semibold))
            }
            if queued {
                Text("I kø")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ActivityRowBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// «Skann alle biblioteker»: raden vises med en gang, ringen begynner å gå.
private struct ActivityScanAllButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            Task { await ActivityCenter.shared.scanAll(model: model) }
        } label: {
            Label("Skann alle biblioteker", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, minHeight: 46)
                .contentShape(Capsule())
                .skjoldGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Bibliotekets meny

/// «Skann bibliotekfiler» i bibliotekets meny (Filmer/Serier). Bare for administratorer, ikke i demoen.
struct LibraryScanMenuItems: View {
    @Environment(AppModel.self) private var model
    let kind: LibraryKind

    var body: some View {
        if model.isAdmin && !model.isDemo {
            Section("Administrer") {
                Button {
                    Task { await ActivityCenter.shared.scan(kind, model: model) }
                } label: {
                    Label("Skann bibliotekfiler", systemImage: "arrow.clockwise")
                }
            }
        }
    }
}

/// iPad-bibliotekene (LibraryView) har ingen egen meny: en rund glassknapp «⋯» i filterraden med de samme valgene.
struct LibraryAdminChip: View {
    @Environment(AppModel.self) private var model
    let kind: LibraryKind

    var body: some View {
        if model.isAdmin && !model.isDemo {
            Menu {
                LibraryScanMenuItems(kind: kind)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
                    .skjoldGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Flere valg for \(kind.title)")
        }
    }
}

// MARK: - Meldinger

/// Kort melding øverst: «Skanner Serier …», «Serier: 3 nye (…)», «Ingen nye filer». Trykk for å lukke.
struct ActivityToastView: View {
    var body: some View {
        if let toast = ActivityCenter.shared.toast {
            ActivityToastCard(toast: toast)
                .id(toast.id)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

private struct ActivityToastCard: View {
    let toast: ActivityToast

    private var symbol: String {
        switch toast.tone {
        case .info: "arrow.clockwise"
        case .success: "checkmark.circle.fill"
        case .error: "exclamationmark.circle.fill"
        }
    }

    private var color: Color {
        switch toast.tone {
        case .info: Color.primary
        case .success: Theme.accent
        case .error: Color.red
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(toast.text)
                .font(.subheadline.weight(.medium))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .skjoldGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .frame(maxWidth: 520)
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .onTapGesture { ActivityCenter.shared.dismissToast() }
        .accessibilityAddTraits(.isStaticText)
    }
}
#endif

import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
#if os(iOS)
import AVFoundation
import Vision
import VisionKit
#endif

// «Logg inn med kode» (the new device shows a code + QR) and «Koble til en enhet» (a signed-in device
// approves it). Contract: docs/API.md «Innlogging uten passord (v2)».

// MARK: - QR code

enum QRCodeRenderer {
    private static let context = CIContext()

    /// Black modules on white, one pixel per module – scale up with `.interpolation(.none)` for crisp edges.
    static func image(for text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return context.createCGImage(output, from: output.extent)
    }
}

/// QR code in a rounded white card.
struct QRCodeCard: View {
    let image: CGImage?
    var size: CGFloat = 150

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.12, style: .continuous)
                .fill(Color.white)
            if let image {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.06)
            } else {
                ProgressView().tint(.black)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("QR-kode for innlogging")
    }
}

// MARK: - Code sign-in (new device)

/// The code sign-in flow itself (start → show code/QR → poll → sign in), shared by the phone/Mac panel
/// (`DeviceCodeLoginPanel`) and the Apple TV screen (`TVLoginView`). Signs in through
/// `AppModel.completeDeviceLogin` once another device approves.
@MainActor
@Observable
final class DeviceCodeLoginSession {
    enum Stage: Equatable {
        case starting, waiting, approving, expired, denied
        case failed(String)
    }

    private(set) var stage: Stage = .starting
    private(set) var displayCode = ""
    /// "media.eksempel.no/link" – what the user types on the approving device.
    private(set) var linkAddress: String?
    /// What the QR code encodes: the server's `/link?code=…` page.
    private(set) var qrPayload = ""
    private(set) var qrImage: CGImage?
    private(set) var expiresAt = Date.distantFuture

    var errorText: String? {
        switch stage {
        case .expired: "Koden er utløpt. Lag en ny kode."
        case .denied: "Innloggingen ble avvist på den andre enheten."
        case .failed(let message): message
        default: nil
        }
    }

    var needsNewCode: Bool {
        switch stage {
        case .expired, .denied, .failed: true
        default: false
        }
    }

    /// The code shown is no longer usable (dim it).
    var isInactive: Bool { stage == .expired || stage == .denied }

    static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Runs one code until it is approved, denied, expires or the task is cancelled.
    func run(model: AppModel) async {
        stage = .starting
        displayCode = ""
        qrImage = nil
        qrPayload = ""
        do {
            let started = try await model.api.deviceLoginStart(deviceName: AppModel.deviceName, deviceType: AppModel.deviceType)
            displayCode = started.displayCode
            linkAddress = started.linkAddress
            qrPayload = started.qrUrl.isEmpty ? started.code : started.qrUrl
            qrImage = QRCodeRenderer.image(for: qrPayload)
            expiresAt = started.expiresAt ?? Date().addingTimeInterval(600)
            stage = .waiting

            var failures = 0
            while true {
                try await Task.sleep(for: .seconds(started.interval))
                if Date() >= expiresAt {
                    stage = .expired
                    return
                }
                let poll: DeviceLoginPoll
                do {
                    poll = try await model.api.deviceLoginPoll(pollToken: started.pollToken)
                    failures = 0
                } catch is CancellationError {
                    return
                } catch APIError.notFound {
                    stage = .expired
                    return
                } catch {
                    // Brief network hiccups: keep polling, give up after ~15 failures in a row.
                    failures += 1
                    if failures >= 15 { throw error }
                    continue
                }
                switch poll.status {
                case .pending:
                    continue
                case .denied:
                    stage = .denied
                    return
                case .expired:
                    stage = .expired
                    return
                case .approved:
                    guard let token = poll.token, !token.isEmpty else {
                        stage = .failed("Serveren godkjente innloggingen, men sendte ingen nøkkel. Lag en ny kode.")
                        return
                    }
                    stage = .approving
                    try await model.completeDeviceLogin(token: token, user: poll.user)
                    return
                }
            }
        } catch is CancellationError {
        } catch APIError.notFound {
            stage = .failed("Serveren støtter ikke innlogging med kode ennå. Logg inn med passord.")
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }
}

/// Bottom part of the sign-in screen in code mode (iPhone, iPad, Mac): title, QR + large code, countdown, polling.
struct DeviceCodeLoginPanel: View {
    @Environment(AppModel.self) private var model
    /// Shown as a glass capsule «Logg inn med passord» when set.
    var onUsePassword: (() -> Void)?

    @State private var session = DeviceCodeLoginSession()
    @State private var attempt = 0

    #if os(tvOS)
    private let qrSize: CGFloat = 260
    private let codeSize: CGFloat = 64
    #elseif os(macOS)
    private let qrSize: CGFloat = 160
    private let codeSize: CGFloat = 40
    #else
    private let qrSize: CGFloat = 140
    private let codeSize: CGFloat = 34
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            OnboardingTitle(title: "Logg inn\nmed kode", subtitle: subtitle)
                .padding(.bottom, 4)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 24) {
                    QRCodeCard(image: session.qrImage, size: qrSize)
                    codeColumn
                }
                VStack(alignment: .leading, spacing: 18) {
                    QRCodeCard(image: session.qrImage, size: qrSize)
                    codeColumn
                }
            }
            .padding(.vertical, 4)

            statusLine

            if let message = session.errorText {
                OnboardingErrorRow(message: message)
            }

            if session.needsNewCode {
                OnboardingPrimaryButton(title: "Lag ny kode") { attempt += 1 }
                    .padding(.top, 4)
            }

            if let onUsePassword {
                OnboardingSecondaryButton(title: "Logg inn med passord", systemImage: "key", action: onUsePassword)
            }
        }
        .animation(.spring(duration: 0.35), value: session.stage)
        .task(id: attempt) { await session.run(model: model) }
    }

    // MARK: Pieces

    private var subtitle: String {
        let address = session.linkAddress ?? ((model.serverURL?.host() ?? "skjold-adressen") + "/link")
        return "Åpne \(address) på en innlogget enhet, eller skann koden."
    }

    private var codeColumn: some View {
        let code = session.displayCode
        return VStack(alignment: .leading, spacing: 8) {
            Text("Koden din")
                .font(.callout.weight(.semibold))
                .foregroundStyle(OnboardingPalette.tertiary)
            Text(code.isEmpty ? "–––-–––" : code)
                .font(.system(size: codeSize, weight: .heavy, design: .monospaced))
                .tracking(2)
                .foregroundStyle(session.isInactive ? OnboardingPalette.tertiary : .white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .redacted(reason: code.isEmpty ? .placeholder : [])
                .accessibilityLabel(code.isEmpty ? "Henter kode" : "Kode \(code.map { String($0) }.joined(separator: " "))")
            if session.stage == .waiting {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("Utløper om \(DeviceCodeLoginSession.countdown(session.expiresAt.timeIntervalSince(context.date)))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(OnboardingPalette.secondary)
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch session.stage {
        case .starting:
            statusRow(text: "Henter kode …")
        case .waiting:
            statusRow(text: "Venter på godkjenning …")
        case .approving:
            statusRow(text: "Godkjent – logger inn …")
        case .expired, .denied, .failed:
            EmptyView()
        }
    }

    private func statusRow(text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .tint(.white)
                .smallControlSize()
            Text(text)
                .font(.body.weight(.medium))
                .foregroundStyle(OnboardingPalette.secondary)
        }
        .padding(.horizontal, 6)
    }
}

// MARK: - Approve another device («Koble til en enhet»)

/// Sheet wrapper used from Settings, the Home toolbar and `skjold://link?code=…`.
struct LinkDeviceSheet: View {
    var initialCode: String?

    var body: some View {
        NavigationStack {
            LinkDeviceView(initialCode: initialCode)
        }
        .tint(Theme.accent)
    }
}

/// Enter or scan the code a new device shows → see what it is → «Godkjenn» / «Avvis».
struct LinkDeviceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var initialCode: String?

    private enum Outcome { case approved, denied }

    @State private var codeText = ""
    @State private var lookedUpCode = ""
    @State private var info: DeviceLoginInfo?
    @State private var outcome: Outcome?
    @State private var isWorking = false
    @State private var errorMessage: String?
    #if os(iOS)
    @State private var showScanner = false
    @State private var scannerMessage: String?
    #endif

    var body: some View {
        Form {
            if let outcome, let info {
                doneSection(outcome, info)
            } else if let info {
                confirmSection(info)
            } else {
                entrySection
                #if os(iOS)
                scanSection
                #endif
            }
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.circle")
                        .foregroundStyle(OnboardingPalette.errorRed)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Koble til en enhet")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(outcome == nil ? "Avbryt" : "Ferdig") { dismiss() }
            }
        }
        .task {
            guard let initialCode, !initialCode.isEmpty, codeText.isEmpty else { return }
            codeText = DeviceCode.display(initialCode)
            await lookup()
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $showScanner) {
            QRScannerSheet { payload in
                showScanner = false
                handleScan(payload)
            }
        }
        #endif
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 380)
        #endif
    }

    // MARK: Sections

    private var entrySection: some View {
        Section {
            TextField("Kode", text: $codeText, prompt: Text("K7Q-4MX"))
                .font(.title2.monospaced().weight(.semibold))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                #endif
                .submitLabel(.continue)
                .onSubmit { Task { await lookup() } }
                .onChange(of: codeText) { _, _ in errorMessage = nil }
            Button {
                Task { await lookup() }
            } label: {
                HStack {
                    Text("Fortsett")
                    if isWorking {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(DeviceCode.normalize(codeText).count != 6 || isWorking)
        } header: {
            Text("Koden fra den nye enheten")
        } footer: {
            Text("Velg «Logg inn med kode» på TV-en, telefonen eller nettleseren du vil logge inn. Skriv inn koden den viser\(scanHint).")
        }
    }

    private var scanHint: String {
        #if os(iOS)
        ", eller skann QR-koden"
        #else
        ""
        #endif
    }

    #if os(iOS)
    @ViewBuilder
    private var scanSection: some View {
        if QRScanner.isSupported {
            Section {
                Button {
                    Task { await openScanner() }
                } label: {
                    Label("Skann QR-kode", systemImage: "qrcode.viewfinder")
                }
            } footer: {
                if let scannerMessage { Text(scannerMessage) }
            }
        }
    }
    #endif

    private func confirmSection(_ info: DeviceLoginInfo) -> some View {
        Group {
            Section {
                HStack(spacing: 16) {
                    Image(systemName: info.symbol)
                        .font(.system(size: 30, weight: .regular))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 52, height: 52)
                        .skjoldGlass(in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(info.deviceName).font(.headline)
                        if !info.typeLabel.isEmpty {
                            Text(info.typeLabel)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
                LabeledContent("Kode", value: DeviceCode.display(lookedUpCode))
                if let ip = info.ip, !ip.isEmpty {
                    LabeledContent("IP-adresse", value: ip)
                }
                if let created = Format.date(info.createdAt) {
                    LabeledContent("Forespurt", value: created)
                }
            } header: {
                Text("Vil du logge inn denne enheten?")
            } footer: {
                Text("Enheten blir logget inn som \(model.user?.username ?? "deg"). Godkjenn bare enheter du kjenner igjen.")
            }

            Section {
                GlassGroup(spacing: 12) {
                    HStack(spacing: 12) {
                        Button(role: .destructive) {
                            Task { await decide(approve: false) }
                        } label: {
                            Text("Avvis").frame(maxWidth: .infinity)
                        }
                        .skjoldSecondaryButton()
                        .largeControlSize()

                        Button {
                            Task { await decide(approve: true) }
                        } label: {
                            Group {
                                if isWorking {
                                    ProgressView()
                                } else {
                                    Text("Godkjenn")
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .skjoldPrimaryButton()
                        .largeControlSize()
                    }
                }
                .disabled(isWorking)
                .listRowBackground(Color.clear)
            }
        }
    }

    private func doneSection(_ outcome: Outcome, _ info: DeviceLoginInfo) -> some View {
        Section {
            VStack(spacing: 14) {
                Image(systemName: outcome == .approved ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(outcome == .approved ? Theme.played : OnboardingPalette.errorRed)
                Text(outcome == .approved ? "\(info.deviceName) er logget inn" : "Forespørselen ble avvist")
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(outcome == .approved
                     ? "Du finner enheten under «Påloggede enheter» og kan logge den ut der."
                     : "Enheten ble ikke logget inn.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)

            Button("Koble til en enhet til") { reset() }
        }
    }

    // MARK: Actions

    private func reset() {
        info = nil
        outcome = nil
        codeText = ""
        lookedUpCode = ""
        errorMessage = nil
    }

    private func lookup() async {
        let code = DeviceCode.normalize(codeText)
        guard !isWorking else { return }
        guard code.count == 6 else {
            errorMessage = "Koden har seks tegn, for eksempel K7Q-4MX."
            return
        }
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil
        do {
            info = try await model.api.deviceLoginInfo(code: code)
            lookedUpCode = code
        } catch is CancellationError {
        } catch APIError.notFound {
            errorMessage = "Fant ingen enhet med denne koden. Den kan være utløpt – lag en ny kode på den nye enheten."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func decide(approve: Bool) async {
        guard !isWorking, !lookedUpCode.isEmpty else { return }
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil
        do {
            if approve {
                try await model.api.approveDeviceLogin(code: lookedUpCode)
            } else {
                try await model.api.denyDeviceLogin(code: lookedUpCode)
            }
            withAnimation { outcome = approve ? .approved : .denied }
        } catch is CancellationError {
        } catch APIError.notFound {
            errorMessage = "Koden er utløpt. Lag en ny kode på den nye enheten."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    #if os(iOS)
    private func openScanner() async {
        scannerMessage = nil
        if await QRScanner.requestCameraAccess(), QRScanner.isAvailable {
            showScanner = true
        } else {
            scannerMessage = "Skjold har ikke tilgang til kameraet. Slå det på i Innstillinger › Skjold, eller skriv inn koden."
        }
    }

    private func handleScan(_ payload: String) {
        guard let code = DeviceCode.extract(from: payload) else {
            errorMessage = "QR-koden er ikke en Skjold-innloggingskode."
            return
        }
        codeText = DeviceCode.display(code)
        Task { await lookup() }
    }
    #endif
}

// MARK: - Camera scanner (iPhone / iPad)

#if os(iOS)
enum QRScanner {
    @MainActor static var isSupported: Bool { DataScannerViewController.isSupported }
    @MainActor static var isAvailable: Bool { DataScannerViewController.isAvailable }

    static func requestCameraAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }
}

/// Full-screen camera with a glass close button; reports the first QR payload it sees.
struct QRScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onScan: (String) -> Void

    var body: some View {
        ZStack(alignment: .top) {
            DataScannerRepresentable(onScan: onScan)
                .ignoresSafeArea()
            HStack(alignment: .center) {
                Text("Skann QR-koden på den nye enheten")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .skjoldGlass(in: Capsule())
                Spacer()
                GlassIconButton(systemImage: "xmark", label: "Lukk", size: 44) { dismiss() }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
    }
}

private struct DataScannerRepresentable: UIViewControllerRepresentable {
    let onScan: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onScan = onScan
        guard !scanner.isScanning else { return }
        Task { @MainActor in
            if !scanner.isScanning { try? scanner.startScanning() }
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onScan: (String) -> Void
        private var delivered = false

        init(onScan: @escaping (String) -> Void) {
            self.onScan = onScan
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            deliver(addedItems, from: dataScanner)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            deliver([item], from: dataScanner)
        }

        private func deliver(_ items: [RecognizedItem], from scanner: DataScannerViewController) {
            guard !delivered else { return }
            for item in items {
                if case .barcode(let barcode) = item, let payload = barcode.payloadStringValue, !payload.isEmpty {
                    delivered = true
                    scanner.stopScanning()
                    onScan(payload)
                    return
                }
            }
        }
    }
}
#endif

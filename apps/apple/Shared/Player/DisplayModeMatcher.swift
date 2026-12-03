#if os(tvOS)
import AVFoundation
import AVKit
import CoreMedia
import UIKit

/// «Tilpass innhold» på Apple TV: ber TV-en bytte til filmens bildefrekvens (23,976 / 25 / 50 …) og dynamiske område
/// (SDR, HDR10, HLG, Dolby Vision) før første bilde vises, og tilbake til menyens modus når spilleren lukkes.
///
/// Gjelder bare når brukeren har slått på «Tilpass innhold → Dynamisk område / Bildefrekvens» i Innstillinger på
/// Apple TV (`isDisplayCriteriaMatchingEnabled`). Kriteriet bygges fra det vi allerede vet fra API-et (bildefrekvens og
/// HDR-format på kilden) når videoen kopieres uendret (direkte / remux). Ved omkoding leses det fra strømmen selv
/// (HLS-spillelisten har `VIDEO-RANGE` og `FRAME-RATE`), for da kan serveren ha gjort HDR om til SDR.
/// Avspillingen venter til byttet er ferdig (høyst noen sekunder), så TV-en ikke svartner midt i åpningsscenen. Strømmen
/// laster imens (PlayerController legger elementet i spilleren før byttet), så ventetiden går ikke på toppen av lastingen.
@MainActor
final class DisplayModeMatcher {
    /// Hva vi sist ba om (bildefrekvens + område) – samme modus to ganger gir ikke noe nytt bytte å vente på.
    private var current: String?

    private var manager: AVDisplayManager? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        return window?.avDisplayManager
    }

    /// Brukeren har slått på at Apple TV skal tilpasse seg innholdet.
    var isEnabled: Bool { manager?.isDisplayCriteriaMatchingEnabled == true }

    /// Ber om skjermmodusen for avspillingen og venter til TV-en har byttet.
    /// `video` er kilden fra API-et; `method` er serverens avspillingsmåte («direct», «remux», «transcode»);
    /// `asset` er den samme som spilleren laster (spillelisten hentes bare én gang).
    func prepare(video: VideoInfo?, method: String, asset: AVURLAsset) async {
        guard let manager, manager.isDisplayCriteriaMatchingEnabled else { return }
        var wanted: (criteria: AVDisplayCriteria, key: String)?
        if method != "transcode", let video, let fps = video.fps, fps > 1 {
            if let criteria = Self.criteria(fps: fps, range: video.hdr) {
                wanted = (criteria: criteria, key: "\(fps)|\(video.hdr.rawValue)")
            }
        }
        if wanted == nil, let fromStream = await Self.criteria(from: asset, timeout: 3) {
            wanted = (criteria: fromStream, key: "strøm|\(asset.url.path)")
        }
        guard let wanted, wanted.key != current else { return }
        current = wanted.key
        manager.preferredDisplayCriteria = wanted.criteria
        await waitForModeSwitch(manager)
    }

    /// Tilbake til modusen menyene bruker (spilleren lukkes).
    func reset() {
        guard current != nil else { return }
        current = nil
        manager?.preferredDisplayCriteria = nil
    }

    /// Byttet starter litt etter at kriteriet er satt og tar typisk 1–3 sekunder (TV-en svartner).
    private func waitForModeSwitch(_ manager: AVDisplayManager) async {
        let started = Date()
        while !manager.isDisplayModeSwitchInProgress, Date().timeIntervalSince(started) < 0.4 {
            try? await Task.sleep(for: .milliseconds(50))
        }
        while manager.isDisplayModeSwitchInProgress, Date().timeIntervalSince(started) < 6 {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    // MARK: Kriterier

    /// Kriterium fra kjent bildefrekvens og HDR-format. Bildestørrelsen spiller ingen rolle for modusvalget.
    nonisolated static func criteria(fps: Double, range: HDRFormat) -> AVDisplayCriteria? {
        var codec: CMVideoCodecType = kCMVideoCodecType_HEVC
        var extensions: [String: Any] = [
            kCMFormatDescriptionExtension_ColorPrimaries as String: kCMFormatDescriptionColorPrimaries_ITU_R_2020,
            kCMFormatDescriptionExtension_YCbCrMatrix as String: kCMFormatDescriptionYCbCrMatrix_ITU_R_2020,
        ]
        switch range {
        case .sdr:
            codec = kCMVideoCodecType_H264
            extensions = [
                kCMFormatDescriptionExtension_ColorPrimaries as String: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
                kCMFormatDescriptionExtension_TransferFunction as String: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
                kCMFormatDescriptionExtension_YCbCrMatrix as String: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
            ]
        case .hdr10:
            extensions[kCMFormatDescriptionExtension_TransferFunction as String] = kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ
        case .hlg:
            extensions[kCMFormatDescriptionExtension_TransferFunction as String] = kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG
        case .dolbyVision:
            // 'dvh1' med en Dolby Vision-konfigurasjon (profil 8.1, PQ-grunnlag) – nok til at TV-en går i Dolby Vision.
            codec = 0x6476_6831
            extensions[kCMFormatDescriptionExtension_TransferFunction as String] = kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ
            extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] = ["dvcC": dolbyVisionConfiguration as NSData]
        }
        var description: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: codec, width: 3840, height: 2160,
                                                    extensions: extensions as CFDictionary, formatDescriptionOut: &description)
        guard status == noErr, let description else { return nil }
        return AVDisplayCriteria(refreshRate: Float(fps), formatDescription: description)
    }

    /// DOVIDecoderConfigurationRecord (24 byte): versjon 1.0, profil 8, nivå 6, RPU + grunnlag, kompatibilitet 1 (HDR10).
    private nonisolated static var dolbyVisionConfiguration: Data {
        var bytes = [UInt8](repeating: 0, count: 24)
        bytes[0] = 1 // dv_version_major
        bytes[1] = 0 // dv_version_minor
        // profil (7 bit) | nivå (6 bit) | rpu (1) | el (1) | bl (1)
        let packed: UInt16 = (8 << 9) | (6 << 3) | (1 << 2) | (0 << 1) | 1
        bytes[2] = UInt8(packed >> 8)
        bytes[3] = UInt8(packed & 0xFF)
        bytes[4] = 1 << 4 // dv_bl_signal_compatibility_id = 1
        return Data(bytes)
    }

    /// Kriteriet strømmen selv oppgir (HLS: `VIDEO-RANGE` / `FRAME-RATE` i spillelisten). nil etter `timeout` sekunder.
    /// Lastingen avbrytes ikke ved tidsavbrudd – spilleren bruker den samme ressursen.
    nonisolated static func criteria(from asset: AVURLAsset, timeout: Double) async -> AVDisplayCriteria? {
        let key = "preferredDisplayCriteria"
        return await withCheckedContinuation { (continuation: CheckedContinuation<AVDisplayCriteria?, Never>) in
            let once = ResumeOnce(continuation)
            asset.loadValuesAsynchronously(forKeys: [key]) {
                var error: NSError?
                let loaded = asset.statusOfValue(forKey: key, error: &error) == .loaded
                once.resume(loaded ? asset.preferredDisplayCriteria : nil)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                once.resume(nil)
            }
        }
    }
}

/// Fortsetter en continuation bare én gang (svar fra AVFoundation eller tidsavbrudd, det som kommer først).
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<AVDisplayCriteria?, Never>?

    init(_ continuation: CheckedContinuation<AVDisplayCriteria?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: AVDisplayCriteria?) {
        let pending: CheckedContinuation<AVDisplayCriteria?, Never>? = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}
#endif

#if os(iOS) || os(macOS)
import AuthenticationServices
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Runs `ASWebAuthenticationSession` (passkey / Skjold-ID sign-in through the server's `/auth/app` page)
/// and returns the `skjold://auth?…` callback URL. Not available on tvOS.
final class WebAuthenticator: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    /// Keeps the authenticator alive while the browser sheet is up.
    private static var active: WebAuthenticator?

    @MainActor
    static func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        let authenticator = WebAuthenticator()
        active = authenticator
        defer { active = nil }
        return try await authenticator.run(url: url, callbackScheme: callbackScheme)
    }

    @MainActor
    private func run(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callbackURL, error in
                if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(throwing: error ?? APIError.server(status: 0, message: "Innloggingen ble avbrutt."))
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() {
                self.session = nil
                continuation.resume(throwing: APIError.server(status: 0, message: "Kunne ikke åpne innloggingssiden."))
            }
        }
    }

    // MARK: ASWebAuthenticationPresentationContextProviding

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            Self.currentWindow()
        }
    }

    @MainActor
    private static func currentWindow() -> ASPresentationAnchor {
        #if os(macOS)
        return NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? NSWindow()
        #else
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        if let window = active?.windows.first(where: \.isKeyWindow) ?? active?.windows.first {
            return window
        }
        if let scene = active { return UIWindow(windowScene: scene) }
        return UIWindow(frame: .zero)
        #endif
    }
}
#endif

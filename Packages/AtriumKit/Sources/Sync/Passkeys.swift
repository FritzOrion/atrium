import AuthenticationServices
import Core
import Foundation

/// The owner's passkeys for the sync service, which iCloud Keychain brings to each of their devices. Apple's sheet asks for them
/// in the app (`ApplePasskeys`). Tests make them up.
///
/// The service takes one passkey, the last that it heard of, and says which one that is. iCloud Keychain keeps them all.
@MainActor
protocol Passkeys: Sendable {
    /// Makes a passkey for `host`, which signs `challenge`.
    ///
    /// - Parameter user: The passkey's account. A new passkey takes the place of the one that the same account had, and the
    ///   service may never hear of the new one. So each passkey gets an account of its own.
    func make(for host: String, user: Data, signing challenge: Data) async throws(PasskeyProblem) -> MadePasskey

    /// Signs `challenge` with the passkey for `host` that has this ID, and with no other.
    func use(_ passkey: Data, for host: String, signing challenge: Data) async throws(PasskeyProblem) -> UsedPasskey
}

enum PasskeyProblem: Error {
    /// The owner closed the sheet.
    case cancelled
    case failed
}

/// What the service needs to know a new passkey, in base64url.
struct MadePasskey: Encodable, Sendable {
    let id, clientData, attestation: String

    init(id: Data, clientData: Data, attestation: Data) {
        (self.id, self.clientData, self.attestation) = (id.base64URL, clientData.base64URL, attestation.base64URL)
    }
}

/// What proves to the service that the owner's passkey signed, in base64url.
struct UsedPasskey: Encodable, Sendable {
    let id, clientData, authenticatorData, signature: String

    init(id: Data, clientData: Data, authenticatorData: Data, signature: Data) {
        (self.id, self.clientData) = (id.base64URL, clientData.base64URL)
        (self.authenticatorData, self.signature) = (authenticatorData.base64URL, signature.base64URL)
    }
}

/// Apple's own sheet. The build must name the service's host as an associated domain (`Config/Atrium.xcconfig`), and the
/// host must name the app, or the sheet fails.
struct ApplePasskeys: Passkeys {
    /// What the sheet calls every passkey.
    private static let name = "Atrium"

    func make(for host: String, user: Data, signing challenge: Data) async throws(PasskeyProblem) -> MadePasskey {
        let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: host)
            .createCredentialRegistrationRequest(challenge: challenge, name: Self.name, userID: user)
        request.userVerificationPreference = .required
        request.attestationPreference = .none
        let made = try await Sheet.show(request) as? ASAuthorizationPlatformPublicKeyCredentialRegistration
        guard let made, let attestation = made.rawAttestationObject else { throw .failed }
        return MadePasskey(id: made.credentialID, clientData: made.rawClientDataJSON, attestation: attestation)
    }

    func use(_ passkey: Data, for host: String, signing challenge: Data) async throws(PasskeyProblem) -> UsedPasskey {
        let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: host)
            .createCredentialAssertionRequest(challenge: challenge)
        request.allowedCredentials = [ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: passkey)]
        request.userVerificationPreference = .required
        let used = try await Sheet.show(request) as? ASAuthorizationPlatformPublicKeyCredentialAssertion
        guard let used else { throw .failed }
        return UsedPasskey(
            id: used.credentialID, clientData: used.rawClientDataJSON, authenticatorData: used.rawAuthenticatorData,
            signature: used.signature)
    }
}

/// One sheet, from when it shows until the owner is done with it.
@MainActor
private final class Sheet: NSObject {
    private let controller: ASAuthorizationController
    private let window: ASPresentationAnchor
    private var result = Result<any ASAuthorizationCredential, PasskeyProblem>.failure(.failed)
    private var continuation: CheckedContinuation<Void, Never>?

    private init(_ request: ASAuthorizationRequest, over window: ASPresentationAnchor) {
        self.window = window
        controller = ASAuthorizationController(authorizationRequests: [request])
        super.init()
        controller.delegate = self
        controller.presentationContextProvider = self
    }

    static func show(_ request: ASAuthorizationRequest) async throws(PasskeyProblem) -> any ASAuthorizationCredential {
        guard let window = frontWindow else {
            Log.sync.error("There's no window for the passkey sheet")
            throw .failed
        }
        let sheet = Sheet(request, over: window)
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                sheet.continuation = continuation
                sheet.controller.performRequests()
            }
        } onCancel: {
            Task { @MainActor in sheet.controller.cancel() }
        }
        return try sheet.result.get()
    }

    private func end(_ result: Result<any ASAuthorizationCredential, PasskeyProblem>) {
        self.result = result
        continuation?.resume()
        continuation = nil
    }
}

extension Sheet: ASAuthorizationControllerDelegate {
    func authorizationController(
        controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        end(.success(authorization.credential))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        let code = (error as NSError).code
        if (error as? ASAuthorizationError)?.code == .canceled { return end(.failure(.cancelled)) }
        // Only the code is safe to log. The message can name the host.
        Log.sync.error("The passkey sheet failed: \(code, privacy: .public)")
        end(.failure(.failed))
    }
}

extension Sheet: ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        window
    }

    /// The window that the owner is signing in from.
    private static var frontWindow: ASPresentationAnchor? {
        #if os(macOS)
        return NSApp?.keyWindow ?? NSApp?.mainWindow ?? NSApp?.windows.first(where: \.isVisible)
        #else
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow
        #endif
    }
}

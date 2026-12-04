import AuthenticationServices
import Foundation
import Observation

/// Who is using the app. Apple accounts have their collection in iCloud;
/// the discovery mode keeps a local collection and uses a short server session.
@MainActor
@Observable
final class AuthManager {
    enum Mode: String {
        case apple
        case guest
    }

    private(set) var mode: Mode?
    private(set) var isWorking = false
    var errorMessage: String?

    @ObservationIgnored private let api = APIClient.shared
    @ObservationIgnored private let modeKey = "sessionMode"
    @ObservationIgnored private let appleUserKey = "appleUserID"

    init() {
        mode = UserDefaults.standard.string(forKey: modeKey).flatMap(Mode.init(rawValue:))
        if mode != nil, api.token == nil { mode = nil }
        api.onUnauthorized = { [weak self] in
            await self?.renewSession() ?? false
        }
    }

    // MARK: Sign in

    func configure(_ request: ASAuthorizationAppleIDRequest) {
        request.requestedScopes = [] // no name or email needed: the Apple ID is enough
    }

    func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) async {
        errorMessage = nil
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            errorMessage = "Connexion Apple impossible : \(error.localizedDescription)"
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let identityToken = String(data: tokenData, encoding: .utf8) else {
                errorMessage = "Apple n’a pas renvoyé d’identité."
                return
            }
            isWorking = true
            defer { isWorking = false }
            do {
                let session = try await api.signInWithApple(identityToken: identityToken)
                Keychain.set(credential.user, for: appleUserKey)
                start(.apple, token: session.token)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func continueWithoutAccount() async {
        errorMessage = nil
        isWorking = true
        defer { isWorking = false }
        do {
            let session = try await api.startDiscoverySession()
            start(.guest, token: session.token)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() {
        api.token = nil
        Keychain.set(nil, for: appleUserKey)
        UserDefaults.standard.removeObject(forKey: modeKey)
        mode = nil
    }

    /// Apple lets users revoke the app from Settings: honour it at launch.
    func verifyAppleCredential() async {
        guard mode == .apple, let userID = Keychain.get(appleUserKey) else { return }
        let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: userID)
        if state == .revoked || state == .notFound {
            errorMessage = "Ton identifiant Apple n’autorise plus l’app. Reconnecte-toi."
            signOut()
        }
    }

    // MARK: Private

    private func start(_ mode: Mode, token: String) {
        api.token = token
        UserDefaults.standard.set(mode.rawValue, forKey: modeKey)
        self.mode = mode
    }

    /// Discovery sessions last 2 h: renew silently. Apple sessions need a new sign-in.
    private func renewSession() async -> Bool {
        switch mode {
        case .guest:
            guard let session = try? await api.startDiscoverySession() else { return false }
            api.token = session.token
            return true
        case .apple:
            errorMessage = "Ta session a expiré. Reconnecte-toi avec Apple."
            signOut()
            return false
        case nil:
            return false
        }
    }
}

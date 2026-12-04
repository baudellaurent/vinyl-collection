import AuthenticationServices
import SwiftUI

struct LoginView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(\.colorScheme) private var colorScheme
    @State private var spin = false
    @State private var showServer = false
    @State private var serverConfigured = AppConfig.apiBaseURL != nil

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                SpinningRecord(spinning: spin)
                    .frame(width: 140, height: 140)
                    .padding(.top, 48)
                    .onAppear { spin = true }

                VStack(spacing: 8) {
                    Text("Ma Collection Vinyl")
                        .font(.largeTitle.bold())
                    Text("Scanne, range et redécouvre tes vinyles.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)

                VStack(alignment: .leading, spacing: 16) {
                    Feature(icon: "barcode.viewfinder", title: "Scan instantané", text: "Vise le code-barres : l’album s’ajoute en un geste.")
                    Feature(icon: "icloud", title: "Dans ton iCloud", text: "Ta collection suit ton compte Apple, sur iPhone et sur le web.")
                    Feature(icon: "sparkles", title: "Pour toi", text: "Des idées d’albums à partir de ce que tu écoutes déjà.")
                }
                .padding(.horizontal, 8)

                VStack(spacing: 12) {
                    SignInWithAppleButton(.signIn, onRequest: auth.configure) { result in
                        Task { await auth.handleAppleSignIn(result) }
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .disabled(!serverConfigured || auth.isWorking)

                    Button {
                        Task { await auth.continueWithoutAccount() }
                    } label: {
                        Text("Essayer sans compte")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!serverConfigured || auth.isWorking)

                    Text("Sans compte, la collection reste sur cet iPhone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if auth.isWorking {
                    ProgressView("Connexion…")
                }

                if let message = auth.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                if !serverConfigured {
                    Button("Configurer l’adresse du serveur") { showServer = true }
                        .font(.callout)
                }
            }
            .padding(24)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showServer, onDismiss: {
            serverConfigured = AppConfig.apiBaseURL != nil
        }) {
            NavigationStack { ServerSettingsView() }
        }
    }
}

private struct Feature: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

/// A turning record, used on the sign-in screen and as an empty cover.
struct SpinningRecord: View {
    var spinning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.08))
            ForEach(1..<8) { i in
                Circle()
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
                    .padding(CGFloat(i) * 7)
            }
            Circle().fill(Color.accentColor).padding(48)
            Circle().fill(Color(white: 0.08)).frame(width: 8, height: 8)
        }
        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
        .rotationEffect(.degrees(spinning && !reduceMotion ? 360 : 0))
        .animation(spinning && !reduceMotion ? .linear(duration: 6).repeatForever(autoreverses: false) : .default, value: spinning)
        .accessibilityHidden(true)
    }
}

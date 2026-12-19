import Foundation
import Observation
import Supabase
import ZenithDomain

enum ZenithConnection {
    static let callback = URL(string: "\(Bundle.main.bundleIdentifier ?? "com.jpmarteleur.zenith")://auth/callback")!

    static func makeClient() -> SupabaseClient {
        SupabaseClient(
            supabaseURL: URL(string: "https://wfkegpmbcbyqsrkputur.supabase.co")!,
            // This is the public anon key used by the web client. Access is governed by RLS.
            supabaseKey: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Indma2VncG1iY2J5cXNya3B1dHVyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NjMyNDU1NzAsImV4cCI6MjA3ODgyMTU3MH0.wk7zl9rt1WHXjW_5BtqrtsnNQpSukhB4ebW97oOmyf8",
            options: .init(auth: .init(
                storage: KeychainLocalStorage(service: Bundle.main.bundleIdentifier),
                redirectToURL: callback,
                flowType: .pkce,
                emitLocalSessionAsInitialSession: true
            ))
        )
    }
}

@MainActor @Observable
final class SessionModel {
    private let auth: AuthClient
    private(set) var handlingLink = false
    private(set) var initialized = false
    private(set) var userID: UUID?
    /// Shown in the account menu so the owner can see which account is signed in.
    private(set) var email: String?
    private(set) var sentTo: String?
    private(set) var sendingLink = false
    private(set) var signingOut = false
    private(set) var message: String?

    init(auth: AuthClient) {
        self.auth = auth
    }

    func parseTransaction(_ text: String, subcategories: Subcategories, userID: UUID) async throws -> TransactionDetails {
        guard let session = try? await auth.session, session.user.id == userID, self.userID == userID else {
            throw TransactionParser.Failure.signInRequired
        }
        let proposal = try await TransactionParser.parse(text, subcategories: subcategories, token: session.accessToken)
        guard auth.currentUser?.id == userID, self.userID == userID else { throw CancellationError() }
        return proposal
    }

    func watch() async {
        for await (_, session) in auth.authStateChanges {
            userID = session?.user.id
            email = session?.user.email
            initialized = true
            if session != nil { sentTo = nil }
        }
    }

    func sendLink(to input: String) async {
        guard !sendingLink, !signingOut, !handlingLink else { return }
        let email = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard email.contains("@"), !email.contains(where: \.isWhitespace) else {
            message = "Enter a valid email address."
            return
        }

        sendingLink = true
        message = nil
        defer { sendingLink = false }
        do {
            try await auth.signInWithOTP(email: email, shouldCreateUser: false)
            if auth.currentUser == nil { sentTo = email }
        } catch {
            message = "Could not send a link. Check your email address and connection, then try again."
        }
    }

    func changeEmail() {
        sentTo = nil
        message = nil
    }

    func open(_ url: URL) async {
        let callback = ZenithConnection.callback
        guard url.scheme == callback.scheme, url.host == callback.host, url.path == callback.path,
              url.user == nil, url.password == nil, url.port == nil,
              !handlingLink, !signingOut, auth.currentUser == nil else { return }

        handlingLink = true
        message = nil
        defer { handlingLink = false }
        do {
            try await auth.session(from: url)
        } catch {
            message = "This sign-in link could not be used. Request a new link and open it on this iPhone."
        }
    }

    func signOut() async {
        guard !signingOut else { return }
        signingOut = true
        message = nil
        defer { signingOut = false }
        do {
            try await auth.signOut(scope: .local)
        } catch {
            message = "Supabase could not confirm the sign-out."
        }
    }
}

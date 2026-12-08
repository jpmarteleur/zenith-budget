import Supabase
import SwiftUI

@main
struct ZenithApp: App {
    @State private var session: SessionModel
    private let repository: SupabaseBudgetRepository

    init() {
        let client = ZenithConnection.makeClient()
        _session = State(initialValue: SessionModel(auth: client.auth))
        repository = SupabaseBudgetRepository(client: client)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if !session.initialized {
                    ProgressView("Opening Zenith…")
                } else if let userID = session.userID {
                    BudgetScreen(userID: userID, repository: repository, session: session)
                        .id(userID)
                } else {
                    SignInScreen(session: session)
                }
            }
            .tint(Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.68, green: 0.87, blue: 0.78, alpha: 1)
                    : UIColor(red: 0.12, green: 0.22, blue: 0.20, alpha: 1)
            }))
            .task { await session.watch() }
            .onOpenURL { url in Task { await session.open(url) } }
        }
    }
}

private struct SignInScreen: View {
    let session: SessionModel
    @State private var email = ""
    @FocusState private var editingEmail: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Zenith Budget")
                    .font(.system(.largeTitle, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)

                if session.handlingLink {
                    ProgressView("Signing in…")
                } else if let sentTo = session.sentTo {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Check your inbox")
                            .font(.title2.bold())
                        Text("We sent a sign-in link to \(sentTo). Open it on this iPhone.")
                            .foregroundStyle(.secondary)
                        Button("Send a new link") { Task { await session.sendLink(to: sentTo) } }
                            .frame(minHeight: 44)
                            .disabled(session.sendingLink)
                        Button("Use another email") {
                            session.changeEmail()
                            editingEmail = true
                        }
                        .frame(minHeight: 44)
                        .disabled(session.sendingLink)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Email address").font(.headline)
                        TextField("Email address", text: $email, prompt: Text(verbatim: "you@example.com"))
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .focused($editingEmail)
                            .padding(12)
                            .background(.background, in: RoundedRectangle(cornerRadius: 10))
                            .onSubmit(sendLink)
                        Text("We’ll email you a sign-in link.")
                            .foregroundStyle(.secondary)
                        Button(action: sendLink) {
                            Group {
                                if session.sendingLink {
                                    ProgressView("Sending link…").tint(.white)
                                } else {
                                    Text("Continue with email").bold()
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.sendingLink || session.signingOut)
                    }
                }

                if let message = session.message {
                    Label(message, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                }
            }
            .padding(24)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
            .padding(.top, 44)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .onChange(of: session.message) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    private func sendLink() {
        editingEmail = false
        Task { await session.sendLink(to: email) }
    }
}

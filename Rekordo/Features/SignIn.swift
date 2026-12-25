import SwiftUI
import WebKit
import AuthenticationServices

enum SignInError: String { case badCredentials, emailTaken, invalidEmail, passwordTooShort, consentRequired, challengeFailed, generic }

/// The bot check. The page lives on the server because it only runs on its own domain.
@MainActor @Observable
final class ChallengeState {
    enum Action: String { case register, login, forgot = "forgot-password", confirm = "request-email-confirmation" }
    private(set) var known: Challenge?
    private(set) var token: String?
    private(set) var failed = false
    private(set) var generation = 0

    func load() async { if known == nil { known = (try? await AuthAPI.challenge()) ?? Challenge(siteKey: nil, enforced: false) } }
    var shown: Bool { known?.siteKey != nil }
    var satisfied: Bool { known.map { $0.siteKey == nil || !$0.enforced || token != nil } ?? false }
    func reset() { (token, failed) = (nil, false); generation += 1 }
    func receive(_ message: JSONObject) {
        switch message.str("type") {
        case "token": (token, failed) = (message.str("token"), false)
        case "expired": token = nil
        case "error": (token, failed) = (nil, true)
        default: break
        }
    }
}

struct ChallengeGate: View {
    var state: ChallengeState
    var action: ChallengeState.Action
    var body: some View {
        // A stack rather than a group: nothing would load the answer while there is nothing to show.
        VStack(spacing: 6) {
            if state.shown {
                VStack(spacing: 6) {
                    ChallengeWeb(url: URL(string: "\(APIClient.base)/turnstile.html?action=\(action.rawValue)&lang=\(L10n.language)&n=\(state.generation)")!, state: state)
                        .frame(height: 72).clipShape(.rect(cornerRadius: 12)).id("\(action.rawValue)-\(state.generation)")
                    if state.failed { Text(L("auth.challengeUnavailable")).font(.footnote).foregroundStyle(Color.remove) }
                }
            }
        }
        .task { await state.load() }
    }
}

private struct ChallengeWeb: UIViewRepresentable {
    var url: URL
    var state: ChallengeState
    func makeCoordinator() -> Coordinator { Coordinator(state) }
    func makeUIView(context: Context) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.userContentController.add(context.coordinator, name: "challenge")
        setup.userContentController.addUserScript(.init(source: "window.ReactNativeWebView={postMessage:function(m){window.webkit.messageHandlers.challenge.postMessage(m)}};", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: setup)
        web.navigationDelegate = context.coordinator
        web.scrollView.isScrollEnabled = false
        web.isOpaque = false
        web.backgroundColor = .clear
        web.load(URLRequest(url: url))
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {}
    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) { web.configuration.userContentController.removeAllScriptMessageHandlers() }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let state: ChallengeState
        init(_ state: ChallengeState) { self.state = state }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let text = message.body as? String else { return }
            state.receive(JSON.parse(text) as? JSONObject ?? ["type": "error"])
        }
        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { state.receive(["type": "error"]) }
        func webView(_ web: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 { state.receive(["type": "error"]) }
            return .allow
        }
    }
}

@MainActor
enum ProviderSignIn {
    private final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }
    private static let anchor = Anchor()
    private static var running: ASWebAuthenticationSession?

    /// Nothing when somebody closed the sheet, which is not a failure.
    static func run(_ provider: String) async throws -> AccountUser? {
        let url = URL(string: "\(APIClient.base)/api/v1/auth/oauth/\(provider.urlEncoded)/authorize?client=mobile")!
        let answer: URL? = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme("musiccollector")) { url, error in
                if let url { continuation.resume(returning: url) }
                else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { continuation.resume(returning: nil) }
                else { continuation.resume(throwing: error ?? URLError(.badServerResponse)) }
            }
            session.presentationContextProvider = anchor
            running = session
            if !session.start() { continuation.resume(throwing: URLError(.cannotLoadFromNetwork)) }
        }
        running = nil
        guard let answer else { return nil }
        let items = URLComponents(url: answer, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let code = items.first(where: { $0.name == "code" })?.value, !items.contains(where: { $0.name == "error" }) else { throw URLError(.userAuthenticationRequired) }
        return try await AuthAPI.exchange(code: code)
    }
}

/// What the You tab leads with while nobody is signed in.
struct SignInCard: View {
    @Environment(AppModel.self) private var model
    @State private var providers: [AuthProvider] = []
    @State private var busy: String?
    @State private var failed = false
    @State private var email = false
    @State private var document: LegalDocument?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("you.away.title")).font(.record(26)).accessibilityAddTraits(.isHeader)
            Text(L("you.away.body")).font(.callout).foregroundStyle(Color.inkMuted).padding(.bottom, 10)
            ForEach(providers) { provider in
                let apple = provider.id.lowercased() == "apple"
                Button { run(provider) } label: {
                    HStack(spacing: 9) {
                        if busy == provider.id { ProgressView().tint(apple ? Color.surface : .ink) }
                        else if apple { Image(systemName: "apple.logo").font(.system(size: 18)) }
                        else if provider.id.lowercased() == "google" { Image("Google").resizable().frame(width: 18, height: 18) }
                        Text(L("auth.continueWith", ["provider": provider.displayName]))
                    }
                    .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(apple ? Color(light: 0xffffff, dark: 0x000000) : .ink)
                    .background(apple ? Color(light: 0x000000, dark: 0xffffff) : .fill, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(PressStyle())
            }
            Button { email = true } label: { Text(L("you.away.email")).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50).background(Color.fill, in: .capsule).contentShape(.capsule) }.buttonStyle(PressStyle())
            if failed { Text(L("auth.error.generic")).font(.footnote).foregroundStyle(Color.remove) }
            if !providers.isEmpty { Text(L("auth.providerConsent")).font(.caption).fixedSize(horizontal: false, vertical: true).foregroundStyle(Color.inkMuted).padding(.top, 4) }
            ConsentLinks { document = $0 }
        }
        .padding(EdgeInsets(top: 24, leading: 20, bottom: 14, trailing: 20)).background(Color.surface, in: .rect(cornerRadius: 34))
        .disabled(busy != nil)
        .task { providers = await AuthAPI.providers().sorted { a, _ in a.id.lowercased() == "apple" } }
        .sheet(isPresented: $email) { EmailSignIn().modifier(CoverChild()) }
        .sheet(item: $document) { document in NavigationStack { LegalText(document: document, closable: true) }.modifier(CoverChild()) }
    }
    private func run(_ provider: AuthProvider) {
        (busy, failed) = (provider.id, false)
        Task {
            do { if let user = try await ProviderSignIn.run(provider.id) { model.signedIn(user) } } catch { failed = true }
            busy = nil
        }
    }
}

struct ConsentLinks: View {
    var open: (LegalDocument) -> Void
    var body: some View {
        HStack(spacing: 20) {
            ForEach(LegalDocument.all.filter { $0.id != "impressum" }) { document in
                Button(L("legal.\(document.id)")) { open(document) }.font(.footnote.weight(.semibold)).foregroundStyle(Color.accent).frame(minHeight: 40)
            }
        }
    }
}

private struct EmailSignIn: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var fresh = false
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var shown = false
    @State private var remember = true
    @State private var terms = false
    @State private var age = false
    @State private var resetting = false
    @State private var sent = false
    @State private var busy = false
    @State private var errors: [SignInError] = []
    @State private var challenge = ChallengeState()
    @State private var document: LegalDocument?
    @FocusState private var focus: Field?
    enum Field { case name, email, password }

    private var ready: Bool {
        !email.trimmed.isEmpty && challenge.satisfied && (resetting || !password.isEmpty && (!fresh || password.count >= 10 && terms && age))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L(fresh ? "auth.createTitle" : "auth.signInTitle")).font(.record(31)).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
                    Text(L(resetting ? "auth.resetLede" : fresh ? "auth.createLede" : "auth.signInLede")).font(.callout).foregroundStyle(Color.inkMuted).padding(.horizontal, 4).padding(.top, 6)
                    Picker(L("account.title"), selection: $fresh.animation(.snappy)) { Text(L("auth.signIn")).tag(false); Text(L("auth.create")).tag(true) }.pickerStyle(.segmented).controlSize(.large).padding(.top, 20)
                    Card {
                        if fresh { field(L("auth.name"), .name) { TextField(L("auth.namePlaceholder"), text: $name).textContentType(.name).submitLabel(.next) } }
                        field(L("auth.email"), .email) { TextField(L("auth.emailPlaceholder"), text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.next) }
                        if !resetting { field(L("auth.password"), .password) { passwordField } }
                    }
                    .padding(.top, 16)
                    if fresh {
                        HStack(spacing: 5) { ForEach(1...3, id: \.self) { Capsule().fill($0 <= strength ? Color.accent : .fillStrong).frame(height: 4) } }.padding(.horizontal, 18).padding(.top, 12).accessibilityHidden(true).animation(.snappy, value: strength)
                        Text(L("auth.passwordHint")).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18).padding(.top, 8)
                        Card {
                            Toggle(L("auth.agreeTerms"), isOn: $terms).padding(.horizontal, 18).padding(.vertical, 12)
                            Toggle(L("auth.confirmAge"), isOn: $age).padding(.horizontal, 18).padding(.vertical, 12)
                        }
                        .font(.subheadline).tint(.accent).padding(.top, 18)
                        ConsentLinks { document = $0 }.padding(.horizontal, 18)
                    } else if !resetting {
                        Card { Toggle(L("auth.rememberMe"), isOn: $remember).padding(.horizontal, 18).padding(.vertical, 12).tint(.accent) }.padding(.top, 18)
                    }
                    ChallengeGate(state: challenge, action: resetting ? .forgot : fresh ? .register : .login).padding(.top, 18)
                    ForEach(errors, id: \.self) { Text(L("auth.error.\($0.rawValue)")).font(.subheadline).foregroundStyle(Color.remove).padding(.horizontal, 18).padding(.top, 14) }
                    if sent { Text(L("auth.forgotSent")).font(.subheadline).padding(.horizontal, 18).padding(.top, 14) }
                    BigButton(title: L(resetting ? "auth.sendResetLink" : fresh ? "auth.create" : "auth.signIn"), busy: busy, action: submit).disabled(!ready).padding(.top, 20)
                    if !fresh { BigButton(title: resetting ? L("common.back") : L("auth.forgot"), role: .plain) { withAnimation(.snappy) { resetting.toggle(); sent = false; errors = [] }; challenge.reset() } }
                    if resetting { Text(L("auth.resetNeedsConfirmed")).font(.footnote).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 18) }
                }
                .padding(.horizontal, 16).padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively).page(.canvas)
            .toolbar { SheetBar(cancel: { dismiss() }) }
            .onChange(of: fresh) { (errors, resetting, sent) = ([], false, false); challenge.reset() }
        }
        .interactiveDismissDisabled(busy)
        .sheet(item: $document) { document in NavigationStack { LegalText(document: document, closable: true) }.modifier(CoverChild()) }
    }

    private func field(_ label: String, _ id: Field, @ViewBuilder _ input: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(label).frame(width: 92, alignment: .leading)
            input().focused($focus, equals: id).onSubmit { focus = id == .name ? .email : id == .email && !resetting ? .password : nil; if id == .password || resetting { submit() } }
        }
        .padding(.horizontal, 18).frame(minHeight: 54).contentShape(.rect).onTapGesture { focus = id }
    }
    private var passwordField: some View {
        HStack {
            Group {
                if shown { TextField(L("auth.password"), text: $password) } else { SecureField(L(fresh ? "auth.newPasswordPlaceholder" : "auth.passwordPlaceholder"), text: $password) }
            }
            .textContentType(fresh ? .newPassword : .password).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go)
            Button { shown.toggle() } label: { Image(systemName: shown ? "eye.slash" : "eye").foregroundStyle(Color.inkMuted).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel(L(shown ? "auth.hidePassword" : "auth.showPassword"))
        }
    }

    private var strength: Int {
        guard password.count >= 10 else { return 0 }
        var score = 1 + (password.count >= 16 ? 1 : 0) + (password.count >= 24 ? 1 : 0)
        let kinds = ["[a-z]", "[A-Z]", "[0-9]", "[^a-zA-Z0-9]"].filter { password.range(of: $0, options: .regularExpression) != nil }.count
        if score < 3, kinds >= 3, password.count >= 14 { score += 1 }
        return min(score, 3)
    }

    private func submit() {
        guard ready, !busy else { return }
        (busy, errors, sent, focus) = (true, [], false, nil)
        Task {
            defer { busy = false; challenge.reset() }
            let address = email.trimmed
            if resetting { await AuthAPI.forgotPassword(email: address, token: challenge.token); sent = true; return }
            do {
                let user = fresh ? try await AuthAPI.register(email: address, password: password, name: name.trimmed, terms: terms, age: age, token: challenge.token)
                    : try await AuthAPI.signIn(email: address, password: password, rememberMe: remember, token: challenge.token)
                dismiss()
                model.signedIn(user)
            } catch { errors = Self.explain(error) }
        }
    }
    static func explain(_ error: Error) -> [SignInError] {
        guard let error = error as? HTTPError else { return [.generic] }
        switch error.status {
        case 409: return [.emailTaken]
        case 401: return [.badCredentials]
        case 403: return [.challengeFailed]
        case 400:
            let known: [String: SignInError] = ["email": .invalidEmail, "password": .passwordTooShort, "acceptedTerms": .consentRequired, "confirmedAge": .consentRequired]
            let found = error.invalidFields.compactMap { known[$0] }
            return found.isEmpty ? [.generic] : [.invalidEmail, .passwordTooShort, .consentRequired].filter(found.contains)
        default: return [.generic]
        }
    }
}

/// Where the link in a confirmation mail lands.
struct ConfirmEmailScreen: View {
    var token: String
    @Environment(AppModel.self) private var model
    @State private var state = "pending"
    @State private var address = ""

    var body: some View {
        VStack {
            if state == "pending" { ProgressView().controlSize(.large).padding(.bottom, 20) }
            EmptyState(symbol: ["done": "checkmark.seal", "dead": "link.badge.plus", "truncated": "scissors"][state], title: L("auth.confirmPage.\(state).title"), message: L("auth.confirmPage.\(state).body", ["email": address])) {
                switch state {
                case "done":
                    Text(L("auth.confirmPage.done.unchanged")).font(.footnote).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center).padding(.bottom, 12)
                    BigButton(title: model.user != nil ? L("auth.confirmPage.done.backToLibrary") : L("auth.signIn")) { leave(model.user != nil ? .library : .you) }
                case "dead":
                    BigButton(title: L("auth.confirmPage.dead.sendMine")) { model.youPath = model.user == nil ? [] : [.account]; leave(.you) }
                    BigButton(title: L("auth.confirmPage.dead.notNow"), role: .plain) { leave(.library) }
                case "truncated":
                    Text(verbatim: L("auth.confirmPage.truncated.exampleHead") + token).font(.footnote.monospaced()).foregroundStyle(Color.inkMuted).lineLimit(2).padding(.bottom, 12)
                    BigButton(title: L("auth.confirmPage.truncated.openMail")) { UIApplication.shared.open(URL(string: "message://")!) }
                    BigButton(title: L("auth.confirmPage.truncated.back"), role: .plain) { leave(.library) }
                default: EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).page()
        .task {
            guard state == "pending" else { return }
            guard token.count >= 43 else { state = "truncated"; return }
            do {
                let user = try await AuthAPI.confirmEmail(token)
                address = model.user != nil ? user.email : Self.mask(user.email)
                if model.user?.id == user.id { model.adopt(user) }
                withAnimation { state = "done" }
            } catch { if !Task.isCancelled { withAnimation { state = "dead" } } }
        }
    }
    private func leave(_ tab: AppTab) { model.tab = tab; model.cover = nil }
    /// Whoever holds the link need not be whoever owns the address.
    static func mask(_ email: String) -> String {
        guard let at = email.lastIndex(of: "@"), at > email.startIndex else { return "•••" }
        return "\(email.prefix(1))•••\(email[at...])"
    }
}

struct PushPrimingScreen: View {
    var friend: String?
    @Environment(AppModel.self) private var model
    @State private var asking = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(friend.map { L("push.priming.eyebrow", ["name": $0]) } ?? L("push.priming.eyebrowExisting")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent)
                Text(L("push.priming.title")).font(.record(34)).padding(.top, 8).accessibilityAddTraits(.isHeader)
                Text(L("push.priming.lede")).foregroundStyle(Color.inkMuted).padding(.top, 12)
                Card {
                    CardRow(title: L("push.priming.request.title"), detail: L("push.priming.request.body"), symbol: "person.badge.plus")
                    CardRow(title: L("push.priming.signIn.title"), detail: L("push.priming.signIn.body"), symbol: "lock.shield")
                }
                .padding(.top, 26)
                Text(L("push.priming.notThis")).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18).padding(.top, 14)
            }
            .padding(.horizontal, 20).padding(.top, 60).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize).page(.canvas)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 2) {
                BigButton(title: L("push.priming.allow"), busy: asking) {
                    asking = true
                    Task { if await PushRegistration.ask() { await PushRegistration.shared.sync(model.store) }; model.cover = nil }
                }
                BigButton(title: L("push.priming.notNow"), role: .plain) { model.cover = nil }.disabled(asking)
                Text(L("push.priming.footnote")).font(.caption).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20).padding(.bottom, 8).frame(maxWidth: 560)
        }
    }
}

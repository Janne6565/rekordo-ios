import SwiftUI

struct AccountScreen: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var renaming = false
    @State private var renameFailed = false
    @State private var handle: String?
    @State private var remaining: Int?
    @State private var claiming = false
    @State private var confirmation: EmailConfirmation?
    @State private var sending = false
    @State private var deleting = false
    @State private var leaving = false
    @State private var framing: Framing?
    @State private var pictureProblem: String?
    @FocusState private var typing: Bool

    struct Framing: Identifiable { let id = UUID(); var picture: PickedPicture }

    var body: some View {
        ScrollView {
            if let user = model.user {
                VStack(alignment: .leading, spacing: 8) {
                    picture(user)
                    Card {
                        HStack(spacing: 12) {
                            Text(L("auth.name"))
                            TextField(L("account.name.placeholder"), text: $name).multilineTextAlignment(.trailing).foregroundStyle(Color.inkMuted).textContentType(.name).submitLabel(.done).focused($typing)
                                .accessibilityLabel(L("account.name.title")).onChange(of: name) { if name.count > 120 { name = String(name.prefix(120)) } }.onSubmit(rename)
                            if renaming { ProgressView() }
                        }
                        .padding(.horizontal, 18).frame(minHeight: 54)
                        Button { claiming = true } label: { CardRow(title: L("sharing.handleLabel")) { HStack(spacing: 8) { Text(handle.map { "@\($0)" } ?? L("account.handle.none")).foregroundStyle(Color.inkMuted).lineLimit(1); Chevron() } } }.buttonStyle(PressStyle())
                    }
                    .padding(.top, 14)
                    note(renameFailed ? L("account.name.failed") : L("account.name.body"), renameFailed)
                    Heading(L("account.section.signIn")).padding(.top, 18)
                    Card {
                        email(user)
                        CardRow(title: L("auth.password"), detail: L("account.passwordBody"))
                        Button { leaving = true } label: { CardRow(title: L("auth.signOutEverywhere"), detail: L("auth.signOutEverywhereBody")) { Chevron() } }.buttonStyle(PressStyle())
                            .confirmationDialog(L("auth.signOutEverywhere"), isPresented: $leaving, titleVisibility: .visible) {
                                Button(L("auth.signOutEverywhere"), role: .destructive) { Task { let everywhere = await model.signOutEverywhere(); model.youPath = []; if !everywhere { model.notice = L("auth.signOutEverywhereFailed") } } }
                            } message: { Text(L("auth.signOutKeepsData")) }
                    }
                    if let confirmation, user.emailVerified == false || confirmation.pendingEmail != nil { note(confirmation.pendingEmail != nil ? L("account.pendingChange.lapses") : L(confirmation.sentAt == nil || confirmation.retryAfter == 0 ? "account.confirmEmail.spamHint" : "account.confirmEmail.stillValid")) }
                    Button { deleting = true } label: { Text(L("account.delete.title")).font(.body.weight(.semibold)).foregroundStyle(Color.remove).frame(maxWidth: .infinity, minHeight: 54).background(Color.surface, in: .rect(cornerRadius: 26)).contentShape(.rect) }.buttonStyle(PressStyle()).padding(.top, 22)
                    note(L("account.delete.confirm"))
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 40)
            }
        }
        .scrollDismissesKeyboard(.interactively).page(.canvas).navigationTitle(L("account.title"))
        .task { name = model.user?.displayName ?? ""; await load() }
        .refreshable { await load() }
        .onChange(of: typing) { _, now in if !now { rename() } }
        .sheet(isPresented: $deleting) { DeleteAccount().modifier(CoverChild()) }
        .sheet(isPresented: $claiming) {
            NavigationStack { ScrollView { ClaimHandle { claiming = false; Task { await load() } }.padding(.top, 10); if let remaining { note(L("account.handle.remaining", count: remaining)) } }.page(.canvas).toolbar { SheetBar(cancel: { claiming = false }) } }.modifier(CoverChild())
        }
        .fullScreenCover(item: $framing) { FramingScreen(picture: $0.picture, handle: handle).modifier(CoverChild()) }
    }

    private func note(_ text: String, _ bad: Bool = false) -> some View { Text(text).font(.footnote).foregroundStyle(bad ? Color.remove : .inkMuted).padding(.horizontal, 18) }

    private func picture(_ user: AccountUser) -> some View {
        VStack(spacing: 6) {
            Avatar(name: user.name, url: user.avatarUrl, size: 104)
            PictureMenu(maxEdge: 4096, quality: 0.92,
                        remove: user.avatarUrl == nil ? nil : (L("account.picture.sheet.remove"), { Task { do { try await AuthAPI.removeAvatar(); await model.refreshAccount() } catch { pictureProblem = L("account.picture.unavailable") } } }),
                        unreadable: { pictureProblem = L("account.picture.wrongType", ["name": L("account.picture.title")]) }) { picked in
                pictureProblem = nil
                framing = Framing(picture: picked)
            } label: { Text(L("account.picture.change")).font(.callout.weight(.semibold)).foregroundStyle(Color.accent).frame(minHeight: 44).padding(.horizontal, 16) }
            Text(pictureProblem ?? (handle.map { L("account.picture.publicAt", ["handle": $0]) } ?? L("account.picture.publicNoHandle"))).font(.footnote).foregroundStyle(pictureProblem == nil ? Color.inkMuted : .remove).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func email(_ user: AccountUser) -> some View {
        NavigationLink(value: YouRoute.email) {
            CardRow(title: L("auth.email"), detail: confirmation?.pendingEmail != nil ? L("account.pendingChange.stillYours", ["email": user.email]) : user.email) {
                HStack(spacing: 8) { if user.emailVerified == false { Image(systemName: "exclamationmark.circle").foregroundStyle(Color.accent) }; Chevron() }
            }
        }
        .buttonStyle(PressStyle())
        if let confirmation, let pending = confirmation.pendingEmail {
            VStack(alignment: .leading, spacing: 0) {
                Text(L("account.pendingChange.waitingFor", ["email": pending])).font(.subheadline)
                HStack(spacing: 22) {
                    resend(L("account.pendingChange.resend"))
                    Button(L("common.cancel")) { Task { if let answer = try? await AuthAPI.cancelEmailChange() { self.confirmation = answer; await model.refreshAccount() } } }.frame(minHeight: 44)
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.top, 10)
        } else if user.emailVerified == false {
            VStack(alignment: .leading, spacing: 0) {
                Text(L(confirmation?.sentAt == nil ? "account.confirmEmail.notYet" : "account.confirmEmail.linkLive")).font(.subheadline)
                resend(L(confirmation?.sentAt == nil ? "account.confirmEmail.send" : "account.confirmEmail.sendAgain")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.top, 10)
        }
    }

    private func resend(_ title: String) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let due = confirmation.flatMap { c in c.sentAt.map { $0.addingTimeInterval(Double(c.retryAfter)) } }, wait = Int(ceil(due?.timeIntervalSince(context.date) ?? 0))
            Button(wait > 0 ? String(format: "%d:%02d", wait / 60, wait % 60) : title) {
                sending = true
                Task { if let answer = try? await AuthAPI.resendConfirmation() { confirmation = answer }; sending = false }
            }
            .monospacedDigit().disabled(wait > 0 || sending).frame(minHeight: 44)
        }
    }

    private func load() async {
        await model.refreshAccount()
        if !typing { name = model.user?.displayName ?? "" }
        if let sharing = try? await FriendsAPI.sharing() { (handle, remaining) = (sharing.handle, sharing.handleChangesRemaining) }
        if let answer = try? await AuthAPI.confirmation() { confirmation = answer }
    }
    private func rename() {
        guard name.trimmed != model.user?.displayName ?? "", !renaming else { return }
        renaming = true
        Task { do { model.adopt(try await AuthAPI.rename(name.trimmed)); renameFailed = false } catch { renameFailed = true }; renaming = false }
    }
}

struct ChangeEmailScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var failed = false
    var body: some View {
        let needsPassword = model.user?.hasPassword != false
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("account.changeEmail.lede")).foregroundStyle(Color.inkMuted).padding(.horizontal, 4)
                Card {
                    CardRow(title: model.user?.email ?? "", detail: L(model.user?.emailVerified == false ? "account.changeEmail.currentUnconfirmed" : "account.changeEmail.currentConfirmed"))
                    TextField(L("account.changeEmail.newAddress"), text: $email).keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().padding(.horizontal, 18).frame(height: 54)
                    if needsPassword { SecureField(L("account.changeEmail.password"), text: $password).textContentType(.password).padding(.horizontal, 18).frame(height: 54) }
                }
                if needsPassword { Text(L("account.changeEmail.passwordWhy")).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18) }
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("account.changeEmail.next.title")).font(.subheadline.weight(.semibold))
                    ForEach(Array(["one", "two", "three", "four"].enumerated()), id: \.element) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 10) { Text(verbatim: "\(index + 1)").foregroundStyle(Color.accent).monospacedDigit(); Text(L("account.changeEmail.next.\(step)", ["email": model.user?.email ?? ""])) }.font(.subheadline).foregroundStyle(Color.inkMuted)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 8)
                if failed { Text(L("account.changeEmail.failed")).font(.subheadline).foregroundStyle(Color.remove).padding(.horizontal, 18) }
                BigButton(title: L("account.changeEmail.submit"), busy: busy) {
                    (busy, failed) = (true, false)
                    Task { do { _ = try await AuthAPI.changeEmail(email.trimmed, password: needsPassword ? password : nil); await model.refreshAccount(); dismiss() } catch { failed = true }; busy = false }
                }
                .disabled(email.trimmed.isEmpty || needsPassword && password.isEmpty)
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively).page(.canvas).navigationTitle(L("account.changeEmail.title")).navigationBarTitleDisplayMode(.inline)
    }
}

/// Moves a square over the picture. What leaves is the picture and the square, and the server cuts.
struct FramingScreen: View {
    var picture: PickedPicture
    var handle: String?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var side: CGFloat = 1
    @State private var startZoom: CGFloat?
    @State private var startOffset: CGSize?
    @State private var sending = false
    @State private var progress: (Int64, Int64)?
    @State private var problem: String?
    private let image: UIImage

    init(picture: PickedPicture, handle: String?) { (self.picture, self.handle) = (picture, handle); image = UIImage(data: picture.data) ?? UIImage() }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let base = fitted(side)
                Image(uiImage: image).resizable().frame(width: base.width * zoom, height: base.height * zoom).offset(offset)
                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                    .overlay { Rectangle().fill(.black.opacity(0.55)).reverseMask { Circle().frame(width: side, height: side) }.allowsHitTesting(false) }
                    .overlay { Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1).frame(width: side, height: side).allowsHitTesting(false) }
                    .contentShape(.rect)
                    .gesture(DragGesture().onChanged { value in
                        let start = startOffset ?? offset
                        startOffset = start
                        offset = held(.init(width: start.width + value.translation.width, height: start.height + value.translation.height), zoom, side)
                    }.onEnded { _ in startOffset = nil }
                    .simultaneously(with: MagnifyGesture().onChanged { value in
                        let start = startZoom ?? zoom
                        startZoom = start
                        scale(to: start * value.magnification, side)
                    }.onEnded { _ in startZoom = nil }))
                    .onTapGesture(count: 2) { withAnimation(.snappy) { scale(to: zoom > 1.5 ? 1 : 2.5, side) } }
                    .accessibilityElement().accessibilityLabel(L("account.picture.framing.title"))
                    .accessibilityAdjustableAction { scale(to: zoom * ($0 == .increment ? 1.25 : 0.8), side) }
            }
            .onGeometryChange(for: CGFloat.self) { max(1, min($0.size.width, $0.size.height) - 40) } action: { next in
                offset = CGSize(width: offset.width * next / side, height: offset.height * next / side)
                side = next
            }
            // Outside the measured area: inside it, the footer was pushed off the screen.
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .background(.black).ignoresSafeArea(.container, edges: .horizontal)
            .navigationTitle(L("account.picture.framing.title")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("common.cancel"), systemImage: "xmark") { dismiss() }.disabled(sending) }
                ToolbarItem(placement: .confirmationAction) {
                    if sending { ProgressView() }
                    else { Button(L("account.picture.framing.use"), systemImage: "checkmark", action: send).buttonStyle(.glassProminent).tint(.accent) }
                }
            }
        }
        .preferredColorScheme(.dark).interactiveDismissDisabled(sending)
    }

    private var footer: some View {
        VStack(spacing: 14) {
            if let problem { Text(problem).font(.subheadline).foregroundStyle(Color.remove) }
            else if let progress { Text(L("account.picture.uploading", ["sent": Megabytes.text(Int(progress.0)), "total": Megabytes.text(Int(progress.1))])).font(.subheadline).monospacedDigit().foregroundStyle(.secondary) }
            else { Text(L("account.picture.framing.hint")).font(.subheadline) }
            Text(L("account.picture.framing.publicShort")).font(.footnote).foregroundStyle(.secondary)
            BigButton(title: L("account.picture.framing.reset"), role: .plain) { withAnimation(.snappy) { (zoom, offset) = (1, .zero) } }.disabled(sending || zoom == 1 && offset == .zero)
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 32).padding(.top, 18).padding(.bottom, 8).frame(maxWidth: .infinity).background(.black)
    }

    private func fitted(_ side: CGFloat) -> CGSize {
        let short = max(1, min(image.size.width, image.size.height))
        return CGSize(width: image.size.width / short * side, height: image.size.height / short * side)
    }
    private func held(_ wanted: CGSize, _ zoom: CGFloat, _ side: CGFloat) -> CGSize {
        let base = fitted(side), x = max(0, (base.width * zoom - side) / 2), y = max(0, (base.height * zoom - side) / 2)
        return CGSize(width: min(x, max(-x, wanted.width)), height: min(y, max(-y, wanted.height)))
    }
    private func scale(to wanted: CGFloat, _ side: CGFloat) {
        let next = min(6, max(1, wanted)), ratio = next / zoom
        offset = held(CGSize(width: offset.width * ratio, height: offset.height * ratio), next, side)
        zoom = next
    }
    private func send() {
        let base = fitted(side), pixels = picture.size.width / (base.width * zoom), edge = side * pixels
        let x = ((base.width * zoom - side) / 2 - offset.width) * pixels, y = ((base.height * zoom - side) / 2 - offset.height) * pixels
        let size = min(edge, picture.size.width, picture.size.height).rounded(.down)
        let crop = CGRect(x: max(0, min(x, picture.size.width - size)).rounded(.down), y: max(0, min(y, picture.size.height - size)).rounded(.down), width: size, height: size)
        guard picture.data.count <= 15_728_640 else { problem = L("account.picture.tooLarge", ["name": L("account.picture.title"), "size": Megabytes.text(picture.data.count)]); return }
        (sending, problem) = (true, nil)
        Task {
            do {
                _ = try await AuthAPI.uploadAvatar(picture.data, crop: crop) { sent, total in progress = (sent, total) }
                await model.refreshAccount()
                dismiss()
            } catch let error as HTTPError where error.status == 415 { problem = L("account.picture.wrongType", ["name": L("account.picture.title")]) }
            catch let error as HTTPError where error.status == 413 { problem = L("account.picture.tooLarge", ["name": L("account.picture.title"), "size": Megabytes.text(picture.data.count)]) }
            catch { problem = L("account.picture.unavailable") }
            (sending, progress) = (false, nil)
        }
    }
}

private extension View {
    func reverseMask(@ViewBuilder _ hole: () -> some View) -> some View { mask { Rectangle().overlay { hole().blendMode(.destinationOut) }.compositingGroup() } }
}

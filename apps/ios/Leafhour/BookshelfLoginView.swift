import SwiftUI
import LeafhourCore

struct LeafhourEntryScreen: View {
    @Bindable var model: LibraryModel

    var body: some View {
        Group {
            if model.account != nil {
                LeafhourRootScreen(model: model)
                    .id(model.importAccountContext)
                    .simultaneousGesture(TapGesture().onEnded { model.recordSessionActivity() })
                    .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { _ in model.recordSessionActivity() })
            } else {
                LeafhourWelcomeScreen(model: model)
            }
        }
        .onOpenURL { url in
            guard url.scheme != "leafhour" || url.host != "pair" else { return }
            model.receiveIncomingURL(url)
        }
    }
}

private struct LeafhourWelcomeScreen: View {
    @Bindable var model: LibraryModel
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .largeTitle) private var wordmarkSize = 52.0
    @State private var authentication = NativeProviderAuthentication()
    @State private var otherMethods = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        let _ = locale
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    LeafhourLetterMark()
                        .stroke(Color.leafInk, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                        .frame(width: 37, height: 42)
                        .padding(.bottom, 14)
                        .accessibilityHidden(true)
                    Text("Leafhour")
                        .font(.system(size: wordmarkSize, weight: .regular, design: .serif))
                        .tracking(-2)
                        .accessibilityAddTraits(.isHeader)
                    Text(L("留一点时间，读进一本书。"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 10)
                    Rectangle().fill(Color.leafInk.opacity(0.27))
                        .frame(width: 30, height: 1)
                        .padding(.vertical, 31)
                        .accessibilityHidden(true)
                    NativeAppleAuthenticationButton(enabled: !working && !model.signingOut, prominent: true, action: continueWithApple)
                        .frame(height: 52)
                    if working {
                        ProgressView(L("正在连接 Apple…"))
                            .font(.footnote)
                            .padding(.top, 12)
                            .accessibilityIdentifier("leafhour-entry-progress")
                    }
                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 12)
                            .accessibilityAddTraits(.updatesFrequently)
                            .accessibilityIdentifier("leafhour-entry-error")
                    }
                    Button {
                        otherMethods = true
                    } label: {
                        Text(L("其他登录方式"))
                            .font(.subheadline)
                            .frame(minHeight: 44)
                            .padding(.horizontal, 12)
                            .contentShape(Rectangle())
                    }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.leafInk)
                        .disabled(working || model.signingOut)
                        .accessibilityIdentifier("leafhour-entry-other-sign-in")
                }
                .frame(maxWidth: 340)
                .padding(.horizontal, 32)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.shelfPaper.ignoresSafeArea())
        .background(NativeAuthenticationAnchor(onWindow: authentication.setAnchor).frame(width: 0, height: 0))
        .task(id: model.signingOut) {
            if !model.signingOut { await model.loadAuthenticationOptions() }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { authentication.checkExpiry() } }
        .sheet(isPresented: $otherMethods) {
            BookshelfLoginView(model: model, authentication: authentication, offersApple: false, offersSample: false)
                .presentationBackground(.regularMaterial)
        }
    }

    private func continueWithApple() {
        guard !working, !model.signingOut else { return }
        error = nil; working = true
        Task {
            defer { working = false }
            if model.nativeAuthStatus?.providers.contains(.apple) != true {
                await model.loadAuthenticationOptions()
            }
            do { try await model.authenticate(provider: .apple, browser: authentication) }
            catch is CancellationError {}
            catch { self.error = model.nativeAuthMessage ?? error.localizedDescription }
        }
    }
}

@MainActor struct BookshelfLoginView: View {
    private enum Method: String {
        case password, login, signup, recovery
    }
    private enum Step: Equatable { case email, code, setup(UUID) }
    private enum Field: Hashable { case email, password, code }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .title2) private var titleSize = 26
    @ScaledMetric(relativeTo: .title2) private var brandSize = 28
    @FocusState private var focused: Field?
    let model: LibraryModel
    let authentication: NativeProviderAuthentication
    var offersApple = true
    var offersSample = true

    @State private var method: Method = .password
    @State private var step: Step = .email
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var codeExpiresAt: Date?
    @State private var showPassword = false
    @State private var working = false
    @State private var error: String?
    @State private var nextCodeAt: [String: Date] = [:]
    @State private var nextPasswordAt: [String: Date] = [:]

    private let paper = Color.white
    private let fieldPaper = Color(red: 1, green: 0.992, blue: 0.969)
    private let providerPaper = Color(red: 0.945, green: 0.949, blue: 0.922)
    private let ink = Color(red: 0.149, green: 0.220, blue: 0.184)
    private let green = Color(red: 0.188, green: 0.306, blue: 0.243)
    private let muted = Color(red: 0.37, green: 0.40, blue: 0.36)
    private let line = Color(red: 0.79, green: 0.82, blue: 0.77)
    private let rust = Color(red: 0.65, green: 0.36, blue: 0.27)

    private var status: NativeAuthenticationStatus? { model.nativeAuthStatus }
    private var passwordAvailable: Bool { status?.passwordAvailable != false }
    private var emailAvailable: Bool { status?.emailAvailable != false }
    private var setupAvailable: Bool { status?.emailAvailable == true && status?.passwordAvailable == true }
    private var isBusy: Bool { working || model.nativeAuthenticating }
    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var validAddress: Bool {
        address.utf16.count <= 254 &&
            address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    }

    var body: some View {
        let _ = locale
        GeometryReader { viewport in
            ScrollView {
                card
                    .frame(maxWidth: 392)
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .environment(\.colorScheme, .light)
        .interactiveDismissDisabled(isBusy)
        .onChange(of: status, initial: true) { _, _ in
            if !passwordAvailable, emailAvailable, method == .password, step == .email { select(.login) }
        }
        .onDisappear {
            if case .setup(let id) = step { Task { await model.cloud.cancelPasswordSetup(verificationID: id) } }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                LeafhourLetterMark().stroke(green, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 23, height: 24)
                Text("Leafhour").font(.system(size: brandSize, weight: .semibold)).tracking(-0.7)
            }.foregroundStyle(green).padding(.bottom, 16).accessibilityHidden(true)
            Text(heading)
                .font(.system(size: titleSize, weight: .medium))
                .accessibilityAddTraits(.isHeader)
            Text(intro).font(.subheadline).foregroundStyle(muted).padding(.top, 6).padding(.bottom, 20)
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                fields(at: timeline.date)
            }.disabled(isBusy)
            if let error {
                Text(error).font(.footnote).foregroundStyle(rust).padding(.top, 12)
                    .accessibilityIdentifier("leafhour-account-auth-error")
            }
            if step == .email { alternatives }
            if step == .email, let modelNotice = model.nativeAuthMessage, status == nil {
                Text(modelNotice).font(.footnote).foregroundStyle(muted)
                Button(L("重试")) { Task { await model.loadAuthenticationOptions() } }
                    .buttonStyle(.plain).frame(minHeight: 44).foregroundStyle(green)
            }
            if case .setup(let id) = step {
                textAction(L("重新验证邮箱")) { abandonSetup(id) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if step == .email, method == .password || method == .login, setupAvailable {
                    Text(L("第一次来？")).foregroundStyle(muted)
                    textAction(L("创建书房")) { select(.signup) }
                }
                Spacer(minLength: 8)
                if step == .email, offersSample {
                    Link(destination: model.cloud.baseURL.appendingPathComponent("read").appending(queryItems: [
                        URLQueryItem(name: "book", value: "gutenberg-alice")
                    ])) {
                        Text(L("先试读几页") + " ↗").frame(minHeight: 44)
                    }.foregroundStyle(rust).disabled(isBusy)
                }
            }.font(.footnote).padding(.top, 6)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { legalLinks }
                VStack(alignment: .leading, spacing: 0) { legalLinks }
            }.font(.caption).foregroundStyle(muted)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 24).padding(.top, 29).padding(.bottom, 14)
        .background(paper, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(line.opacity(0.6)) }
        .overlay(alignment: .topLeading) {
            BookmarkRibbon().fill(rust).frame(width: 13, height: 23).padding(.leading, 24)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(muted).padding(3)
                .accessibilityLabel(L("关闭登录")).disabled(isBusy)
        }
        .shadow(color: green.opacity(0.15), radius: 22, y: 8)
    }

    @ViewBuilder private var legalLinks: some View {
        Link(L("隐私政策"), destination: model.cloud.baseURL.appendingPathComponent(InterfaceLanguage.current().webPath + "/privacy"))
            .frame(minHeight: 44)
        Link(L("服务条款"), destination: model.cloud.baseURL.appendingPathComponent(InterfaceLanguage.current().webPath + "/terms"))
            .frame(minHeight: 44)
    }

    private var heading: String {
        switch (step, method) {
        case (.code, _): L("验证你的邮箱")
        case (.setup, _): L("设置登录密码")
        case (_, .signup): L("创建你的书房")
        case (_, .recovery): L("找回密码")
        default: L("回到你的书房")
        }
    }

    private var intro: String {
        switch (step, method) {
        case (.code, _): L("输入邮件中的 \(status?.codeLength ?? 6) 位验证码。")
        case (.setup, _): L("下次，直接用密码进入。")
        case (_, .signup): L("验证邮箱后，设置你的登录密码。")
        case (_, .recovery): L("验证邮箱后，重新设置密码。")
        case (_, .login): L("不用密码，也能接着读。")
        default: L("从上次停下的地方继续。")
        }
    }

    @ViewBuilder private func fields(at now: Date) -> some View {
        switch step {
        case .email:
            field(L("邮箱"), focused: focused == .email) {
                TextField("", text: $email, prompt: Text(verbatim: "you@example.com").foregroundStyle(muted))
                    .textContentType(.username)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused, equals: .email).accessibilityLabel(L("邮箱"))
                    .accessibilityIdentifier("leafhour-login-email")
            }
            if method == .password {
                passwordField(setup: false).padding(.top, 12)
                let wait = seconds(until: nextPasswordAt[address], now: now)
                primary(wait > 0 ? L("请在 \(wait) 秒后重试") : L("进入书房"),
                        disabled: wait > 0 || !passwordAvailable || !validAddress || !validPassword(minimum: 1)) {
                    authenticateEmail()
                }
            } else {
                let wait = seconds(until: nextCodeAt[address], now: now)
                primary(wait > 0 ? L("请在 \(wait) 秒后重试") : L("发送验证码"),
                        disabled: wait > 0 || !emailAvailable || !validAddress) { sendCode() }
            }
        case .code:
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: address).font(.subheadline).textSelection(.enabled)
                Spacer()
                textAction(L("更换邮箱")) { select(method); focused = .email }
            }
            field(L("邮箱验证码"), focused: focused == .code) {
                TextField("", text: $code)
                    .font(.system(.title3, design: .monospaced)).multilineTextAlignment(.center)
                    .keyboardType(.numberPad).textContentType(.oneTimeCode).focused($focused, equals: .code)
                    .accessibilityLabel(L("邮箱验证码")).accessibilityIdentifier("leafhour-login-code")
                    .onChange(of: code) { _, value in
                        let digits = status?.codeLength ?? 6
                        code = String(value.filter { $0.isASCII && $0.isNumber }.prefix(digits))
                    }
            }
            let digits = status?.codeLength ?? 6
            let expired = codeExpiresAt.map { $0 <= now } ?? false
            primary(method == .login ? L("进入书房") : L("验证邮箱"),
                    disabled: expired || code.utf8.count != digits || !code.utf8.allSatisfy { (48...57).contains($0) }) {
                authenticateEmail()
            }
            let wait = seconds(until: nextCodeAt[address], now: now)
            HStack {
                if expired { Text(L("验证码已过期")).font(.caption).foregroundStyle(rust) }
                Spacer()
                textAction(wait > 0 ? L("请在 \(wait) 秒后重试") : L("重新发送验证码")) { sendCode() }
                    .disabled(wait > 0)
            }
        case .setup(let id):
            passwordField(setup: true)
            Text(L("至少 8 个字符。")).font(.footnote).foregroundStyle(muted).padding(.top, 8)
            primary(L("保存并进入书房"), disabled: !validPassword(minimum: 8)) {
                run {
                    try await model.finishPasswordSetup(password, verificationID: id)
                    dismiss()
                }
            }
        }
    }

    private func field<Content: View>(_ label: String, focused: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.footnote.weight(.medium)).accessibilityHidden(true)
            content().padding(.horizontal, 12).frame(minHeight: 46)
                .background(fieldPaper, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? green : line, lineWidth: focused ? 1.5 : 1)
                        .allowsHitTesting(false)
                }
        }
    }

    private func passwordField(setup: Bool) -> some View {
        let label = setup ? L("新密码") : L("密码")
        return field(label, focused: focused == .password) {
            HStack(spacing: 8) {
                Group {
                    if showPassword { TextField("", text: $password) }
                    else { SecureField("", text: $password) }
                }
                .textContentType(setup ? .newPassword : .password)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focused, equals: .password).accessibilityLabel(label)
                .accessibilityIdentifier("leafhour-login-password")
                textAction(showPassword ? L("隐藏") : L("显示")) { showPassword.toggle() }
                    .accessibilityLabel(showPassword ? L("隐藏密码") : L("显示密码"))
            }
        }
    }

    private func primary(_ title: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                if working { ProgressView().tint(paper) }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .padding(.horizontal, 10)
            .foregroundStyle(fieldPaper)
            .background(green.opacity(disabled && !working ? 0.67 : 1), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain).padding(.top, 15).disabled(disabled || isBusy)
        .accessibilityIdentifier("leafhour-login-submit")
    }

    private func textAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.footnote).multilineTextAlignment(.leading)
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(green).disabled(isBusy)
    }

    @ViewBuilder private var alternatives: some View {
        if method == .password {
            HStack {
                if emailAvailable { textAction(L("验证码登录")) { select(.login) } }
                Spacer()
                if setupAvailable { textAction(L("忘记密码？")) { select(.recovery) } }
            }
        } else if passwordAvailable || method != .login {
            textAction(passwordAvailable ? L("返回密码登录") : L("返回登录")) {
                select(passwordAvailable ? .password : .login)
            }
        }
        if method == .password || method == .login, status?.available == true {
            let providers = (status?.providers ?? []).filter { offersApple || $0 != .apple }
            if !providers.isEmpty {
                HStack(spacing: 12) {
                    Rectangle().fill(line).frame(height: 1)
                    Text(L("或")).font(.caption).foregroundStyle(muted)
                    Rectangle().fill(line).frame(height: 1)
                }.padding(.bottom, 10).accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { providerButtons(providers) }
                    VStack(spacing: 10) { providerButtons(providers) }
                }
            }
        }
    }

    @ViewBuilder private func providerButtons(_ providers: Set<NativeOAuthProvider>) -> some View {
        if providers.contains(.google) {
            Button { authenticateProvider(.google) } label: {
                HStack(spacing: 7) {
                    Image("GoogleSignIn").resizable().scaledToFit().frame(width: 18, height: 18)
                    Text("Google").font(.subheadline.weight(.medium))
                }.padding(.horizontal, 14).frame(minHeight: 44).frame(maxWidth: .infinity)
                    .background(providerPaper, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(isBusy)
                .accessibilityLabel(L("使用 Google 登录")).accessibilityIdentifier("leafhour-login-google")
        }
        if providers.contains(.apple) {
            NativeAppleAuthenticationButton(enabled: !isBusy) { authenticateProvider(.apple) }
                .frame(minWidth: 132, idealWidth: 156, maxWidth: .infinity, minHeight: 44, maxHeight: 44)
        }
    }

    private func select(_ next: Method) {
        method = next; step = .email; error = nil
        code = ""; codeExpiresAt = nil; password = ""; showPassword = false; focused = nil
    }

    private func validPassword(minimum: Int) -> Bool {
        (minimum...1024).contains(password.utf16.count) && !password.contains("\0")
    }

    private func seconds(until date: Date?, now: Date) -> Int {
        max(0, Int(ceil(date?.timeIntervalSince(now) ?? 0)))
    }

    private func sendCode() {
        let recipient = address
        let purpose = method.rawValue
        run {
            step = .code
            code = ""; codeExpiresAt = nil
            nextCodeAt[recipient] = Date().addingTimeInterval(60)
            do {
                let cooldown = try await model.cloud.requestCode(email: recipient, purpose: purpose)
                nextCodeAt[recipient] = Date().addingTimeInterval(TimeInterval(cooldown))
                codeExpiresAt = Date().addingTimeInterval(status?.codeLifetime ?? 600)
                focused = .code
            } catch {
                if let seconds = (error as? CloudRequestError)?.retryAfter {
                    nextCodeAt[recipient] = Date().addingTimeInterval(TimeInterval(seconds))
                }
                throw error
            }
        }
    }

    private func authenticateEmail() {
        let recipient = address
        run {
            if method == .signup || method == .recovery {
                let id = try await model.cloud.verifyEmailForPassword(email: recipient, code: code, recovery: method == .recovery)
                code = ""; step = .setup(id); focused = .password
            } else {
                do {
                    try await model.signIn(email: recipient, password: password, code: method == .login ? code : nil)
                    dismiss()
                } catch {
                    if method == .password, let seconds = (error as? CloudRequestError)?.retryAfter {
                        nextPasswordAt[recipient] = Date().addingTimeInterval(TimeInterval(seconds))
                    }
                    throw error
                }
            }
        }
    }

    private func abandonSetup(_ id: UUID) {
        run {
            await model.cloud.cancelPasswordSetup(verificationID: id)
            select(method)
        }
    }

    private func authenticateProvider(_ provider: NativeOAuthProvider) {
        run {
            try await model.authenticate(provider: provider, browser: authentication)
            dismiss()
        }
    }

    private func message(for error: Error) -> String {
        switch (error as? CloudRequestError)?.messageID {
        case "auth.error.badCredentials": L("邮箱或密码不正确，请重试或使用验证码登录")
        case "auth.error.codeInvalid": L("验证码不正确或已过期，请重新获取")
        case "auth.error.samePassword": L("新密码与原密码相同，请换一个")
        case "auth.error.passwordNotSaved": L("密码暂未保存，请重试或重新验证邮箱")
        case "auth.error.verifyAgain", "auth.error.verificationExpired", "auth.error.verificationMismatch":
            L("请重新验证邮箱后设置密码")
        default: error.localizedDescription
        }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        guard !isBusy else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do { try await operation() }
            catch is CancellationError {}
            catch { self.error = message(for: error) }
        }
    }
}

struct LeafhourLetterMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 8, y: 32))
        path.addLine(to: CGPoint(x: 8, y: 20))
        path.addQuadCurve(to: CGPoint(x: 21, y: 7), control: CGPoint(x: 8, y: 7))
        path.addLine(to: CGPoint(x: 32, y: 7))
        path.addLine(to: CGPoint(x: 32, y: 18))
        path.addQuadCurve(to: CGPoint(x: 18, y: 32), control: CGPoint(x: 32, y: 32))
        path.closeSubpath()
        path.move(to: CGPoint(x: 16, y: 23))
        path.addLine(to: CGPoint(x: 23, y: 23))
        path.addLine(to: CGPoint(x: 23, y: 14))
        return path.applying(CGAffineTransform(scaleX: rect.width / 40, y: rect.height / 40))
    }
}

private struct BookmarkRibbon: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: rect.maxX, y: 0))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.height * 0.78))
            path.addLine(to: CGPoint(x: 0, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

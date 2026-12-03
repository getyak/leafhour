import AppKit
import AuthenticationServices
import CoreImage.CIFilterBuiltins
import LeafhourCore
import SwiftUI

@MainActor
struct DesktopSignIn: View {
    let library: DesktopLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var appearance
    @FocusState private var focus: Field?
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var showPassword = false
    @State private var step: Step = .password
    @State private var previousStep: Step = .password
    @State private var working = false
    @State private var error: String?
    @State private var status: NativeAuthenticationStatus?
    @State private var browser = DesktopProviderBrowser()
    @State private var operation: Task<Void, Never>?
    @State private var pairingID: UUID?
    @State private var retiringPairing: Task<Void, Never>?
    @State private var pairing: DesktopPairingFlow?
    @State private var qrImage: NSImage?
    @State private var resendAfter: Date = .distantPast

    private enum Step { case password, email, code, pairing }
    private enum Field { case email, password, code }

    private var palette: ReadingPalette { appearance == .dark ? .dark : .light }
    private var fieldBorder: Color { palette.ink.opacity(appearance == .dark ? 0.28 : 0.18) }
    private var emailAddress: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSendCode: Bool { status?.emailAvailable != false && !emailAddress.isEmpty && !working }
    private var codeLength: Int { status?.codeLength ?? 6 }
    private var errorColor: Color {
        appearance == .dark ? Color(red: 0.94, green: 0.72, blue: 0.66) : Color(red: 0.60, green: 0.28, blue: 0.19)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                HStack(spacing: 6) {
                    if let mark = Self.brandMark {
                        Image(nsImage: mark).renderingMode(.template)
                            .resizable().scaledToFit().frame(width: 24, height: 24)
                    }
                    Text("Leafhour").font(bookFont(17)).tracking(1.4)
                }
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.muted)
                .accessibilityLabel("Close sign-in")
                .keyboardShortcut(.cancelAction)
                .disabled(working)
            }

            switch step {
            case .password, .email, .code: emailSignIn
            case .pairing: pairingSignIn
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 30)
        .padding(.vertical, 24)
        .frame(width: 398)
        .foregroundStyle(palette.ink)
        .background(palette.paper)
        .interactiveDismissDisabled(working)
        .defaultFocus($focus, .email)
        .task {
            let capabilities = try? await library.cloud.nativeAuthenticationStatus()
            guard !Task.isCancelled else { return }
            status = capabilities
            if capabilities?.passwordAvailable == false, capabilities?.emailAvailable == true, step == .password {
                changeStep(.email)
            }
        }
        .task(id: pairingID) {
            if let id = pairingID { await runPairing(id) }
        }
        .onDisappear {
            operation?.cancel()
            browser.cancel()
            stopPairing()
        }
    }

    private var emailSignIn: some View {
        VStack(alignment: .leading, spacing: 13) {
            if step == .code {
                heading("Verify your email", subtitle: "Enter the verification code from your email.")
                HStack {
                    Text(emailAddress).lineLimit(1).truncationMode(.middle).foregroundStyle(palette.muted)
                    Spacer()
                    Button("Change email") {
                        code = ""
                        changeStep(.email)
                    }
                    .buttonStyle(.link)
                    .disabled(working)
                }
                credentialField("Verification code", field: .code) {
                    TextField("Verification code", text: $code, prompt: Text("Code from your email"))
                        .textContentType(.oneTimeCode)
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .code)
                        .onChange(of: code) { _, input in
                            code = String(input.filter { $0.isASCII && $0.isNumber }.prefix(codeLength))
                        }
                        .onSubmit(submit)
                }
            } else {
                heading("Welcome back to your reading room",
                        subtitle: step == .password ? "Continue from where you left off." : "No password needed. Keep reading.")
                credentialField("Email", field: .email) {
                    TextField("Email", text: $email, prompt: Text("you@example.com"))
                        .textContentType(.username)
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .email)
                        .onSubmit {
                            if step == .password { focus = .password }
                            else if canSendCode { sendCode() }
                        }
                }
                if step == .password {
                    credentialField("Password", field: .password) {
                        Group {
                            if showPassword { TextField("Password", text: $password) }
                            else { SecureField("Password", text: $password).textContentType(.password) }
                        }
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .password)
                        .onSubmit(submit)
                        Button(showPassword ? "Hide" : "Show") {
                            showPassword.toggle()
                            focus = .password
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.muted)
                        .accessibilityLabel(showPassword ? "Hide sign-in password" : "Show sign-in password")
                    }
                }
            }

            Button(action: step == .email ? sendCode : submit) {
                Text(working ? "Connecting…" : step == .email ? "Send verification code" : "Enter reading room")
            }
            .buttonStyle(DesktopSignInButtonStyle(palette: palette, prominent: true))
            .keyboardShortcut(.defaultAction)
            .disabled(step == .email ? !canSendCode : !canSubmit)

            if let error { errorMessage(error) }

            HStack {
                if step == .password, status?.emailAvailable != false {
                    Button("Use an Email Code") { changeStep(.email) }
                } else if step != .password, status?.passwordAvailable != false {
                    Button("Back to password sign-in") { changeStep(.password) }
                }
                Spacer()
                if step == .code {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        let remaining = max(0, Int(ceil(resendAfter.timeIntervalSince(timeline.date))))
                        Button { sendCode() } label: {
                            if remaining > 0 { Text("Resend in \(remaining)s") }
                            else { Text("Resend Code") }
                        }
                        .disabled(!canSendCode || remaining > 0)
                    }
                }
            }
            .buttonStyle(.link)
            .font(.system(size: 12))
            .disabled(working)

            if step != .code {
                HStack(spacing: 12) {
                    Rectangle().fill(palette.line).frame(height: 1)
                    Text("or").font(.system(size: 12)).foregroundStyle(palette.muted)
                    Rectangle().fill(palette.line).frame(height: 1)
                }
                .accessibilityHidden(true)

                if status?.pairingAvailable == true {
                    Button {
                        previousStep = step
                        changeStep(.pairing)
                        startPairing()
                    } label: {
                        Label("Scan with iPhone", systemImage: "qrcode.viewfinder")
                    }
                    .buttonStyle(DesktopSignInButtonStyle(palette: palette))
                    .accessibilityIdentifier("leafhour-login-pairing")
                    .disabled(working)
                }
                HStack(spacing: 10) {
                    providerButton(.google, image: Self.googleMark)
                    providerButton(.apple, image: Self.appleMark)
                }
            }
        }
    }

    private var pairingSignIn: some View {
        VStack(alignment: .leading, spacing: 13) {
            heading("Sign in with your iPhone", subtitle: "In the Leafhour app on your signed-in iPhone, go to Account → Scan to sign in. Scan this QR code and confirm that the codes match.")

            TimelineView(.periodic(from: .now, by: 1)) { context in
                let expired = pairing.map { $0.expiresAt <= context.date } ?? false
                VStack(spacing: 10) {
                    if working {
                        ProgressView().controlSize(.small)
                        Text("Signing in…").foregroundStyle(palette.muted)
                    } else if let pairing, let qrImage, !expired, error == nil {
                        Image(nsImage: qrImage).resizable().interpolation(.none)
                            .frame(width: 174, height: 174)
                            .padding(17)
                            .background(.white, in: RoundedRectangle(cornerRadius: 8))
                            .accessibilityLabel("Sign-in QR code")
                        HStack(spacing: 10) {
                            Text("Confirmation code").foregroundStyle(palette.muted)
                            Text(pairing.confirmationCode).font(.system(size: 20, weight: .semibold, design: .monospaced))
                                .tracking(2).textSelection(.enabled)
                        }
                        Text("Waiting for confirmation on your iPhone…")
                            .foregroundStyle(palette.muted)
                    } else if let error {
                        errorMessage(error)
                    } else if expired {
                        Text("This QR code has expired.").foregroundStyle(errorColor)
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Creating a QR code…").foregroundStyle(palette.muted)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 100)
                HStack {
                    Button("Other sign-in methods") {
                        stopPairing()
                        changeStep(previousStep)
                    }
                    Spacer()
                    if error != nil || expired { Button("Get a new QR code", action: startPairing) }
                }
                .buttonStyle(.link)
                .font(.system(size: 12))
                .disabled(working)
            }
        }
    }

    private func heading(_ title: LocalizedStringKey, subtitle: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 26, weight: .medium)).tracking(-0.6)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle).foregroundStyle(palette.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func credentialField<Control: View>(_ title: LocalizedStringKey, field: Field,
                                                 @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12, weight: .medium)).accessibilityHidden(true)
            HStack { control() }
                .font(.system(size: 14))
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(palette.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(focus == field ? palette.accent : fieldBorder)
                        .allowsHitTesting(false)
                }
        }
        .disabled(working)
    }

    private func providerButton(_ provider: NativeOAuthProvider, image: NSImage?) -> some View {
        let enabled = status?.available == true && status?.providers.contains(provider) == true
        let title: LocalizedStringKey = provider == .apple ? "Sign in with Apple" : "Sign in with Google"
        return Button { openProvider(provider) } label: {
            HStack(spacing: 8) {
                if let image {
                    Image(nsImage: image)
                        .renderingMode(provider == .apple ? .template : .original)
                        .resizable().scaledToFit().frame(width: 17, height: 17)
                        .accessibilityHidden(true)
                }
                Text(provider.name)
            }
        }
        .buttonStyle(DesktopSignInButtonStyle(palette: palette))
        .accessibilityLabel(title)
        .accessibilityIdentifier("leafhour-login-" + provider.rawValue)
        .help(enabled ? title : "Unavailable")
        .disabled(!enabled || working)
    }

    private func errorMessage(_ message: String) -> some View {
        Text(message).font(.system(size: 12)).foregroundStyle(errorColor)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private var canSubmit: Bool {
        guard !working, !emailAddress.isEmpty else { return false }
        return step == .code
            ? code.count == codeLength && status?.emailAvailable != false
            : step == .password && !password.isEmpty && status?.passwordAvailable != false
    }

    private func changeStep(_ next: Step) {
        step = next
        error = nil
        showPassword = false
        focus = next == .code ? .code : next == .pairing ? nil : .email
    }

    private func startOperation(_ run: @escaping @MainActor () async throws -> Void) {
        working = true
        error = nil
        operation = Task {
            defer { working = false }
            do { try await run() }
            catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        let address = emailAddress, password = password, emailCode = step == .code ? code : nil
        startOperation {
            try await library.signIn(email: address, password: password, code: emailCode)
            finish()
        }
    }

    private func sendCode() {
        guard canSendCode, step != .code || resendAfter <= Date() else { return }
        let address = emailAddress
        startOperation {
            do {
                let delay = try await library.cloud.requestCode(email: address)
                resendAfter = Date().addingTimeInterval(Double(delay))
                code = ""
                changeStep(.code)
            } catch let failure as CloudRequestError {
                if let delay = failure.retryAfter { resendAfter = Date().addingTimeInterval(Double(delay)) }
                throw failure
            }
        }
    }

    private func openProvider(_ provider: NativeOAuthProvider) {
        guard !working, let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        startOperation {
            await retiringPairing?.value
            let flow = try await library.cloud.beginNativeOAuth(provider: provider, mode: .signIn)
            do {
                let callback = try await browser.authenticate(flow, window: window)
                try await library.completeProviderSignIn(flowID: flow.id, callback: callback)
                finish()
            } catch {
                // The cancel request must be independent of a task cancelled by the closing sheet.
                Task { await library.cloud.cancelNativeOAuth(flowID: flow.id) }
                throw error
            }
        }
    }

    private func startPairing() {
        stopPairing()
        error = nil
        pairingID = UUID()
    }

    private func stopPairing() {
        guard let id = pairingID else { return }
        pairingID = nil
        pairing = nil
        qrImage = nil
        retiringPairing = Task { await library.cloud.cancelDesktopPairing(flowID: id) }
    }

    private func runPairing(_ id: UUID) async {
        do {
            await retiringPairing?.value
            guard pairingID == id, !Task.isCancelled else { return }
            let flow = try await library.cloud.beginDesktopPairing(flowID: id)
            guard pairingID == id, !Task.isCancelled else { return }
            guard let image = Self.makeQR(flow.scanURL) else {
                throw LibraryError.invalid(String(localized: "QR sign-in is unavailable right now."))
            }
            pairing = flow
            qrImage = image
            var interval = flow.pollInterval
            while pairingID == id, !Task.isCancelled {
                let remaining = flow.expiresAt.timeIntervalSinceNow
                guard remaining > 0 else { throw CloudRequestError(status: 410, message: "") }
                try await Task.sleep(for: .seconds(min(interval, remaining)))
                do {
                    let result = try await library.cloud.pollDesktopPairing(flowID: id)
                    guard pairingID == id, !Task.isCancelled else { return }
                    if result == .ready {
                        working = true
                        defer { working = false }
                        try await library.completePairingSignIn(flowID: id)
                        finish()
                        return
                    }
                    interval = flow.pollInterval
                } catch let failure as CloudRequestError where failure.status == 429 || failure.status == 503 {
                    interval = max(flow.pollInterval, Double(failure.retryAfter ?? 4))
                } catch let failure as URLError where failure.code != .cancelled {
                    interval = max(flow.pollInterval, 4)
                }
            }
        } catch {
            guard pairingID == id, !Task.isCancelled else { return }
            let message = (error as? CloudRequestError)?.status == 410
                ? String(localized: "This QR code has expired.") : error.localizedDescription
            stopPairing()
            self.error = message
        }
    }

    private func finish() {
        password = ""
        code = ""
        dismiss()
    }

    private func close() {
        stopPairing()
        dismiss()
    }

    private static let brandMark = asset("leafhour-mark", ext: "svg")
    private static let googleMark = asset("google", ext: "png")
    private static let appleMark = asset("apple", ext: "svg")

    private static func asset(_ name: String, ext: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: ext).flatMap { NSImage(contentsOf: $0) }
    }

    private static func makeQR(_ url: URL) -> NSImage? {
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(url.absoluteString.utf8)
        generator.correctionLevel = "M"
        guard let output = generator.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let image = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: image, size: scaled.extent.size)
    }
}

private struct DesktopSignInButtonStyle: ButtonStyle {
    let palette: ReadingPalette
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .frame(maxWidth: .infinity, minHeight: 42)
            .foregroundStyle(prominent ? palette.paper : palette.ink)
            .background(prominent ? palette.accent : palette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.48)
    }
}

@MainActor
private final class DesktopProviderBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var window: NSWindow?
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<URL, Error>?
    private var expiryTask: Task<Void, Never>?
    private var flowID: UUID?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window ?? ASPresentationAnchor()
    }

    func authenticate(_ flow: NativeOAuthFlow, window: NSWindow) async throws -> URL {
        try Task.checkCancellation()
        guard session == nil, flow.expiresAt > Date() else {
            throw LibraryError.invalid(String(localized: "This sign-in has expired. Start again."))
        }
        self.window = window
        flowID = flow.id
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let completion: (URL?, Error?) -> Void = { [weak self] url, error in
                    Task { @MainActor [weak self] in
                        guard let self, self.flowID == flow.id else { return }
                        if let failure = error as? ASWebAuthenticationSessionError, failure.code == .canceledLogin {
                            self.finish(.failure(CancellationError()))
                        } else if let url, error == nil, flow.expiresAt > Date() {
                            self.finish(.success(url))
                        } else {
                            self.finish(.failure(Self.unavailable()))
                        }
                    }
                }
                let session: ASWebAuthenticationSession
                if #available(macOS 14.4, *) {
                    session = ASWebAuthenticationSession(url: flow.url, callback: .customScheme(NativeOAuthPolicy.callbackScheme), completionHandler: completion)
                } else {
                    session = ASWebAuthenticationSession(url: flow.url, callbackURLScheme: NativeOAuthPolicy.callbackScheme, completionHandler: completion)
                }
                session.presentationContextProvider = self
                session.prefersEphemeralWebBrowserSession = true
                self.session = session
                guard session.start() else { finish(.failure(Self.unavailable())); return }
                expiryTask = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(max(0, flow.expiresAt.timeIntervalSinceNow))) }
                    catch { return }
                    self?.finish(.failure(LibraryError.invalid(String(localized: "This sign-in has expired. Start again."))))
                }
            }
        } onCancel: { Task { @MainActor [weak self] in self?.cancel() } }
    }

    func cancel() { finish(.failure(CancellationError())) }

    private func finish(_ result: Result<URL, Error>) {
        let pending = continuation, browser = session
        continuation = nil
        session = nil
        flowID = nil
        window = nil
        expiryTask?.cancel()
        expiryTask = nil
        browser?.cancel()
        pending?.resume(with: result)
    }

    private static func unavailable() -> LibraryError {
        .invalid(String(localized: "The system sign-in window is unavailable. Try again."))
    }
}

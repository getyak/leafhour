import AuthenticationServices
import SwiftUI
import LeafhourCore

@MainActor protocol NativeAuthenticationSession: AnyObject {
    func start() -> Bool
    func cancel()
}
extension ASWebAuthenticationSession: NativeAuthenticationSession { }

/// Only the system authentication browser sees provider pages. No provider token enters a deep link.
@MainActor final class NativeProviderAuthentication: NSObject, ASWebAuthenticationPresentationContextProviding {
    typealias Factory = (URL, @escaping (URL?, Error?) -> Void) -> any NativeAuthenticationSession
    private let factory: Factory?
    private weak var anchor: UIWindow?
    private var session: (any NativeAuthenticationSession)?
    private var continuation: CheckedContinuation<URL, Error>?
    private var operation: UUID?
    private var expiry: Date?
    private var expiryTask: Task<Void, Never>?
    var isActive: Bool { operation != nil }
    init(factory: Factory? = nil) { self.factory = factory }
    func setAnchor(_ window: UIWindow?) { anchor = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor ?? ASPresentationAnchor() }
    func authenticate(_ flow: NativeOAuthFlow) async throws -> URL {
        guard operation == nil, anchor != nil, flow.expiresAt > Date() else { throw LibraryError.invalid(L("请回到账号页后重新打开登录窗口。")) }
        let marker = UUID(); operation = marker; expiry = flow.expiresAt
        expiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, flow.expiresAt.timeIntervalSinceNow))) }
            catch { return }
            guard let self, self.operation == marker else { return }
            self.checkExpiry()
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let completion: (URL?, Error?) -> Void = { [weak self] url, error in
                    Task { @MainActor [weak self] in self?.finish(marker, url: url, error: error) }
                }
                let browser: any NativeAuthenticationSession
                if let factory { browser = factory(flow.url, completion) }
                else {
                    let value: ASWebAuthenticationSession
                    if #available(iOS 17.4, *) { value = ASWebAuthenticationSession(url: flow.url, callback: .customScheme(NativeOAuthPolicy.callbackScheme), completionHandler: completion) }
                    else { value = ASWebAuthenticationSession(url: flow.url, callbackURLScheme: NativeOAuthPolicy.callbackScheme, completionHandler: completion) }
                    value.presentationContextProvider = self; value.prefersEphemeralWebBrowserSession = true
                    browser = value
                }
                session = browser
                if !browser.start() { finish(marker, url: nil, error: LibraryError.invalid(L("暂时无法打开系统登录窗口，请稍后重试。"))) }
            }
        } onCancel: { Task { @MainActor [weak self] in self?.cancel() } }
    }
    func cancel() { terminate(CancellationError()) }
    private func terminate(_ error: Error) {
        let pending = continuation, browser = session
        operation = nil; continuation = nil; session = nil; expiry = nil; expiryTask?.cancel(); expiryTask = nil
        browser?.cancel(); pending?.resume(throwing: error)
    }
    func checkExpiry(now: Date = Date()) { if let expiry, expiry <= now { terminate(LibraryError.invalid(L("这次登录已过期，请重新开始。"))) } }
    private func finish(_ marker: UUID, url: URL?, error: Error?) {
        guard operation == marker, let pending = continuation else { return }
        let expired = (expiry ?? .distantPast) <= Date()
        operation = nil; continuation = nil; session = nil; expiry = nil; expiryTask?.cancel(); expiryTask = nil
        if expired { pending.resume(throwing: LibraryError.invalid(L("这次登录已过期，请重新开始。"))) }
        else if let error {
            if (error as NSError).domain == ASWebAuthenticationSessionErrorDomain && (error as NSError).code == ASWebAuthenticationSessionError.canceledLogin.rawValue { pending.resume(throwing: CancellationError()) }
            else { pending.resume(throwing: LibraryError.invalid(L("系统登录暂时无法完成，请稍后重试。"))) }
        } else if let url { pending.resume(returning: url) }
        else { pending.resume(throwing: LibraryError.invalid(L("登录回程无法安全核对，请重新开始。"))) }
    }
}

struct NativeAuthenticationAnchor: UIViewRepresentable {
    let onWindow: (UIWindow?) -> Void
    func makeUIView(context: Context) -> AnchorView { let view = AnchorView(); view.onWindow = onWindow; return view }
    func updateUIView(_ view: AnchorView, context: Context) { view.onWindow = onWindow; onWindow(view.window) }
    final class AnchorView: UIView {
        var onWindow: ((UIWindow?) -> Void)?
        override func didMoveToWindow() { super.didMoveToWindow(); onWindow?(window) }
    }
}

struct NativeAppleAuthenticationButton: View {
    let enabled: Bool
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Color.clear
                .overlay {
                    AppleButtonArtwork(prominent: prominent)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(L("通过 Apple 继续"))
        .accessibilityIdentifier("leafhour-login-apple")
    }
}

private struct AppleButtonArtwork: UIViewRepresentable {
    let prominent: Bool
    @Environment(\.colorScheme) private var colorScheme

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let style: ASAuthorizationAppleIDButton.Style = colorScheme == .dark ? .white : prominent ? .black : .whiteOutline
        let view = ASAuthorizationAppleIDButton(type: .continue, style: style)
        view.cornerRadius = 10
        return view
    }

    func updateUIView(_ view: ASAuthorizationAppleIDButton, context: Context) {}
}

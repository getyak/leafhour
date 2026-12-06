import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum CloudUploadPhase: Sendable { case preparing, sending, processing }

public enum CloudOriginalUploadPolicy {
    public static func maximumBytes(filename: String) -> Int64 {
        let mebibytes: Int64
        switch URL(fileURLWithPath: filename).pathExtension.lowercased() {
        case "txt", "md", "markdown": mebibytes = 64
        case "pdf": mebibytes = 256
        default: mebibytes = 20
        }
        return mebibytes * 1024 * 1024
    }
}

public struct CloudAccount: Codable, Equatable, Sendable {
    public var id: String
    public var email: String?
    public var displayName: String?
    public init(id: String, email: String?, displayName: String? = nil) { self.id = id; self.email = email; self.displayName = displayName }
}

public struct CloudBookIdentity: Codable, Equatable, Sendable {
    public var ownerID: String
    public var bookID: String
    public var contentVersion: String
    public var sourceFormat: String
    public init(ownerID: String, bookID: String, contentVersion: String, sourceFormat: String) {
        self.ownerID = ownerID; self.bookID = bookID; self.contentVersion = contentVersion; self.sourceFormat = sourceFormat
    }
}

public struct CloudCredential: Codable, Sendable {
    public var account: CloudAccount
    public var token: String
    public init(account: CloudAccount, token: String) { self.account = account; self.token = token }
}

public struct CloudRequestError: Error, LocalizedError, Sendable {
    public var status: Int
    public var message: String
    public var billingOperationStatus: String?
    public let retryAfter: Int?
    public let messageID: String?
    public var errorDescription: String? { message }
    public init(status: Int, message: String, billingOperationStatus: String? = nil, retryAfter: Int? = nil, messageID: String? = nil) {
        self.status = status
        self.message = status == 428 ? InterfaceCopy.text("请前往账号 → 隐私与 AI 服务，阅读说明并选择是否开启对应服务。") : message
        self.billingOperationStatus = billingOperationStatus
        self.retryAfter = retryAfter
        self.messageID = messageID
    }
}

/// Cookies are private to this client and never enter the shared browser cookie store.
/// Every request captures its owner and generation before suspension.
public actor CloudLibraryClient {
    public nonisolated let baseURL: URL
    /// Separate public transport retains custom URL loading protocols but never ambient account secrets.
    let publicPreviewConfiguration: URLSessionConfiguration
    private let session: URLSession
    private var credential: CloudCredential?
    private var generation = UUID()
    private struct SessionActivityAttempt {
        let id: UUID
        let generation: UUID
        let ownerID: String
        let token: String
        let date: Date
        var inFlight: Bool
    }
    private var sessionActivityAttempt: SessionActivityAttempt?
    private struct NativePending {
        let flow: NativeOAuthFlow
        let generation: UUID
        let parentToken: String?
        var exchanging = false
    }
    private struct PasswordSetup {
        let id = UUID()
        let credential: CloudCredential
        let proof: String
    }
    private var passwordSetup: PasswordSetup?
    private var nativeStartingID: UUID?
    private var nativePending: NativePending?
    private struct DesktopPairingPending {
        let id: UUID
        let generation: UUID
        var challenge: [String: CloudJSON]?
        var expiresAt: Date?
        var polling = false
        var receipt: CloudCredential?
    }
    private var desktopPairing: DesktopPairingPending?
    var bookAudioDownloads: BookAudioDownloadStore
    var naturalNarrationJournal: NaturalNarrationRequestJournal
    var naturalNarrationOwnersInFlight: [String: UUID] = [:]
    var naturalNarrationRetiredRequests = Set<UUID>()
    public init(baseURL: URL = URL(string: "https://leafhour.com")!, credential: CloudCredential? = nil, configuration: URLSessionConfiguration = .ephemeral,
                naturalNarrationJournalDirectory: URL? = nil) {
        self.baseURL = baseURL; self.credential = credential
        naturalNarrationJournal = NaturalNarrationRequestJournal(directory: naturalNarrationJournalDirectory, origin: baseURL)
        bookAudioDownloads = BookAudioDownloadStore(directory: naturalNarrationJournalDirectory?.appendingPathComponent("downloads", isDirectory: true), origin: baseURL)
        let preview = configuration.copy() as! URLSessionConfiguration
        preview.httpShouldSetCookies = false; preview.httpCookieStorage = nil; preview.urlCredentialStorage = nil
        preview.httpAdditionalHeaders = nil; preview.urlCache = nil
        publicPreviewConfiguration = preview
        configuration.httpShouldSetCookies = false; configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 45
        self.session = URLSession(configuration: configuration, delegate: NoCloudRedirect(), delegateQueue: nil)
    }
    public func savedCredential() -> CloudCredential? { credential }
    public func activeAccount() -> CloudAccount? { credential?.account }
    public func saveDisplayName(_ name: String, ownerID: String) async throws -> CloudAccount {
        guard credential?.account.id == ownerID else { throw Self.changed() }
        let marker = generation
        let bytes = try await data(path: "/api/account/profile", method: "POST", body: CloudJSON.encode(["displayName": .string(name)]), ownerID: ownerID)
        guard marker == generation, var saved = credential, saved.account.id == ownerID else { throw Self.changed() }
        saved.account.displayName = try CloudJSON.decode(bytes)["displayName"].string
        credential = saved
        return saved.account
    }
    /// Only explicit foreground activity extends a session. Failed attempts also
    /// observe the cooldown so an expired session cannot retry on every gesture.
    @discardableResult
    public func recordSessionActivity(ownerID: String, now: Date = Date()) async throws -> Bool {
        try Task.checkCancellation()
        guard let credential, credential.account.id == ownerID else { throw Self.changed() }
        let marker = generation
        if let previous = sessionActivityAttempt,
           previous.generation == marker, previous.ownerID == ownerID, previous.token == credential.token,
           previous.inFlight || now.timeIntervalSince(previous.date) < 300 { return false }
        let attempt = UUID()
        sessionActivityAttempt = SessionActivityAttempt(id: attempt, generation: marker, ownerID: ownerID, token: credential.token, date: now, inFlight: true)
        defer { if sessionActivityAttempt?.id == attempt { sessionActivityAttempt?.inFlight = false } }
        let bytes = try await data(path: "/api/auth/session/activity", method: "POST", body: CloudJSON.encode(["client": .string("ios")]), ownerID: ownerID)
        try Task.checkCancellation()
        guard marker == generation, self.credential?.account.id == ownerID, self.credential?.token == credential.token else { throw Self.changed() }
        let receipt = try CloudJSON.decode(bytes)
        guard Self.account(receipt["user"])?.id == ownerID,
              let expiresAt = receipt["expiresAt"].number, expiresAt.isFinite,
              expiresAt > now.timeIntervalSince1970 * 1000,
              receipt["maxAge"].number == 7_776_000 else {
            throw CloudRequestError(status: 502, message: "登录活动尚未确认，已保留本机书籍与记录。")
        }
        return true
    }
    public func restore() async throws -> CloudAccount? {
        let expected = credential?.account.id, marker = generation
        let value = try CloudJSON.decode(await data(path: "/api/auth/session"))
        try Task.checkCancellation()
        guard marker == generation else { throw Self.changed() }
        guard let account = Self.account(value["user"]), expected == nil || expected == account.id else {
            if let expected { forgetRejectedSession(ownerID: expected) }
            else { generation = UUID() }
            return nil
        }
        guard UUID(uuidString: account.id) != nil else { throw CloudRequestError(status: 409, message: "这个账号暂不支持原生同步，请使用邮箱账号进入自己的书房。") }
        if let token = credential?.token { credential = CloudCredential(account: account, token: token) }
        return account
    }
    /// Retire a session the server has already rejected without making a logout request.
    public func forgetRejectedSession(ownerID: String) {
        guard credential?.account.id == ownerID else { return }
        bookAudioDownloads.clear(ownerID: ownerID)
        credential = nil
        generation = UUID()
    }
    public func signIn(email: String, password: String) async throws -> CloudAccount {
        guard passwordSetup == nil else { throw Self.changed() }
        nativeStartingID = nil; nativePending = nil
        if let owner = credential?.account.id { bookAudioDownloads.clear(ownerID: owner) }
        credential = nil; generation = UUID()
        let marker = generation
        let (bytes, response) = try await perform(path: "/api/auth/password", method: "POST", body: CloudJSON.encode(["email": .string(email), "password": .string(password), "client": .string("ios")]), ownerID: nil)
        guard marker == generation else { throw Self.changed() }
        let value = try CloudJSON.decode(bytes)
        guard let account = Self.account(value["user"]), UUID(uuidString: account.id) != nil,
              let header = response.value(forHTTPHeaderField: "Set-Cookie"),
              let token = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: baseURL).first(where: { $0.name == "marginalia_session" })?.value,
              !token.isEmpty else { throw CloudRequestError(status: 502, message: "登录回执不完整，请稍后重试。") }
        credential = CloudCredential(account: account, token: token)
        return account
    }
    @discardableResult
    public func requestCode(email: String, purpose: String = "login") async throws -> Int {
        let value = try CloudJSON.decode(await data(path: "/api/auth/code", method: "POST",
            body: CloudJSON.encode(["email": .string(email), "purpose": .string(purpose)])))
        return Self.cooldown(value["retryAfter"].number) ?? 60
    }

    public func verifyCode(email: String, code: String) async throws -> CloudAccount {
        guard passwordSetup == nil else { throw Self.changed() }
        nativeStartingID = nil; nativePending = nil
        if let owner = credential?.account.id { bookAudioDownloads.clear(ownerID: owner) }
        credential = nil; generation = UUID()
        let (verified, _) = try await verifyEmail(email: email, code: code, purpose: "login")
        credential = verified
        return verified.account
    }

    public func verifyEmailForPassword(email: String, code: String, recovery: Bool) async throws -> UUID {
        guard credential == nil, passwordSetup == nil, nativeStartingID == nil, nativePending == nil else { throw Self.changed() }
        generation = UUID()
        let marker = generation
        let (verified, receipt) = try await verifyEmail(email: email, code: code, purpose: recovery ? "recovery" : "signup")
        guard NativeOAuthPolicy.isOpaque(verified.token) else {
            throw CloudRequestError(status: 502, message: "邮箱验证回执不完整，请重新验证。")
        }
        guard receipt["passwordSetup"] == .bool(true), let proof = receipt["passwordSetupToken"].string,
              NativeOAuthPolicy.isOpaque(proof) else {
            await revokeSession(verified)
            throw CloudRequestError(status: 502, message: "邮箱验证回执不完整，请重新验证。")
        }
        guard generation == marker, credential == nil, nativeStartingID == nil, nativePending == nil else {
            await revokeSession(verified)
            throw Self.changed()
        }
        // The setup session is never visible to ordinary account requests or the keychain.
        let setup = PasswordSetup(credential: verified, proof: proof)
        passwordSetup = setup
        return setup.id
    }

    public func saveVerifiedPassword(_ password: String, verificationID: UUID) async throws -> CloudAccount {
        guard credential == nil, let setup = passwordSetup, setup.id == verificationID else { throw Self.changed() }
        let (bytes, _) = try await perform(path: "/api/auth/password/setup", method: "POST",
            body: CloudJSON.encode(["password": .string(password), "setupToken": .string(setup.proof)]),
            ownerID: setup.credential.account.id, using: setup.credential)
        let value = try CloudJSON.decode(bytes)
        guard value["passwordUpdated"] == .bool(true), let user = Self.account(value["user"]),
              user.id == setup.credential.account.id else {
            throw CloudRequestError(status: 502, message: "密码保存尚未确认，请尝试用新密码登录。")
        }
        guard passwordSetup?.id == setup.id, credential == nil else { throw Self.changed() }
        passwordSetup = nil
        credential = CloudCredential(account: user, token: setup.credential.token)
        generation = UUID()
        return user
    }

    public func cancelPasswordSetup(verificationID: UUID) async {
        guard let setup = passwordSetup, setup.id == verificationID else { return }
        passwordSetup = nil
        generation = UUID()
        await revokeSession(setup.credential)
    }

    private func verifyEmail(email: String, code: String, purpose: String) async throws -> (CloudCredential, CloudJSON) {
        let (bytes, response) = try await perform(path: "/api/auth/verify", method: "POST",
            body: CloudJSON.encode(["email": .string(email), "code": .string(code), "purpose": .string(purpose), "client": .string("ios")]),
            ownerID: nil)
        let value = try CloudJSON.decode(bytes)
        guard let account = Self.account(value["user"]), UUID(uuidString: account.id) != nil,
              let header = response.value(forHTTPHeaderField: "Set-Cookie"),
              let token = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: baseURL).first(where: { $0.name == "marginalia_session" })?.value,
              !token.isEmpty else { throw CloudRequestError(status: 502, message: "登录回执不完整。") }
        return (CloudCredential(account: account, token: token), value)
    }

    public func signOut() async {
        await cancelNativeOAuth()
        await cancelDesktopPairing()
        let old = credential
        if let owner = old?.account.id { bookAudioDownloads.clear(ownerID: owner) }
        let pending = passwordSetup
        passwordSetup = nil; credential = nil; generation = UUID()
        if let old { await revokeSession(old) }
        if let pending { await revokeSession(pending.credential) }
    }
    private func revokeSession(_ old: CloudCredential) async {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/auth/logout"))
        request.httpMethod = "POST"; request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")), forHTTPHeaderField: "Origin")
        request.setValue("marginalia_session=" + old.token, forHTTPHeaderField: "Cookie")
        request.setValue(old.account.id, forHTTPHeaderField: "X-Reader-Owner")
        _ = try? await session.data(for: request)
    }
    public func data(path: String, method: String = "GET", body: Data? = nil, ownerID: String? = nil, timeout: TimeInterval = 45) async throws -> Data {
        try await perform(path: path, method: method, body: body, ownerID: ownerID, timeout: timeout).0
    }
    // A whole download spans many requests and progress callbacks. A new request's
    // own fence cannot detect a sign-out/sign-in of the same owner between parts.
    func readingDownloadGeneration(ownerID: String) throws -> UUID {
        try Task.checkCancellation()
        guard credential?.account.id == ownerID else { throw Self.changed() }
        return generation
    }
    func validateReadingDownload(ownerID: String, generation marker: UUID) throws {
        try Task.checkCancellation()
        guard marker == generation, credential?.account.id == ownerID else { throw Self.changed() }
    }
    func readingCopyData(path: String, ownerID: String, preparing: Bool = false) async throws -> Data {
        try await perform(path: path, method: "GET", body: nil, ownerID: ownerID, timeout: preparing ? 180 : 45).0
    }
    public func coverData(path: String, ownerID: String) async throws -> Data {
        guard CloudCoverPath.isAllowed(path), credential?.account.id == ownerID else { throw Self.changed() }
        let marker = generation
        let bytes: Data
        let response: HTTPURLResponse
        if path.hasPrefix("/api/") {
            (bytes, response) = try await privateCoverResponse(path: path, ownerID: ownerID)
        } else {
            // Public artwork never receives account credentials or shared cookies.
            guard let url = URL(string: path, relativeTo: baseURL)?.absoluteURL, url.host == baseURL.host,
                  url.scheme == baseURL.scheme else { throw Self.changed() }
            var request = URLRequest(url: url)
            request.setValue("image/webp,image/*", forHTTPHeaderField: "Accept")
            let (data, reply) = try await session.data(for: request)
            guard let http = reply as? HTTPURLResponse, http.statusCode == 200 else { throw CloudRequestError(status: 404, message: "封面暂不可用。") }
            bytes = data; response = http
        }
        guard marker == generation, credential?.account.id == ownerID else { throw Self.changed() }
        guard bytes.count <= 4 * 1024 * 1024, !bytes.isEmpty, response.mimeType?.hasPrefix("image/") == true else {
            throw CloudRequestError(status: 413, message: "封面暂不可用。")
        }
        return bytes
    }
    private func privateCoverResponse(path: String, ownerID: String) async throws -> (Data, HTTPURLResponse) {
        for delay in [0, 2, 8, 25, 60] {
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            do { return try await perform(path: path, method: "GET", body: nil, ownerID: ownerID, timeout: 120) }
            catch let error as CloudRequestError where error.status == 503 && delay < 60 { continue }
        }
        throw CloudRequestError(status: 503, message: "封面暂不可用。")
    }
    public func nativeAuthenticationStatus() async throws -> NativeAuthenticationStatus {
        let owner = credential?.account.id
        let value = try CloudJSON.decode(await data(path: "/api/auth/session", ownerID: owner))
        if let owner, value["user"]["id"].string != owner { throw Self.changed() }
        return NativeAuthenticationStatus(value)
    }
    public func linkedIdentities(ownerID: String) async throws -> [CloudLinkedIdentity] {
        let value = try CloudJSON.decode(await data(path: "/api/auth/identities", ownerID: ownerID))
        guard value["user"]["id"].string == ownerID else { throw Self.changed() }
        var seen = Set<String>()
        return value["identities"].array.compactMap(CloudLinkedIdentity.init).filter { seen.insert($0.provider).inserted }
    }
    public func beginNativeOAuth(provider: NativeOAuthProvider, mode: NativeOAuthMode, proof: NativeOAuthProof? = nil) async throws -> NativeOAuthFlow {
        guard nativeStartingID == nil, nativePending == nil else { throw CloudRequestError(status: 409, message: "请先完成或关闭当前登录窗口。") }
        guard mode == .link ? credential != nil : credential == nil && passwordSetup == nil && desktopPairing == nil else { throw Self.changed() }
        let proof = try proof ?? NativeOAuthProof.generate(), id = UUID(), marker = generation
        let owner = credential?.account.id, parentToken = credential?.token, startedAt = Date()
        nativeStartingID = id
        defer { if nativeStartingID == id { nativeStartingID = nil } }
        let body: [String: CloudJSON] = ["provider": .string(provider.rawValue), "mode": .string(mode.rawValue), "state": .string(proof.state), "codeChallenge": .string(proof.codeChallenge)]
        let value = try CloudJSON.decode(await data(path: "/api/auth/native/start", method: "POST", body: CloudJSON.encode(body), ownerID: owner))
        guard let transaction = value["transactionId"].string, NativeOAuthPolicy.isOpaque(transaction), value["expiresIn"].number == 600,
              let address = value["url"].string else { throw NativeOAuthPolicy.invalid() }
        let url = try NativeOAuthPolicy.launchURL(address, origin: baseURL)
        guard !Task.isCancelled, marker == generation, nativeStartingID == id, credential?.account.id == owner, credential?.token == parentToken else {
            _ = try? await data(path: "/api/auth/native/cancel", method: "POST", body: CloudJSON.encode(["transactionId": .string(transaction)]))
            throw Self.changed()
        }
        let flow = NativeOAuthFlow(id: id, url: url, expiresAt: startedAt.addingTimeInterval(600), mode: mode, ownerID: owner, transactionID: transaction, proof: proof)
        nativePending = NativePending(flow: flow, generation: marker, parentToken: parentToken)
        return flow
    }
    public func cancelNativeOAuth(flowID: UUID? = nil) async {
        if let flowID, nativePending?.flow.id != flowID, nativeStartingID != flowID { return }
        let transaction = nativePending?.flow.transactionID
        nativeStartingID = nil; nativePending = nil
        if let transaction { _ = try? await data(path: "/api/auth/native/cancel", method: "POST", body: CloudJSON.encode(["transactionId": .string(transaction)])) }
    }
    public func completeNativeOAuth(flowID: UUID, callbackURL: URL, persist: (@Sendable (CloudCredential) throws -> Void)? = nil) async throws -> CloudAccount {
        guard let pending = nativePending, pending.flow.id == flowID, !pending.exchanging,
              pending.generation == generation, pending.flow.ownerID == credential?.account.id, pending.parentToken == credential?.token,
              pending.flow.expiresAt > Date() else { throw Self.changed() }
        let callback: NativeOAuthCallback
        do { callback = try NativeOAuthPolicy.callback(callbackURL, expectedState: pending.flow.proof.state) }
        catch { await cancelNativeOAuth(flowID: flowID); throw error }
        guard case .code(let code) = callback else {
            await cancelNativeOAuth(flowID: flowID)
            if case .failure(let category) = callback { throw CloudRequestError(status: 400, message: NativeOAuthPolicy.errorMessage(category)) }
            throw NativeOAuthPolicy.invalid()
        }
        nativePending?.exchanging = true
        defer { if nativePending?.flow.id == flowID { nativePending = nil } }
        let (bytes, response) = try await perform(path: "/api/auth/native/exchange", method: "POST",
            body: CloudJSON.encode(["code": .string(code), "state": .string(pending.flow.proof.state), "codeVerifier": .string(pending.flow.proof.codeVerifier)]), ownerID: pending.flow.ownerID)
        try Task.checkCancellation()
        guard nativePending?.flow.id == flowID, pending.generation == generation,
              credential?.account.id == pending.flow.ownerID, credential?.token == pending.parentToken else { throw Self.changed() }
        let next = try nativeSignInCredential(from: CloudJSON.decode(bytes), response: response)
        if pending.flow.mode == .link {
            guard next.account.id == pending.flow.ownerID, next.token == pending.parentToken else { throw Self.changed() }
        }
        try persist?(next)
        credential = next
        if pending.flow.mode == .signIn { generation = UUID() }
        return next.account
    }

    public func beginDesktopPairing(flowID: UUID) async throws -> DesktopPairingFlow {
        try Task.checkCancellation()
        guard credential == nil, passwordSetup == nil, nativeStartingID == nil, nativePending == nil,
              desktopPairing == nil else { throw Self.changed() }
        let marker = generation, startedAt = Date()
        desktopPairing = DesktopPairingPending(id: flowID, generation: marker)
        do {
            let body = try CloudJSON.encode(["target": .string("macos")])
            let (bytes, _) = try await perform(path: "/api/auth/pairing/start", method: "POST", body: body,
                                               ownerID: nil, anonymously: true)
            let value = try CloudJSON.decode(bytes)
            guard let id = value["id"].string, NativeOAuthPolicy.isOpaque(id),
                  let verifier = value["verifier"].string, NativeOAuthPolicy.isOpaque(verifier) else { throw Self.invalidPairing() }
            let challenge: [String: CloudJSON] = ["id": .string(id), "verifier": .string(verifier)]
            guard !Task.isCancelled, desktopPairing?.id == flowID, marker == generation, credential == nil else {
                Task { await cancelDesktopPairing(challenge: challenge) }
                throw CancellationError()
            }
            guard let confirmationCode = value["confirmationCode"].string,
                  confirmationCode.utf8.count == 6, confirmationCode.utf8.allSatisfy({ (48...57).contains($0) }),
                  value["expiresIn"].number == 180, value["pollInterval"].number == 2,
                  let scanURL = URL(string: "leafhour://pair/" + id) else {
                await cancelDesktopPairing(challenge: challenge)
                throw Self.invalidPairing()
            }
            let expiresAt = startedAt.addingTimeInterval(180)
            desktopPairing?.challenge = challenge
            desktopPairing?.expiresAt = expiresAt
            return DesktopPairingFlow(scanURL: scanURL, confirmationCode: confirmationCode, expiresAt: expiresAt, pollInterval: 2)
        } catch {
            if desktopPairing?.id == flowID { desktopPairing = nil }
            throw error
        }
    }

    /// The completed receipt is provisional until the current sign-in UI accepts it.
    public func pollDesktopPairing(flowID: UUID) async throws -> DesktopPairingStatus {
        try Task.checkCancellation()
        guard let pairing = desktopPairing, pairing.id == flowID, pairing.generation == generation,
              credential == nil, !pairing.polling, let challenge = pairing.challenge,
              let expiresAt = pairing.expiresAt else { throw Self.changed() }
        guard expiresAt > Date() else { throw Self.expiredPairing() }
        if pairing.receipt != nil { return .ready }
        desktopPairing?.polling = true
        defer { if desktopPairing?.id == flowID { desktopPairing?.polling = false } }
        let (bytes, response) = try await perform(path: "/api/auth/pairing/poll", method: "POST", body: CloudJSON.encode(challenge),
                                                  ownerID: nil, timeout: 12, anonymously: true)
        try Task.checkCancellation()
        guard desktopPairing?.id == flowID, pairing.generation == generation, credential == nil else { throw Self.changed() }
        guard expiresAt > Date() else { throw Self.expiredPairing() }
        let receipt = try CloudJSON.decode(bytes)
        switch receipt["status"].string {
        case "pending": return .pending
        case "complete":
            desktopPairing?.receipt = try nativeSignInCredential(from: receipt, response: response)
            return .ready
        default: throw Self.invalidPairing()
        }
    }

    public func completeDesktopPairing(flowID: UUID, persist: (@Sendable (CloudCredential) throws -> Void)? = nil) throws -> CloudAccount {
        try Task.checkCancellation()
        guard let pairing = desktopPairing, pairing.id == flowID, pairing.generation == generation,
              credential == nil, let receipt = pairing.receipt, let expiresAt = pairing.expiresAt else { throw Self.changed() }
        guard expiresAt > Date() else { throw Self.expiredPairing() }
        try persist?(receipt)
        desktopPairing = nil
        credential = receipt
        generation = UUID()
        return receipt.account
    }

    public func cancelDesktopPairing(flowID: UUID? = nil) async {
        guard let pairing = desktopPairing, flowID == nil || pairing.id == flowID else { return }
        desktopPairing = nil
        if let challenge = pairing.challenge { await cancelDesktopPairing(challenge: challenge) }
    }

    private func cancelDesktopPairing(challenge: [String: CloudJSON]) async {
        _ = try? await perform(path: "/api/auth/pairing/cancel", method: "POST", body: CloudJSON.encode(challenge),
                               ownerID: nil, timeout: 8, anonymously: true)
    }

    private static func invalidPairing() -> CloudRequestError {
        CloudRequestError(status: 502, message: InterfaceCopy.text("无法核对扫码登录回执，请重新生成二维码。"))
    }

    private static func expiredPairing() -> CloudRequestError {
        CloudRequestError(status: 410, message: InterfaceCopy.text("二维码已过期，请重新生成。"))
    }

    private func nativeSignInCredential(from value: CloudJSON, response: HTTPURLResponse) throws -> CloudCredential {
        guard let account = Self.account(value["user"]), UUID(uuidString: account.id) != nil,
              let header = response.value(forHTTPHeaderField: "Set-Cookie"),
              let cookie = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: baseURL).first(where: { $0.name == "marginalia_session" }),
              cookie.isSecure, cookie.isHTTPOnly, NativeOAuthPolicy.isOpaque(cookie.value) else { throw NativeOAuthPolicy.invalid() }
        return CloudCredential(account: account, token: cookie.value)
    }
    public func duplicateOriginal(_ bytes: Data, ownerID: String) async throws -> CloudJSON? {
        let result = try CloudJSON.decode(await data(path: "/api/library/upload/duplicate", method: "POST", body: CloudJSON.encode(["sha256": .string(Disk.hash(bytes))]), ownerID: ownerID))
        return result["duplicate"].object.isEmpty ? nil : result["duplicate"]
    }
    public func uploadOriginal(_ bytes: Data, filename: String, ownerID: String, duplicatePolicy: DuplicateImportPolicy = .keep, operationID: UUID = UUID(), progress: @Sendable (CloudUploadPhase) async -> Void = { _ in }) async throws -> CloudJSON {
        let limit = CloudOriginalUploadPolicy.maximumBytes(filename: filename)
        guard !bytes.isEmpty, Int64(bytes.count) <= limit else { throw CloudRequestError(status: 413, message: "文件为空或超过此格式的云端上传上限（\(limit / 1024 / 1024) MB），本机原件仍保留。") }
        await progress(.preparing)
        let target: CloudJSON
        do {
            target = try CloudJSON.decode(await data(path: "/api/library/upload/start", method: "POST", body: CloudJSON.encode(["filename": .string(filename), "bytes": .number(Double(bytes.count))]), ownerID: ownerID))
        } catch let error as CloudRequestError where error.status == 404 {
            await progress(.sending)
            return try CloudJSON.decode(await data(path: "/api/library/upload", method: "POST", body: CloudJSON.encode(["filename": .string(filename), "base64": .string(bytes.base64EncodedString()), "duplicatePolicy": .string(duplicatePolicy.rawValue), "operationId": .string(operationID.uuidString.lowercased()), "receiptOnly": .bool(true)]), ownerID: ownerID))
        }
        guard let id = target["id"].string, let address = target["url"].string, let url = URL(string: address),
              url.scheme == "https", url.user == nil, url.password == nil,
              url.path.hasPrefix("/storage/v1/object/upload/sign/"), credential?.account.id == ownerID else {
            throw CloudRequestError(status: 502, message: "上传地址无法核对，本机原件仍保留。")
        }
        let marker = generation
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"; request.httpBody = bytes
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        // Signed storage requests never carry the Leafhour session or owner header.
        await progress(.sending)
        let (_, response) = try await session.data(for: request)
        guard marker == generation, credential?.account.id == ownerID else { throw Self.changed() }
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { throw CloudRequestError(status: 502, message: "文件尚未完整上传，请重试；原件仍保留在此设备。") }
        await progress(.processing)
        return try CloudJSON.decode(await data(path: "/api/library/upload/complete", method: "POST", body: CloudJSON.encode(["id": .string(id), "duplicatePolicy": .string(duplicatePolicy.rawValue), "operationId": .string(operationID.uuidString.lowercased()), "receiptOnly": .bool(true)]), ownerID: ownerID))
    }
    /// Streams only public answer text and typed tool requests; account fencing is checked at every suspension.
    public func streamChat(path: String, body: Data, ownerID: String,
                           onEvent: @escaping @Sendable (CloudJSON) async throws -> Void) async throws -> CloudJSON {
        guard path.hasPrefix("/api/library/"), !path.hasPrefix("//"),
              let url = URL(string: path, relativeTo: baseURL)?.absoluteURL,
              url.host == baseURL.host, url.scheme == baseURL.scheme,
              url.scheme == "https" || ["localhost", "127.0.0.1", "::1"].contains(url.host ?? ""),
              credential?.account.id == ownerID else { throw Self.changed() }
        let marker = generation
        var request = URLRequest(url: url)
        request.httpMethod = "POST"; request.httpBody = body; request.timeoutInterval = 300
        request.setValue("application/x-ndjson", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")), forHTTPHeaderField: "Origin")
        request.setValue(ownerID, forHTTPHeaderField: "X-Reader-Owner")
        Self.identifyNativeClient(&request)
        request.setValue("marginalia_session=" + (credential?.token ?? ""), forHTTPHeaderField: "Cookie")
        let (bytes, response) = try await session.bytes(for: request)
        guard marker == generation, credential?.account.id == ownerID else { throw Self.changed() }
        guard let response = response as? HTTPURLResponse else { throw CloudRequestError(status: 502, message: "陪读暂时没有回应。") }
        let streaming = response.value(forHTTPHeaderField: "Content-Type")?.contains("application/x-ndjson") == true
        if !(200..<300).contains(response.statusCode) || !streaming {
            var data = Data()
            for try await byte in bytes {
                guard marker == generation, credential?.account.id == ownerID else { throw Self.changed() }
                guard data.count < 16 * 1024 * 1024 else { throw LibraryError.invalid("回答数据过大，请重试查看结果。") }
                data.append(byte)
            }
            let value = try CloudJSON.decode(data)
            guard (200..<300).contains(response.statusCode) else {
                throw CloudRequestError(status: response.statusCode, message: value["error"].string ?? "暂时无法完成回答。", billingOperationStatus: value["billingOperation"]["status"].string)
            }
            return value
        }
        defer { bytes.task.cancel() }
        var decoder = ChatStreamDecoder(), line = Data()
        func consume(_ event: CloudJSON) async throws -> CloudJSON? {
            guard marker == generation, credential?.account.id == ownerID else { throw Self.changed() }
            if event["type"].string == "error" {
                throw CloudRequestError(status: Int(event["status"].number ?? 500), message: event["error"].string ?? "回答中断，可重试查看结果。", billingOperationStatus: event["billingOperation"]["status"].string)
            }
            try await onEvent(event)
            guard marker == generation, credential?.account.id == ownerID else { throw Self.changed() }
            let turn = event["turn"]
            return event["type"].string == "result" && turn["id"].string != nil ? turn : nil
        }
        for try await byte in bytes {
            try Task.checkCancellation()
            guard marker == generation, credential?.account.id == ownerID else { throw Self.changed() }
            line.append(byte)
            guard line.count <= 16 * 1024 * 1024 else { throw LibraryError.invalid("回答片段过大，请重试查看结果。") }
            if byte == 10 {
                for event in try decoder.append(line) {
                    if let saved = try await consume(event) { return saved }
                }
                line.removeAll(keepingCapacity: true)
            }
        }
        for event in try decoder.append(line) + decoder.finish() {
            if let saved = try await consume(event) { return saved }
        }
        throw CloudRequestError(status: 502, message: "连接已中断，消息已保留，可重试查看结果。")
    }

    private func perform(path: String, method: String, body: Data?, ownerID: String?, timeout: TimeInterval = 45, using temporaryCredential: CloudCredential? = nil, anonymously: Bool = false) async throws -> (Data, HTTPURLResponse) {
        if path.hasPrefix("/api/auth/pairing/"), path != "/api/auth/pairing/cancel" { try Task.checkCancellation() }
        guard path.hasPrefix("/api/"), !path.hasPrefix("//"), let url = URL(string: path, relativeTo: baseURL)?.absoluteURL,
              url.host == baseURL.host, url.scheme == baseURL.scheme,
              url.scheme == "https" || ["localhost", "127.0.0.1", "::1"].contains(url.host ?? "") else {
            throw CloudRequestError(status: 400, message: "书房地址不安全或无效。")
        }
        let credential = anonymously ? nil : temporaryCredential ?? self.credential
        let requiresAccount = !path.hasPrefix("/api/auth/")
        let owner = ownerID ?? (requiresAccount ? credential?.account.id : nil)
        if requiresAccount && owner == nil { throw CloudRequestError(status: 401, message: "请先登录自己的书房。") }
        if let owner, owner != credential?.account.id { throw Self.changed() }
        let marker = generation
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.httpMethod = method; request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        Self.identifyNativeClient(&request)
        request.setValue(baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")), forHTTPHeaderField: "Origin")
        if let credential { request.setValue("marginalia_session=" + credential.token, forHTTPHeaderField: "Cookie") }
        if let owner { request.setValue(owner, forHTTPHeaderField: "X-Reader-Owner") }
        let (bytes, response) = try await session.data(for: request)
        guard marker == generation else { throw Self.changed() }
        guard let response = response as? HTTPURLResponse else { throw CloudRequestError(status: 502, message: "书房暂时没有回应。") }
        guard (200..<300).contains(response.statusCode) else {
            let error = try? CloudJSON.decode(bytes)
            throw CloudRequestError(status: response.statusCode, message: error?["error"].string ?? "暂时无法连接书房，请稍后重试。", billingOperationStatus: error?["billingOperation"]["status"].string,
                                    retryAfter: Self.cooldown(error?["retryAfter"].number ?? response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)),
                                    messageID: error?["messageId"].string)
        }
        return (bytes, response)
    }
    private static func cooldown(_ value: Double?) -> Int? {
        guard let value, value.isFinite, value >= 1 else { return nil }
        return Int(min(3600, ceil(value)))
    }

    private static func identifyNativeClient(_ request: inout URLRequest) {
        request.setValue("ios", forHTTPHeaderField: "X-Leafhour-Client-Platform")
        if request.httpMethod == "POST", request.url?.path.hasSuffix("/chat") == true {
            request.setValue(TimeZone.current.identifier, forHTTPHeaderField: "X-Leafhour-Time-Zone")
        }
        #if os(macOS)
        request.setValue("macos", forHTTPHeaderField: "X-Leafhour-Native-Platform")
        #endif
    }

    private static func account(_ value: CloudJSON) -> CloudAccount? {
        guard let id = value["id"].string else { return nil }
        return CloudAccount(id: id, email: value["email"].string, displayName: value["displayName"].string)
    }
    private static func changed() -> CloudRequestError { CloudRequestError(status: 409, message: "账号已切换，请重新打开自己的书房。") }
}

private final class NoCloudRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

/// A small typed JSON boundary keeps optional web fields forward compatible.
public enum CloudJSON: Codable, Equatable, Sendable {
    case object([String: CloudJSON]), array([CloudJSON]), string(String), number(Double), bool(Bool), null
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let data = try? value.decode([String: CloudJSON].self) { self = .object(data) }
        else if let data = try? value.decode([CloudJSON].self) { self = .array(data) }
        else if let data = try? value.decode(String.self) { self = .string(data) }
        else if let data = try? value.decode(Bool.self) { self = .bool(data) }
        else { self = .number(try value.decode(Double.self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self { case .object(let x): try value.encode(x); case .array(let x): try value.encode(x); case .string(let x): try value.encode(x); case .number(let x): try value.encode(x); case .bool(let x): try value.encode(x); case .null: try value.encodeNil() }
    }
    public subscript(_ key: String) -> CloudJSON { if case .object(let value) = self { return value[key] ?? .null }; return .null }
    public var string: String? { if case .string(let value) = self { return value }; return nil }
    public var number: Double? { if case .number(let value) = self { return value }; return nil }
    public var array: [CloudJSON] { if case .array(let value) = self { return value }; return [] }
    public var object: [String: CloudJSON] { if case .object(let value) = self { return value }; return [:] }
    public static func decode(_ data: Data) throws -> CloudJSON { try JSONDecoder().decode(Self.self, from: data) }
    public static func encode(_ object: [String: CloudJSON]) throws -> Data { try JSONEncoder().encode(Self.object(object)) }
    public static func component(_ string: String) -> String { string.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? "" }
}

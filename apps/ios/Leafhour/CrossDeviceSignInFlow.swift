import Foundation
import LeafhourCore
import LocalAuthentication
import Observation

struct CrossDeviceSignInCode: Equatable {
    let id: String

    init?(payload: String) {
        let prefix = "leafhour://pair/"
        guard payload.hasPrefix(prefix), payload.utf8.count == prefix.utf8.count + 43 else { return nil }
        let id = String(payload.dropFirst(prefix.count))
        guard id.utf8.allSatisfy({ byte in
            switch byte {
            case 45, 48...57, 65...90, 95, 97...122: return true
            default: return false
            }
        }) else { return nil }
        let base64 = id.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let bytes = Data(base64Encoded: base64 + "="), bytes.count == 32,
              bytes.base64EncodedString() == base64 + "=" else { return nil }
        self.id = id
    }
}

@Observable @MainActor
final class CrossDeviceSignInFlow {
    struct Confirmation: Equatable {
        enum Target: String { case web, macos }

        let code: CrossDeviceSignInCode
        let target: Target
        let comparison: String
        let deadline: ContinuousClock.Instant

        init?(code: CrossDeviceSignInCode, response: CloudJSON, requestedAt: ContinuousClock.Instant) {
            guard let target = Target(rawValue: response["target"].string ?? ""),
                  let comparison = response["confirmationCode"].string, comparison.utf8.count == 6,
                  comparison.utf8.allSatisfy({ (48...57).contains($0) }),
                  let remaining = response["expiresIn"].number, (1...180).contains(remaining) else { return nil }
            self.code = code
            self.target = target
            self.comparison = comparison
            self.deadline = requestedAt.advanced(by: .seconds(remaining))
        }
    }

    enum Failure: Equatable {
        case unavailable, sessionEnded, missing, rateLimited, availability, inspection, approvalUnconfirmed
    }

    enum Operation: Equatable {
        case checkAvailability, inspect(CrossDeviceSignInCode), approve(Confirmation)
    }

    enum Phase: Equatable {
        case opening, scanning, inspecting(CrossDeviceSignInCode)
        case confirming(Confirmation), authenticating(Confirmation), sending(Confirmation)
        case approved, failed(Failure), closed

        var operation: Operation? {
            switch self {
            case .opening: return .checkAvailability
            case .inspecting(let code): return .inspect(code)
            case .authenticating(let confirmation), .sending(let confirmation): return .approve(confirmation)
            default: return nil
            }
        }

        var confirmationDeadline: ContinuousClock.Instant? {
            switch self {
            case .confirming(let confirmation), .authenticating(let confirmation): return confirmation.deadline
            default: return nil
            }
        }
    }

    let account: CloudAccount
    private(set) var phase: Phase = .opening
    private(set) var authenticationIssue = false
    @ObservationIgnored private let cloud: CloudLibraryClient
    @ObservationIgnored private let isCurrentAccount: () -> Bool
    @ObservationIgnored private let authenticate: (LAContext) async throws -> Bool
    @ObservationIgnored private var authenticationContext: LAContext?

    init(
        account: CloudAccount,
        cloud: CloudLibraryClient,
        isCurrentAccount: @escaping () -> Bool,
        authenticate: @escaping (LAContext) async throws -> Bool = {
            try await $0.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("验证身份以批准 Leafhour 登录。"))
        }
    ) {
        self.account = account
        self.cloud = cloud
        self.isCurrentAccount = isCurrentAccount
        self.authenticate = authenticate
    }

    func scan(_ code: CrossDeviceSignInCode) {
        guard phase == .scanning, isCurrentAccount() else { return }
        phase = .inspecting(code)
    }

    func approve() {
        guard case .confirming(let confirmation) = phase, isCurrentAccount() else { return }
        guard confirmation.deadline > .now else {
            expire(confirmation.deadline)
            return
        }
        authenticationIssue = false
        phase = .authenticating(confirmation)
    }

    func retry() {
        guard case .failed(let failure) = phase, isCurrentAccount() else { return }
        phase = failure == .availability ? .opening : .scanning
    }

    func close() {
        phase = .closed
        authenticationContext?.invalidate()
    }

    func expire(_ deadline: ContinuousClock.Instant) {
        guard phase.confirmationDeadline == deadline, deadline <= .now else { return }
        phase = .failed(.missing)
        authenticationContext?.invalidate()
    }

    func perform(_ operation: Operation) async {
        guard isCurrent(operation) else { return }
        switch operation {
        case .checkAvailability:
            await checkAvailability(operation)
        case .inspect(let code):
            await inspect(code, operation: operation)
        case .approve(let confirmation):
            await approve(confirmation, operation: operation)
        }
    }

    private func isCurrent(_ operation: Operation) -> Bool {
        !Task.isCancelled && phase.operation == operation && isCurrentAccount()
    }

    private func checkAvailability(_ operation: Operation) async {
        do {
            let value = try CloudJSON.decode(await cloud.data(path: "/api/auth/session", ownerID: account.id, timeout: 15))
            guard isCurrent(operation) else { return }
            guard value["user"]["id"].string == account.id else {
                phase = .failed(.sessionEnded)
                return
            }
            phase = value["pairing"]["version"].number == 1 ? .scanning : .failed(.unavailable)
        } catch {
            guard isCurrent(operation) else { return }
            phase = .failed(failure(for: error, fallback: .availability))
        }
    }

    private func inspect(_ code: CrossDeviceSignInCode, operation: Operation) async {
        let requestedAt = ContinuousClock.Instant.now
        do {
            let response = try await request("inspect", body: ["id": .string(code.id)])
            guard isCurrent(operation) else { return }
            guard let confirmation = Confirmation(code: code, response: response, requestedAt: requestedAt) else {
                phase = .failed(.inspection)
                return
            }
            guard confirmation.deadline > .now else {
                phase = .failed(.missing)
                return
            }
            authenticationIssue = false
            phase = .confirming(confirmation)
        } catch {
            guard isCurrent(operation) else { return }
            phase = .failed(failure(for: error, fallback: .inspection))
        }
    }

    private func approve(_ confirmation: Confirmation, operation: Operation) async {
        guard phase == .authenticating(confirmation) else { return }
        let context = LAContext()
        authenticationContext = context
        defer {
            if authenticationContext === context { authenticationContext = nil }
            context.invalidate()
        }
        do {
            let verified = try await authenticate(context)
            guard isCurrent(operation) else { return }
            guard verified else {
                authenticationIssue = true
                phase = .confirming(confirmation)
                return
            }
        } catch {
            guard isCurrent(operation) else { return }
            let code = (error as? LAError)?.code
            authenticationIssue = code != .userCancel && code != .systemCancel
            phase = .confirming(confirmation)
            return
        }
        guard confirmation.deadline > .now else {
            expire(confirmation.deadline)
            return
        }
        phase = .sending(confirmation)
        do {
            let response = try await request("approve", body: [
                "id": .string(confirmation.code.id),
                "confirmationCode": .string(confirmation.comparison)
            ])
            guard isCurrent(operation) else { return }
            phase = response["status"].string == "approved" ? .approved : .failed(.approvalUnconfirmed)
        } catch {
            guard isCurrent(operation) else { return }
            phase = .failed(failure(for: error, fallback: .approvalUnconfirmed))
        }
    }

    private func request(_ action: String, body: [String: CloudJSON]) async throws -> CloudJSON {
        try Task.checkCancellation()
        return try CloudJSON.decode(await cloud.data(
            path: "/api/auth/pairing/" + action, method: "POST",
            body: CloudJSON.encode(body), ownerID: account.id, timeout: 15
        ))
    }

    private func failure(for error: Error, fallback: Failure) -> Failure {
        switch (error as? CloudRequestError)?.status {
        case 401, 409: return .sessionEnded
        case 403, 404, 410: return fallback == .availability ? fallback : .missing
        case 429: return .rateLimited
        default: return fallback
        }
    }
}

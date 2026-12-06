import AppKit
import SwiftUI

struct DesktopReleaseVersion: Comparable, Sendable {
    let name: String
    private let components: [Int]

    init?(_ name: String) {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ part in
            !part.isEmpty &&
            (part.count == 1 || part.first != "0") &&
            part.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return nil }
        let components = parts.compactMap { Int($0) }
        guard components.count == 3 else { return nil }
        self.name = name
        self.components = components
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }
}

@MainActor
@Observable
final class DesktopReleaseUpdater {
    enum Result: Equatable {
        case current
        case available(String)
        case unavailable
    }

    private struct Manifest: Decodable {
        let macOSVersion: String
    }

    private static let cacheKey = "desktopReleaseCheck"
    private static let attemptKey = "desktopReleaseAttempt"
    private static let checkInterval: TimeInterval = 60 * 60
    private static let retryInterval: TimeInterval = 15 * 60

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let current: DesktopReleaseVersion?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let fetchVersion: () async throws -> String
    private(set) var isChecking = false
    private(set) var availableVersion: String?

    init(
        currentVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        fetchVersion: @escaping () async throws -> String = { try await DesktopReleaseUpdater.fetch() }
    ) {
        current = currentVersion.flatMap(DesktopReleaseVersion.init)
        self.defaults = defaults
        self.now = now
        self.fetchVersion = fetchVersion
        if let stored = defaults.dictionary(forKey: Self.cacheKey)?["version"] as? String,
           let version = DesktopReleaseVersion(stored), let current, version > current {
            availableVersion = version.name
        }
    }

    func watch() async {
        while !Task.isCancelled {
            await check()
            do { try await Task.sleep(for: .seconds(Self.retryInterval)) }
            catch { return }
        }
    }

    @discardableResult
    func check(manually: Bool = false) async -> Result? {
        guard let current else { return .unavailable }
        guard !isChecking, !Task.isCancelled else { return nil }
        let startedAt = now()
        if !manually {
            if let checkedAt = defaults.dictionary(forKey: Self.cacheKey)?["checkedAt"] as? Date,
               (0..<Self.checkInterval).contains(startedAt.timeIntervalSince(checkedAt)) { return nil }
            if let attemptedAt = defaults.object(forKey: Self.attemptKey) as? Date,
               (0..<Self.retryInterval).contains(startedAt.timeIntervalSince(attemptedAt)) { return nil }
        }
        isChecking = true
        defaults.set(startedAt, forKey: Self.attemptKey)
        defer { isChecking = false }
        do {
            let name = try await fetchVersion()
            guard !Task.isCancelled else { return nil }
            guard let version = DesktopReleaseVersion(name) else { return .unavailable }
            defaults.set(["version": version.name, "checkedAt": now()], forKey: Self.cacheKey)
            availableVersion = version > current ? version.name : nil
            if let availableVersion { return .available(availableVersion) }
            return .current
        } catch {
            return Task.isCancelled ? nil : .unavailable
        }
    }

    private nonisolated static func fetch() async throws -> String {
        let endpoint = URL(string: "https://leafhour.com/release.json")!
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 12
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.url == endpoint, data.count <= 16_384 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(Manifest.self, from: data).macOSVersion
    }
}

struct DesktopReleaseCommands: Commands {
    let updater: DesktopReleaseUpdater
    let downloadsURL: URL

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                Task {
                    if let result = await updater.check(manually: true) {
                        present(result)
                    }
                }
            }
            .disabled(updater.isChecking)
        }
    }

    @MainActor
    private func present(_ result: DesktopReleaseUpdater.Result) {
        let alert = NSAlert()
        switch result {
        case .available(let version):
            alert.messageText = String(localized: "Leafhour \(version) is available.")
            alert.addButton(withTitle: String(localized: "Open Downloads"))
            alert.addButton(withTitle: String(localized: "Later"))
        case .current:
            alert.messageText = String(localized: "Leafhour is up to date.")
            alert.addButton(withTitle: String(localized: "OK"))
        case .unavailable:
            alert.messageText = String(localized: "Couldn’t check for updates.")
            alert.addButton(withTitle: String(localized: "OK"))
        }
        let completed: (NSApplication.ModalResponse) -> Void = { response in
            if case .available = result, response == .alertFirstButtonReturn {
                NSWorkspace.shared.open(downloadsURL)
            }
        }
        if let window = NSApp.keyWindow, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: completed)
        } else {
            completed(alert.runModal())
        }
    }
}

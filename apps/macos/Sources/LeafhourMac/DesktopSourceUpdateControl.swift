import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class DesktopSourceUpdater {
    enum Notice: Equatable {
        case updated
        case checkoutChanged
        case localChanges
        case mergeRejected
        case unavailable
    }

    private let defaults: UserDefaults
    private static let directoryKey = "sourceUpdateCheckout"
    private(set) var directory: URL?
    private(set) var status = DesktopSourceCheckout.Status.current
    private(set) var notice: Notice?
    private var checkID: UUID?
    var isChecking: Bool { checkID != nil }
    private(set) var isApplying = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let path = defaults.string(forKey: Self.directoryKey) {
            directory = path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true) : nil
        } else {
            directory = DesktopSourceCheckout.bundled()?.directory
        }
    }

    func selectDirectory(_ selected: URL?) -> Bool {
        guard !isApplying else { return false }
        let root = selected?.resolvingSymlinksInPath()
        if let root {
            let files = FileManager.default
            guard files.fileExists(atPath: root.appendingPathComponent(".git").path),
                  files.fileExists(atPath: root.appendingPathComponent("apps/macos/build-app.sh").path) else { return false }
        }
        defaults.set(root?.path ?? "", forKey: Self.directoryKey)
        if directory != root {
            directory = root
            status = .current
            notice = nil
            checkID = nil
        }
        return true
    }

    func watch() async {
        guard directory != nil else { return }
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: .seconds(300)) }
            catch { return }
        }
    }

    private func refresh() async {
        guard let directory, !isChecking, !isApplying else { return }
        let checkout = DesktopSourceCheckout(directory: directory)
        let id = UUID()
        checkID = id
        let result = await Task.detached(priority: .utility) { try? checkout.check() }.value
        guard checkID == id else { return }
        checkID = nil
        guard !Task.isCancelled else { return }
        if let result, result != status {
            status = result
            notice = nil
        }
    }

    func apply() async {
        guard let directory, case .available(let update) = status, !isChecking, !isApplying else { return }
        let checkout = DesktopSourceCheckout(directory: directory)
        isApplying = true
        notice = nil
        do {
            try await Task.detached(priority: .userInitiated) { try checkout.apply(update) }.value
            status = .current
            notice = .updated
        } catch DesktopSourceCheckout.Failure.checkoutChanged {
            status = .current
            notice = .checkoutChanged
        } catch DesktopSourceCheckout.Failure.localChanges {
            notice = .localChanges
        } catch DesktopSourceCheckout.Failure.mergeRejected {
            notice = .mergeRejected
        } catch {
            notice = .unavailable
        }
        isApplying = false
        if notice == .checkoutChanged { await refresh() }
    }
}

struct DesktopSourceUpdateSettings: View {
    let updater: DesktopSourceUpdater
    @State private var choosingDirectory = false
    @State private var invalidDirectory = false

    var body: some View {
        Form {
            LabeledContent("Leafhour Checkout") {
                if let directory = updater.directory {
                    Text((directory.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(directory.path)
                        .textSelection(.enabled)
                } else {
                    Text("Choose a local Leafhour Git checkout.").foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Choose Folder…") { choosingDirectory = true }
                if updater.directory != nil {
                    Button("Disconnect") { _ = updater.selectDirectory(nil) }
                }
            }
            .disabled(updater.isApplying)
            Text("Leafhour checks the current branch every five minutes. After updating the source, rebuild the app to run the new code.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosingDirectory, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                invalidDirectory = !updater.selectDirectory(url)
            }
        }
        .alert("Choose the root folder of a Leafhour Git checkout.", isPresented: $invalidDirectory) {
            Button("OK", role: .cancel) {}
        }
    }
}

struct DesktopSourceUpdateControl: View {
    let updater: DesktopSourceUpdater

    var body: some View {
        if case .available = updater.status {
            Button {
                Task { await updater.apply() }
            } label: {
                HStack(spacing: 6) {
                    if updater.isApplying {
                        ProgressView().controlSize(.small)
                        Text("Updating Source…")
                    } else {
                        Label("Update Source", systemImage: "arrow.down.circle.fill")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .disabled(updater.isChecking || updater.isApplying)
            .help("Bring the tracked branch’s latest commits into this checkout")
            .accessibilityIdentifier("desktop-source-update")
        }
        if let message {
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("desktop-source-update-status")
        }
    }

    private var message: LocalizedStringKey? {
        if updater.status == .diverged { return "The local and remote branches have diverged." }
        switch updater.notice {
        case .updated: return "Source updated. Rebuild to run this version."
        case .checkoutChanged: return "The branch or remote commit changed."
        case .localChanges: return "Commit or stash local changes before updating."
        case .mergeRejected: return "Git could not update this checkout. Review its files and Git status."
        case .unavailable: return "Couldn’t get the update. Check the connection and try again."
        case nil: return nil
        }
    }
}

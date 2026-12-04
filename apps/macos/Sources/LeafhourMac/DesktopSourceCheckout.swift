import Foundation

struct DesktopSourceCheckout: Sendable {
    struct Branch: Equatable, Sendable {
        let reference: String
        let remote: String
        let upstream: String
        let tracking: String
        let head: String
    }

    struct Update: Equatable, Sendable {
        let branch: Branch
        let commit: String
    }

    enum Status: Equatable, Sendable {
        case current
        case available(Update)
        case diverged
    }

    enum Failure: Error, Equatable {
        case git
        case checkoutChanged
        case localChanges
        case mergeRejected
    }

    let directory: URL

    static func bundled(in bundle: Bundle = .main) -> Self? {
        #if DEBUG
        if let path = bundle.object(forInfoDictionaryKey: "LeafhourSourceCheckout") as? String,
           path.hasPrefix("/") {
            return Self(directory: URL(fileURLWithPath: path, isDirectory: true))
        }
        #endif
        return nil
    }

    func check() throws -> Status {
        guard let branch = try currentBranch() else { return .current }
        let output = try git(["ls-remote", "--exit-code", "--refs", "--", branch.remote, branch.upstream],
                             accepted: [0, 2], network: true)
        guard let commit = output.split(separator: "\n").lazy.compactMap({ line -> String? in
            let fields = line.split(separator: "\t")
            guard fields.count == 2, fields[1] == branch.upstream else { return nil }
            return String(fields[0])
        }).first, commit != branch.head else { return .current }
        guard commit.count == branch.head.count, commit.allSatisfy(\.isHexDigit) else { throw Failure.git }

        // A missing tip needs objects for the ancestry check. Fetch only that
        // commit and leave FETCH_HEAD and remote-tracking refs alone.
        if try gitStatus(["cat-file", "-e", "\(commit)^{commit}"]) != 0 {
            _ = try git(["fetch", "--no-tags", "--no-recurse-submodules", "--no-auto-maintenance",
                         "--no-write-fetch-head", "--refmap=", "--", branch.remote, commit], network: true)
        }
        if try isAncestor(branch.head, of: commit) { return .available(Update(branch: branch, commit: commit)) }
        if try isAncestor(commit, of: branch.head) { return .current }
        return .diverged
    }

    func apply(_ update: Update) throws {
        guard try currentBranch() == update.branch else { throw Failure.checkoutChanged }
        let branch = update.branch
        _ = try git(["fetch", "--no-tags", "--no-recurse-submodules", "--no-auto-maintenance",
                     "--no-write-fetch-head", "--refmap=", "--", branch.remote,
                     "\(branch.upstream):\(branch.tracking)"], network: true)
        guard try git(["rev-parse", "--verify", branch.tracking]) == update.commit else {
            throw Failure.checkoutChanged
        }
        // Untracked files can coexist with the new tree. Git rejects the
        // merge if it would overwrite any of them, including ignored files.
        guard try git(["status", "--porcelain=v1", "--untracked-files=no", "--ignore-submodules=none"]).isEmpty else {
            throw Failure.localChanges
        }
        guard try currentBranch() == update.branch else { throw Failure.checkoutChanged }
        guard try gitStatus(["merge", "--ff-only", "--no-autostash", "--no-overwrite-ignore",
                             "--", update.commit]) == 0 else { throw Failure.mergeRejected }
    }

    private func currentBranch() throws -> Branch? {
        let root = try git(["rev-parse", "--show-toplevel"])
        guard URL(fileURLWithPath: root, isDirectory: true).resolvingSymlinksInPath() ==
                directory.resolvingSymlinksInPath() else { return nil }
        let reference = try git(["symbolic-ref", "--quiet", "HEAD"], accepted: [0, 1])
        guard reference.hasPrefix("refs/heads/") else { return nil }
        let format = "%(refname)%00%(upstream:remotename)%00%(upstream:remoteref)%00%(upstream)%00%(objectname)"
        let fields = try git(["for-each-ref", "--format=\(format)", "--", reference])
            .split(separator: "\0", omittingEmptySubsequences: false)
        guard fields.count == 5, fields[0] == reference, !fields[1].isEmpty, fields[1] != ".",
              fields[2].hasPrefix("refs/heads/"), fields[3].hasPrefix("refs/remotes/"),
              !fields[4].isEmpty else { return nil }
        return Branch(reference: reference, remote: String(fields[1]), upstream: String(fields[2]),
                      tracking: String(fields[3]), head: String(fields[4]))
    }

    private func isAncestor(_ commit: String, of descendant: String) throws -> Bool {
        let status = try gitStatus(["merge-base", "--is-ancestor", commit, descendant])
        guard status == 0 || status == 1 else { throw Failure.git }
        return status == 0
    }

    private func gitStatus(_ arguments: [String]) throws -> Int32 {
        let process = try startGit(arguments, stdout: FileHandle.nullDevice)
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func git(_ arguments: [String], accepted: [Int32] = [0], network: Bool = false) throws -> String {
        if network {
            // Use a file for network output so a credential or transport child
            // cannot keep a pipe open after the Git process times out.
            let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            guard FileManager.default.createFile(atPath: output.path, contents: nil,
                                                 attributes: [.posixPermissions: 0o600]) else { throw Failure.git }
            defer { try? FileManager.default.removeItem(at: output) }
            let handle = try FileHandle(forWritingTo: output)
            defer { try? handle.close() }
            let process = try startGit(arguments, stdout: handle)
            let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(30), execute: timeout)
            process.waitUntilExit()
            timeout.cancel()
            guard process.terminationReason == .exit, accepted.contains(process.terminationStatus) else { throw Failure.git }
            return try String(contentsOf: output, encoding: .utf8).trimmingCharacters(in: .newlines)
        }

        let pipe = Pipe()
        let process = try startGit(arguments, stdout: pipe)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard accepted.contains(process.terminationStatus) else { throw Failure.git }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    private func startGit(_ arguments: [String], stdout: Any) throws -> Process {
        let process = Process()
        process.currentDirectoryURL = directory
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-c", "core.hooksPath=/dev/null"] + arguments
        var environment = ProcessInfo.processInfo.environment
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_NAMESPACE",
                    "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_REPLACE_REF_BASE"] {
            environment.removeValue(forKey: key)
        }
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_NO_LAZY_FETCH"] = "1"
        environment["GIT_NO_REPLACE_OBJECTS"] = "1"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }
}

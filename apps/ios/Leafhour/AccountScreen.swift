import SwiftUI
import LeafhourCore

struct AccountScreen: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var choosingAvatar = false
    @State private var authentication = NativeProviderAuthentication()
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var useCode = false
    @State private var working = false
    @State private var error: String?
    @State private var codeSent = false
    @State private var nextCodeAt = Date.distantPast
    @State private var signingOut = false
    var body: some View {
        NavigationStack {
            Form {
                if let account = model.account {
                    Section {
                        HStack(spacing: 16) {
                            Button { choosingAvatar = true } label: {
                                ProfileAvatarView(owner: account.id, size: 60)
                            }.buttonStyle(.plain).accessibilityLabel("更换头像").accessibilityIdentifier("account-change-avatar")
                            VStack(alignment: .leading, spacing: 5) {
                                Text(account.displayName?.isEmpty == false ? account.displayName! : "我的账号").font(.headline)
                                if let email = account.email { Text(email).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled) }
                            }
                        }.padding(.vertical, 8)
                        NavigationLink { AccountNameScreen(model: model).id(account.id) } label: {
                            LabeledContent("名称", value: account.displayName?.isEmpty == false ? account.displayName! : "设置名称")
                        }.accessibilityIdentifier("account-edit-name")
                    }
                    Section {
                        NavigationLink("隐私与 AI 服务") { AccountPrivacyScreen(cloud: model.cloud, ownerID: account.id).id(model.importAccountContext) }
                        NavigationLink("删除账号") { AccountDeletionScreen(model: model, ownerID: account.id).id(model.importAccountContext) }
                        NavigationLink("登录方式") { Form { providerRows }.navigationTitle("登录方式").navigationBarTitleDisplayMode(.inline).refreshable { await model.loadAuthenticationOptions() } }
                        NavigationLink { AccountDataScreen(model: model).id(model.importAccountContext) } label: { Text("导出数据") }
                    }
                    Section {
                        Button("退出登录", role: .destructive) { signingOut = true }
                            .disabled(model.busy || model.syncing || model.nativeAuthenticating)
                    }
                } else {
                    Section { Text("登录后同步书籍、笔记与阅读位置。").foregroundStyle(.secondary) }
                    if model.nativeAuthStatus?.providers.isEmpty == false || model.nativeAuthMessage != nil { Section { providerRows } }
                    Section {
                        TextField("邮箱", text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("leafhour-login-email")
                        if useCode {
                            TextField("邮箱验证码", text: $code).textContentType(.oneTimeCode).keyboardType(.numberPad).accessibilityIdentifier("leafhour-login-code")
                            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                                Button(codeSent ? "重新发送验证码" : "发送验证码") {
                                    working = true; error = nil
                                    Task {
                                        defer { working = false }
                                        do { try await model.cloud.requestCode(email: email.trimmingCharacters(in: .whitespacesAndNewlines)); codeSent = true; nextCodeAt = Date().addingTimeInterval(60) }
                                        catch { self.error = error.localizedDescription }
                                    }
                                }.disabled(working || email.isEmpty || timeline.date < nextCodeAt)
                            }
                            if codeSent { Text("验证码已发送，请查看邮箱。").font(.footnote).foregroundStyle(.secondary) }
                        } else { SecureField("密码", text: $password).textContentType(.password).accessibilityIdentifier("leafhour-login-password") }
                        Button(action: signIn) { HStack { Text("登录"); Spacer(); if working { ProgressView() } } }
                            .disabled(working || email.isEmpty || (useCode ? code.isEmpty : password.isEmpty)).accessibilityIdentifier("leafhour-login-submit")
                        Button(useCode ? "使用密码登录" : "使用邮箱验证码") { useCode.toggle(); error = nil }.disabled(working)
                    }.disabled(model.nativeAuthenticating)
                    Section { Text("未登录的书籍与草稿保存在本机书房。").font(.footnote).foregroundStyle(.secondary) }
                }
                Section {
                    Link("隐私政策", destination: model.cloud.baseURL.appendingPathComponent("privacy"))
                    Link("服务条款", destination: model.cloud.baseURL.appendingPathComponent("terms"))
                }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote).accessibilityIdentifier("leafhour-account-auth-error") } }
            }.accessibilityIdentifier("account-settings-form").scrollContentBackground(.hidden).background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle(model.account == nil ? "登录" : "账号").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.disabled(working || model.nativeAuthenticating) } }
                .interactiveDismissDisabled(working || model.nativeAuthenticating)
                .background(NativeAuthenticationAnchor(onWindow: authentication.setAnchor).frame(width: 0, height: 0))
                .sheet(isPresented: $choosingAvatar) { ProfileAvatarPicker(owner: model.account?.id ?? "device").id(model.account?.id ?? "device") }
                .task { await model.loadAuthenticationOptions() }
                .onChange(of: scenePhase) { _, phase in if phase == .active { authentication.checkExpiry() } }
                .onChange(of: model.account?.id) { _, _ in if authentication.isActive { Task { await model.cancelNativeAuthentication() } } }
                .confirmationDialog("退出此账号？", isPresented: $signingOut, titleVisibility: .visible) {
                    Button("退出登录", role: .destructive) { Task { await model.signOut() } }
                    Button("取消", role: .cancel) {}
                } message: { Text("此设备的书籍与草稿会保留。") }
        }
    }
    private func signIn() {
        working = true; error = nil
        Task {
            defer { working = false; password = ""; code = "" }
            do { try await model.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password, code: useCode ? code : nil); dismiss() }
            catch { self.error = error.localizedDescription }
        }
    }
    private func available(_ provider: NativeOAuthProvider) -> Bool {
        !working && !model.busy && !model.nativeAuthenticating && model.nativeAuthStatus?.available == true && model.nativeAuthStatus?.providers.contains(provider) == true
    }
    @ViewBuilder private var providerRows: some View {
        if model.account != nil {
            ForEach(model.linkedIdentities) { identity in
                LabeledContent(identity.provider == "email" ? "邮箱" : identity.provider == "apple" ? "Apple" : "Google", value: "已关联")
            }
        }
        ForEach(NativeOAuthProvider.allCases.filter { provider in
            model.nativeAuthStatus?.providers.contains(provider) == true && !model.linkedIdentities.contains { $0.provider == provider.rawValue }
        }) { provider in
            if model.account == nil && provider == .apple {
                NativeAppleAuthenticationButton(enabled: available(provider)) { begin(provider) }.frame(height: 50)
            } else {
                Button(model.account == nil ? "使用 \(provider.name) 继续" : "关联 \(provider.name)") { begin(provider) }
                    .frame(minHeight: 44).disabled(!available(provider))
                    .accessibilityIdentifier((model.account == nil ? "leafhour-login-" : "leafhour-link-") + provider.rawValue)
            }
        }
        if model.nativeAuthenticating { ProgressView("正在等待确认…") }
        if let message = model.nativeAuthMessage {
            Text(message).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("leafhour-native-auth-status")
            Button("重试") { Task { await model.loadAuthenticationOptions() } }.disabled(model.nativeAuthenticating)
        }
    }
    private func begin(_ provider: NativeOAuthProvider) {
        error = nil; let signingIn = model.account == nil
        Task {
            do { try await model.authenticate(provider: provider, browser: authentication); if signingIn { dismiss() } }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
        }
    }
}

struct AccountNameScreen: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var working = false
    @State private var error: String?
    @FocusState private var focused: Bool
    init(model: LibraryModel) {
        self.model = model
        _name = State(initialValue: model.account?.displayName ?? "")
    }
    var body: some View {
        Form {
            Section {
                TextField("名称", text: $name).textContentType(.nickname).focused($focused)
                    .submitLabel(.done).onSubmit(save).accessibilityIdentifier("account-name-field")
            } footer: { Text("最多 80 个字符。") }
            if let error { Text(error).foregroundStyle(.red).accessibilityAddTraits(.updatesFrequently) }
        }.navigationTitle("名称").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(working || name.count > 80).accessibilityIdentifier("account-name-save") } }
            .disabled(working)
            .task { focused = true }
    }
    private func save() {
        guard !working, let account = model.account else { return }
        working = true; error = nil
        Task {
            defer { working = false }
            do {
                try await model.saveDisplayName(name.trimmingCharacters(in: .whitespacesAndNewlines))
                guard model.account?.id == account.id else { return }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct AccountRecordsScreen: View {
    @Bindable var model: LibraryModel
    @State private var selection = 0
    @State private var query = ""
    @State private var includeUnstarted = false
    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var notebookBooks: [AccountRecordsPresentation.Book] { AccountRecordsPresentation.notebookBooks(model.notebookEntries, query: query) }
    private var readingBooks: [CloudJSON] { AccountRecordsPresentation.readingBooks(model.summary, query: query, includeUnstarted: includeUnstarted) }
    var body: some View {
        List {
            Picker("记录类型", selection: $selection) { Text("我的笔记").tag(0); Text("阅读记录").tag(1) }.pickerStyle(.segmented)
            if selection == 0 {
                Text(model.notebookCursor == nil ? "只搜索此页已载入的书名、作者、笔记与引用。" : "只搜索已载入的书名、作者、笔记与引用；还有记录未读取，可继续载入。")
                    .font(.footnote).foregroundStyle(.secondary)
                AccountRecordsStatus(state: model.notebookState, title: "笔记") { Task { await model.loadAccountRecords() } }
                if notebookBooks.isEmpty { notebookEmptyState }
                ForEach(notebookBooks) { book in
                    Section(book.title) {
                        ForEach(book.rows) { note in
                            VStack(alignment: .leading, spacing: 9) {
                                Text(note.attribution).font(.caption).foregroundStyle(Color.leafInk)
                                Text(note.text).font(.body).textSelection(.enabled)
                                if !note.quote.isEmpty {
                                    Text(note.quoteAttribution + " · " + note.quote).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                            }.padding(.vertical, 5)
                        }
                    }
                }
                if model.notebookCursor != nil {
                    Button("载入更多记录") { Task { await model.loadAccountRecords(more: true) } }
                        .frame(minHeight: 44).disabled(model.notebookState.isLoading)
                }
            } else {
                Text("搜索此页已载入的书名与作者。默认按已记录的真实阅读时长排序。").font(.footnote).foregroundStyle(.secondary)
                AccountRecordsStatus(state: model.summaryState, title: "阅读记录") { Task { await model.loadAccountRecords() } }
                if model.summary != .null {
                    Section("阅读概况") {
                        LabeledContent("累计阅读", value: duration(model.summary["allTime"]["durationSeconds"].number ?? 0))
                        LabeledContent("有阅读的天数", value: "\(Int(model.summary["allTime"]["readingDays"].number ?? 0)) 天")
                        Text("只统计实际记录的阅读时段；阅读时长不代表已经掌握。").font(.footnote).foregroundStyle(.secondary)
                    }
                    if model.summary["books"].array.contains(where: { ($0["durationSeconds"].number ?? 0) == 0 }) {
                        Toggle("包括尚未开始阅读的书", isOn: $includeUnstarted)
                    }
                    if readingBooks.isEmpty {
                        ContentUnavailableView(search.isEmpty ? "暂无已记录时长的书" : "已载入内容中没有匹配的书", systemImage: "book", description: Text(search.isEmpty ? "有实际阅读时段的书会显示在这里，也可以选择包括尚未开始的书。" : "只搜索当前已载入的书名与作者。"))
                    } else {
                        Section(includeUnstarted ? "按书查看" : "已记录的阅读 · 按时长排序") {
                            ForEach(Array(readingBooks.enumerated()), id: \.offset) { _, book in
                                let seconds = book["durationSeconds"].number ?? 0
                                LabeledContent(CloudShelfBook.title(book["title"]), value: seconds > 0 ? duration(seconds) : "尚未开始")
                            }
                        }
                    }
                }
            }
        }.navigationTitle("我的记录").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: selection == 0 ? "搜索已载入的书与笔记" : "搜索已载入的书名")
            .task(id: model.account?.id) { await model.loadAccountRecords() }
            .refreshable { await model.loadAccountRecords() }
    }
    @ViewBuilder private var notebookEmptyState: some View {
        if !search.isEmpty && (model.notebookState.hasSnapshot || !model.notebookEntries.isEmpty) {
            ContentUnavailableView("已载入内容中没有匹配的笔记", systemImage: "magnifyingglass", description: Text(model.notebookCursor == nil ? "可以换个书名或笔记关键词。" : "还有记录未读取，可以继续载入后再查找。"))
        } else if model.notebookCursor != nil && (model.notebookState.hasSnapshot || !model.notebookEntries.isEmpty) {
            Text("已载入的页面暂无笔记，还有记录未读取，可以继续载入。").font(.subheadline).foregroundStyle(.secondary)
        } else if model.notebookState == .ready {
            ContentUnavailableView("还没有笔记", systemImage: "square.and.pencil", description: Text("网页与 iOS 的个人笔记会保存在同一间书房。书中有笔记或问题后会显示在这里。"))
        } else if case .cached = model.notebookState {
            Text("此前载入的记录中暂无可显示笔记。联网后可重新核对书房记录。").font(.subheadline).foregroundStyle(.secondary)
        } else if case .partial = model.notebookState {
            Text("当前已读取的内容中暂无可显示笔记，仍有部分记录待核对。").font(.subheadline).foregroundStyle(.secondary)
        }
    }
    private func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0 秒" }
        if seconds < 1 { return "少于 1 秒" }
        if seconds < 60 { return "\(Int(seconds)) 秒" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟" }
        return "\(Int(seconds / 3600)) 小时 \(Int(seconds.truncatingRemainder(dividingBy: 3600) / 60)) 分钟"
    }
}

struct AccountRecordsStatus: View {
    let state: AccountRecordsState
    let title: String
    let retry: () -> Void
    var body: some View {
        switch state {
        case .idle, .loading:
            ProgressView("正在读取" + title + "…")
        case .ready:
            EmptyView()
        case .partial(let message), .cached(let message), .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                Label(statusTitle, systemImage: statusIcon).font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                Button("重新读取" + title, systemImage: "arrow.clockwise", action: retry).frame(minHeight: 44)
            }.padding(.vertical, 5)
        }
    }
    private var statusTitle: String {
        switch state {
        case .failed: "暂时无法读取" + title
        case .partial: "部分内容暂未更新"
        default: "保留此前载入的记录"
        }
    }
    private var statusIcon: String {
        if case .cached = state { "clock.arrow.circlepath" } else { "exclamationmark.circle" }
    }
}

/// A read-only view of loaded records; filtering never edits the account snapshot.
enum AccountRecordsPresentation {
    enum Kind { case note, question }
    struct Row: Identifiable {
        let id: String
        let value: CloudJSON
        let kind: Kind
        var text: String { value["text"].string ?? "" }
        var attribution: String {
            if value["origin"].string == "assistant" { return "AI 内容" }
            guard value["origin"].string == "user" else { return kind == .note ? "笔记 · 来源未标注" : "问题 · 来源未标注" }
            if kind == .note { return "我的笔记" }
            return value["status"].string == "open" ? "我的提问 · 未完成" : "我的提问"
        }
        var quote: String {
            value["quote"].string ?? value["parts"].array.compactMap { $0["text"].string }.joined(separator: "\n\n")
        }
        var quoteAttribution: String {
            switch value["quoteOrigin"].string {
            case "original": "作者原文"
            case "translation": "译文引用"
            default: "引用 · 来源未标注"
            }
        }
    }
    struct Book: Identifiable {
        let id: String
        let title: String
        let rows: [Row]
    }
    static func notebookBooks(_ entries: [CloudJSON], query: String = "") -> [Book] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.enumerated().compactMap { index, entry -> Book? in
            let title = CloudShelfBook.title(entry["book"]["title"])
            let bookMatches = query.isEmpty || matches(title, query) || matches(entry["book"]["author"].string ?? "", query)
            let rows = [(Kind.note, entry["records"]["comments"].array), (Kind.question, entry["records"]["questions"].array)].flatMap { kind, values -> [Row] in
                values.enumerated().compactMap { offset, value -> Row? in
                    guard value["deletedAt"] == .null, let text = value["text"].string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                    let row = Row(id: (kind == .note ? "note:" : "question:") + (value["id"].string ?? String(offset)), value: value, kind: kind)
                    return bookMatches || matches(text, query) || matches(row.quote, query) ? row : nil
                }
            }
            guard !rows.isEmpty else { return nil }
            return Book(id: entry["book"]["bookId"].string ?? String(index), title: title, rows: rows)
        }
    }
    static func readingBooks(_ summary: CloudJSON, query: String = "", includeUnstarted: Bool = false) -> [CloudJSON] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return summary["books"].array.filter { book in
            let seconds = book["durationSeconds"].number ?? 0
            guard seconds.isFinite, seconds >= 0, includeUnstarted || seconds > 0 else { return false }
            return query.isEmpty || matches(CloudShelfBook.title(book["title"]), query) || matches(book["author"].string ?? "", query)
        }.sorted { first, second in
            let a = first["durationSeconds"].number ?? 0, b = second["durationSeconds"].number ?? 0
            if a != b { return a > b }
            let order = CloudShelfBook.title(first["title"]).localizedStandardCompare(CloudShelfBook.title(second["title"]))
            return order == .orderedSame ? (first["bookId"].string ?? "") < (second["bookId"].string ?? "") : order == .orderedAscending
        }
    }
    private static func matches(_ source: String, _ query: String) -> Bool {
        source.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}


struct AccountPrivacyScreen: View {
    let cloud: CloudLibraryClient
    let ownerID: String
    @State private var snapshot: AccountPrivacy?
    @State private var grants = AccountPrivacy.Grants()
    @State private var working = false
    @State private var message: String?
    var body: some View {
        Form {
            Section {
                Text("使用前请分别选择。关闭后停止新的云端处理；本机阅读、已有记录与导出仍可使用。Leafhour 不用私人内容训练模型。")
                Toggle("阅读 AI", isOn: $grants.readingAI)
                Text("发送你提交的消息、引用、阅读前导的书目信息与开篇取样，或开启翻译时的有限段落，交由配置的模型服务（如 DeepSeek）处理。新书自动封面会将书名、作者发给豆包 Seedream；明确要求插图时会发送场景提示词，普通对话不会自动生成插图。需要识别 PDF 页面时，页面内容会交由配置的 PaddleOCR 服务处理。不会因此授权私人笔记。")
                Toggle("云端朗读", isOn: $grants.speech)
                Text("将选中朗读的文字发送给配置的 ElevenLabs、MiniMax、Qwen 或 Google Gemini 等语音服务。系统本机朗读不需要此授权。")
                Toggle("语音转录", isOn: $grants.transcription)
                Text("将录音发送给配置的转录服务（如豆包）；Apple 识别在本机完成；设备不支持时保留录音，不自动改用 Apple 网络识别。录音与转录可随消息发送。")
            } footer: { Text("供应商的保存与处理规则见其政策；Leafhour 尚不能确认各服务备份的删除期限。三个选项互不代替，默认全部关闭。") }
            .disabled(snapshot == nil || working || snapshot?.deletion != nil)
            Section {
                Button("保存我的选择") { save() }.disabled(snapshot == nil || working || snapshot?.deletion != nil)
                if working { ProgressView() }
                if snapshot?.deletion != nil { Text("账号删除申请待处理，不能开启新的 AI 工作。") }
                if let message { Text(message).textSelection(.enabled) }
            }
            Section {
                Link("隐私政策", destination: cloud.baseURL.appendingPathComponent("privacy"))
                Link("服务条款", destination: cloud.baseURL.appendingPathComponent("terms"))
            }
        }.navigationTitle("隐私与 AI 服务").navigationBarTitleDisplayMode(.inline)
        .task(id: ownerID) { await load() }
    }
    private func load() async {
        snapshot = nil; grants = .init(); message = nil
        do {
            let value = try await cloud.accountPrivacy(ownerID: ownerID)
            guard await cloud.activeAccount()?.id == ownerID else { return }
            snapshot = value; grants = value.revision == AccountPrivacy.currentRevision ? value.grants : .init()
        } catch { if await cloud.activeAccount()?.id == ownerID { message = error.localizedDescription } }
    }
    private func save() {
        working = true; message = nil
        guard let expectedVersion = snapshot?.stateVersion else { working = false; return }
        let choice = grants
        Task {
            defer { working = false }
            do {
                let value = try await cloud.saveAccountPrivacy(choice, stateVersion: expectedVersion, ownerID: ownerID)
                guard await cloud.activeAccount()?.id == ownerID else { return }
                snapshot = value; grants = value.grants; message = "选择已保存。"
            } catch {
                guard await cloud.activeAccount()?.id == ownerID else { return }
                if (error as? CloudRequestError)?.status == 409 {
                    await load()
                    guard await cloud.activeAccount()?.id == ownerID else { return }
                    message = "选择已在其他位置更新，已重新读取。请核对后再保存，不会自动覆盖。"
                } else { message = error.localizedDescription }
            }
        }
    }
}

struct AccountDeletionScreen: View {
    @Bindable var model: LibraryModel
    let ownerID: String
    @State private var receipt: AccountDeletionReceipt?
    @State private var loaded = false
    @State private var working = false
    @State private var confirming = false
    @State private var message: String?
    var body: some View {
        Form {
            Section("删除前") {
                Text("申请由人工处理，目标在收到申请后 30 天内完成。完成删除后无法恢复账号、书房与阅读记录。提交申请不等于数据已经删除。")
                Text("请先导出需要保留的数据。删除账号不会自动取消 Apple 或其他渠道的订阅，请另行前往购买渠道取消。供应商备份的删除时间可能不同。")
                NavigationLink("先导出我的数据") { AccountDataScreen(model: model).id(model.importAccountContext) }
                Link("管理 Apple 订阅", destination: URL(string: "https://apps.apple.com/account/subscriptions")!)
            }
            if let receipt {
                Section("删除申请已收到 · 待人工处理") {
                    LabeledContent("申请编号", value: receipt.requestId)
                    LabeledContent("提交时间", value: receipt.requestedAt)
                    LabeledContent("目标完成时间", value: receipt.completeBy)
                    Text("保留此回执。你仍可查看状态、阅读已有内容并导出；新的云端 AI 工作已暂停。")
                }.textSelection(.enabled)
            } else {
                Button("申请删除账号", role: .destructive) { confirming = true }.disabled(!loaded || working || model.account?.id != ownerID)
            }
            if working { ProgressView() }
            if let message { Text(message).foregroundStyle(.secondary) }
        }.navigationTitle("删除账号").navigationBarTitleDisplayMode(.inline)
        .task(id: model.importAccountContext) {
            receipt = nil; loaded = false
            guard model.account?.id == ownerID else { return }
            do {
                let value = try await model.cloud.accountPrivacy(ownerID: ownerID)
                guard model.account?.id == ownerID else { return }
                receipt = value.deletion; loaded = true
            } catch { if model.account?.id == ownerID { message = error.localizedDescription } }
        }
        .confirmationDialog("确认申请删除此账号？", isPresented: $confirming, titleVisibility: .visible) {
            Button("提交删除申请", role: .destructive) { submit() }
            Button("取消", role: .cancel) {}
        } message: { Text("请确认已完成导出。申请将在 30 天内由人工处理，完成后无法恢复。") }
    }
    private func submit() {
        guard model.account?.id == ownerID, !working else { return }
        working = true; message = nil
        Task {
            defer { working = false }
            do {
                let value = try await model.cloud.requestAccountDeletion(ownerID: ownerID)
                guard model.account?.id == ownerID else { return }
                receipt = value
            } catch { if model.account?.id == ownerID { message = error.localizedDescription } }
        }
    }
}

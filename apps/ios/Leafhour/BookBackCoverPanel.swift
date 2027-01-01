import SwiftUI
import LeafhourCore

struct JacketCopy: Equatable {
    let language: InterfaceLanguage
    func callAsFunction(_ zh: String, _ en: String, _ ja: String) -> String {
        switch language { case .chinese: zh; case .english: en; case .japanese: ja }
    }

    func label(_ place: BookBackCover.Place) -> String {
        guard let number = place.paragraph else { return "p. \(place.chapterNumber)" }
        let chapter = place.chapterTitle.isEmpty ? "§ \(place.chapterNumber)" : place.chapterTitle
        return chapter + "  ·  " + self("第 \(number) 段", "¶ \(number)", "第 \(number) 段落")
    }
}

struct BookBackCoverPanel: View {
    let item: LibraryShelfItem
    @Bindable var model: LibraryModel
    let otherSharing: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var cover = BookBackCover()
    @State private var saved = BookBackCover()
    @State private var places: [BookBackCover.Place] = []
    @State private var notes: [ReaderNote] = []
    @State private var tint: Color?
    @State private var proof: UIImage?
    @State private var printed: JacketImprint?
    @State private var contextID: UUID?
    @State private var failedContextID: UUID?
    @State private var saving = false
    @State private var error: String?
    @State private var activity: NativeActivityItems?
    @State private var discarding = false
    @State private var choosingNote = false
    @FocusState private var editing: Bool

    private var copy: JacketCopy { JacketCopy(language: .current()) }
    private var edition: BookBackCover.Edition? {
        if let book = item.local { return .init(book: book) }
        if let book = item.cloud { return .init(cloudID: book.id, contentVersion: book.contentVersion) }
        return nil
    }
    private var current: Bool { contextID == model.importAccountContext }
    private var canShare: Bool { !overLimit && printed == imprint && proof != nil }
    private var overLimit: Bool { cover.thought.count > 300 || cover.thought.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count > 12 }
    private var printedPlaces: [String] {
        cover.anchors.compactMap { id in places.first(where: { $0.id == id }).map(copy.label) }
    }
    private var imprint: JacketImprint {
        JacketImprint(title: item.displayTitle, author: item.displayAuthor, thought: cover.thought,
                      places: printedPlaces, finished: item.readingStatus == .finished && !item.hasCloudUpdate ? item.cloud?.journey?.finishedAt : nil,
                      tint: tint ?? BookBinding.cloth(item.displayTitle), copy: copy)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if current {
                        if let proof {
                            Image(uiImage: proof).resizable().scaledToFit()
                                .frame(maxWidth: 396).frame(maxWidth: .infinity)
                                .accessibilityLabel(([item.displayTitle, item.displayAuthor, cover.thought] + printedPlaces).joined(separator: "\n"))
                                .accessibilityIdentifier("back-cover-preview")
                        }
                        editor
                    } else if error == nil { ProgressView().frame(maxWidth: .infinity) }
                    if let error { Text(error).font(.callout).foregroundStyle(.red) }
                    if current || failedContextID == model.importAccountContext {
                        Button(action: otherSharing) {
                            Text(copy("其他分享方式", "Other sharing options", "ほかの共有方法")).font(.subheadline).frame(minHeight: 44)
                        }.disabled(saved != cover)
                    }
                }
                .padding(22).frame(maxWidth: 580).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.shelfPaper.ignoresSafeArea())
            .navigationTitle(copy("我的封底", "My back cover", "私の裏表紙"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭")) { if saved != cover { discarding = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存")) { Task { await save(sharing: false) } }
                        .disabled(!current || saved == cover || overLimit).accessibilityIdentifier("back-cover-save")
                }
                ToolbarItem(placement: .keyboard) { Button(L("完成")) { editing = false } }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if current && !editing {
                    Button { Task { await save(sharing: true) } } label: {
                        Label(copy("分享封底", "Share back cover", "裏表紙を共有"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Color.leafFill, in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(.white)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20).padding(.vertical, 8)
                    .background(Color.shelfPaper.ignoresSafeArea(edges: .bottom))
                    .disabled(!canShare).accessibilityIdentifier("back-cover-share")
                }
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saved != cover || saving)
        .confirmationDialog(copy("放弃这次修改？", "Discard changes?", "変更を破棄しますか？"), isPresented: $discarding) {
            Button(copy("放弃修改", "Discard", "破棄する"), role: .destructive) { dismiss() }
        }
        .sheet(isPresented: $choosingNote) {
            NavigationStack {
                List(notes) { note in
                    Button {
                        cover.thought = note.body
                        choosingNote = false
                    } label: {
                        Text(verbatim: note.body).foregroundStyle(.primary)
                    }
                }.navigationTitle(copy("用这条笔记替换感想", "Replace thought with a note", "感想をメモに置き換える"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button(L("取消")) { choosingNote = false } }
            }
        }
        .sheet(item: $activity) { selection in
            NativeActivitySheet(selection: selection) { _, issue in
                if issue != nil { error = copy("分享失败，请重试。", "Could not share. Try again.", "共有できませんでした。") }
            }
        }
        .onChange(of: model.importAccountContext) { _, _ in activity = nil; choosingNote = false; dismiss() }
        .task { await load() }
        .task(id: current && !overLimit ? imprint : nil) {
            guard current, !overLimit else { printed = nil; return }
            let snapshot = imprint
            if editing {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            }
            guard !Task.isCancelled, snapshot == imprint else { return }
            proof = snapshot.render(locale: locale)
            printed = snapshot
            if proof == nil { error = copy("无法生成预览。", "Preview unavailable.", "プレビューを作成できません。") }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(copy("读完后，我想留下……", "What stayed with me…", "読み終えて心に残ったこと…"),
                      text: $cover.thought, axis: .vertical)
                .focused($editing).lineLimit(2...8).font(.system(.body, design: .serif))
                .accessibilityIdentifier("back-cover-thought")
            if overLimit {
                Text(copy("封底最多容纳 300 个字、12 行。", "Use up to 300 characters and 12 lines.", "300字、12行以内で入力してください。"))
                    .font(.footnote).foregroundStyle(.red)
            }
            if !notes.isEmpty {
                Button(copy("从我的笔记选取", "Choose from my notes", "メモから選ぶ")) { choosingNote = true }.frame(minHeight: 44)
            }
            Divider()
            if !places.isEmpty {
                DisclosureGroup(copy("印上阅读位置", "Print reading locations", "読んだ箇所を印刷")) {
                    LazyVStack(spacing: 0) {
                        ForEach(places) { place in
                            let selected = cover.anchors.contains(place.id)
                            Button {
                                if selected { cover.anchors.removeAll { $0 == place.id } }
                                else { cover.anchors.append(place.id) }
                            } label: {
                                HStack {
                                    Text(copy.label(place)).multilineTextAlignment(.leading)
                                    Spacer()
                                    if selected { Image(systemName: "checkmark") }
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .disabled(!selected && cover.anchors.count >= 3)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }.frame(minHeight: 44).accessibilityIdentifier("back-cover-locations")
            }
            if printedPlaces.count != cover.anchors.count {
                Text(copy("未核对的位置不会印出。", "Unverified locations are omitted.", "未確認の箇所は印刷されません。"))
                Button(copy("移除未核对的位置", "Remove unverified locations", "未確認の箇所を削除")) {
                    cover.anchors = cover.anchors.filter { id in places.contains { $0.id == id } }
                }
            }
            Text(copy("封底保存在这台设备上。分享时只发送预览中的图片。", "Saved on this device. Only the preview image is shared.", "この端末に保存され、プレビュー画像のみ共有されます。"))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func load() async {
        let marker = model.importAccountContext
        do {
            guard let library = model.library, let edition else { throw CocoaError(.fileReadUnknown) }
            let existing = try await library.backCover(for: edition)
            if let book = item.local {
                let state = try await library.backCoverState(for: book)
                let available = await Task.detached(priority: .userInitiated) {
                    BookBackCover.places(book: book, state: state, selected: existing.anchors)
                }.value
                places = available
                notes = state.notes.filter { !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            }
            guard marker == model.importAccountContext, !Task.isCancelled else { return }
            saved = existing
            cover = existing
            contextID = marker
            if let art = await model.coverResource(item).load() { tint = Self.printColor(art) }
        } catch {
            guard marker == model.importAccountContext, !Task.isCancelled else { return }
            failedContextID = marker
            self.error = copy("无法读取封底，请重新打开。", "Could not load the back cover.", "裏表紙を読み込めません。")
        }
    }

    @MainActor private func save(sharing: Bool) async {
        guard current, let library = model.library, let edition, !saving, !overLimit else { return }
        saving = true
        defer { saving = false }
        editing = false
        error = nil
        do {
            let snapshot = cover
            if snapshot != saved { try await library.saveBackCover(snapshot, for: edition) }
            guard current, !Task.isCancelled else { return }
            saved = snapshot
            if sharing {
                guard canShare, let image = proof else { throw CocoaError(.fileWriteUnknown) }
                activity = NativeActivityItems(values: [image])
            } else { dismiss() }
        } catch {
            self.error = copy("封底未能保存或导出，请重试。", "Could not save or export the cover.", "保存または書き出しに失敗しました。")
        }
    }

    private static func printColor(_ image: UIImage) -> Color? {
        guard let source = image.cgImage else { return nil }
        guard let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let pixel = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return Color(red: Double(pixel[0]) / 680, green: Double(pixel[1]) / 680, blue: Double(pixel[2]) / 680)
    }
}

/// The export boundary has no access to the book package, notes, URLs or account.
struct JacketImprint: View, Equatable {
    let title: String
    let author: String
    let thought: String
    let places: [String]
    let finished: Date?
    let tint: Color
    let copy: JacketCopy

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title).font(.system(size: 19, weight: .medium, design: .serif)).lineLimit(4)
            if !author.isEmpty { Text(verbatim: author).font(.system(size: 12)).lineLimit(3).padding(.top, 6) }
            Rectangle().frame(width: 27, height: 1).padding(.top, 22)
            Spacer(minLength: 46)
            Text(verbatim: thought).font(.system(size: thought.count > 100 ? 17 : 22, design: .serif))
                .lineSpacing(8).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 52)
            ForEach(places.indices, id: \.self) { index in
                Text(verbatim: places[index]).lineLimit(3).truncationMode(.middle).font(.system(size: 13, design: .serif)).padding(.bottom, 8)
            }
            Rectangle().opacity(0.38).frame(height: 0.65).padding(.vertical, 13)
            HStack(alignment: .firstTextBaseline) {
                Text("Leafhour").font(.system(size: 15, design: .serif)).italic()
                Spacer()
                if let finished {
                    Text(finished, style: .date)
                    Text(copy("读毕", "Finished", "読了"))
                }
            }.font(.system(size: 11))
        }
        .foregroundStyle(Color.readingPaper)
        .padding(.leading, 28).padding(.trailing, 36).padding(.vertical, 32)
        .frame(maxWidth: .infinity, minHeight: 480, alignment: .leading)
        .background(tint)
    }

    @MainActor func render(locale: Locale) -> UIImage? {
        let sheet = self.environment(\.locale, locale)
            .frame(width: 352).fixedSize(horizontal: false, vertical: true)
            .modifier(BookBinding(depth: 6, spineOnRight: true, hardback: true))
            .padding(.horizontal, 22).padding(.vertical, 28)
            .background(Color(red: 0.958, green: 0.949, blue: 0.92))
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 3
        return renderer.uiImage
    }
}

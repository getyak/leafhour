import SwiftUI
import PDFKit
import LeafhourCore

struct BookFeedInterpretation: View {
    let card: BookFeedCard
    let related: BookFeedCard?
    let language: InterfaceLanguage
    let onRelated: () -> Void
    let source: BookFeedSourceScreen

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(card.title(language)).font(BookFeedType.heading(language))
                    .accessibilityAddTraits(.isHeader)
                Text(card.explanation(language)).font(.title3).lineSpacing(5)
                NavigationLink { source } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "book").foregroundStyle(Color.leafInk)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(copy("看原文", "Read the source")).font(.headline).foregroundStyle(.primary)
                            Text(BookFeedEditorial.sourceLabel(language)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                    }.padding(14)
                        .frame(minHeight: 44)
                        .background(Color.leafInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                }.accessibilityIdentifier("book-feed-detail-source")
                VStack(alignment: .leading, spacing: 9) {
                    Text(copy("再想一层", "A closer look")).font(.headline).accessibilityAddTraits(.isHeader)
                    Text(card.distinction(language)).font(.body).lineSpacing(4)
                }
                if let related {
                    Divider()
                    Button(action: onRelated) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(copy("接着看", "Read next")).font(.caption).foregroundStyle(.secondary)
                            Label(related.title(language), systemImage: "arrow.up.right")
                                .font(.subheadline.weight(.semibold))
                        }.frame(minHeight: 44, alignment: .leading)
                    }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
                }
                if let link = URL(string: BookFeedEditorial.authorEssay) {
                    Link(copy("卡斯对这本书的阐释", "Carse's essay about the book"), destination: link)
                        .font(.footnote).foregroundStyle(Color.leafInk).frame(minHeight: 44)
                }
                Text(copy("解读与情景由 Leafhour 编写。", "Interpretation and scenarios by Leafhour."))
                    .font(.footnote).foregroundStyle(.secondary)
            }.frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 24).padding(.vertical, 18)
                .frame(maxWidth: .infinity)
        }
        .background(Color.shelfPaper.ignoresSafeArea())
        .navigationTitle(copy("深入理解", "Explore the idea"))
    }

    private func copy(_ chinese: String, _ english: String) -> String { BookFeedText(chinese, english)(language) }
}

struct BookFeedSourceScreen: View {
    let source: BookFeedSource
    let language: InterfaceLanguage
    let original: () async -> URL?
    let onContinue: () -> Void
    @State private var page: PDFDocument?
    @State private var loading = true
    @State private var reload = 0

    var body: some View {
        VStack(spacing: 0) {
            if let excerpt = source.excerpt {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        credit
                        Text(verbatim: excerpt)
                            .font(.system(.title3, design: .serif)).lineSpacing(6).textSelection(.enabled)
                            .accessibilityIdentifier("book-feed-source-text")
                    }.frame(maxWidth: 560, alignment: .leading)
                        .padding(24).frame(maxWidth: .infinity)
                }
            } else if let page {
                credit.padding(.horizontal, 24).padding(.vertical, 14)
                BookFeedPDFPage(document: page).accessibilityIdentifier("book-feed-source-pdf")
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label(copy("原文暂不可用", "Source unavailable"), systemImage: "book.closed")
                } description: {
                    Text(copy("确认书籍文件可用后再试。", "Check that your copy of the book is available and try again."))
                } actions: {
                    Button(copy("重试", "Retry")) { reload += 1 }
                }
            }
            if source.excerpt != nil || page != nil {
                Button(action: onContinue) {
                    Label(copy("从这里继续", "Continue from here"), systemImage: "arrow.right")
                        .frame(maxWidth: .infinity, minHeight: 45)
                }.buttonStyle(BookFeedActionStyle())
                    .accessibilityIdentifier("book-feed-continue")
                    .padding(.horizontal, 24).padding(.vertical, 10)
            }
        }
        .background(Color.shelfPaper.ignoresSafeArea())
        .navigationTitle(copy("核对原文", "Check the source"))
        .task(id: reload) {
            guard source.excerpt == nil, let index = source.pdfPageIndex else { loading = false; return }
            loading = true
            defer { loading = false }
            guard let url = await original(), !Task.isCancelled,
                  let document = PDFDocument(url: url), let sourcePage = document.page(at: index),
                  let copy = sourcePage.copy() as? PDFPage else { return }
            let preview = PDFDocument()
            preview.insert(copy, at: 0)
            page = preview
        }
    }

    private var credit: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(copy("作者原文", "Original text")).font(.caption.weight(.semibold)).foregroundStyle(Color.leafInk)
            Text(BookFeedEditorial.title(language)).font(.headline)
            Text(copy("James P. Carse · 开篇 §1", "James P. Carse · Opening §1")).font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func copy(_ chinese: String, _ english: String) -> String { BookFeedText(chinese, english)(language) }
}

private struct BookFeedPDFPage: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePage
        view.autoScales = true
        view.backgroundColor = .clear
        view.document = document
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}

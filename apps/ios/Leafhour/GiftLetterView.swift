import SwiftUI
import UniformTypeIdentifiers
import LeafhourCore

extension Color {
    static let giftBackdrop = giftColor(day: 0xecefe5, night: 0x18241e)
    static let giftPaper = giftColor(day: 0xf7f4e7, night: 0x2c382c)
    static let giftWritingPaper = giftColor(day: 0xf5f2e3, night: 0x2b372c)
    static let giftEnvelope = giftColor(day: 0xe9e6d5, night: 0x33402f)
    static let giftInk = giftColor(day: 0x29463c, night: 0xe5eadb)
    static let giftMuted = giftColor(day: 0x536557, night: 0xb1c0a7)
    static let giftAccent = giftColor(day: 0x385b48, night: 0xb3caa0)
    static let giftActionText = giftColor(day: 0xfaf8ed, night: 0x1b2b1e)

    private static func giftColor(day: UInt32, night: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255,
                           blue: Double(value & 255) / 255, alpha: 1)
        })
    }
}

struct GiftLetterView<Actions: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @AccessibilityFocusState private var letterFocused: Bool
    @Binding var opened: Bool

    let title: String
    let author: String
    let description: String
    let recipient: String
    let sender: String
    let message: String
    let date: Date?
    let quote: BookGiftQuote?
    var cover: BookCoverResource? = nil
    let openIdentifier: String
    @ViewBuilder var actions: Actions

    private var handwriting: Font {
        locale.language.languageCode?.identifier == "zh"
            ? .custom("LXGWWenKaiLite-Regular", size: 21, relativeTo: .title3)
            : .system(.title3, design: .serif)
    }

    var body: some View {
        VStack(spacing: 14) {
            if opened {
                GiftLetterPaper {
                    HStack {
                        Text("Leafhour").font(.system(.subheadline, design: .serif)).tracking(2)
                        Spacer()
                        Button { setOpen(false) } label: {
                            Image(systemName: "envelope")
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(L("合上赠书信"))
                    }.foregroundStyle(Color.giftMuted)
                    Divider()
                    Text(L("致 \(recipient.isEmpty ? L("你") : recipient)")).font(handwriting)
                        .accessibilityFocused($letterFocused)
                    if !message.isEmpty {
                        Text(verbatim: message).font(handwriting).lineSpacing(6)
                            .textSelection(.enabled)
                    }
                    if let quote { GiftQuoteBlock(quote: quote).padding(.top, 4) }
                    book
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(verbatim: sender).font(handwriting)
                        if let date { Text(date, style: .date).font(.caption).foregroundStyle(Color.giftMuted) }
                    }.frame(maxWidth: .infinity, alignment: .trailing).padding(.vertical, 5)
                    Divider()
                    actions
                }.transition(.move(edge: .top).combined(with: .opacity))
            } else {
                Text(L("\(sender) 寄来了一封书信")).font(handwriting).foregroundStyle(Color.giftMuted)
                    .multilineTextAlignment(.center)
                GiftEnvelope(recipient: recipient, sender: sender, date: date) {
                    Button { setOpen(true) } label: {
                        VStack(spacing: 8) {
                            GiftWaxSeal()
                            Text(L("拆开赠书信")).font(.caption.weight(.medium))
                        }.padding(3).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier(openIdentifier)
                }
                .transition(.opacity.combined(with: .offset(y: 24)))
            }
        }
        .foregroundStyle(Color.giftInk)
        .onChange(of: opened) { _, value in letterFocused = value }
    }

    private var book: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                bookCover
                bookDetails.frame(minWidth: 130, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 12) { bookCover; bookDetails }
        }.padding(.vertical, 12)
    }

    private var bookCover: some View {
        ShelfBookCover(title: title, author: author, compact: true, resource: cover)
            .frame(width: 83, height: 119)
            .rotationEffect(.degrees(-1.5))
            .shadow(color: .black.opacity(0.16), radius: 5, x: 1, y: 3)
            .accessibilityHidden(true)
    }

    private var bookDetails: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("这本书送给你")).font(.caption).foregroundStyle(Color.giftMuted)
            Text(verbatim: title).font(.system(.title2, design: .serif))
                .accessibilityAddTraits(.isHeader).fixedSize(horizontal: false, vertical: true)
            if !author.isEmpty { Text(verbatim: author).font(.subheadline).foregroundStyle(Color.giftMuted) }
            if !description.isEmpty {
                Text(verbatim: description).font(.footnote).foregroundStyle(Color.giftMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func setOpen(_ value: Bool) {
        if reduceMotion { opened = value }
        else { withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { opened = value } }
    }
}

struct GiftEnvelope<Seal: View>: View {
    let recipient: String
    let sender: String
    let date: Date?
    @ViewBuilder var seal: Seal

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Leafhour").font(.system(.subheadline, design: .serif))
                    if let date { Text(date, style: .date).font(.caption2) }
                }.padding(8)
                    .overlay { Capsule().strokeBorder(Color.giftMuted.opacity(0.44)) }
                    .rotationEffect(.degrees(-9))
                Spacer()
                VStack(spacing: 2) {
                    LeafhourLetterMark().stroke(style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                        .frame(width: 28, height: 30)
                }.padding(7)
                    .background(GiftPaperSurface(color: .giftPaper))
                    .overlay { Rectangle().strokeBorder(Color.giftMuted.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 2])) }
                    .rotationEffect(.degrees(4)).accessibilityHidden(true)
            }.foregroundStyle(Color.giftMuted)
            Spacer(minLength: 40)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 12) {
                    address.frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
                    seal
                }
                VStack(alignment: .leading, spacing: 12) { address; seal }
            }
        }
        .padding(.horizontal, 21).padding(.vertical, 24)
        .foregroundStyle(Color.giftInk)
        .frame(maxWidth: .infinity)
        .background { envelopePaper }
        .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Color.giftMuted.opacity(0.17)) }
        .rotationEffect(.degrees(-0.7))
        .shadow(color: Color.giftInk.opacity(0.22), radius: 11, x: 1, y: 6)
    }

    private var envelopePaper: some View {
        GiftPaperSurface(color: .giftEnvelope)
            .overlay {
                Canvas { context, size in
                    let point = CGPoint(x: size.width * 0.51, y: size.height * 0.49)
                    let flap = Path { path in
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: size.width, y: 0))
                        path.addLine(to: point)
                        path.closeSubpath()
                    }
                    context.fill(flap, with: .color(.giftMuted.opacity(0.10)))
                    context.stroke(flap, with: .color(.giftMuted.opacity(0.16)), lineWidth: 1)
                    let folds = Path { path in
                        path.move(to: CGPoint(x: 0, y: size.height))
                        path.addLine(to: point)
                        path.addLine(to: CGPoint(x: size.width, y: size.height))
                    }
                    context.stroke(folds, with: .color(.giftMuted.opacity(0.13)), lineWidth: 0.6)
                }.accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 3))
    }

    private var address: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L("致")).font(.caption).foregroundStyle(Color.giftMuted)
            Text(verbatim: recipient.isEmpty ? L("你") : recipient).font(.system(.title, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
            Text(L("来自 ") + sender).font(.footnote).foregroundStyle(Color.giftMuted)
        }
    }
}

struct GiftWaxSeal: View {
    var body: some View {
        LeafhourLetterMark()
            .stroke(Color.giftActionText, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            .frame(width: 32, height: 34).padding(8)
            .background(Color.giftAccent, in: RoundedRectangle(cornerRadius: 21))
            .overlay { RoundedRectangle(cornerRadius: 19).strokeBorder(Color.giftActionText.opacity(0.48)).padding(4) }
            .rotationEffect(.degrees(-6))
            .shadow(color: .black.opacity(0.23), radius: 3, y: 2)
            .accessibilityHidden(true)
    }
}

struct GiftPaperSurface: View {
    @Environment(\.colorScheme) private var scheme
    let color: Color

    var body: some View {
        color.overlay {
            Image("GiftPaperGrain").resizable(resizingMode: .tile)
                .blendMode(scheme == .dark ? .softLight : .multiply)
                .opacity(scheme == .dark ? 0.14 : 0.24)
                .accessibilityHidden(true)
        }
    }
}

struct GiftPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.medium))
            .multilineTextAlignment(.center).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(Color.giftActionText)
            .background(Color.giftAccent.opacity(!enabled ? 0.55 : configuration.isPressed ? 0.83 : 1),
                        in: RoundedRectangle(cornerRadius: 3))
    }
}

struct GiftReadingPackageFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

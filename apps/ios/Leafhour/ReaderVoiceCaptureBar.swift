import SwiftUI

/// A shared presentation for held reader questions and tap-to-record Chat.
/// The transcript is the recognizer's current result, never a sample waveform.
struct VoiceCaptureBar: View {
    @Environment(\.locale) private var interfaceLocale
    enum Phase: Equatable { case preparing, recording, finishing }
    let phase: Phase
    let transcript: String
    let startedAt: Date?
    let cancellationArmed: Bool
    let paper: Color
    var releaseToSend = true
    var finishingClosesOnly = false
    var finishingRetainsOnly = false
    var maximumHeight: CGFloat? = nil
    var inputLevel: Double = 0
    var liveTranscribing = false
    var recognitionNotice: String? = nil
    var embeddedInDrawer = false
    let onCancel: () -> Void
    let onSend: () -> Void
    @ScaledMetric(relativeTo: .body) private var transcriptHeight: CGFloat = 76
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var status: String {
        if cancellationArmed { return L("松开取消") }
        switch phase {
        case .preparing: return L("正在开启麦克风")
        case .recording: return liveTranscribing ? L("豆包实时转写") : L("正在录音")
        case .finishing: return L("正在接收最后一句…")
        }
    }
    private var hint: String {
        if cancellationArmed { return L("向下移回，继续说话") }
        switch phase {
        case .preparing: return releaseToSend ? L("松手取消，准备好后再说话") : L("准备好后再说话，随时可以取消")
        case .recording: return releaseToSend ? L("松开发送 · 上滑取消") : L("原录音与文字一起发送")
        case .finishing: return finishingRetainsOnly ? L("正在保留原录音，尚未发送") : finishingClosesOnly ? L("正在处理这段语音，可以先继续阅读") : L("正在接收最后的转写，可随时取消")
        }
    }
    private var emptyTranscript: String {
        switch phase {
        case .preparing: return L("语音转写会显示在这里")
        case .recording: return liveTranscribing ? L("语音转写会显示在这里") : L("正在录音，结束后识别文字…")
        case .finishing: return L("正在等待最后的转写结果…")
        }
    }
    private var availableContentHeight: CGFloat? {
        (maximumHeight ?? (verticalSizeClass == .compact ? 280 : nil)).map { max(88, $0 - 28) }
    }
    var body: some View {
        let _ = interfaceLocale
        VoiceCaptureIntrinsicLayout(maximumHeight: availableContentHeight) {
        ViewThatFits(in: .vertical) {
            regularContent.fixedSize(horizontal: false, vertical: true)
            compactContent(pinsHeader: true)
            compactContent(pinsHeader: false)
        }
        }
        .padding(14)
        .background {
            if !embeddedInDrawer {
                RoundedRectangle(cornerRadius: 20).fill(paper)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20)
                            .strokeBorder(cancellationArmed ? Color.red.opacity(0.65) : Color.primary.opacity(0.16),
                                          lineWidth: cancellationArmed ? 1.5 : 0.5)
                    }
                    .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice-capture-bar")
    }
    private var regularContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            scrollingCaptureContent { transcriptText }.frame(height: min(transcriptHeight, 160))
            footer
        }
    }
    private func compactContent(pinsHeader: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if pinsHeader { header }
            scrollingCaptureContent {
                VStack(alignment: .leading, spacing: 6) {
                    if !pinsHeader { header }
                    transcriptText
                    captureGuidance
                }
            }
            actions.frame(maxWidth: .infinity, alignment: .trailing).layoutPriority(1)
        }
    }
    private func scrollingCaptureContent<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let scrollContent = content()
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    scrollContent
                    Color.clear.frame(height: 1).id("voice-transcript-end").accessibilityHidden(true)
                }
            }
            .onChange(of: transcript, initial: true) { _, _ in proxy.scrollTo("voice-transcript-end", anchor: .bottom) }
        }
    }
    @ViewBuilder private var footer: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                captureGuidance
                actions
            }
        } else {
            HStack(spacing: 12) {
                captureGuidance.frame(maxWidth: .infinity, alignment: .leading)
                actions
            }
        }
    }
    private var header: some View {
        HStack(spacing: 9) {
            if phase == .preparing || phase == .finishing {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else {
                VStack(spacing: 3) {
                    Image(systemName: cancellationArmed ? "xmark.circle.fill" : "mic.fill")
                    // A single real level indicator leaves the transcript's
                    // width intact and does not simulate a waveform in silence.
                    if !cancellationArmed {
                        Capsule().fill(Color.leafInk.opacity(0.15))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.leafInk)
                                    .frame(width: 22 * (inputLevel.isFinite ? min(1, max(0, inputLevel)) : 0))
                            }
                            .frame(width: 22, height: 3)
                    }
                }
                .foregroundStyle(cancellationArmed ? Color.red : Color.leafInk).accessibilityHidden(true)
            }
            Text(status).font(.subheadline.weight(.semibold))
                .foregroundStyle(cancellationArmed ? Color.red : Color.primary)
                .accessibilityValue(phase == .recording && !cancellationArmed ? (inputLevel > 0.02 ? L("检测到声音") : L("等待声音")) : "")
                .accessibilityIdentifier("voice-capture-status")
            Spacer(minLength: 4)
            if phase == .recording, let startedAt {
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(startedAt)))
                    Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        .accessibilityLabel(L("已录音 \(seconds) 秒"))
                        .accessibilityIdentifier("voice-capture-elapsed")
                }
            }
        }
    }
    private var transcriptText: some View {
        Text(transcript.isEmpty ? emptyTranscript : transcript)
            .font(.body).foregroundStyle(transcript.isEmpty ? Color.secondary : Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            .accessibilityIdentifier("voice-capture-transcript")
    }
    private var captureGuidance: some View {
        VStack(alignment: .leading, spacing: 4) {
            if phase == .recording, !cancellationArmed, let recognitionNotice {
                Text(recognitionNotice).accessibilityIdentifier("voice-capture-recognition-notice")
            }
            Text(hint).accessibilityIdentifier("voice-capture-hint")
        }.font(.caption).foregroundStyle(.secondary)
    }
    private var actions: some View {
        HStack(spacing: 8) {
            Button(action: onCancel) {
                Text(phase == .finishing && finishingClosesOnly ? L("收起") : L("取消")).font(.subheadline).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
                .accessibilityLabel(phase == .finishing && finishingClosesOnly ? L("收起语音面板并继续阅读") : L("取消本次录音")).accessibilityIdentifier("voice-capture-cancel")
            if phase != .finishing {
                Button(action: onSend) {
                    Text(L("发送")).font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 8)
                        .background(Color.leafInk.opacity(0.1), in: Capsule())
                }
                .disabled(phase != .recording || cancellationArmed)
                .accessibilityLabel(L("结束录音并发送语音和文字")).accessibilityIdentifier("voice-capture-send")
            }
        }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .trailing)
    }
}

/// Measure and place within one layout pass. Publishing the measured height
/// into State feeds it back into the same ViewThatFits during keyboard updates.
private struct VoiceCaptureIntrinsicLayout: Layout {
    let maximumHeight: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil }
        guard width != 0 else { return .zero }
        let ideal = content.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let height = ideal.height.isFinite ? max(0, ideal.height) : 0
        let limit = maximumHeight.flatMap { $0.isFinite ? max(0, $0) : nil }
        return CGSize(width: width ?? (ideal.width.isFinite ? max(0, ideal.width) : 0), height: min(height, limit ?? height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard bounds.width.isFinite, bounds.height.isFinite else { return }
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

/// Attached once to the reader root, independently of the held button's frame.
struct ReaderVoiceCaptureBar: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var capture: ReaderQuickCapture
    let paper: Color
    @ViewBuilder var body: some View {
        let _ = interfaceLocale
        if capture.isCapturing || capture.error != nil {
            GeometryReader { geometry in
                VStack {
                    Spacer(minLength: 0)
                    content(maximumHeight: max(0, geometry.size.height - 12))
                        .modifier(ReaderVoiceCapturePlacement())
                }
            }
        }
    }
    @ViewBuilder private func content(maximumHeight: CGFloat) -> some View {
        if capture.phase != .idle {
            VoiceCaptureBar(phase: capture.phase == .preparing ? .preparing : capture.phase == .finishing ? .finishing : .recording,
                            transcript: capture.transcript, startedAt: capture.startedAt,
                            cancellationArmed: capture.cancellationArmed, paper: paper,
                            maximumHeight: maximumHeight,
                            inputLevel: capture.inputLevel, liveTranscribing: capture.liveTranscribing, recognitionNotice: capture.recognitionNotice,
                            onCancel: { capture.cancel() }, onSend: { capture.finish() })
        } else if let error = capture.error {
            VoiceCaptureRecoveryBar(error: error,
                                    transcript: Binding(get: { capture.transcript }, set: { capture.editRecoveredTranscript($0) }),
                                    paper: paper, maximumHeight: maximumHeight,
                                    onDismiss: { capture.dismissError() })
        }
    }
}

/// Presentation owns editor visibility independently of its current value.
/// Clearing a recovered draft is an edit, so it must not remove its input.
struct VoiceCaptureRecoveryBar: View {
    @Environment(\.locale) private var interfaceLocale
    let error: String
    @Binding var transcript: String
    let paper: Color
    let maximumHeight: CGFloat
    let embeddedInDrawer: Bool
    let onDismiss: () -> Void
    @State private var hadRecoveredDraft: Bool
    @State private var headerHeight: CGFloat = 44
    @State private var contentHeight: CGFloat = 144

    init(error: String, transcript: Binding<String>, paper: Color, maximumHeight: CGFloat, embeddedInDrawer: Bool = false, onDismiss: @escaping () -> Void) {
        self.error = error; self._transcript = transcript; self.paper = paper
        self.maximumHeight = maximumHeight; self.embeddedInDrawer = embeddedInDrawer; self.onDismiss = onDismiss
        self._hadRecoveredDraft = State(initialValue: !transcript.wrappedValue.isEmpty)
    }

    var body: some View {
        let _ = interfaceLocale
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L("语音输入")).font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .medium))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(L("收起语音提示"))
                .accessibilityIdentifier("voice-capture-dismiss-error")
            }
            .layoutPriority(1)
            .background { GeometryReader { geometry in
                Color.clear.preference(key: VoiceCaptureRecoveryHeightKey.self, value: [.header: geometry.size.height])
            } }
            // Keep one editor identity while content grows, shrinks or clears.
            ScrollView {
                recoveryContent.background { GeometryReader { geometry in
                    Color.clear.preference(key: VoiceCaptureRecoveryHeightKey.self, value: [.content: geometry.size.height])
                } }
            }
            .frame(height: min(contentHeight, max(0, maximumHeight - headerHeight - 38)))
        }
        .padding(14)
        .background {
            if !embeddedInDrawer {
                RoundedRectangle(cornerRadius: 20).fill(paper)
                    .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.5) }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("voice-capture-error")
        .onPreferenceChange(VoiceCaptureRecoveryHeightKey.self) { heights in
            if let height = heights[.header], abs(headerHeight - height) > 0.5 { headerHeight = height }
            if let height = heights[.content], abs(contentHeight - height) > 0.5 { contentHeight = height }
        }
        .onChange(of: transcript) { _, text in
            if !text.isEmpty { hadRecoveredDraft = true }
        }
    }
    private var recoveryContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(error).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("quick-recording-error")
            if hadRecoveredDraft {
                Text(L("转写草稿 · 尚未发送")).font(.caption).foregroundStyle(.secondary)
                TextField(L("转写草稿"), text: $transcript, axis: .vertical)
                    .font(.body).lineLimit(2...5).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("voice-capture-recovered-transcript")
            }
        }
    }
}

private struct VoiceCaptureRecoveryHeightKey: PreferenceKey {
    enum Part: Hashable { case header, content }
    static var defaultValue: [Part: CGFloat] = [:]
    static func reduce(value: inout [Part: CGFloat], nextValue: () -> [Part: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct ReaderVoiceCapturePlacement: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: 680).padding(.horizontal, 16).padding(.bottom, 12).frame(maxWidth: .infinity)
    }
}

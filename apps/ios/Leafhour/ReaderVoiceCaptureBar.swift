import SwiftUI

/// A shared presentation for held reader questions and tap-to-record Chat.
/// The transcript is the recognizer's current result, never a sample waveform.
struct VoiceCaptureBar: View {
    enum Phase: Equatable { case preparing, recording, finishing }
    let phase: Phase
    let transcript: String
    let startedAt: Date?
    let cancellationArmed: Bool
    let paper: Color
    var releaseToSend = true
    var maximumHeight: CGFloat? = nil
    var inputLevel: Double = 0
    var recognitionNotice: String? = nil
    let onCancel: () -> Void
    let onSend: () -> Void
    @ScaledMetric(relativeTo: .body) private var transcriptHeight: CGFloat = 76
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var preferredLayout: VoiceCaptureBarHeightMeasurement? = nil
    @State private var measuredWidth: CGFloat = 0

    private var status: String {
        if cancellationArmed { return "松开取消" }
        switch phase {
        case .preparing: return "正在开启麦克风"
        case .recording: return "正在录音"
        case .finishing: return "正在接收最后一句…"
        }
    }
    private var hint: String {
        if cancellationArmed { return "向下移回，继续说话" }
        if phase == .recording, let recognitionNotice { return recognitionNotice }
        switch phase {
        case .preparing: return releaseToSend ? "松手取消，准备好后再说话" : "准备好后再说话，随时可以取消"
        case .recording: return releaseToSend ? "松开发送 · 上滑取消" : "原录音与文字一起发送"
        case .finishing: return "正在接收最后的转写，可随时取消"
        }
    }
    private var emptyTranscript: String {
        switch phase {
        case .preparing: return "语音转写会显示在这里"
        case .recording: return "正在听，说话后会显示文字…"
        case .finishing: return "正在等待最后的转写结果…"
        }
    }
    private var availableContentHeight: CGFloat? {
        (maximumHeight ?? (verticalSizeClass == .compact ? 280 : nil)).map { max(88, $0 - 28) }
    }
    private var heightContext: VoiceCaptureBarHeightContext {
        VoiceCaptureBarHeightContext(phase: phase, cancellationArmed: cancellationArmed,
                                     dynamicTypeSize: dynamicTypeSize, verticalSizeClass: verticalSizeClass,
                                     maximumContentHeight: availableContentHeight, width: measuredWidth,
                                     releaseToSend: releaseToSend)
    }
    private var contentHeight: CGFloat? {
        guard let preferredLayout, preferredLayout.context == heightContext else { return availableContentHeight }
        return min(preferredLayout.height, availableContentHeight ?? preferredLayout.height)
    }
    var body: some View {
        ViewThatFits(in: .vertical) {
            regularContent.fixedSize(horizontal: false, vertical: true)
                .background { GeometryReader { geometry in
                    Color.clear.preference(key: VoiceCaptureBarIdealHeightKey.self,
                                           value: VoiceCaptureBarHeightMeasurement(context: heightContext, height: geometry.size.height))
                } }
            VStack(alignment: .leading, spacing: 10) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        header
                        transcriptText
                        hintText
                    }
                }
                actions.frame(maxWidth: .infinity, alignment: .trailing).layoutPriority(1)
            }
        }
        // An upper bound alone adopts the reader's full-screen proposal.
        // Use the measured ideal height when it fits, and the available height
        // only for the scrolling fallback. The fallback itself stays flexible.
        .frame(height: contentHeight)
        .padding(14)
        .background { GeometryReader { geometry in
            Color.clear.preference(key: VoiceCaptureBarWidthKey.self, value: (geometry.size.width * 2).rounded() / 2)
        } }
        .background(paper, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(cancellationArmed ? Color.red.opacity(0.65) : Color.primary.opacity(0.16), lineWidth: cancellationArmed ? 1.5 : 0.5) }
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice-capture-bar")
        .onPreferenceChange(VoiceCaptureBarIdealHeightKey.self) { measurement in
            guard let measurement, measurement.context == heightContext, measurement.height > 0 else { return }
            preferredLayout = measurement
        }
        .onPreferenceChange(VoiceCaptureBarWidthKey.self) { width in
            if abs(width - measuredWidth) >= 0.5 { measuredWidth = width }
        }
    }
    private var regularContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        transcriptText
                        Color.clear.frame(height: 1).id("voice-transcript-end")
                    }
                }
                .frame(height: min(transcriptHeight, 160))
                .onChange(of: transcript) { _, _ in proxy.scrollTo("voice-transcript-end", anchor: .bottom) }
            }
            if dynamicTypeSize.isAccessibilitySize {
                hintText
                actions
            } else {
                HStack(spacing: 12) {
                    hintText.frame(maxWidth: .infinity, alignment: .leading)
                    actions
                }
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
                .accessibilityValue(phase == .recording && !cancellationArmed ? (recognitionNotice ?? (inputLevel > 0.02 ? "检测到声音" : "等待声音")) : "")
                .accessibilityIdentifier("voice-capture-status")
            Spacer(minLength: 4)
            if phase == .recording, let startedAt {
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(startedAt)))
                    Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel("已录音 \(seconds) 秒")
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
    private var hintText: some View {
        Text(hint).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("voice-capture-hint")
    }
    private var actions: some View {
        HStack(spacing: 8) {
            Button(action: onCancel) {
                Text("取消").font(.subheadline).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
                .accessibilityLabel("取消本次录音").accessibilityIdentifier("voice-capture-cancel")
            if phase != .finishing {
                Button(action: onSend) {
                    Text("发送").font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 8)
                        .background(Color.leafInk.opacity(0.1), in: Capsule())
                }
                .disabled(phase != .recording || cancellationArmed)
                .accessibilityLabel("结束录音并发送语音和文字").accessibilityIdentifier("voice-capture-send")
            }
        }.buttonStyle(.plain).foregroundStyle(Color.leafInk)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .trailing)
    }
}

/// Measurement belongs to one layout proposal. A different phase, size or
/// Dynamic Type level must not inherit a smaller previous proposal and clip.
private struct VoiceCaptureBarHeightContext: Equatable {
    let phase: VoiceCaptureBar.Phase
    let cancellationArmed: Bool
    let dynamicTypeSize: DynamicTypeSize
    let verticalSizeClass: UserInterfaceSizeClass?
    let maximumContentHeight: CGFloat?
    let width: CGFloat
    let releaseToSend: Bool
}

private struct VoiceCaptureBarHeightMeasurement: Equatable {
    let context: VoiceCaptureBarHeightContext
    let height: CGFloat
}

private struct VoiceCaptureBarIdealHeightKey: PreferenceKey {
    static var defaultValue: VoiceCaptureBarHeightMeasurement? = nil
    static func reduce(value: inout VoiceCaptureBarHeightMeasurement?, nextValue: () -> VoiceCaptureBarHeightMeasurement?) {
        if let next = nextValue() { value = next }
    }
}

private struct VoiceCaptureBarWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Attached once to the reader root, independently of the held button's frame.
struct ReaderVoiceCaptureBar: View {
    @Bindable var capture: ReaderQuickCapture
    let paper: Color
    @ViewBuilder var body: some View {
        if capture.phase != .idle || capture.error != nil {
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
                            inputLevel: capture.inputLevel, recognitionNotice: capture.recognitionNotice,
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
    let error: String
    @Binding var transcript: String
    let paper: Color
    let maximumHeight: CGFloat
    let onDismiss: () -> Void
    @State private var hadRecoveredDraft: Bool
    @State private var headerHeight: CGFloat = 44
    @State private var contentHeight: CGFloat = 144

    init(error: String, transcript: Binding<String>, paper: Color, maximumHeight: CGFloat, onDismiss: @escaping () -> Void) {
        self.error = error; self._transcript = transcript; self.paper = paper
        self.maximumHeight = maximumHeight; self.onDismiss = onDismiss
        self._hadRecoveredDraft = State(initialValue: !transcript.wrappedValue.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("语音输入").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .medium))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("收起语音提示")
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
        .padding(14).background(paper, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.5) }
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
                Text("转写草稿 · 尚未发送").font(.caption).foregroundStyle(.secondary)
                TextField("转写草稿", text: $transcript, axis: .vertical)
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

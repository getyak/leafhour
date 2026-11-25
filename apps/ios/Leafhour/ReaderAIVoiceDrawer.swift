import SwiftUI
import UIKit
import LeafhourCore

/// Kept mounted above the reader so a cancelled pull or close can reverse its
/// animation without changing the book's layout or owning microphone startup.
struct ReaderAIVoiceDrawer: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var capture: ReaderQuickCapture
    let visual: ReaderAIPullVisual
    let isPresented: Bool
    let paper: Color
    let onCancel: () -> Void
    let onSend: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var dismissDistance: CGFloat = 0
    @State private var dismissVelocity: CGFloat = 0

    private func settling(velocity: Double = 0, distance: CGFloat = 1) -> Animation {
        guard !reduceMotion else { return .easeOut(duration: 0.12) }
        // SwiftUI's spring velocity is relative to the remaining displacement.
        // Keeping its sign lets a release still moving away from the destination
        // reverse naturally, rather than inventing a forward velocity.
        let normalized = velocity.isFinite ? min(8, max(-8, velocity / max(1, Double(distance)))) : 0
        return .interpolatingSpring(mass: 1, stiffness: 300, damping: 32, initialVelocity: normalized)
    }

    var body: some View {
        let _ = interfaceLocale
        GeometryReader { geometry in
            let height = drawerHeight(in: geometry.size)
            let distance = visual.distance.isFinite ? max(0, CGFloat(visual.distance)) : 0
            let revealed = min(height * 0.72, distance * 1.35)
            let offset = isPresented ? dismissDistance : visual.isTracking ? height - revealed : height + 24
            ZStack(alignment: .bottom) {
                Color.black.opacity(isPresented ? 0.12 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(isPresented)
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    if isPresented {
                        handle
                    } else {
                        handleDecoration.accessibilityHidden(true)
                    }
                    content(maximumHeight: max(0, height - 52))
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8).padding(.bottom, 8)
                }
                .frame(maxWidth: 680)
                .frame(height: isPresented ? nil : height, alignment: .top)
                .background(paper, in: RoundedRectangle(cornerRadius: 26))
                .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.13), radius: 18, y: 5)
                .padding(.horizontal, 12).padding(.bottom, 10)
                .offset(y: offset)
                .opacity(isPresented || visual.isTracking ? 1 : 0)
                .allowsHitTesting(isPresented)
                .accessibilityHidden(!isPresented)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("reader-ai-voice-drawer")
            }
            .animation(settling(velocity: isPresented ? visual.velocity : Double(dismissVelocity),
                                distance: isPresented ? height - revealed : height + 24 - dismissDistance), value: isPresented)
            // Finger movement is direct. Only release/cancellation settles.
            .animation(visual.isTracking ? nil : settling(velocity: isPresented ? visual.velocity : -visual.velocity,
                                                        distance: isPresented ? height - revealed : revealed + 24), value: visual.isTracking)
        }
        .onChange(of: isPresented) { _, presented in
            if presented { dismissDistance = 0; dismissVelocity = 0 }
        }
        .onChange(of: capture.phase) { previous, phase in
            guard isPresented, previous != .recording, phase == .recording else { return }
            // Permission intent and the drawer's first frame are not readiness.
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func drawerHeight(in size: CGSize) -> CGFloat {
        let available = max(0, size.height - 20)
        let preferred: CGFloat = dynamicTypeSize.isAccessibilitySize ? 560 : 350
        return min(available, preferred)
    }

    private var handleDecoration: some View {
        Capsule().fill(Color.secondary.opacity(0.35)).frame(width: 36, height: 5)
            .frame(maxWidth: .infinity).frame(height: 44)
    }

    private var handle: some View {
        handleDecoration
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8)
                .onChanged { value in
                    guard isPresented else { return }
                    let distance = max(0, value.translation.height)
                    var transaction = Transaction(); transaction.animation = nil
                    withTransaction(transaction) {
                        dismissDistance = distance > abs(value.translation.width) ? distance : 0
                    }
                }
                .onEnded { value in
                    guard isPresented else { return }
                    let distance = max(0, value.translation.height)
                    let projected = max(distance, value.predictedEndTranslation.height)
                    if distance > abs(value.translation.width), distance >= 64 || (distance >= 24 && projected >= 120) {
                        dismissVelocity = value.velocity.height
                        onCancel()
                    } else {
                        withAnimation(settling(velocity: -Double(value.velocity.height), distance: distance)) { dismissDistance = 0 }
                    }
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("收起 AI 语音面板"))
            .accessibilityHint(capture.phase == .finishing ? (capture.finishingSendIntent == true ? L("向下拖动或轻点两下，继续阅读；这条语音会继续发送") : L("向下拖动或轻点两下，继续阅读；原录音将保留，尚未发送")) : L("向下拖动或轻点两下，取消本次录音"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onCancel() }
            .accessibilityIdentifier("reader-ai-voice-drawer-handle")
    }

    @ViewBuilder private func content(maximumHeight: CGFloat) -> some View {
        if !isPresented {
            HStack(spacing: 10) {
                Image(systemName: "mic").foregroundStyle(Color.leafInk).accessibilityHidden(true)
                Text(visual.isArmed ? L("松开开始语音提问") : L("上拉打开语音提问"))
                    .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity).padding(14)
            .accessibilityIdentifier("reader-ai-voice-pull-preview")
        } else if capture.phase != .idle {
            VoiceCaptureBar(phase: capture.phase == .preparing ? .preparing : capture.phase == .finishing ? .finishing : .recording,
                            transcript: capture.transcript, startedAt: capture.startedAt,
                            cancellationArmed: false, paper: paper, releaseToSend: false, finishingClosesOnly: true,
                            finishingRetainsOnly: capture.finishingSendIntent != true,
                            maximumHeight: maximumHeight, inputLevel: capture.inputLevel,
                            liveTranscribing: capture.liveTranscribing, recognitionNotice: capture.recognitionNotice,
                            embeddedInDrawer: true, onCancel: onCancel, onSend: onSend)
        } else if let error = capture.error {
            VoiceCaptureRecoveryBar(error: error,
                                    transcript: Binding(get: { capture.transcript }, set: { capture.editRecoveredTranscript($0) }),
                                    paper: paper, maximumHeight: maximumHeight, embeddedInDrawer: true, onDismiss: onCancel)
        } else {
            // The root commits presentation before starting its owned capture.
            // This short handoff must not claim that audio is already recording.
            VStack(spacing: 8) {
                ProgressView().accessibilityHidden(true)
                Text(L("正在准备语音提问")).font(.subheadline)
                Button(L("取消"), action: onCancel).frame(minWidth: 44, minHeight: 44)
            }.frame(maxWidth: .infinity).padding(14)
        }
    }
}

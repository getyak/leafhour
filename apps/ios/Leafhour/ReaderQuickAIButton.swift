import SwiftUI
import UIKit
import LeafhourCore

/// UIKit arbitrates hold vs tap: a successful hold cancels the button's tap,
/// so releasing a voice message cannot also open the conversation.
struct ReaderQuickAIButton: View {
    @Environment(\.locale) private var interfaceLocale
    @Bindable var capture: ReaderQuickCapture
    @Bindable var tools: ReaderCloudTools
    let paper: Color
    var unframed = false
    var selectedQuote: SelectedQuote? = nil
    let onOpen: () -> Void
    let onStart: () -> Void
    let onRelease: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false
    private var waiting: Bool { capture.phase == .finishing || tools.quickQuestionStatus == .pending }
    var body: some View {
        let _ = interfaceLocale
        HStack(spacing: 8) {
            NativeQuickAIControl(capturing: capture.isCapturing, status: capture.error == nil && (tools.error == nil || tools.quickQuestionStatus != .idle) ? (waiting ? .pending : tools.quickQuestionStatus) : .attention,
                                 canRecord: tools.canStartQuickQuestion && capture.canBegin, onOpen: onOpen, onStart: onStart,
                                 onRelease: { cancelled in
                                     // A system interruption may already be retaining this
                                     // original. A late finger event cannot undo that intent.
                                     guard capture.isCapturing else { return }
                                     onRelease(cancelled)
                                 }, onCancellationChanged: { capture.setCancellationArmed($0) },
                                 onInterrupted: { capture.finish(send: false) }, preparing: capture.phase == .preparing,
                                 onPressChanged: { capture.setPressed($0) }, showsQuote: selectedQuote != nil)
                .frame(width: 48, height: 48)
                .background { if !unframed { Color.clear.modifier(ReaderGlassSurface(paper: paper, cornerRadius: 24)) } }
                .opacity(waiting && breathing && !reduceMotion ? 0.58 : 1)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let selectedQuote, ReaderSelectionDrop.accepts(items, quote: selectedQuote) else { return false }
            onOpen()
            return true
        }
        .onChange(of: waiting, initial: true) { _, value in breathing = value }
        .animation(waiting && !reduceMotion ? .easeInOut(duration: 1.8).repeatForever(autoreverses: true) : nil, value: breathing)
    }
}

struct NativeQuickAIControl: UIViewRepresentable {
    let capturing: Bool
    let status: ReaderQuickQuestionStatus
    let canRecord: Bool
    let onOpen: () -> Void
    let onStart: () -> Void
    let onRelease: (Bool) -> Void
    var onCancellationChanged: (Bool) -> Void = { _ in }
    var onInterrupted: (() -> Void)? = nil
    var preparing = false
    var onPressChanged: (Bool) -> Void = { _ in }
    var showsQuote = false
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.addTarget(context.coordinator, action: #selector(Coordinator.tap), for: .touchUpInside)
        button.addTarget(context.coordinator, action: #selector(Coordinator.pressBegan), for: .touchDown)
        button.addTarget(context.coordinator, action: #selector(Coordinator.pressEnded), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.35; hold.allowableMovement = 1000; hold.cancelsTouchesInView = true
        button.addGestureRecognizer(hold)
        button.accessibilityIdentifier = "reader-ai"
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.parent = self
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: capturing ? "mic.fill" : showsQuote ? "quote.bubble" : "leaf")
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 21, weight: .medium)
        configuration.baseForegroundColor = UIColor(Color.leafInk)
        if !capturing && (status == .ready || status == .attention) {
            configuration.image = UIImage(systemName: status == .ready ? "leaf.fill" : "exclamationmark.bubble")
        }
        button.configuration = configuration
        button.accessibilityLabel = preparing ? "取消开启麦克风" : capturing ? "结束录音并发送" : showsQuote ? L("AI 引用") : L("与 AI 聊这本书")
        button.accessibilityValue = preparing ? L("正在开启麦克风") : capturing ? L("正在录音") : status == .ready ? "有新回复" : status == .pending ? "正在处理" : status == .attention ? "有消息需要恢复" : ""
        button.accessibilityHint = preparing ? L("准备好后再说话，随时可以取消") : capturing ? "点按结束并发送，也可选择取消录音" : "点按打开全屏 AI，长按说话，松开发送，上滑取消"
        button.accessibilityCustomActions = [UIAccessibilityCustomAction(name: capturing ? "取消录音" : "开始语音输入", target: context.coordinator, selector: #selector(Coordinator.accessibleRecord))]
    }
    static func dismantleUIView(_ button: UIButton, coordinator: Coordinator) {
        coordinator.interruptHold()
    }
    @MainActor final class Coordinator: NSObject {
        var parent: NativeQuickAIControl
        var holding = false
        private var origin = CGPoint.zero
        private var cancellationArmed = false
        private var cancellationFeedbackSent = false
        init(_ parent: NativeQuickAIControl) { self.parent = parent }
        @objc func pressBegan() { parent.onPressChanged(true) }
        @objc func pressEnded() { parent.onPressChanged(false) }
        @objc func tap() {
            if parent.capturing { parent.onRelease(false) } else { parent.onOpen() }
        }
        @objc func accessibleRecord() -> Bool {
            if parent.capturing { parent.onRelease(true) }
            else if parent.canRecord { parent.onStart() }
            return true
        }
        @objc func hold(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began:
                guard !parent.capturing else { return }
                guard parent.canRecord else { parent.onStart(); return }
                holding = true; origin = gesture.location(in: gesture.view?.window)
                cancellationFeedbackSent = false; updateCancellation(false)
                UIImpactFeedbackGenerator(style: .light).impactOccurred(); parent.onStart()
            case .changed:
                guard holding else { return }
                updateCancellation(gesture.location(in: gesture.view?.window).y < origin.y - 60)
            case .ended:
                guard holding else { return }; holding = false
                let cancelled = gesture.location(in: gesture.view?.window).y < origin.y - 60
                updateCancellation(false); parent.onRelease(cancelled)
            case .cancelled, .failed:
                interruptHold()
            default: break
            }
        }
        func interruptHold() {
            pressEnded()
            guard holding else { return }
            holding = false; updateCancellation(false)
            if let interrupted = parent.onInterrupted { interrupted() }
            else { parent.onRelease(true) }
        }
        private func updateCancellation(_ armed: Bool) {
            guard cancellationArmed != armed else { return }
            cancellationArmed = armed; parent.onCancellationChanged(armed)
            if armed, !cancellationFeedbackSent {
                cancellationFeedbackSent = true
                UISelectionFeedbackGenerator().selectionChanged()
            }
        }
    }
}

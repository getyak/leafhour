import AVFoundation
import LeafhourCore
import SwiftUI
import VisionKit

struct CrossDeviceSignInScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var interfaceLocale
    @State private var flow: CrossDeviceSignInFlow
    let model: LibraryModel
    let accountContext: UUID

    init(model: LibraryModel, account: CloudAccount, accountContext: UUID) {
        self.model = model
        self.accountContext = accountContext
        _flow = State(initialValue: CrossDeviceSignInFlow(account: account, cloud: model.cloud, isCurrentAccount: { [weak model] in
            model?.importAccountContext == accountContext && model?.account?.id == account.id
        }))
    }

    var body: some View {
        let _ = interfaceLocale
        let operation = flow.phase.operation
        let deadline = flow.phase.confirmationDeadline
        NavigationStack {
            content
                .navigationTitle(L("扫码登录"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(flow.phase == .approved ? L("完成") : L("取消")) { close() }
                    }
                }
        }
        .task(id: operation) {
            guard model.importAccountContext == accountContext, model.account?.id == flow.account.id else {
                close()
                return
            }
            if let operation { await flow.perform(operation) }
        }
        .task(id: deadline) {
            guard let deadline else { return }
            do { try await ContinuousClock().sleep(until: deadline) } catch { return }
            flow.expire(deadline)
        }
        .onChange(of: model.importAccountContext) { _, context in
            if context != accountContext { close() }
        }
        .onChange(of: model.account?.id) { _, owner in
            if owner != flow.account.id { close() }
        }
        .onDisappear { flow.close() }
        .sensoryFeedback(trigger: flow.phase) { previous, current in
            switch (previous, current) {
            case (.inspecting, .confirming): .selection
            case (_, .approved): .success
            default: nil
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch flow.phase {
        case .opening, .inspecting:
            ProgressView(L("正在检查登录请求…")).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .scanning:
            CrossDeviceCameraScreen(onScan: flow.scan)
        case .confirming(let confirmation), .authenticating(let confirmation), .sending(let confirmation):
            confirmationScreen(confirmation)
        case .approved:
            ContentUnavailableView(
                L("已批准登录"), systemImage: "checkmark.circle",
                description: Text(L("回到电脑继续使用 Leafhour。"))
            )
        case .failed(let failure):
            failureScreen(failure)
        case .closed:
            Color.clear
        }
    }

    private func confirmationScreen(_ confirmation: CrossDeviceSignInFlow.Confirmation) -> some View {
        let submitting = flow.phase.operation != nil
        let target = confirmation.target == .web ? L("网页浏览器") : L("Leafhour Mac App")
        let accountLabel = [flow.account.email, flow.account.displayName]
            .compactMap { $0 }.first { !$0.isEmpty } ?? L("我的账号")
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: confirmation.target == .web ? "macwindow" : "desktopcomputer")
                        .font(.system(size: 30))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text(L("批准登录？")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(L("请确认电脑显示相同的六位数字。"))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: confirmation.comparison)
                        .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
                        .accessibilityLabel(confirmation.comparison.map(String.init).joined(separator: " "))
                        .accessibilityIdentifier("cross-device-sign-in-comparison-code")
                    Divider()
                    LabeledContent(L("登录到")) { Text(target) }
                    LabeledContent(L("账号")) {
                        Text(verbatim: accountLabel)
                    }
                }
                .padding(20)
                .background(.background, in: RoundedRectangle(cornerRadius: 18))

                if flow.authenticationIssue {
                    Text(L("无法验证这台设备。请确认已设置设备密码，再试一次。"))
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Button(action: flow.approve) {
                    Group {
                        if submitting {
                            ProgressView(L("正在批准登录…"))
                                .tint(.white)
                                .foregroundStyle(.white)
                        } else {
                            Text(L("数字一致，批准登录"))
                        }
                    }.frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .disabled(submitting)
                .accessibilityIdentifier("cross-device-sign-in-approve")
            }
            .frame(maxWidth: 440, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func failureScreen(_ failure: CrossDeviceSignInFlow.Failure) -> some View {
        ContentUnavailableView {
            Label(failure == .approvalUnconfirmed ? L("未能确认登录结果") : L("无法继续扫码登录"), systemImage: "qrcode")
        } description: {
            Text(failureDescription(failure))
        } actions: {
            switch failure {
            case .unavailable, .sessionEnded:
                Button(L("完成")) { close() }.buttonStyle(.borderedProminent)
            case .availability:
                Button(L("重试"), action: flow.retry).buttonStyle(.borderedProminent)
            default:
                Button(L("重新扫码"), action: flow.retry).buttonStyle(.borderedProminent)
            }
        }
    }

    private func failureDescription(_ failure: CrossDeviceSignInFlow.Failure) -> String {
        switch failure {
        case .unavailable: return L("此服务器暂不支持扫码登录。请在电脑上选择其他登录方式。")
        case .sessionEnded: return L("请先在这台设备上重新登录 Leafhour。")
        case .missing: return L("这个二维码已失效。请在电脑上生成新二维码。")
        case .rateLimited: return L("请求过于频繁，请稍后再试。")
        case .availability, .inspection: return L("未能连接 Leafhour。请检查网络后重试。")
        case .approvalUnconfirmed: return L("请先查看电脑是否已登录。如需重试，请生成新二维码。")
        }
    }

    private func close() {
        flow.close()
        dismiss()
    }
}

private struct CrossDeviceCameraScreen: View {
    private enum Access { case checking, ready, denied, unavailable }

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var access: Access = .checking
    @State private var invalidCode = false
    let onScan: (CrossDeviceSignInCode) -> Void

    var body: some View {
        Group {
            switch access {
            case .checking:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                scanner
            case .denied:
                ContentUnavailableView {
                    Label(L("相机权限已关闭"), systemImage: "camera")
                } description: {
                    Text(L("请在系统设置中允许 Leafhour 使用相机。"))
                } actions: {
                    if let settings = URL(string: UIApplication.openSettingsURLString) {
                        Button(L("打开系统设置")) { openURL(settings) }.buttonStyle(.borderedProminent)
                    }
                }
            case .unavailable:
                ContentUnavailableView(
                    L("相机扫码不可用"), systemImage: "camera",
                    description: Text(L("请在电脑上选择其他登录方式。"))
                )
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await refreshAccess()
        }
    }

    private var scanner: some View {
        VStack(spacing: 16) {
            CrossDeviceQRScanner { payload in
                guard access == .ready else { return false }
                guard let code = CrossDeviceSignInCode(payload: payload) else {
                    invalidCode = true
                    return false
                }
                onScan(code)
                return true
            } onUnavailable: {
                access = AVCaptureDevice.authorizationStatus(for: .video) == .denied ? .denied : .unavailable
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .clipShape(.rect(cornerRadius: 20))
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(invalidCode ? L("请使用 Leafhour 登录二维码。") : L("对准电脑上的 Leafhour 登录二维码。"))
                    .font(.headline)
                Text(L("只扫描你自己电脑上的二维码。"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        }
        .padding(20)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func refreshAccess() async {
        guard DataScannerViewController.isSupported else {
            access = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = DataScannerViewController.isAvailable ? .ready : .unavailable
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            access = granted ? (DataScannerViewController.isAvailable ? .ready : .unavailable) : .denied
        case .denied:
            access = .denied
        case .restricted:
            access = .unavailable
        @unknown default:
            access = .unavailable
        }
    }
}

private struct CrossDeviceQRScanner: UIViewControllerRepresentable {
    let onScan: (String) -> Bool
    let onUnavailable: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> CameraController {
        let controller = CameraController()
        controller.scanner.delegate = context.coordinator
        configure(context.coordinator)
        return controller
    }

    func updateUIViewController(_ controller: CameraController, context: Context) {
        configure(context.coordinator)
    }

    private func configure(_ coordinator: Coordinator) {
        coordinator.onScan = onScan
        coordinator.onUnavailable = onUnavailable
    }

    static func dismantleUIViewController(_ controller: CameraController, coordinator: Coordinator) {
        coordinator.onScan = nil
        coordinator.onUnavailable = nil
        controller.scanner.stopScanning()
    }

    final class CameraController: UIViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced, recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: true,
            isGuidanceEnabled: true, isHighlightingEnabled: true
        )

        override func viewDidLoad() {
            super.viewDidLoad()
            addChild(scanner)
            scanner.view.frame = view.bounds
            scanner.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(scanner.view)
            scanner.didMove(toParent: self)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            do { try scanner.startScanning() } catch {
                (scanner.delegate as? Coordinator)?.onUnavailable?()
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            scanner.stopScanning()
            super.viewWillDisappear(animated)
        }
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onScan: ((String) -> Bool)?
        var onUnavailable: (() -> Void)?

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let payload = barcode.payloadStringValue, onScan?(payload) == true {
                    scanner.stopScanning()
                    break
                }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            onUnavailable?()
        }
    }
}

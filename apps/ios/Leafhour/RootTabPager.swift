import SwiftUI
import UIKit
import LeafhourCore

private struct RootNavigationDepthKey: EnvironmentKey {
    static let defaultValue: (Bool) -> Void = { _ in }
}
extension EnvironmentValues {
    var rootNavigationDepthChanged: (Bool) -> Void {
        get { self[RootNavigationDepthKey.self] }
        set { self[RootNavigationDepthKey.self] = newValue }
    }
}

/// UIKit owns drag tracking, directional arbitration, release velocity and edge resistance.
/// Only the pager's horizontal scroll is disabled in a pushed navigation destination.
struct RootTabPager: UIViewControllerRepresentable {
    @Binding var selection: Int
    let pages: [AnyView]
    let canSwipe: Bool
    let reduceMotion: Bool
    let interfaceLanguage: InterfaceLanguage
    var player: AnyView? = nil

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }
    func makeUIViewController(context: Context) -> RootTabContainerController {
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal,
                                        options: [.interPageSpacing: 0])
        context.coordinator.hosts = pages.map { UIHostingController(rootView: AnyView($0.environment(\.locale, context.environment.locale))) }
        context.coordinator.hosts.forEach {
            $0.view.backgroundColor = .clear
            // The native root owns keyboard geometry once; separately hosted pages keep container insets only.
            $0.safeAreaRegions = .container
        }
        pager.dataSource = context.coordinator
        pager.delegate = context.coordinator
        pager.setViewControllers([context.coordinator.hosts[selection]], direction: .forward, animated: false)
        let container = RootTabContainerController(pager: pager, interfaceLanguage: interfaceLanguage)
        container.tabBar.delegate = context.coordinator
        container.setPlayer(player.map { AnyView($0.environment(\.locale, context.environment.locale)) })
        return container
    }
    func updateUIViewController(_ container: RootTabContainerController, context: Context) {
        let pager = container.pager
        container.setPlayer(player.map { AnyView($0.environment(\.locale, context.environment.locale)) })
        container.updateLocalizedTitles(language: interfaceLanguage)
        container.tabBar.selectedItem = container.tabBar.items?[selection]
        let coordinator = context.coordinator
        coordinator.selection = $selection
        for (index, page) in pages.enumerated() { coordinator.hosts[index].rootView = AnyView(page.environment(\.locale, context.environment.locale)) }
        // Do not alter child ScrollViews: their text selection and vertical bounce stay native.
        pager.view.subviews.compactMap { $0 as? UIScrollView }.forEach {
            $0.isScrollEnabled = canSwipe; $0.isDirectionalLockEnabled = true
            $0.bounces = !reduceMotion
        }
        if coordinator.transitioning {
            if selection != coordinator.transitionStartSelection { coordinator.pendingSelection = selection }
            return
        }
        guard let visible = pager.viewControllers?.first,
              let index = coordinator.hosts.firstIndex(where: { $0 === visible }), index != selection else { return }
        coordinator.transitioning = true
        coordinator.transitionStartSelection = selection
        pager.setViewControllers([coordinator.hosts[selection]], direction: selection > index ? .forward : .reverse,
                                 animated: !reduceMotion) { _ in
            coordinator.transitioning = false
            // A second tab tap can arrive during the spring. Reconcile to the latest intent.
            let target = coordinator.selection.wrappedValue
            if let shown = pager.viewControllers?.first, shown !== coordinator.hosts[target] {
                pager.setViewControllers([coordinator.hosts[target]], direction: .forward, animated: false)
            }
        }
    }
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UITabBarDelegate {
        var selection: Binding<Int>
        var hosts: [UIHostingController<AnyView>] = []
        var transitioning = false
        var transitionStartSelection = 0
        var pendingSelection: Int?
        init(selection: Binding<Int>) { self.selection = selection }
        func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) { selection.wrappedValue = item.tag }
        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let index = hosts.firstIndex(where: { $0 === viewController }), index > 0 else { return nil }
            return hosts[index - 1]
        }
        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let index = hosts.firstIndex(where: { $0 === viewController }), index + 1 < hosts.count else { return nil }
            return hosts[index + 1]
        }
        func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
            transitioning = true; transitionStartSelection = selection.wrappedValue; pendingSelection = nil
        }
        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            transitioning = false
            if let pending = pendingSelection {
                pendingSelection = nil
                pageViewController.setViewControllers([hosts[pending]], direction: .forward, animated: false)
                selection.wrappedValue = pending
                return
            }
            if completed, let shown = pageViewController.viewControllers?.first,
               let index = hosts.firstIndex(where: { $0 === shown }) { selection.wrappedValue = index }
        }
    }
}

/// Pages draw behind transparent native tabs; UIKit safe areas reserve their
/// measured height for content and composers while keyboard geometry stays owned here.
final class RootTabContainerController: UIViewController {
    let pager: UIPageViewController
    let tabBar = UITabBar()
    private var barHeight: NSLayoutConstraint!
    private var keyboardLimit: NSLayoutConstraint!
    private var keyboardFrameInScreen: CGRect?
    private var keyboardObservers: [NSObjectProtocol] = []
    private var playerHost: UIHostingController<AnyView>?
    private var playerContent: AnyView?
    private var playerHeight: NSLayoutConstraint?
    private var playerBottom: NSLayoutConstraint?
    private var playerKeyboardVisible = false
    var playerView: UIView? { playerHost?.view }
    private var interfaceLanguage: InterfaceLanguage

    init(pager: UIPageViewController, interfaceLanguage: InterfaceLanguage = .current()) {
        self.pager = pager; self.interfaceLanguage = interfaceLanguage
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func updateLocalizedTitles(language: InterfaceLanguage) {
        interfaceLanguage = language
        guard isViewLoaded else { return }
        let titles = Self.titles(language: language)
        // Keep items and their selected identity. UIKit accessibility can retain
        // the label created with the item even after only its title changes.
        for (index, item) in (tabBar.items ?? []).enumerated() where titles.indices.contains(index) {
            item.title = titles[index]
            item.accessibilityLabel = titles[index]
        }
        tabBar.setNeedsLayout()
    }
    private static func titles(language: InterfaceLanguage) -> [String] {
        [InterfaceCopy.text("书房", language: language), InterfaceCopy.text("松鼠 AI", language: language),
         InterfaceCopy.text("我的阅读", language: language)]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(Color.shelfPaper)
        addChild(pager)
        pager.view.translatesAutoresizingMaskIntoConstraints = false
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pager.view); view.addSubview(tabBar)
        let titles = Self.titles(language: interfaceLanguage)
        tabBar.items = ["books.vertical", "leaf", "book"].enumerated().map { index, symbol in
            let tab = UITabBarItem(title: titles[index], image: UIImage(systemName: symbol), tag: index)
            tab.accessibilityLabel = titles[index]
            tab.selectedImage = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(weight: .semibold))
            tab.accessibilityIdentifier = index == 1 ? "library-companion" : "root-tab-\(index)"
            return tab
        }
        tabBar.tintColor = UIColor(Color.leafInk)
        tabBar.isTranslucent = true; tabBar.backgroundColor = .clear
        let appearance = UITabBarAppearance(); appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear; appearance.backgroundEffect = nil
        appearance.selectionIndicatorTintColor = .clear
        for item in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            item.normal.iconColor = .label
            item.selected.iconColor = UIColor(Color.leafInk)
            item.selected.titleTextAttributes = [.foregroundColor: UIColor(Color.leafInk)]
        }
        tabBar.standardAppearance = appearance; tabBar.scrollEdgeAppearance = appearance
        // Fitting is repeated after the bar enters its real window and receives its bottom safe area.
        barHeight = tabBar.heightAnchor.constraint(equalToConstant: tabBar.sizeThatFits(view.bounds.size).height)
        // Drawing extends behind the glass; measured additional safe area keeps
        // scroll content/actions above it. The keyboard still contracts the page.
        let preferredPageBottom = pager.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        preferredPageBottom.priority = UILayoutPriority(999)
        keyboardLimit = pager.view.bottomAnchor.constraint(lessThanOrEqualTo: view.topAnchor, constant: view.bounds.height)
        NSLayoutConstraint.activate([
            pager.view.topAnchor.constraint(equalTo: view.topAnchor),
            pager.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pager.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            preferredPageBottom, keyboardLimit,
            tabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabBar.bottomAnchor.constraint(equalTo: view.bottomAnchor), barHeight
        ])
        pager.didMove(toParent: self)
        installKeyboardObservation()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateBarHeight()
        updateKeyboardLimit()
    }
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateBarHeight()
    }
    func setPlayer(_ content: AnyView?) {
        loadViewIfNeeded()
        playerContent = content
        guard let content else {
            playerHost?.willMove(toParent: nil); playerHost?.view.removeFromSuperview(); playerHost?.removeFromParent()
            playerHost = nil; playerHeight = nil; playerBottom = nil
            updateKeyboardLimit(); view.setNeedsLayout()
            return
        }
        let root = content.environment(\.listeningKeyboardVisible, playerKeyboardVisible)
        if let playerHost { playerHost.rootView = AnyView(root) }
        else {
            let host = UIHostingController(rootView: AnyView(root))
            host.view.backgroundColor = .clear; host.safeAreaRegions = []
            host.sizingOptions = [.preferredContentSize]
            addChild(host); host.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(host.view)
            let height = host.view.heightAnchor.constraint(equalToConstant: 0)
            let bottom = host.view.bottomAnchor.constraint(equalTo: view.topAnchor, constant: view.bounds.height)
            NSLayoutConstraint.activate([
                host.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
                host.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
                height, bottom
            ])
            host.didMove(toParent: self)
            playerHost = host; playerHeight = height; playerBottom = bottom
        }
        view.setNeedsLayout()
    }
    override func preferredContentSizeDidChange(forChildContentContainer container: any UIContentContainer) {
        super.preferredContentSizeDidChange(forChildContentContainer: container)
        view.setNeedsLayout()
    }
    private func installKeyboardObservation() {
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
            keyboardObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, self.view.window != nil else { return }
                    if let local = notification.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? Bool, !local { return }
                    let ownsFocus = Self.containsFirstResponder(self.view)
                    guard ownsFocus || self.keyboardFrameInScreen != nil else { return }
                    let hiding = notification.name == UIResponder.keyboardWillHideNotification || !ownsFocus
                    let frame = hiding ? nil : (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                    self.updateKeyboardOcclusion(frame)
                    let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0
                    let curve = (notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue ?? 0
                    UIView.animate(withDuration: duration, delay: 0,
                                   options: [UIView.AnimationOptions(rawValue: curve << 16), .beginFromCurrentState, .allowUserInteraction]) {
                        self.view.layoutIfNeeded()
                    }
                }
            })
        }
    }
    private static func containsFirstResponder(_ view: UIView) -> Bool {
        view.isFirstResponder || view.subviews.contains(where: containsFirstResponder)
    }
    /// Actual notifications supply screen coordinates. Retain them so rotation/window changes can reconvert.
    func updateKeyboardOcclusion(_ frameInScreen: CGRect?) {
        keyboardFrameInScreen = frameInScreen
        updateKeyboardLimit()
    }
    private func updateKeyboardLimit() {
        guard isViewLoaded, let keyboardLimit else { return }
        var frame: CGRect?
        if let keyboardFrameInScreen, let window = view.window {
            let inWindow = window.convert(keyboardFrameInScreen, from: window.screen.coordinateSpace)
            frame = view.convert(inWindow, from: window)
        }
        keyboardLimit.constant = Self.availablePageHeight(bounds: view.bounds, keyboardFrame: frame)
        let keyboardVisible = keyboardLimit.constant < view.bounds.height - 0.5
        if playerKeyboardVisible != keyboardVisible {
            playerKeyboardVisible = keyboardVisible
            if let playerContent { playerHost?.rootView = AnyView(playerContent.environment(\.listeningKeyboardVisible, keyboardVisible)) }
        }
        let width = max(0, view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right - 24)
        let height = playerHost.map { ceil($0.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height) } ?? 0
        if let playerHeight, abs(playerHeight.constant - height) > 0.5 { playerHeight.constant = height }
        playerBottom?.constant = keyboardVisible ? keyboardLimit.constant : view.bounds.height - (barHeight?.constant ?? 0)
        let reserved = height + (keyboardVisible ? 0 : max(0, (barHeight?.constant ?? 0) - view.safeAreaInsets.bottom))
        if abs(pager.additionalSafeAreaInsets.bottom - reserved) > 0.5 {
            pager.additionalSafeAreaInsets.bottom = reserved
        }
    }
    static func availablePageHeight(bounds: CGRect, keyboardFrame: CGRect?) -> CGFloat {
        guard let keyboardFrame, !keyboardFrame.isNull, !keyboardFrame.isInfinite,
              keyboardFrame.width > 0, keyboardFrame.height > 0 else { return max(0, bounds.height) }
        let overlap = bounds.intersection(keyboardFrame)
        guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return max(0, bounds.height) }
        return max(0, min(bounds.height, overlap.minY - bounds.minY))
    }
    deinit { keyboardObservers.forEach(NotificationCenter.default.removeObserver) }

    private func updateBarHeight() {
        guard isViewLoaded, let barHeight, view.bounds.width > 0 else { return }
        let height = ceil(tabBar.sizeThatFits(CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)).height)
        if height > 0, abs(barHeight.constant - height) > 0.5 { barHeight.constant = height }
    }
}

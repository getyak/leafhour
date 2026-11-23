import XCTest
import UIKit
import SwiftUI
import LeafhourCore
@testable import Leafhour

@MainActor final class RootTabLayoutTests: XCTestCase {
    func testRepresentableHotLanguageChangesUpdateUIKitTitlesAndAccessibilityWithoutReplacingPages() async throws {
        let state = RootTabLanguageProbe()
        let hosting = UIHostingController(rootView: RootTabLanguageHarness(state: state))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene); window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = hosting; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        hosting.view.layoutIfNeeded()
        for _ in 0..<50 where findTabContainer(in: hosting) == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let container = try XCTUnwrap(findTabContainer(in: hosting))
        let coordinator = try XCTUnwrap(container.pager.dataSource as? RootTabPager.Coordinator)
        let pager = container.pager, visible = try XCTUnwrap(pager.viewControllers?.first)
        let hosts = coordinator.hosts.map { ObjectIdentifier($0) }
        let items = try XCTUnwrap(container.tabBar.items), selected = try XCTUnwrap(container.tabBar.selectedItem)
        let identifiers = items.map(\.accessibilityIdentifier)
        XCTAssertEqual(items.map(\.title), ["书房", "松鼠 AI", "我的阅读"])

        for (language, titles) in [(InterfaceLanguage.japanese, ["本棚", "リス AI", "読書記録"]),
                                   (.english, ["Library", "Squirrel AI", "My reading"]),
                                   (.chinese, ["书房", "松鼠 AI", "我的阅读"])] {
            state.language = language
            for _ in 0..<100 where container.tabBar.items?.map(\.title) != titles.map(Optional.some) {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(findTabContainer(in: hosting) === container)
            XCTAssertTrue(container.pager === pager)
            XCTAssertTrue(pager.viewControllers?.first === visible)
            XCTAssertEqual(coordinator.hosts.map { ObjectIdentifier($0) }, hosts)
            XCTAssertEqual(container.tabBar.items?.map { ObjectIdentifier($0) }, items.map { ObjectIdentifier($0) })
            XCTAssertTrue(container.tabBar.selectedItem === selected)
            XCTAssertEqual(state.selection, 1)
            XCTAssertEqual(container.tabBar.items?.map(\.title), titles.map(Optional.some))
            XCTAssertEqual(container.tabBar.items?.map(\.accessibilityLabel), titles.map(Optional.some))
            XCTAssertEqual(container.tabBar.items?.map(\.accessibilityIdentifier), identifiers)
        }
    }
    private func findTabContainer(in controller: UIViewController) -> RootTabContainerController? {
        if let container = controller as? RootTabContainerController { return container }
        for child in controller.children { if let container = findTabContainer(in: child) { return container } }
        return nil
    }

    func testPlayerReservesSpaceAboveTabsAndHidesWhenKeyboardAppears() throws {
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        pager.setViewControllers([UIViewController()], direction: .forward, animated: false)
        let container = RootTabContainerController(pager: pager)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene); window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = container; window.makeKeyAndVisible()
        container.setPlayer(AnyView(Text("Synthetic audiobook").frame(height: 72)))
        window.layoutIfNeeded(); container.view.layoutIfNeeded(); container.view.layoutIfNeeded()
        let player = try XCTUnwrap(container.playerView)
        XCTAssertLessThanOrEqual(player.frame.maxY, container.tabBar.frame.minY + 0.5)
        XCTAssertGreaterThanOrEqual(pager.view.safeAreaInsets.bottom, container.tabBar.frame.height + 72 - 0.5)
        let playerAndBarInset = pager.additionalSafeAreaInsets.bottom
        container.hidesPlayerForComposer = true
        container.view.layoutIfNeeded()
        XCTAssertTrue(player.isHidden)
        XCTAssertTrue(player.accessibilityElementsHidden)
        XCTAssertEqual(pager.additionalSafeAreaInsets.bottom, playerAndBarInset - 72, accuracy: 0.5)
        XCTAssertEqual(pager.view.frame.maxY, container.view.bounds.maxY, accuracy: 0.5)
        container.hidesPlayerForComposer = false
        XCTAssertFalse(player.isHidden)
        container.updateKeyboardOcclusion(CGRect(x: 0, y: 539, width: 402, height: 335))
        container.view.layoutIfNeeded(); container.view.layoutIfNeeded()
        XCTAssertTrue(player.isHidden)
        XCTAssertEqual(pager.view.frame.maxY, 539, accuracy: 0.5)
        XCTAssertEqual(pager.additionalSafeAreaInsets.bottom, 0, accuracy: 0.5)
        container.setPlayer(AnyView(Color.blue.frame(height: 72)))
        container.view.layoutIfNeeded()
        XCTAssertTrue(player.isHidden, "Updating playback must not reveal it while typing")
        container.updateKeyboardOcclusion(nil)
        container.view.layoutIfNeeded(); container.view.layoutIfNeeded()
        XCTAssertTrue(container.playerView === player)
        XCTAssertFalse(player.isHidden)
        XCTAssertGreaterThanOrEqual(pager.view.safeAreaInsets.bottom, container.tabBar.frame.height + 72 - 0.5)
        container.setPlayer(nil)
        container.view.layoutIfNeeded()
        XCTAssertNil(container.playerView)
        XCTAssertLessThan(pager.additionalSafeAreaInsets.bottom, 72)
        window.isHidden = true
    }
    func testHostedPageDrawsBehindTheBarAndReservesItsSafeActionArea() throws {
        for size in [CGSize(width: 402, height: 874), CGSize(width: 874, height: 402)] {
            let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
            pager.setViewControllers([UIViewController()], direction: .forward, animated: false)
            let container = RootTabContainerController(pager: pager)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene); window.frame = CGRect(origin: .zero, size: size)
            window.rootViewController = container; window.makeKeyAndVisible()
            window.layoutIfNeeded(); container.view.layoutIfNeeded(); container.view.layoutIfNeeded()
            XCTAssertEqual(pager.view.frame.maxY, container.view.bounds.maxY, accuracy: 0.5,
                           "Book content must be able to draw behind transparent tabs")
            XCTAssertGreaterThanOrEqual(pager.view.safeAreaInsets.bottom, container.tabBar.bounds.height - 0.5,
                                        "Safe content and composers still remain above the bar")
            XCTAssertEqual(container.tabBar.standardAppearance.selectionIndicatorTintColor?.cgColor.alpha ?? 0, 0,
                           "UIKit treats nil and transparent selection indicators as no background")
            let measured = container.tabBar.sizeThatFits(CGSize(width: container.view.bounds.width, height: .greatestFiniteMagnitude)).height
            XCTAssertEqual(container.tabBar.bounds.height, ceil(measured), accuracy: 0.5,
                           "Reserve native fitting height, including its current safe area, instead of a fixed 49pt")
            XCTAssertEqual(container.tabBar.frame.maxY, container.view.bounds.maxY, accuracy: 0.5)
            window.isHidden = true
        }
    }
    func testPagerContractsForKeyboardAndRestoresWithoutMovingTheTabBar() throws {
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        pager.setViewControllers([UIViewController()], direction: .forward, animated: false)
        let container = RootTabContainerController(pager: pager)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene); window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = container; window.makeKeyAndVisible()
        window.layoutIfNeeded(); container.view.layoutIfNeeded(); container.view.layoutIfNeeded()
        XCTAssertNotNil(container.view.window, "Screen-coordinate conversion requires an attached scene window")
        let nativeBarFrame = container.tabBar.frame
        // Drive the same screen-frame conversion path used by real keyboard notifications.
        container.updateKeyboardOcclusion(CGRect(x: 0, y: 539, width: 402, height: 335))
        container.view.layoutIfNeeded()
        XCTAssertEqual(pager.view.frame.maxY, 539, accuracy: 0.5)
        XCTAssertEqual(container.tabBar.frame, nativeBarFrame)
        container.updateKeyboardOcclusion(CGRect(x: 0, y: 874, width: 402, height: 0))
        container.view.layoutIfNeeded()
        XCTAssertEqual(pager.view.frame.maxY, container.view.bounds.maxY, accuracy: 0.5)
        XCTAssertEqual(container.tabBar.frame, nativeBarFrame)
        container.updateKeyboardOcclusion(nil)
        container.view.layoutIfNeeded()
        XCTAssertEqual(pager.view.frame.maxY, container.view.bounds.maxY, accuracy: 0.5)
        window.isHidden = true
    }

    func testKeyboardFrameIntersectionHandlesHiddenOffscreenAndOffsetViewports() {
        let bounds = CGRect(x: 20, y: 40, width: 402, height: 874)
        XCTAssertEqual(RootTabContainerController.availablePageHeight(bounds: bounds, keyboardFrame: nil), 874)
        XCTAssertEqual(RootTabContainerController.availablePageHeight(bounds: bounds, keyboardFrame: CGRect(x: 20, y: 579, width: 402, height: 335)), 539)
        XCTAssertEqual(RootTabContainerController.availablePageHeight(bounds: bounds, keyboardFrame: CGRect(x: 20, y: 914, width: 402, height: 0)), 874)
        XCTAssertEqual(RootTabContainerController.availablePageHeight(bounds: bounds, keyboardFrame: CGRect(x: 900, y: 579, width: 402, height: 335)), 874)
        XCTAssertEqual(RootTabContainerController.availablePageHeight(bounds: bounds, keyboardFrame: CGRect(x: 20, y: 0, width: 402, height: 1000)), 0)
    }

}

@MainActor private final class RootTabLanguageProbe: ObservableObject {
    @Published var language = InterfaceLanguage.chinese
    @Published var selection = 1
}

private struct RootTabLanguageHarness: View {
    @ObservedObject var state: RootTabLanguageProbe
    var body: some View {
        RootTabPager(selection: $state.selection, pages: [AnyView(Text("Synthetic library")), AnyView(Text("Synthetic chat")), AnyView(Text("Synthetic journal"))],
                     canSwipe: true, reduceMotion: true, interfaceLanguage: state.language)
            .environment(\.locale, state.language.locale)
    }
}

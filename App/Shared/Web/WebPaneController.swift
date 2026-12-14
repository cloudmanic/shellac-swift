//
// WebPaneController.swift
// Shellac
//
// Created on 2026-12-13.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI
import WebKit
#if os(macOS)
import AppKit
typealias PlatformView = NSView
#else
import UIKit
typealias PlatformView = UIView
#endif

/// The web view used in browser panes. It tells the app when the person clicks in it, and
/// on the Mac it lets the app add the pane's own items to the right-click menu.
final class PaneWebView: WKWebView {
    var onFocus: (() -> Void)?
    #if os(macOS)
    var onMenu: ((NSMenu) -> Void)?

    /// A click puts the person in this pane, so the menu bar acts on it.
    override func mouseDown(with event: NSEvent) {
        onFocus?()
        super.mouseDown(with: event)
    }

    /// Reports the keyboard coming here, for the same reason as a click.
    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?() }
        return took
    }

    /// Lets the app change the page's right-click menu just before it opens.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        onMenu?(menu)
    }
    #endif
}

/// Hears from the page that the person clicked or typed in it. The page holds its handlers
/// strongly, so this small object stands between it and the controller.
@MainActor
private final class ActionRelay: NSObject, WKScriptMessageHandler {
    weak var controller: WebPaneController?

    /// Passes the page's message on.
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        controller?.personActed()
    }
}

/// Owns one browser pane's web view and keeps it in step with the page saved in the layout.
///
/// Only a change the person on this device made is saved: a typed address, a click, back
/// or forward. A page that moves by itself, such as a redirect after another device's
/// address was opened here, is not saved, or two devices could send a page back and forth.
@MainActor
final class WebPaneController: NSObject, ObservableObject {
    let machineID: String
    let paneID: String
    let webView: PaneWebView
    /// The container that shows the web view now. The newest one made for this pane.
    weak var host: PlatformView?
    private weak var store: LayoutStore?

    @Published private(set) var address = ""
    @Published private(set) var title = ""
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var loading = false
    @Published private(set) var progress = 0.0
    /// Why the last page did not open, in words to show.
    @Published var failure: String?
    /// Set to ask the pane's view to put the keyboard in its address field.
    @Published var wantsAddressField = false

    /// The address from the layout that this pane opened or saved last.
    private var followed: String?
    /// When the person last clicked, typed or tapped in this pane.
    private var actedAt: Date?
    /// True while a page the person asked for is loading.
    private var personNavigation = false
    private var watchers: [NSKeyValueObservation] = []
    private let relay: ActionRelay
    private static let messageName = "shellacAct"

    /// Tells the app each time the person clicks, taps or types in the page. Clicks in a
    /// page that changes its address by script reach the app no other way.
    private static let actionScript = """
    (function () {
      if (window.__shellacActs) { return; }
      window.__shellacActs = true;
      var tell = function () { try { window.webkit.messageHandlers.\(messageName).postMessage(1); } catch (e) {} };
      ['pointerdown', 'keydown', 'touchstart'].forEach(function (type) {
        window.addEventListener(type, tell, { capture: true, passive: true });
      });
    })();
    """

    /// Makes the web view for a pane. Logins and cookies are kept on this device and shared
    /// by every browser pane.
    init(machineID: String, paneID: String, store: LayoutStore?) {
        self.machineID = machineID
        self.paneID = paneID
        self.store = store
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.userContentController.addUserScript(WKUserScript(source: Self.actionScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let relay = ActionRelay()
        config.userContentController.add(relay, name: Self.messageName)
        #if os(iOS)
        config.allowsInlineMediaPlayback = true
        #endif
        webView = PaneWebView(frame: .zero, configuration: config)
        self.relay = relay
        super.init()
        relay.controller = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        // People who build web pages expect to inspect them.
        webView.isInspectable = true
        #if os(iOS)
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pulledToRefresh), for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        #endif
        watch()
    }

    /// Follows the web view's address, title and loading state.
    private func watch() {
        watchers = [
            webView.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.addressChanged() } },
            webView.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.titleChanged() } },
            webView.observe(\.canGoBack) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoBack = view.canGoBack } },
            webView.observe(\.canGoForward) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoForward = view.canGoForward } },
            webView.observe(\.isLoading) { [weak self] view, _ in MainActor.assumeIsolated { self?.loading = view.isLoading } },
            webView.observe(\.estimatedProgress) { [weak self] view, _ in MainActor.assumeIsolated { self?.progress = view.estimatedProgress } },
        ]
    }

    // MARK: - Following the layout

    /// Opens the layout's address when it changed since this pane last saw it. The page this
    /// device saved itself comes back the same, so it is not opened again.
    func follow(_ page: BrowserPage) {
        guard page.url != followed else { return }
        followed = page.url
        guard !page.url.isEmpty, page.url != webView.url?.absoluteString, let url = URL(string: page.url) else { return }
        actedAt = nil
        personNavigation = false
        failure = nil
        address = page.url
        webView.load(URLRequest(url: url))
    }

    /// True when the page's latest change came from the person on this device.
    private var personCaused: Bool {
        personNavigation || actedAt.map { Date().timeIntervalSince($0) < 3 } == true
    }

    /// Notes that the person just clicked, typed or tapped here.
    func personActed() { actedAt = Date() }

    /// Shows the new address, and saves it when the person caused it.
    private func addressChanged() {
        let now = webView.url?.absoluteString ?? ""
        if !now.isEmpty { address = now }
        if personCaused { save(now) }
    }

    /// Shows the new title, and names the tab after it when the person caused the change.
    private func titleChanged() {
        title = webView.title ?? ""
        guard personCaused, !title.isEmpty, let store else { return }
        var named = store.document
        named.nameTab(fromPage: paneID, title: title)
        guard named != store.document else { return }
        store.mutate { [paneID, title] in $0.nameTab(fromPage: paneID, title: title) }
    }

    /// Saves an address in the layout, which sends it to every other device.
    private func save(_ url: String) {
        guard WebAddress.isShareable(url), let store else { return }
        followed = url
        guard store.document.web(pane: paneID)?.url != url else { return }
        store.mutate { [paneID] in $0.updateWeb(pane: paneID) { $0.url = url } }
    }

    // MARK: - What the person does

    /// Opens what the person typed in the address field. Returns false for empty text.
    @discardableResult
    func open(_ typed: String) -> Bool {
        guard let url = WebAddress.url(from: typed) else { return false }
        personActed()
        failure = nil
        address = url.absoluteString
        save(url.absoluteString)
        webView.load(URLRequest(url: url))
        return true
    }

    /// Goes back one page.
    func goBack() {
        personActed()
        webView.goBack()
    }

    /// Goes forward one page.
    func goForward() {
        personActed()
        webView.goForward()
    }

    /// Loads the page again. A page that never opened is asked for again from its address.
    func reload() {
        failure = nil
        if webView.url == nil, let followed, let url = URL(string: followed) {
            webView.load(URLRequest(url: url))
        } else {
            webView.reload()
        }
    }

    /// Stops a page that is loading.
    func stop() { webView.stopLoading() }

    #if os(macOS)
    /// Gives the page the keyboard.
    func focus() {
        guard let window = webView.window, window.firstResponder !== webView else { return }
        window.makeFirstResponder(webView)
    }
    #endif

    #if os(iOS)
    /// Loads the page again after a pull down from the top.
    @objc private func pulledToRefresh() { reload() }
    #endif

    /// Puts the web view in the newest container made for this pane. The web view is only
    /// moved, so SwiftUI rebuilding the pane never reloads the page.
    func place(in container: PlatformView) {
        guard host === container, webView.superview !== container else { return }
        webView.removeFromSuperview()
        webView.frame = container.bounds
        #if os(macOS)
        webView.autoresizingMask = [.width, .height]
        #else
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
        container.addSubview(webView)
    }

    /// Stops the page and lets go of the web view, when its pane is gone.
    func shutdown() {
        watchers = []
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageName)
        webView.removeFromSuperview()
    }

    /// Opens an address in the device's own browser or the app it belongs to.
    func openOutside(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    /// True for an address a pane can show. Mail, phone and app links go to their own apps.
    private static func opensHere(_ url: URL) -> Bool {
        ["http", "https", "about", "data", "blob"].contains(url.scheme?.lowercased() ?? "")
    }

    /// Clears the loading state when a page finishes or fails, and keeps a page the
    /// person asked for counting as theirs for a moment, for its title.
    private func navigationEnded() {
        if personNavigation {
            personNavigation = false
            personActed()
        }
        #if os(iOS)
        webView.scrollView.refreshControl?.endRefreshing()
        #endif
    }

    /// Shows why a page did not open. A load that was stopped or handed to another app is
    /// not a failure.
    private func report(_ error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain", error.code == 102 { return }
        failure = error.localizedDescription
    }
}

extension WebPaneController: WKNavigationDelegate, WKUIDelegate {
    /// Lets the page go where a link points, sends other kinds of links to their apps, and
    /// marks a load the person caused.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }
        guard Self.opensHere(url) else {
            openOutside(url)
            return .cancel
        }
        switch navigationAction.navigationType {
        case .linkActivated, .formSubmitted, .formResubmitted, .backForward: personActed()
        default: break
        }
        if navigationAction.targetFrame?.isMainFrame != false, personCaused { personNavigation = true }
        return .allow
    }

    /// Clears an old failure when a new page starts.
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failure = nil
    }

    /// Ends a load that worked.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        navigationEnded()
    }

    /// Ends a load that broke part way.
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationEnded()
        report(error)
    }

    /// Ends a load that never reached the page.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigationEnded()
        report(error)
    }

    /// Brings a page back after its process stopped, which the system does to save memory.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    /// Opens a link that asks for a new window in this pane, because a pane has no windows.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            if navigationAction.navigationType == .linkActivated { personActed() }
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}

/// A thin line across the top of a page that grows while the page loads.
struct LoadingLine: View {
    @Environment(\.theme) private var theme
    let progress: Double

    var body: some View {
        GeometryReader { area in
            Rectangle()
                .fill(SwiftUI.Color(theme.interface.accent))
                .frame(width: area.size.width * max(progress, 0.05), height: 2)
                .animation(.easeOut(duration: 0.2), value: progress)
        }
        .frame(height: 2)
        .allowsHitTesting(false)
    }
}

#if os(macOS)
/// Shows a browser pane's web view inside SwiftUI.
struct WebHost: NSViewRepresentable {
    let controller: WebPaneController

    /// Makes the empty container and makes it the web view's home.
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        controller.host = container
        return container
    }

    /// Moves the web view into the container if it is not there already.
    func updateNSView(_ container: NSView, context: Context) {
        controller.place(in: container)
    }
}
#else
/// Shows a browser pane's web view inside SwiftUI.
struct WebHost: UIViewRepresentable {
    let controller: WebPaneController

    /// Makes the empty container and makes it the web view's home.
    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        controller.host = container
        return container
    }

    /// Moves the web view into the container if it is not there already.
    func updateUIView(_ container: UIView, context: Context) {
        controller.place(in: container)
    }
}
#endif

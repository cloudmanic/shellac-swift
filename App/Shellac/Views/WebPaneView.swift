//
// WebPaneView.swift
// Shellac
//
// Created on 2026-12-13.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// A browser pane: a small toolbar with back, forward, reload and the address, over the page.
/// Without its toolbar the page fills the pane, so it looks like an app and not a browser.
struct WebPaneView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @ObservedObject var browser: WebPaneController
    let page: BrowserPage
    let machineID: String
    let paneID: String
    /// What the address field shows. It follows the page, except while the person types.
    @State private var typed = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        let hasPage = !page.url.isEmpty || !browser.address.isEmpty
        VStack(spacing: 0) {
            if !page.isChromeless { toolbar }
            ZStack(alignment: .top) {
                WebHost(controller: browser)
                    // An empty web view draws white, which would flash in a dark theme.
                    .opacity(hasPage ? 1 : 0)
                if !hasPage { start }
                if let failure = browser.failure { failureNote(failure) }
                if browser.loading { LoadingLine(progress: browser.progress) }
            }
        }
        .onChange(of: browser.wantsAddressField, initial: true) { _, wants in
            guard wants, !page.isChromeless else { return }
            browser.wantsAddressField = false
            // The field exists only once the toolbar is drawn.
            DispatchQueue.main.async { fieldFocused = true }
        }
        .onChange(of: browser.address, initial: true) { _, address in
            if !fieldFocused { typed = address }
        }
        .onChange(of: fieldFocused) { _, focused in
            if focused {
                model.paneFocused(machineID: machineID, paneID: paneID)
            } else {
                typed = browser.address
            }
        }
    }

    /// Back, forward, reload, the address, and the button that hides the toolbar.
    private var toolbar: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "chevron.left", help: "Back") { browser.goBack() }
                .disabled(!browser.canGoBack)
                .opacity(browser.canGoBack ? 1 : 0.35)
            IconButton(symbol: "chevron.right", help: "Forward") { browser.goForward() }
                .disabled(!browser.canGoForward)
                .opacity(browser.canGoForward ? 1 : 0.35)
            IconButton(symbol: browser.loading ? "xmark" : "arrow.clockwise", help: browser.loading ? "Stop" : "Reload Page  \(Shortcuts.reloadPage.label)") {
                if browser.loading { browser.stop() } else { browser.reload() }
            }
            addressField.padding(.horizontal, 4)
            IconButton(symbol: "eye.slash", help: "Hide Toolbar  \(Shortcuts.browserToolbar.label)") {
                model.setChromeless(true, machineID: machineID, paneID: paneID)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
        .background(SwiftUI.Color(theme.interface.window))
        .overlay(alignment: .bottom) {
            Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
        }
    }

    /// The field that shows the page's address and takes a new one.
    private var addressField: some View {
        let secure = browser.address.hasPrefix("https://")
        return HStack(spacing: 6) {
            Image(systemName: secure ? "lock.fill" : "globe")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            TextField("Search or type a web address", text: $typed)
                .textFieldStyle(.plain)
                .font(.system(size: theme.metrics.uiFontSize - 1))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                .focused($fieldFocused)
                .onSubmit {
                    guard browser.open(typed) else { return }
                    fieldFocused = false
                    browser.focus()
                }
                .onExitCommand {
                    typed = browser.address
                    fieldFocused = false
                    browser.focus()
                }
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius).fill(SwiftUI.Color(theme.interface.content)))
        .overlay(
            RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius)
                .stroke(SwiftUI.Color(fieldFocused ? theme.interface.accent : theme.interface.border), lineWidth: fieldFocused ? 1 : 0.5)
        )
    }

    /// What an empty pane shows before its first address.
    private var start: some View {
        VStack(spacing: 10) {
            Image(systemName: "globe")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            Text(page.isChromeless ? "Right-click and choose Show Toolbar to type an address" : "Type a web address above")
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
        }
        .font(.system(size: theme.metrics.uiFontSize))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Why the page did not open, with a way to try again.
    private func failureNote(_ text: String) -> some View {
        VStack(spacing: 8) {
            Text("This page did not open")
                .font(.system(size: theme.metrics.uiFontSize, weight: .medium))
            Text(text)
                .font(.system(size: theme.metrics.uiFontSize - 1))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            Button("Try Again") { browser.reload() }
        }
        .padding(18)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius).stroke(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

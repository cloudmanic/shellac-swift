//
// WebPaneScreen.swift
// Shellac
//
// Created on 2026-12-13.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// A browser pane on iPhone and iPad: back, forward, the address and reload over the page.
/// Without its toolbar the page fills the pane, so it looks like an app and not a browser.
/// A pull down from the top of the page loads it again.
struct WebPaneScreen: View {
    @EnvironmentObject private var model: MobileModel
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
            if !page.isChromeless {
                toolbar
                Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
            }
            ZStack(alignment: .top) {
                WebHost(controller: browser)
                    // An empty web view draws white, which would flash in a dark theme.
                    .opacity(hasPage ? 1 : 0)
                if !hasPage { start }
                if let failure = browser.failure { failureNote(failure) }
                if browser.loading { LoadingLine(progress: browser.progress) }
            }
        }
        .background(SwiftUI.Color(theme.interface.content))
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

    /// Back, forward, the address field and reload.
    private var toolbar: some View {
        HStack(spacing: 0) {
            button(symbol: "chevron.left", label: "Back", enabled: browser.canGoBack) { browser.goBack() }
            button(symbol: "chevron.right", label: "Forward", enabled: browser.canGoForward) { browser.goForward() }
            addressField.padding(.horizontal, 4)
            button(symbol: browser.loading ? "xmark" : "arrow.clockwise", label: browser.loading ? "Stop" : "Reload Page", enabled: true) {
                if browser.loading { browser.stop() } else { browser.reload() }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 46)
        .background(SwiftUI.Color(theme.interface.window))
    }

    /// One toolbar button, with a touch area as tall as the toolbar.
    private func button(symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 38, height: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(SwiftUI.Color(theme.interface.accent))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    /// The field that shows the page's address and takes a new one.
    private var addressField: some View {
        let secure = browser.address.hasPrefix("https://")
        return HStack(spacing: 6) {
            Image(systemName: secure ? "lock.fill" : "globe")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            TextField("Search or type a web address", text: $typed)
                .font(.system(size: theme.metrics.uiFontSize - 1))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($fieldFocused)
                .onSubmit {
                    if browser.open(typed) { fieldFocused = false }
                }
            if fieldFocused, !typed.isEmpty {
                Button { typed = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10).fill(SwiftUI.Color(theme.interface.content)))
    }

    /// What an empty pane shows before its first address.
    private var start: some View {
        VStack(spacing: 12) {
            Image(systemName: "globe")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            Text(page.isChromeless ? "Choose Show Toolbar in the tab's menu to type an address" : "Type a web address above")
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .multilineTextAlignment(.center)
        }
        .font(.system(size: theme.metrics.uiFontSize))
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Why the page did not open, with a way to try again.
    private func failureNote(_ text: String) -> some View {
        VStack(spacing: 10) {
            Text("This page did not open")
                .font(.system(size: theme.metrics.uiFontSize, weight: .semibold))
            Text(text)
                .font(.system(size: theme.metrics.uiFontSize - 2))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .multilineTextAlignment(.center)
            Button("Try Again") { browser.reload() }
                .buttonStyle(.bordered)
        }
        .padding(20)
        .frame(maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

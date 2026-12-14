//
// BrowserPage.swift
// Shellac
//
// Created on 2026-12-13.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// A web page that a pane shows in place of a terminal. It is part of the layout, so every
/// device shows the same page and the same toolbar choice.
public struct BrowserPage: Codable, Equatable, Sendable {
    /// The page's address. Empty until the person types one.
    public var url: String
    /// True when the page shows without its toolbar, so it looks like an app and not a browser.
    public var chromeless: Bool?

    /// Describes a page. A new page has no address and shows its toolbar.
    public init(url: String = "", chromeless: Bool = false) {
        self.url = url
        self.chromeless = chromeless ? true : nil
    }

    /// True when the page shows without its toolbar.
    public var isChromeless: Bool { chromeless == true }
}

/// Turns what a person types in an address field into an address to open.
public enum WebAddress {
    /// The search used for typed words that are not an address.
    static let search = "https://www.google.com/search?q="

    /// The address for typed text: an address as it is, a bare host with `https://` in
    /// front, and anything else as a web search. Nil for empty text.
    public static func url(from typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
           ["http", "https"].contains(scheme), url.host != nil {
            return url
        }
        if looksLikeHost(text), let url = URL(string: (isLocal(text) ? "http://" : "https://") + text), url.host != nil {
            return url
        }
        let words = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))) ?? text
        return URL(string: search + words)
    }

    /// True for an address worth keeping in the layout. Pages such as `about:blank` mean
    /// nothing on another device, so they are never shared.
    public static func isShareable(_ text: String) -> Bool {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https"].contains(scheme) && url.host != nil
    }

    /// The host of an address without a leading `www.`, for a short label.
    public static func host(of text: String) -> String? {
        guard let host = URL(string: text)?.host, !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// True when typed text has the shape of a host, with an optional port and path, such
    /// as `github.com/cloudmanic` or `localhost:3000`.
    private static func looksLikeHost(_ text: String) -> Bool {
        guard !text.contains(" ") else { return false }
        let host = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        let name = host.split(separator: ":", maxSplits: 1).first.map(String.init) ?? host
        return name.contains(".") || name == "localhost"
    }

    /// True for a host on this machine or the local network, which rarely has a certificate.
    private static func isLocal(_ text: String) -> Bool {
        let name = text.split(separator: "/").first?.split(separator: ":").first.map(String.init) ?? text
        return name == "localhost" || name.hasSuffix(".local") || name.allSatisfy { $0.isNumber || $0 == "." }
    }
}

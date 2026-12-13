//
// ChatPieces.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI
import UIKit

/// A picture waiting in the chat box to be sent.
struct ChatAttachment: Identifiable, Equatable {
    let id = UUID()
    /// The file name the picture gets on the agent's machine.
    var name: String
    var data: Data
    var image: UIImage

    /// The largest picture that can be sent, which is the most Core takes in one file.
    static let sizeLimit = 8 * 1024 * 1024

    /// Two attachments are the same only when they are the same pick.
    static func == (a: ChatAttachment, b: ChatAttachment) -> Bool { a.id == b.id }

    /// Builds an attachment from picture bytes, or nil when the bytes are not a picture.
    ///
    /// A photo from a phone's camera is far larger than an agent needs and than Core takes,
    /// so a large picture is made smaller and sent as a JPEG.
    static func make(data: Data) -> ChatAttachment? {
        guard let image = UIImage(data: data) else { return nil }
        return make(image: image, bytes: data.count)
    }

    /// Builds an attachment from a picture. `bytes` is the size of the picture's file, and
    /// nil for a picture with no file, such as one from the clipboard.
    static func make(image: UIImage, bytes: Int? = nil) -> ChatAttachment? {
        let stamp = Int(Date().timeIntervalSince1970 * 1000) % 100_000_000
        let name = "image-\(stamp)-\(Int.random(in: 100...999))"
        let longest = max(image.size.width, image.size.height) * image.scale
        if (bytes ?? 0) <= 1_500_000, longest <= 2400, let png = image.pngData(), png.count <= (bytes == nil ? 1_500_000 : sizeLimit) {
            return ChatAttachment(name: name + ".png", data: png, image: image)
        }
        let scale = min(1, 2400 / max(longest, 1))
        let size = CGSize(width: image.size.width * image.scale * scale, height: image.size.height * image.scale * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = small.jpegData(compressionQuality: 0.85), jpeg.count <= sizeLimit else { return nil }
        return ChatAttachment(name: name + ".jpg", data: jpeg, image: small)
    }
}

/// A message the person sent from the chat view that the agent's conversation does not show yet.
struct PendingMessage: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var attachments: [ChatAttachment] = []
    /// How many of the person's entries the conversation must show before this one is in it.
    var showsAfter: Int
    var error: String?
}

/// A picture in the conversation. A tap opens it at full size.
struct ChatPicture: View {
    @Environment(\.theme) private var theme
    let image: UIImage
    @State private var large = false

    /// Decoded pictures, kept so that scrolling does not decode the same bytes again.
    private static let cache = NSCache<NSString, UIImage>()

    /// The picture for a conversation entry, or nil when its bytes are not a picture.
    static func decoded(_ picture: ChatImage) -> UIImage? {
        if let hit = cache.object(forKey: picture.id as NSString) { return hit }
        guard let image = UIImage(data: picture.data) else { return nil }
        cache.setObject(image, forKey: picture.id as NSString)
        return image
    }

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: 280, maxHeight: 240, alignment: .trailing)
            .clipShape(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius, style: .continuous).strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
            .onTapGesture { large = true }
            .accessibilityLabel("Picture")
            .accessibilityAddTraits(.isButton)
            .fullScreenCover(isPresented: $large) { PictureViewer(image: image) }
    }
}

/// A picture at full size, over the whole screen. A pinch makes it larger.
struct PictureViewer: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topTrailing) {
            SwiftUI.Color.black.ignoresSafeArea()
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .scaleEffect(max(1, zoom * pinch))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gesture(MagnificationGesture()
                    .updating($pinch) { value, state, _ in state = value }
                    .onEnded { zoom = min(max(1, zoom * $0), 6) })
                .onTapGesture(count: 2) { withAnimation { zoom = zoom > 1 ? 1 : 2.5 } }
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 30)).symbolRenderingMode(.hierarchical)
            }
            .tint(.white)
            .padding()
            .accessibilityLabel("Close")
        }
    }
}

/// Text with the fonts and colors of the theme. Bold, italics and inline code come from the
/// marks Markdown left on each run of the text, and a link opens with a tap.
struct RichText: View {
    @Environment(\.theme) private var theme
    let text: AttributedString
    let size: Double
    var weight: Font.Weight = .regular
    /// The room added between lines.
    var lineSpacing: Double = 3
    /// The color of the words. Nil is the main text color.
    var color: HexColor?

    var body: some View {
        Text(styled)
            .lineSpacing(lineSpacing)
            .tint(SwiftUI.Color(theme.interface.accent))
            .foregroundStyle(SwiftUI.Color(color ?? theme.interface.textPrimary))
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The text with a font on each run. Code inside a sentence gets its own ink.
    private var styled: AttributedString {
        var out = text
        for run in text.runs {
            let intent = run.inlinePresentationIntent ?? []
            var font: Font = intent.contains(.code)
                ? .system(size: (size * 0.9).rounded(), weight: weight, design: .monospaced)
                : .system(size: size, weight: intent.contains(.stronglyEmphasized) && weight == .regular ? .semibold : weight)
            if intent.contains(.emphasized) { font = font.italic() }
            out[run.range].font = font
            if intent.contains(.code), run.link == nil { out[run.range].foregroundColor = SwiftUI.Color(theme.codeInk) }
            if intent.contains(.strikethrough) {
                out[run.range].strikethroughStyle = .single
                out[run.range].foregroundColor = SwiftUI.Color(theme.interface.textSecondary)
            }
        }
        return out
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NetworkTrailWire

/// "Body · JSON · 412 bytes" with Pretty and Raw (JSON only) and Copy, then the body text or image.
/// "No body" without a body; only the title for a binary body.
///
/// The kind comes from the bytes (`BodyContent`), not from `Content-Type`. The parsing runs off the main thread.
/// A long text shows its first part and a Show All button, because the text layout runs on the main thread.
struct BodySection: View {
    /// The most text that shows at first, in UTF-8 bytes. Its layout takes about 60 ms; 1 MB takes about 1.4 s.
    private nonisolated static let previewLimit = 64_000

    let data: Data?
    /// The last choice for JSON bodies. It stays for the next request and after NetworkTrail starts again.
    @AppStorage("inspector.bodyFormat") private var format = BodyFormat.pretty
    /// Nil while the body is parsed.
    @State private var content: BodyContent?
    /// `content` with its text cut at `previewLimit`. The same as `content` for a shorter body.
    @State private var preview: BodyContent?
    /// True after Show All. False again for each new body.
    @State private var showsAll = false
    /// The decoded image for an image body, made once for each body.
    @State private var image: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Body")
                    .font(.headline)
                if let summary {
                    Text("· " + summary)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if case .json = content {
                    Picker("Format", selection: $format) {
                        Text("Pretty").tag(BodyFormat.pretty)
                        Text("Raw").tag(BodyFormat.raw)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if let copy {
                    Button("Copy", action: copy)
                }
            }
            .controlSize(.small)
            if isCut {
                HStack(spacing: 6) {
                    Text("Only the first \(byteCountText(Self.previewLimit)) show.")
                        .foregroundStyle(.secondary)
                    Button("Show All") { showsAll = true }
                }
                .controlSize(.small)
            }
            switch showsAll ? content : preview {
            case .empty:
                Text("No body")
                    .foregroundStyle(.secondary)
            case .json(let json, let raw):
                BodyTextView(content: format == .pretty ? .json(json) : .plain(raw))
            case .text(let text):
                BodyTextView(content: .plain(text))
            case .image(let bodyImage):
                if let image {
                    // Smaller to fit the width, never larger than 1 point for each pixel.
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: CGFloat(bodyImage.pixelWidth))
                        .accessibilityLabel("Body image")
                        .padding(8)
                        .background(.quaternary, in: .rect(cornerRadius: 8))
                }
            case .binary, nil:
                EmptyView()
            }
        }
        .task(id: data) {
            content = nil
            preview = nil
            showsAll = false
            image = nil
            let data = data
            let (parsed, start) = await Task.detached(priority: .userInitiated) {
                let content = BodyContent(data: data)
                return (content, content.prefix(utf8Limit: Self.previewLimit))
            }.value
            // A newer body may have started its own parsing.
            guard !Task.isCancelled else { return }
            if case .image = parsed, let data {
                image = NSImage(data: data)
            }
            content = parsed
            preview = start
        }
    }

    /// "JSON · 412 bytes", "Text · 23 bytes", "PNG · 100 × 100 px · 8 kB", or "Binary · 2 kB".
    /// Nil without a body and while parsing.
    private var summary: String? {
        guard let data, let content else { return nil }
        let size = byteCountText(data.count)
        switch content {
        case .empty: return nil
        case .json: return "JSON · " + size
        case .text: return "Text · " + size
        case .image(let image): return "\(image.format.rawValue) · \(image.pixelWidth) × \(image.pixelHeight) px · " + size
        case .binary: return "Binary · " + size
        }
    }

    /// True while only the first part of the text shows.
    private var isCut: Bool {
        !showsAll && text(of: preview)?.utf8.count != text(of: content)?.utf8.count
    }

    /// The text of `content` in the chosen format. Nil for a body that does not show as text.
    private func text(of content: BodyContent?) -> String? {
        switch content {
        case .json(let json, let raw): format == .pretty ? json.text : raw
        case .text(let text): text
        case .empty, .image, .binary, nil: nil
        }
    }

    /// Copies the full text, also while only its first part shows, or the image.
    /// Nil without a body, for a binary body, and while parsing.
    private var copy: (() -> Void)? {
        if let text = text(of: content) {
            return { Pasteboard.copy(text) }
        }
        if case .image(let image) = content, let data {
            return { Pasteboard.copyImage(data, type: image.format.utType) }
        }
        return nil
    }
}

private extension BodyImage.Format {
    var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .gif: .gif
        case .heic: .heic
        case .webp: .webP
        }
    }
}

/// The JSON formats. The raw value is saved in `UserDefaults`.
private enum BodyFormat: String {
    case pretty
    case raw
}

/// Selectable body text that does not scroll: it is as high as its text, and the inspector scrolls it.
/// AppKit, because a SwiftUI `Text` is slow with long bodies.
private struct BodyTextView: NSViewRepresentable {
    enum Content: Equatable {
        /// Syntax colors: keys in the text color, strings red, numbers blue, `true`, `false`, and `null` pink,
        /// punctuation gray.
        case json(PrettyJSON)
        case plain(String)
    }

    let content: Content

    func makeNSView(context: Context) -> FittingTextView {
        // TextKit 1: `layoutManager` gives the height of the text.
        let textView = FittingTextView(usingTextLayoutManager: false)
        textView.isEditable = false
        textView.isRichText = false
        textView.drawsBackground = false
        textView.isVerticallyResizable = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.setContentHuggingPriority(.required, for: .vertical)
        textView.setContentCompressionResistancePriority(.required, for: .vertical)
        return textView
    }

    func updateNSView(_ textView: FittingTextView, context: Context) {
        guard context.coordinator.shownContent != content else { return }
        context.coordinator.shownContent = content
        textView.textStorage?.setAttributedString(attributedText)
        textView.invalidateIntrinsicContentSize()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    /// The content in the text view, so that an update with the same content does not set the text again.
    final class Coordinator {
        var shownContent: Content?
    }

    private var attributedText: NSAttributedString {
        let font = NSFont.monospacedSystemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize,
            weight: .regular
        )
        switch content {
        case .plain(let text):
            return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        case .json(let json):
            let text = NSMutableAttributedString(
                string: json.text,
                attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
            )
            for token in json.tokens {
                text.addAttribute(.foregroundColor, value: Self.color(for: token.kind), range: NSRange(token.range))
            }
            return text
        }
    }

    private static func color(for kind: PrettyJSON.TokenKind) -> NSColor {
        switch kind {
        case .key: .labelColor
        case .string: .systemRed
        case .number: .systemBlue
        case .literal: .systemPink
        }
    }
}

/// A text view as high as its text at its frame width. SwiftUI sets the width.
///
/// Not `sizeThatFits`: SwiftUI calls it with many trial widths (0, infinity, other column widths),
/// and each width lays out the full text again.
private final class FittingTextView: NSTextView {
    override var intrinsicContentSize: NSSize {
        // Before SwiftUI sets the width, a layout would put each character on its own line.
        guard frame.width > 0, let textContainer, let layoutManager else {
            return NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
        }
        layoutManager.ensureLayout(for: textContainer)
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(layoutManager.usedRect(for: textContainer).height))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged {
            invalidateIntrinsicContentSize()
        }
    }
}

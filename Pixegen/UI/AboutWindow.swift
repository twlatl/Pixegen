import AppKit
import SwiftUI

/// Pixegen ▸ About Pixegen: the app icon, name and version above the credits (`Credits.html`). One
/// window, brought forward again if it's already open.
@MainActor
final class AboutWindowController: NSObject {
    static let shared = AboutWindowController()
    static let size = NSSize(width: 400, height: 432)

    private(set) var window: NSWindow?

    func show() {
        let window = self.window ?? makeWindow()
        let isOpening = !window.isVisible
        window.makeKeyAndOrderFront(nil)
        if isOpening { window.center() }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "About Pixegen"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("aboutWindow")
        // Open over a full-screen project window, rather than in a separate space.
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        // In a plain container: as the content view itself, the hosting view sizes the window to fit,
        // adding the title bar's height on top of `size` although the content runs under the bar.
        let host = NSHostingView(rootView: AboutView())
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: Self.size)
        host.autoresizingMask = [.width, .height]
        let container = NSView(frame: host.frame)
        container.addSubview(host)
        window.contentView = container
        window.setFrame(NSRect(origin: .zero, size: Self.size), display: false)
        self.window = window
        return window
    }

    /// The bundle's version, "Version 1.0".
    static func versionString(bundle: Bundle = .main) -> String {
        "Version " + (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    }

    /// The app icon, from the asset catalog rather than the Dock's copy, which macOS caches and can
    /// keep showing an older icon.
    static var appIcon: NSImage { NSImage(named: "AppIcon") ?? NSApp.applicationIconImage }

    /// `Credits.html` in the window's type: the system font, semibold where the HTML is bold, in a
    /// secondary color, keeping its links and paragraphs.
    static func credits(bundle: Bundle = .main) -> NSAttributedString {
        guard let url = bundle.url(forResource: "Credits", withExtension: "html"),
              let data = try? Data(contentsOf: url),
              let credits = NSMutableAttributedString(html: data, documentAttributes: nil)
        else { return NSAttributedString() }
        let all = NSRange(location: 0, length: credits.length)
        credits.enumerateAttribute(.font, in: all) { font, range, _ in
            let bold = (font as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true
            credits.addAttribute(.font, value: NSFont.systemFont(ofSize: 14, weight: bold ? .semibold : .regular), range: range)
        }
        credits.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: all)
        // Names without underlines, which would make the list busy; they still show a pointing hand.
        credits.removeAttribute(.underlineStyle, range: all)
        return credits
    }
}

/// The credits in a selectable text view that scrolls: SwiftUI's `Text` would drop the HTML's
/// paragraph spacing.
private struct CreditsView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        // Margins inside the scroll view, so it runs to the window's edges.
        text.textContainerInset = NSSize(width: 44, height: 16)
        text.textContainer?.lineFragmentPadding = 0
        text.linkTextAttributes = [.foregroundColor: NSColor.secondaryLabelColor, .cursor: NSCursor.pointingHand]
        text.textStorage?.setAttributedString(AboutWindowController.credits())
        text.setAccessibilityLabel("Credits")
        text.setAccessibilityIdentifier("aboutCredits")
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}
}

private struct AboutView: View {
    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: AboutWindowController.appIcon)
                .resizable().frame(width: 96, height: 96)
                .padding(.bottom, 8)
            Text("Pixegen").font(.system(size: 26, weight: .bold))
            Text(AboutWindowController.versionString())
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .accessibilityIdentifier("aboutVersion")
                .padding(.top, 4)
            Divider()
                .padding(.top, 20)
            CreditsView()
        }
        .padding(.top, 32)
        .frame(width: AboutWindowController.size.width, height: AboutWindowController.size.height)
        // Under the title bar too, so the window is `size` rather than that plus the bar's height.
        .ignoresSafeArea()
    }
}

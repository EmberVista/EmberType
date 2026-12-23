import AppKit

/// The full license text stays in the signed bundle. The reader never opens
/// a browser, starts a download or edits the original resource.
@MainActor
enum SoftwareLicenses {
    private static var openWindow: NSWindow?

    static func show() {
        if let openWindow {
            NSApp.activate()
            openWindow.makeKeyAndOrderFront(nil)
            return
        }
        guard let url = Bundle.main.url(forResource: "SoftwareLicenses", withExtension: "txt"),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            let alert = NSAlert()
            alert.messageText = "Software licenses are unavailable"
            alert.informativeText = "The license file is missing from this copy of EmberType. Please reinstall the app."
            alert.runModal()
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 710, height: 575),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "EmberType Software Licenses"
        window.minSize = NSSize(width: 370, height: 260)
        window.isReleasedWhenClosed = false
        let scrollView = NSTextView.scrollableTextView()
        guard let text = scrollView.documentView as? NSTextView else { return }
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.usesFindBar = true
        text.textContainerInset = NSSize(width: 22, height: 20)
        text.font = .systemFont(ofSize: 14)
        text.textColor = .textColor
        text.string = content
        text.setAccessibilityLabel("EmberType software licenses and credits")
        window.contentView = scrollView
        window.center()
        window.makeFirstResponder(text)
        openWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

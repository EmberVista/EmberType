import Foundation
import AppKit

/// Coordinate short-lived pasteboard writes on the main actor. A change of
/// owner cancels all remaining actions, including any automatic Return. Two
/// overlapping dictations must restore the original items only once.
@MainActor
final class DictationPaste {
    private let board: NSPasteboard
    private var pending: (generation: Int, original: [NSPasteboardItem]?)?

    init(board: NSPasteboard) {
        self.board = board
    }

    private func snapshot() -> [NSPasteboardItem]? {
        guard let items = board.pasteboardItems else { return nil }
        var copies: [NSPasteboardItem] = []
        for item in items {
            let copy = NSPasteboardItem()
            // Preserve each item separately. Never clear the user's clipboard
            // if a delayed provider cannot supply a representation.
            for type in item.types {
                guard let value = item.data(forType: type), copy.setData(value, forType: type) else { return nil }
            }
            copies.append(copy)
        }
        return copies
    }

    func stage(_ text: String, restore: Bool) -> Int? {
        guard !text.isEmpty, let item = ClipboardManager.textItem(text, transient: restore) else { return nil }
        let before = board.changeCount
        var saved: [NSPasteboardItem]?
        if restore {
            if let pending, pending.generation == before, let original = pending.original {
                saved = original
            } else {
                guard let items = snapshot() else { return nil }
                saved = items
            }
        }
        guard board.changeCount == before else { return nil }
        let generation = board.clearContents()
        pending = (generation, saved)
        guard board.writeObjects([item]), board.changeCount == generation else {
            finish(generation)
            return nil
        }
        return generation
    }

    func canDeliver(_ generation: Int, to destination: pid_t?, current: pid_t?) -> Bool {
        destination != nil && destination == current &&
        pending?.generation == generation && board.changeCount == generation
    }

    func finish(_ generation: Int) {
        guard let entry = pending, entry.generation == generation else { return }
        pending = nil
        guard let items = entry.original, board.changeCount == generation else { return }
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }
}

@MainActor
enum CursorPaster {
    private static let delivery = DictationPaste(board: .general)

    static func pasteAtCursor(_ text: String, autoSend: Bool = false) {
        let defaults = UserDefaults.standard
        let restore = defaults.object(forKey: "restoreClipboardAfterPaste") as? Bool ?? true
        let setting = defaults.double(forKey: "clipboardRestoreDelay")
        let delay = (1.0...5.0).contains(setting) ? setting : 1.0
        let destination = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let destination, let generation = delivery.stage(text, restore: restore) else {
            if !text.isEmpty {
                NotificationManager.shared.showNotification(title: "Couldn’t prepare the clipboard for pasting.", type: .error)
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            delivery.finish(generation)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard delivery.canDeliver(generation, to: destination, current: NSWorkspace.shared.frontmostApplication?.processIdentifier) else {
                delivery.finish(generation)
                return
            }
            let success = defaults.bool(forKey: "UseAppleScriptPaste") ? pasteUsingAppleScript() : pasteUsingCommandV()
            guard success else {
                delivery.finish(generation)
                NotificationManager.shared.showNotification(title: "Couldn’t paste. Check Accessibility in Settings.", type: .error)
                return
            }
            guard autoSend else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard delivery.canDeliver(generation, to: destination, current: NSWorkspace.shared.frontmostApplication?.processIdentifier) else { return }
                pressEnter()
            }
        }
    }

    private static func pasteUsingAppleScript() -> Bool {
        guard AXIsProcessTrusted() else {
            return false
        }

        let script = """
        tell application "System Events"
            keystroke "v" using command down
        end tell
        """

        var error: NSDictionary?
        if let scriptObject = NSAppleScript(source: script) {
            _ = scriptObject.executeAndReturnError(&error)
            return error == nil
        }
        return false
    }

    private static func pasteUsingCommandV() -> Bool {
        guard AXIsProcessTrusted() else { return false }

        let source = CGEventSource(stateID: .hidSystemState)

        let cmdDown = CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: true)
        let vDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)
        let vUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
        let cmdUp = CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: false)

        guard let cmdDown, let vDown, let vUp, let cmdUp else { return false }
        cmdDown.flags = .maskCommand
        vDown.flags = .maskCommand
        vUp.flags = .maskCommand

        cmdDown.post(tap: .cghidEventTap)
        vDown.post(tap: .cghidEventTap)
        vUp.post(tap: .cghidEventTap)
        cmdUp.post(tap: .cghidEventTap)
        return true
    }

    // Simulate pressing the Return / Enter key
    private static func pressEnter() {
        guard AXIsProcessTrusted() else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        let enterDown = CGEvent(keyboardEventSource: source, virtualKey: 0x24, keyDown: true)
        let enterUp = CGEvent(keyboardEventSource: source, virtualKey: 0x24, keyDown: false)
        guard let enterDown, let enterUp else { return }
        enterDown.post(tap: .cghidEventTap)
        enterUp.post(tap: .cghidEventTap)
    }
}

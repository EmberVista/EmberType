import SwiftUI
import AppKit

struct ClipboardManager {
    enum ClipboardError: Error {
        case copyFailed
        case accessDenied
    }

    static func textItem(_ text: String, transient: Bool) -> NSPasteboardItem? {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { return nil }
        if let source = Bundle.main.bundleIdentifier {
            guard item.setString(source, forType: .init("org.nspasteboard.source")) else { return nil }
        }
        if transient {
            guard item.setData(Data(), forType: .init("org.nspasteboard.TransientType")) else { return nil }
        }
        return item
    }

    static func setClipboard(_ text: String, transient: Bool = false) -> Bool {
        guard let item = textItem(text, transient: transient) else { return false }
        let board = NSPasteboard.general
        board.clearContents()
        return board.writeObjects([item])
    }

    static func copyToClipboard(_ text: String) -> Bool {
        return setClipboard(text, transient: false)
    }

    static func getClipboardContent() -> String? {
        return NSPasteboard.general.string(forType: .string)
    }
}

struct ClipboardMessageModifier: ViewModifier {
    @Binding var message: String
    
    func body(content: Content) -> some View {
        content
            .overlay(
                Group {
                    if !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundColor(.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.1))
                            .cornerRadius(4)
                            .transition(.opacity)
                            .animation(.easeInOut, value: message)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding()
            )
    }
}

extension View {
    func clipboardMessage(_ message: Binding<String>) -> some View {
        self.modifier(ClipboardMessageModifier(message: message))
    }
}

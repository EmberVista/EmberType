import Foundation
import AppKit
import SelectedTextKit

class SelectedTextService {
    static func fetchSelectedText() async -> String? {
        let strategies: [TextStrategy] = [.accessibility, .menuAction]
        return try? await SelectedTextManager.shared.getSelectedText(strategies: strategies)
    }
}

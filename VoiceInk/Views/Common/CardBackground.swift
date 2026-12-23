import SwiftUI

struct CardBackground: View {
    var isSelected: Bool
    var cornerRadius: CGFloat = 12
    var useAccentGradientWhenSelected = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(isSelected ? Ember.selection : Ember.panel)
            .overlay(shape.strokeBorder(isSelected ? Ember.ink.opacity(0.6) : Ember.line, lineWidth: 1))
    }
}

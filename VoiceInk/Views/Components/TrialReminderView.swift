import SwiftUI

/// Inline, dismissible and intentionally free of a default purchase shortcut.
struct TrialReminderView: View {
    let daysRemaining: Int
    let onBuy: () -> Void
    let onLater: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hourglass").foregroundStyle(Ember.ink)
            Text(TrialReminderRules.title(daysRemaining: daysRemaining))
                .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 6)
            Button("Upgrade or activate", action: onBuy)
                .buttonStyle(EmberButtonStyle(kind: .link))
            Button(action: onLater) { Image(systemName: "xmark").font(.caption) }
                .buttonStyle(EmberButtonStyle(kind: .quiet))
                .accessibilityLabel("Dismiss reminder")
        }
        .padding(.vertical, 5).padding(.horizontal, 22)
        .background(Ember.selection)
    }
}

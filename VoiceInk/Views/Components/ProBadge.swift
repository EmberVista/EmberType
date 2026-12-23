import SwiftUI

struct ProBadge: View {
    var body: some View {
        Text("PRO")
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1).fixedSize()
            .foregroundStyle(Ember.ink)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Ember.selection)
            )
    }
}

#Preview {
    ProBadge()
} 
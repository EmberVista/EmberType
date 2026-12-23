import SwiftUI

struct TranscriptionListItem: View {
    let transcription: Transcription
    let isSelected, multi, isChecked: Bool
    let onSelect: () -> Void
    @State private var hover = false
    private var marked: Bool { multi ? isChecked : isSelected }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Image(systemName: multi ? (isChecked ? "checkmark.circle.fill" : "circle") : transcription.recordingSymbol)
                    Text(transcription.timestamp, format: .dateTime.hour().minute())
                    Spacer()
                    Text(transcription.shortDuration).monospacedDigit()
                }
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(marked ? Ember.ink : Ember.secondary)
                Text(transcription.isReadable ? String(transcription.readableText.prefix(180)) :
                        transcription.emptyResultTitle)
                    .font(.system(size: 13.5, weight: marked ? .medium : .regular))
                    .lineSpacing(2).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(11).background(marked ? Ember.selection : hover ? Ember.raised : .clear,
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.accessibilityAddTraits(marked ? .isSelected : [])
    }
}

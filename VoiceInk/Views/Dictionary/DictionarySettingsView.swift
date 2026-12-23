import SwiftUI
import SwiftData

struct DictionarySettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var selectedSection: DictionarySection = .replacements
    let whisperPrompt: WhisperPrompt
    
    enum DictionarySection: String, CaseIterable {
        case replacements = "Word Replacements"
        case spellings = "Vocabulary"
        
        var description: String {
            switch self {
            case .spellings:
                return "Send names and terms to text enhancement."
            case .replacements:
                return "Replace phrases as you dictate. Works offline."
            }
        }
        
        var icon: String {
            switch self {
            case .spellings:
                return "character.book.closed.fill"
            case .replacements:
                return "arrow.2.squarepath"
            }
        }
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                EmberHeading("Dictionary") {
                    Button {
                        DictionaryImportExportService.shared.importDictionary(into: modelContext)
                    } label: { Label("Import", systemImage: "square.and.arrow.down") }
                    .buttonStyle(EmberButtonStyle(kind: .quiet))
                    Button {
                        DictionaryImportExportService.shared.exportDictionary(from: modelContext)
                    } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .buttonStyle(EmberButtonStyle(kind: .quiet))
                }
                .padding(.bottom, -12)
                HStack(spacing: 12) {
                    ForEach(DictionarySection.allCases, id: \.self) { section in
                        SectionCard(section: section, isSelected: selectedSection == section,
                                    action: { selectedSection = section })
                    }
                }
                selectedSectionContent
            }.padding(.horizontal, 28).padding(.bottom, 25)
        }
        .background(Ember.page)
    }

    private var selectedSectionContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            switch selectedSection {
            case .spellings:
                VocabularyView(whisperPrompt: whisperPrompt)
                    .background(CardBackground(isSelected: false))
            case .replacements:
                WordReplacementView()
                    .background(CardBackground(isSelected: false))
            }
        }
    }
}

struct SectionCard: View {
    let section: DictionarySettingsView.DictionarySection
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: section.icon)
                    .font(.system(size: 19))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Ember.ink : Ember.secondary)
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(section.rawValue)
                        .font(.headline)
                    
                    Text(section.description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(CardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
    }
} 

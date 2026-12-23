import SwiftUI
import SwiftData

struct TranscriptionHistoryView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var whisper: WhisperState
    @FocusState private var searching: Bool
    @State private var query = ""
    @State private var search = ""
    @State private var limit = 50
    @State private var selectedID: UUID?
    @State private var multi = false
    @State private var checked: Set<UUID> = []
    @State private var listVisible = true
    @State private var confirmDelete = false
    @State private var analysis = false
    @State private var error: String?
    private let embedded: Bool

    init(initialID: UUID? = nil, embedded: Bool = false) {
        _selectedID = State(initialValue: initialID)
        self.embedded = embedded
    }

    var body: some View {
        VStack(spacing: 0) {
            EmberHeading("History") {
                Button { listVisible.toggle() } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(EmberButtonStyle(kind: .quiet))
                    .accessibilityLabel(listVisible ? "Hide transcript list" : "Show transcript list")
                    .help(listVisible ? "Hide transcript list" : "Show transcript list")
                if listVisible {
                    searchField
                    Button(multi ? "Done" : "Select") {
                        multi.toggle()
                        checked.removeAll()
                    }.buttonStyle(EmberButtonStyle(kind: .quiet))
                }
                if !listVisible {
                    Button {
                        listVisible = true
                        Task { @MainActor in
                            await Task.yield()
                            searching = true
                        }
                    } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(EmberButtonStyle(kind: .quiet)).keyboardShortcut("f")
                    .help("Find transcripts").accessibilityLabel("Find transcripts")
                }
                if embedded {
                    Button {
                        HistoryWindowController.shared.showHistoryWindow(
                            modelContainer: context.container, whisperState: whisper, initialID: selectedID
                        )
                    } label: { Image(systemName: "rectangle.on.rectangle") }
                    .buttonStyle(EmberButtonStyle(kind: .quiet)).help("Open in a separate window")
                    .accessibilityLabel("Open history in a separate window")
                }
            }
            .padding(.horizontal, 19)
            Divider()
            if multi && listVisible { bulkActions }
            HistoryPage(search: search, limit: $limit, selectedID: $selectedID, multi: multi, checked: $checked,
                        listVisible: listVisible, onDelete: {
                            checked = [$0]
                            confirmDelete = true
                        }, onNew: { id in
                            search = ""
                            query = ""
                            limit = 50
                            selectedID = id
                        })
        }
        .background(Ember.page)
        .task(id: query) {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard search != term else { return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            checked.removeAll()
            selectedID = nil
            search = term
            limit = 50
        }
        .onReceive(NotificationCenter.default.publisher(for: .showDetachedTranscript)) { event in
            if !embedded, let id = event.object as? UUID {
                query = ""
                search = ""
                selectedID = id
            }
        }
        .alert("Delete \(checked.count) \(checked.count == 1 ? "transcript" : "transcripts")?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) { if !multi { checked.removeAll() } }
        } message: {
            Text("This also deletes the saved recordings from EmberType. This action can’t be undone.")
        }
        .alert("History", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .sheet(isPresented: $analysis) {
            if let rows = try? selectedRows(), !rows.isEmpty { PerformanceAnalysisView(transcriptions: rows) }
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Button { searching = true } label: {
                Image(systemName: "magnifyingglass").foregroundStyle(Ember.secondary)
            }
            .buttonStyle(.plain).keyboardShortcut("f").accessibilityLabel("Find transcripts")
            TextField("Search transcripts", text: $query).textFieldStyle(.plain)
                .focused($searching).onExitCommand { query = ""; searching = false }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Ember.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 11).frame(width: 230, height: 32)
        .background(Ember.inset, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Ember.ink : Ember.line))
    }

    private var bulkActions: some View {
        HStack(spacing: 7) {
            Button("Select all results") {
                do {
                    var request = HistoryPage.request(search: search)
                    request.propertiesToFetch = [\.id]
                    checked = Set(try context.fetch(request).map(\.id))
                } catch { self.error = "Couldn’t select these transcripts. Please try again." }
            }.buttonStyle(EmberButtonStyle(kind: .link))
            Text("\(checked.count) selected").foregroundStyle(Ember.secondary)
            Spacer()
            Group {
                Button("Analyze") { analysis = true }
                Button("Export CSV") {
                    do { EmberTypeCSVExportService().exportTranscriptionsToCSV(transcriptions: try selectedRows()) }
                    catch { self.error = "Couldn’t load the selected transcripts." }
                }
                Button("Delete…") { confirmDelete = true }
            }.buttonStyle(EmberButtonStyle(kind: .quiet)).disabled(checked.isEmpty)
        }.padding(.horizontal, 16).padding(.vertical, 6).background(Ember.inset)
    }

    private func selectedRows() throws -> [Transcription] {
        let ids = Array(checked)
        let request = FetchDescriptor<Transcription>(
            predicate: #Predicate { ids.contains($0.id) },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        return try context.fetch(request)
    }

    private func delete() {
        do {
            let rows = try selectedRows()
            guard !rows.contains(where: { TranscriptionDelivery.inProgress.contains($0.id) }) else {
                error = "Wait until the current recording finishes before deleting it."
                return
            }
            let files = Set(rows.compactMap(\.audioFileURL))
            if let selectedID, checked.contains(selectedID) { self.selectedID = nil }
            for row in rows { context.delete(row) }
            try context.save()
            checked.removeAll()
            multi = false
            try TranscriptionDelivery.discardUnreferenced(files, in: context)
        } catch {
            self.error = "Some items couldn’t be removed. Check your storage and try again."
        }
    }
}

extension Notification.Name {
    static let showDetachedTranscript = Notification.Name("EmberType.showDetachedTranscript")
}

/// A live, bounded query keeps the reader in sync with retention cleanup,
/// new dictations and changes made in the detached History window.
struct HistoryPage: View {
    @Query private var rows: [Transcription]
    @Query private var focusedRows: [Transcription]
    let search: String
    @Binding var limit: Int
    @Binding var selectedID: UUID?
    let multi: Bool
    @Binding var checked: Set<UUID>
    let listVisible: Bool
    let onDelete: (UUID) -> Void
    let onNew: (UUID) -> Void

    init(search: String, limit: Binding<Int>, selectedID: Binding<UUID?>, multi: Bool,
         checked: Binding<Set<UUID>>, listVisible: Bool, onDelete: @escaping (UUID) -> Void, onNew: @escaping (UUID) -> Void) {
        self.search = search
        _limit = limit
        _selectedID = selectedID
        self.multi = multi
        _checked = checked
        self.listVisible = listVisible
        self.onDelete = onDelete
        self.onNew = onNew
        var request = Self.request(search: search)
        request.fetchLimit = limit.wrappedValue + 1
        _rows = Query(request)
        // Keep a transcript opened from an older page or detached window in
        // view without loading every newer page, even as new rows arrive.
        _focusedRows = Query(Self.focusRequest(id: selectedID.wrappedValue))
    }

    static func focusRequest(id: UUID?) -> FetchDescriptor<Transcription> {
        guard let id else { return FetchDescriptor(predicate: #Predicate { _ in false }) }
        var request = FetchDescriptor<Transcription>(predicate: #Predicate { $0.id == id })
        request.fetchLimit = 1
        return request
    }

    static func request(search: String) -> FetchDescriptor<Transcription> {
        var request = FetchDescriptor<Transcription>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        if !search.isEmpty {
            request.predicate = #Predicate { entry in
                entry.text.localizedStandardContains(search) ||
                    (entry.enhancedText?.localizedStandardContains(search) ?? false)
            }
        }
        return request
    }

    private var visible: [Transcription] { Array(rows.prefix(limit)) }
    private var pinned: Transcription? {
        guard search.isEmpty, let item = focusedRows.first, item.id == selectedID,
              !visible.contains(where: { $0.id == item.id }) else { return nil }
        return item
    }
    private var selection: Transcription? { visible.first { $0.id == selectedID } ?? pinned ?? rows.first }

    var body: some View {
        HStack(spacing: 0) {
            if listVisible {
                list.frame(width: 232)
                Divider()
            }
            if let item = selection {
                TranscriptionDetailView(transcription: item, onDelete: { onDelete(item.id) }, onNew: onNew)
                    .id(item.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 13) {
                    Image(systemName: search.isEmpty ? "waveform" : "magnifyingglass").font(.system(size: 30)).foregroundStyle(Ember.ink)
                    Text(search.isEmpty ? "No saved transcripts" : "No results").font(.headline)
                    Text(search.isEmpty ? "After your first dictation, saved recordings and text appear here." :
                            "Try a shorter phrase or clear your search.")
                        .frame(maxWidth: 290).multilineTextAlignment(.center).foregroundStyle(Ember.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: selection?.id, initial: true) { _, id in
            if selectedID != id { selectedID = id }
        }
    }

    private var list: some View {
        let items = visible
        let reading = selection?.id
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if let item = pinned {
                        Text("Selected · \(groupTitle(item.timestamp))")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Ember.secondary).padding(.horizontal, 10)
                            .padding(.top, 12).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                        TranscriptionListItem(transcription: item, isSelected: true, multi: multi, isChecked: checked.contains(item.id)) {
                            if multi && !checked.insert(item.id).inserted { checked.remove(item.id) }
                        }.id(item.id)
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index == 0 || !Calendar.current.isDate(items[index - 1].timestamp, inSameDayAs: item.timestamp) {
                            Text(groupTitle(item.timestamp)).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Ember.secondary).padding(.horizontal, 10)
                                .padding(.top, 12).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                        }
                        TranscriptionListItem(transcription: item, isSelected: reading == item.id,
                                              multi: multi, isChecked: checked.contains(item.id)) {
                            if multi {
                                if !checked.insert(item.id).inserted { checked.remove(item.id) }
                            } else { selectedID = item.id }
                        }.id(item.id)
                    }
                    if rows.count > limit {
                        Button("Load more") { limit += 50 }
                            .buttonStyle(EmberButtonStyle(kind: .link)).padding(10)
                    }
                }.padding(.horizontal, 9).padding(.bottom, 16)
            }
            .background(Ember.inset)
            .onChange(of: selectedID, initial: true) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onMoveCommand { direction in
                guard !multi else { return }
                guard let index = items.firstIndex(where: { $0.id == reading }) else {
                    if direction == .down { selectedID = items.first?.id }
                    return
                }
                if direction == .up && index > 0 { selectedID = items[index - 1].id }
                if direction == .down && index + 1 < rows.count {
                    if index + 1 == limit { limit += 50 }
                    selectedID = rows[index + 1].id
                }
            }
        }
    }

    private func groupTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

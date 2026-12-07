import AppKit
import ClipKit
import SwiftUI

/// Every clip from every recording, with where each one stands: candidate,
/// exported or posted. Searchable by topic, speaker, recording or anything
/// said in the clip.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.controlActiveState) private var activeState
    @State private var entries: [LibraryEntry] = []
    @State private var scope = Library.Scope.active
    @State private var query = ""
    @State private var selection: LibraryEntry.ID?
    @State private var loading = false

    var body: some View {
        let shown = Library.filter(entries, scope: scope, query: query)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Show", selection: $scope) {
                    ForEach(Library.Scope.allCases) { scope in
                        Text("\(scope.label) (\(count(scope)))").tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                TextField("Search topics, speakers, words said", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
            }
            .padding(10)
            Divider()

            if shown.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(emptyMessage)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(shown, selection: $selection) {
                    TableColumn("Status") { entry in
                        StatusChip(status: entry.status)
                    }
                    .width(min: 84, ideal: 92, max: 110)
                    TableColumn("Clip") { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.clip.title)
                                .fontWeight(.medium)
                                .lineLimit(1)
                            if !entry.clip.summary.isEmpty {
                                Text(entry.clip.summary)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .width(min: 200, ideal: 330)
                    TableColumn("Recording") { entry in
                        Text(entry.recordingName)
                            .foregroundStyle(entry.recordingExists ? .primary : .tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(entry.recordingExists ? entry.recording.path : "The recording is no longer at \(entry.recording.path)")
                    }
                    .width(min: 100, ideal: 160)
                    TableColumn("Speakers") { entry in
                        Text(entry.speakers.joined(separator: ", "))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .width(min: 80, ideal: 140)
                    TableColumn("Length") { entry in
                        Text(TimeFormat.length(entry.length))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(56)
                    TableColumn("When") { entry in
                        if let date = entry.postedOn ?? entry.lastExport?.date {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .width(min: 80, ideal: 96, max: 120)
                }
                .contextMenu(forSelectionType: LibraryEntry.ID.self) { ids in
                    if let entry = shown.first(where: { ids.contains($0.id) }) {
                        Button("Open in Recording") { open(entry) }
                            .disabled(!entry.recordingExists)
                        Button(entry.status == .posted ? "Mark as Not Posted" : "Mark as Posted") {
                            setPosted(entry, entry.status != .posted)
                        }
                        if let path = entry.lastExport?.path, FileManager.default.fileExists(atPath: path) {
                            Button("Show Exported File in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            }
                        }
                    }
                } primaryAction: { ids in
                    if let entry = shown.first(where: { ids.contains($0.id) }) { open(entry) }
                }
            }

            Divider()
            HStack {
                Text(summaryLine(shown))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                if let entry = shown.first(where: { $0.id == selection }) {
                    Button(entry.status == .posted ? "Mark as Not Posted" : "Mark as Posted") {
                        setPosted(entry, entry.status != .posted)
                    }
                    Button("Open") { open(entry) }
                        .disabled(!entry.recordingExists)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(10)
        }
        .frame(minWidth: 860, minHeight: 420)
        .onAppear(perform: reload)
        // Coming back to the window: pick up what changed in the main one.
        .onChange(of: activeState) { _, state in
            if state == .key { reload() }
        }
    }

    private var emptyMessage: String {
        if entries.isEmpty { return loading ? "Reading recordings…" : "No recordings have been analyzed yet." }
        if !query.isEmpty { return "Nothing matches “\(query)” here.\nTry Everything to search every conversation." }
        switch scope {
        case .active: return "No clips kept yet.\nTick a clip, or keep one in a review, and it appears here."
        case .candidates: return "No candidates waiting to be exported."
        case .exported: return "Nothing exported and still waiting to be posted."
        case .posted: return "Nothing marked as posted yet."
        case .everything: return "No clips."
        }
    }

    private func count(_ scope: Library.Scope) -> Int {
        Library.filter(entries, scope: scope, query: query).count
    }

    private func summaryLine(_ shown: [LibraryEntry]) -> String {
        let recordings = Set(shown.map(\.recording)).count
        let total = shown.reduce(0) { $0 + $1.length }
        return "\(shown.count) clips from \(recordings) recording\(recordings == 1 ? "" : "s") · \(TimeFormat.length(total))"
    }

    private func reload() {
        guard !loading else { return }
        loading = true
        Task {
            let fresh = await Task.detached { Library.entries() }.value
            entries = fresh
            loading = false
        }
    }

    private func open(_ entry: LibraryEntry) {
        guard entry.recordingExists else { return }
        model.open(entry.recording, selecting: entry.clip.id)
        // Bring the recording's window forward.
        for window in NSApp.windows where window.identifier?.rawValue.hasPrefix("main") == true {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func setPosted(_ entry: LibraryEntry, _ posted: Bool) {
        if entry.recording == model.sourceURL {
            model.setPosted(entry.clip.id, posted)
        } else {
            Library.setPosted(posted, clip: entry.clip.id, cacheFile: entry.cacheFile)
        }
        // Show it straight away, then confirm from disk.
        if let i = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[i].postedOn = posted ? Date() : nil
            entries[i].status =
                posted ? .posted : (entries[i].lastExport != nil ? .exported : .candidate)
        }
        reload()
    }
}

struct StatusChip: View {
    var status: ClipStatus

    var body: some View {
        Text(status.label)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch status {
        case .open: return .secondary
        case .rejected: return .red
        case .candidate: return .orange
        case .exported: return .blue
        case .posted: return .green
        }
    }
}

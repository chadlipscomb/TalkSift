import ClipKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var dropTargeted = false

    var body: some View {
        Group {
            switch model.screen {
            case .welcome: WelcomeView(dropTargeted: dropTargeted)
            case .analyzing: AnalyzingView()
            case .ready: WorkspaceView()
            }
        }
        .navigationTitle(model.sourceURL?.deletingPathExtension().lastPathComponent ?? "TalkSift")
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in model.open(url) }
            }
            return true
        }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    var dropTargeted: Bool

    var body: some View {
        let recents = Recents.urls
        VStack(spacing: 28) {
            VStack(spacing: 14) {
                Image(systemName: "rectangle.stack.badge.play")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(dropTargeted ? Color.accentColor : .secondary)
                Text("Drop a recording here")
                    .font(.title2.weight(.semibold))
                Text("A Zoom, Meet or stream recording. It is transcribed on this Mac\nand split into conversations you can export as clips.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Button("Choose File…") { model.chooseFile() }
                    .controlSize(.large)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 56)
            .padding(.vertical, 44)
            .background {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(
                        dropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                        style: StrokeStyle(lineWidth: dropTargeted ? 2.5 : 1.5, dash: [7, 6]))
                    .background(
                        RoundedRectangle(cornerRadius: 18).fill(dropTargeted ? Color.accentColor.opacity(0.08) : .clear))
            }

            LengthPickers()

            InboxSection()

            if !recents.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recent")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                        .padding(.bottom, 2)
                    ForEach(recents.prefix(5), id: \.self) { url in
                        RecentRow(url: url) { model.open(url) }
                    }
                }
                .frame(width: 420)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
    }
}

/// How short and how long a conversation may be. Shown before a recording is
/// opened, because the limits shape the analysis, and again in Settings.
struct LengthPickers: View {
    @AppStorage(LengthLimits.shortestKey) private var shortest = 0.0
    @AppStorage(LengthLimits.longestKey) private var longest = 0.0

    static let shortestChoices: [Double] = [0, 15, 30, 45, 60, 120, 180, 300]
    static let longestChoices: [Double] = [0, 30, 60, 90, 120, 180, 300, 600, 900, 1800]

    var body: some View {
        HStack(spacing: 8) {
            Text("Conversations run")
                .foregroundStyle(.secondary)
            Picker("At least", selection: $shortest) {
                ForEach(Self.shortestChoices, id: \.self) { value in
                    Text(value == 0 ? "any length" : "at least \(TimeFormat.length(value))").tag(value)
                }
            }
            Text("and")
                .foregroundStyle(.secondary)
            Picker("At most", selection: $longest) {
                // A maximum under twice the minimum could not be honoured.
                ForEach(Self.longestChoices.filter { $0 == 0 || $0 >= shortest * 2 }, id: \.self) { value in
                    Text(value == 0 ? "no maximum" : "at most \(TimeFormat.length(value))").tag(value)
                }
            }
        }
        .labelsHidden()
        .fixedSize()
        .onChange(of: shortest) { _, new in
            if longest > 0, longest < new * 2 { longest = 0 }
        }
    }
}

/// The watch folder on the opening screen: what is being analyzed in the
/// background, and the recordings that are ready with their candidates.
private struct InboxSection: View {
    @Environment(AppModel.self) private var model
    private var inbox: Inbox { Inbox.shared }

    var body: some View {
        if let folder = inbox.folder {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Watching “\(folder.lastPathComponent)”")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let current = inbox.current {
                        ProgressView().controlSize(.mini)
                        Text("\(inbox.stage ?? "Analyzing") \(current.deletingPathExtension().lastPathComponent)\(inbox.waiting.isEmpty ? "" : " · \(inbox.waiting.count) waiting")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
                if inbox.ready.isEmpty, inbox.current == nil {
                    Text("Recordings added to this folder are analyzed and shortlisted here.")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                }
                ForEach(inbox.ready.prefix(5)) { item in
                    RecentRow(url: item.url, detail: detail(item)) { model.open(item.url) }
                }
                ForEach(inbox.failed.sorted { $0.key < $1.key }.prefix(2), id: \.key) { path, reason in
                    Label("\(URL(fileURLWithPath: path).lastPathComponent): \(reason)", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                }
            }
            .frame(width: 420)
        }
    }

    private func detail(_ item: InboxItem) -> String {
        var parts: [String] = []
        if item.kept > 0 { parts.append("\(item.kept) kept") }
        if item.shortlisted > 0 { parts.append("\(item.shortlisted) shortlisted") }
        if item.moments > 0 { parts.append("\(item.moments) moments") }
        if parts.isEmpty { parts.append("\(item.conversations) conversations") }
        return parts.joined(separator: " · ")
    }
}

private struct RecentRow: View {
    var url: URL
    /// Shown at the right in place of the folder name.
    var detail: String?
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "film")
                    .foregroundStyle(.secondary)
                Text(url.deletingPathExtension().lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(detail ?? url.deletingLastPathComponent().lastPathComponent)
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color.primary.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct AnalyzingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 22) {
            Text(model.sourceURL?.lastPathComponent ?? "")
                .font(.title3.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)

            if let error = model.analysisError {
                VStack(spacing: 14) {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                    HStack {
                        Button("Choose Another File") { model.closeRecording() }
                        Button("Try Again") { model.analyze() }
                            .keyboardShortcut(.defaultAction)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(AnalysisStage.allCases, id: \.self) { stage in
                        StageRow(stage: stage, progress: model.progress)
                    }
                }
                .frame(width: 340)
                Button("Cancel") { model.closeRecording() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct StageRow: View {
    var stage: AnalysisStage
    var progress: AnalysisProgress?

    var body: some View {
        let current = progress?.stage ?? .audio
        let isCurrent = stage == current
        let isDone = stage.rawValue < current.rawValue
        HStack(alignment: .top, spacing: 10) {
            Group {
                if isDone {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else if isCurrent {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 5) {
                Text(stage.title)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .foregroundStyle(isCurrent || isDone ? .primary : .secondary)
                if isCurrent {
                    if let fraction = progress?.fraction {
                        ProgressView(value: min(1, max(0, fraction)))
                    }
                    if let note = progress?.note {
                        Text(note).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct WorkspaceView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HSplitView {
            ConversationListPane()
                .frame(minWidth: 300, idealWidth: 380, maxWidth: 560)
            GeometryReader { geo in
                VStack(spacing: 0) {
                    PlayerPane()
                        .frame(height: playerHeight(in: geo.size))
                    if let review = model.review {
                        Divider()
                        ReviewBar(review: review)
                    }
                    Divider()
                    TranscriptPane()
                }
            }
            .frame(minWidth: 520)
        }
    }

    /// The picture gets exactly the height its shape needs at this width, so
    /// there are no black bars, but never so much that the transcript is
    /// squeezed out. Audio-only recordings get a short strip.
    private func playerHeight(in size: CGSize) -> CGFloat {
        guard let aspect = model.videoAspect, aspect > 0 else { return 110 + TransportBar.height }
        let natural = size.width / aspect
        return min(natural, size.height * 0.62) + TransportBar.height
    }
}

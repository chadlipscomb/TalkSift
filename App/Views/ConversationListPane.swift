import ClipKit
import SwiftUI

/// Left pane: every conversation in the recording, with a tick box for export.
struct ConversationListPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            AskBar()
            Divider()
            if let project = model.project, project.conversationSource == .pauses {
                PauseSplitNotice(reason: project.fallbackReason)
                Divider()
            }
            ScrollViewReader { proxy in
                List(selection: $model.selection) {
                    // What asking turned up, newest question first. The
                    // heading is an ordinary row: a list's section header is
                    // one line tall and would cut the answer off.
                    ForEach(model.searches) { search in
                        SearchHeader(search: search)
                            .selectionDisabled()
                            .listRowSeparator(.hidden)
                        ForEach(Array(search.clips.enumerated()), id: \.element.id) { index, clip in
                            ConversationRow(conversation: clip, rank: search.isShortlist ? index + 1 : nil)
                                .tag(clip.id)
                                .id(clip.id)
                                .contextMenu { statusMenu(for: clip) }
                        }
                    }
                    if !model.searches.isEmpty {
                        HStack {
                            Text("Conversations")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Review") { model.startReview() }
                                .buttonStyle(.link)
                                .font(.caption)
                                .help("Go through the conversations one by one, keeping or rejecting each")
                        }
                        .padding(.top, 8)
                        .selectionDisabled()
                        .listRowSeparator(.hidden)
                    }
                    conversationRows
                }
                .listStyle(.inset)
                .onKeyPress(.space) {
                    model.togglePlay()
                    return .handled
                }
                .onKeyPress(.return) {
                    model.toggleCheckedSelection()
                    return .handled
                }
                // Playback moves the selection on its own; keep it in view.
                .onChange(of: model.selection) { _, id in
                    guard let id else { return }
                    // The first moment of a question is centred, which also
                    // brings the question and its answer above it into view.
                    if model.searches.contains(where: { $0.clips.first?.id == id }) {
                        proxy.scrollTo(id, anchor: .center)
                    } else {
                        proxy.scrollTo(id)
                    }
                }
            }
            Divider()
            ExportBar()
        }
    }

    private var conversationRows: some View {
        ForEach(model.conversations) { conversation in
            ConversationRow(conversation: conversation)
                .tag(conversation.id)
                .id(conversation.id)
                .contextMenu { rowMenu(for: conversation) }
        }
    }

    @ViewBuilder
    private func rowMenu(for conversation: Conversation) -> some View {
        let index = model.conversations.firstIndex { $0.id == conversation.id } ?? 0
        statusMenu(for: conversation)
        Divider()
        Button("Merge with Previous") { model.mergeWithPrevious(conversation.id) }
            .disabled(index == 0)
        Button("Merge with Next") { model.mergeWithNext(conversation.id) }
            .disabled(index + 1 >= model.conversations.count)
    }

    /// Keep, reject and posted, for any clip.
    @ViewBuilder
    private func statusMenu(for clip: Conversation) -> some View {
        let status = model.status(of: clip.id)
        Button(model.isChecked(clip.id) ? "Remove from Export" : "Add to Export") {
            model.setChecked(clip.id, !model.isChecked(clip.id))
        }
        Button(status == .rejected ? "Restore" : "Reject") { model.setRejected(clip.id, status != .rejected) }
        Divider()
        Button(status == .posted ? "Mark as Not Posted" : "Mark as Posted") {
            model.setPosted(clip.id, status != .posted)
        }
        if model.project?.exports[clip.id]?.last != nil {
            Button("Show Exported File in Finder") { model.revealLastExport(of: clip.id) }
        }
    }
}

/// Top of the left pane: ask for moments in plain words.
private struct AskBar: View {
    @Environment(AppModel.self) private var model
    @State private var question = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.orange)
                TextField("Ask for moments, like “key realizations”", text: $question)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { model.ask(question) }
                    .disabled(model.isAsking)
                if model.isAsking {
                    ProgressView().controlSize(.small)
                } else if question.isEmpty, !model.savedQuestions.isEmpty {
                    Menu {
                        ForEach(model.savedQuestions, id: \.self) { saved in
                            Button(saved) { model.ask(saved) }
                        }
                    } label: {
                        Image(systemName: "bookmark")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Ask a saved question")
                } else if !question.isEmpty {
                    Button {
                        model.ask(question)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 17))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .help("Find these moments (Return)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))

            HStack(spacing: 6) {
                Button {
                    model.shortlist()
                } label: {
                    Label("Shortlist", systemImage: "list.star")
                }
                .disabled(model.isAsking)
                .help("Have Claude pick the clips that stand best on their own, best first")
                Button {
                    model.startReviewOfSelection()
                } label: {
                    Label("Review", systemImage: "play.square.stack")
                }
                .help("Go through this list one clip at a time: K keeps, X rejects (⌘R)")
                Spacer(minLength: 0)
                PeopleButton()
            }
            .controlSize(.small)

            if let note = model.askNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = model.askError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }
        }
        .padding(10)
        .onChange(of: model.askFocus) { focused = true }
        .onChange(of: model.isAsking) { was, now in
            // The answer is in the list now; ready for the next question.
            if was, !now, model.askError == nil { question = "" }
        }
    }
}

/// Heads the moments found for one question: the question, Claude's answer
/// in a sentence, and buttons to tick them all or dismiss them.
private struct SearchHeader: View {
    @Environment(AppModel.self) private var model
    var search: Search

    var body: some View {
        let allChecked = !search.clips.isEmpty && search.clips.allSatisfy { model.isChecked($0.id) }
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: search.isShortlist ? "list.star" : "sparkles")
                    .foregroundStyle(.orange)
                Text(search.question)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 6)
                if !search.isShortlist {
                    let saved = model.isSaved(search.question)
                    Button {
                        model.setSaved(search.question, !saved)
                    } label: {
                        Image(systemName: saved ? "bookmark.fill" : "bookmark")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(saved ? Color.orange : Color.secondary)
                    .help(saved ? "Saved: asked of every new recording. Click to stop." : "Save this question to ask of every new recording")
                }
                if !search.clips.isEmpty {
                    Button("Review") { model.startReview(of: search) }
                        .buttonStyle(.link)
                        .font(.caption)
                        .help("Go through these one by one, keeping or rejecting each")
                    Button(allChecked ? "Untick" : "Tick All") { model.setChecked(search, !allChecked) }
                        .buttonStyle(.link)
                        .font(.caption)
                        .help("Add all of these to the export")
                }
                Button {
                    model.removeSearch(search.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Remove these results")
            }
            if !search.answer.isEmpty {
                Text(search.answer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 6)
    }
}

private struct ConversationRow: View {
    @Environment(AppModel.self) private var model
    var conversation: Conversation
    /// Place on the shortlist, from 1.
    var rank: Int?

    var body: some View {
        let project = model.project
        let range = project?.timeRange(for: conversation) ?? 0...0
        let status = model.status(of: conversation.id)
        let flags = model.flags(for: conversation)
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Toggle(
                "Export",
                isOn: Binding(
                    get: { model.isChecked(conversation.id) },
                    set: { model.setChecked(conversation.id, $0) })
            )
            .toggleStyle(.checkbox)
            .labelsHidden()
            .help("Include in export")

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if let rank {
                        Text("#\(rank)")
                            .font(.callout.weight(.bold).monospacedDigit())
                            .foregroundStyle(.orange)
                            .help(conversation.score.map { "Scored \($0) out of 10 for standing on its own" } ?? "")
                    }
                    Text(conversation.title)
                        .font(.body.weight(.semibold))
                        .strikethrough(status == .rejected)
                        .lineLimit(2)
                }
                if !conversation.summary.isEmpty {
                    Text(conversation.summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                HStack(spacing: 6) {
                    Text("\(TimeFormat.clock(range.lowerBound)) · \(TimeFormat.length(range.upperBound - range.lowerBound))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if let project {
                        SpeakerDots(speakers: project.speakers(in: conversation), project: project)
                    }
                }
                .padding(.top, 1)
                if status == .exported || status == .posted || !flags.isEmpty {
                    HStack(spacing: 8) {
                        if status == .posted {
                            Label("Posted", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                        } else if status == .exported {
                            Label("Exported", systemImage: "square.and.arrow.up").foregroundStyle(.secondary)
                        }
                        if let project, !flags.isEmpty {
                            Label(flags.count == 1 ? "1 thing to check" : "\(flags.count) things to check", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .help(flags.map { $0.text(in: project) }.joined(separator: "\n"))
                        }
                    }
                    .font(.caption)
                    .labelStyle(.titleAndIcon)
                    .padding(.top, 1)
                }
            }
        }
        .padding(.vertical, 5)
        .opacity(status == .rejected ? 0.45 : 1)
    }
}

/// Who is in the recording, and who is fine to show in clips. Marking anyone
/// switches the check on: clips with anybody else in them get a warning.
private struct PeopleButton: View {
    @Environment(AppModel.self) private var model
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Label("People", systemImage: model.peopleCheckIsOn ? "person.2.fill" : "person.2")
        }
        .help("Choose who is OK to show in clips")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            if let project = model.project {
                VStack(alignment: .leading, spacing: 10) {
                    Text("OK to show in clips")
                        .font(.headline)
                    ForEach(project.speakers, id: \.self) { speaker in
                        Toggle(isOn: Binding(get: { model.isOK(speaker) }, set: { model.setOK(speaker, $0) })) {
                            HStack(spacing: 6) {
                                Circle().fill(SpeakerPalette.color(for: speaker)).frame(width: 8, height: 8)
                                Text(project.displayName(for: speaker))
                                Spacer(minLength: 16)
                                Text(TimeFormat.length(talkTime(of: speaker, in: project)))
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                    Text(
                        model.peopleCheckIsOn
                            ? "Clips in which anyone else talks are flagged, and so is any other name said aloud. The shortlist favours the people ticked. Named people stay ticked in other recordings."
                            : "Tick the people who have agreed to appear. Until someone is ticked, clips are only checked for names said aloud."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(width: 320)
            }
        }
    }

    private func talkTime(of speaker: String, in project: Project) -> Double {
        project.utterances.reduce(0) { $0 + ($1.speaker == speaker ? max(0, $1.end - $1.start) : 0) }
    }
}

/// Who talks in a conversation: a coloured dot and name per speaker.
private struct SpeakerDots: View {
    var speakers: [String]
    var project: Project

    var body: some View {
        HStack(spacing: 7) {
            ForEach(speakers.prefix(4), id: \.self) { speaker in
                HStack(spacing: 3) {
                    Circle()
                        .fill(SpeakerPalette.color(for: speaker))
                        .frame(width: 6, height: 6)
                    Text(project.displayName(for: speaker))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if speakers.count > 4 {
                Text("+\(speakers.count - 4)").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

private struct PauseSplitNotice: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    var reason: String?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("Split on pauses, not topics")
                    .font(.callout.weight(.semibold))
                Text(explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 4)
            if model.isRefinding {
                ProgressView().controlSize(.small)
            } else if model.isClaudeConnected {
                Button("Retry") { model.refindConversations() }
                    .controlSize(.small)
            } else {
                Button("Add an API Key…") {
                    model.settingsTab = SettingsView.claudeTab
                    openSettings()
                }
                    .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.08))
    }

    private var explanation: String {
        guard model.isClaudeConnected else { return "Claude is not connected." }
        // Analyzed before a key was added: the saved reason is out of date.
        if Assistant.AssistantError.saysNoKey(reason) { return "Claude was not connected then. It is now: Retry finds them by topic." }
        return reason ?? "Claude was not available."
    }
}

/// Bottom of the left pane: what will be exported, where to, and the button
/// that does it. Export starts on the click; there is no dialog.
private struct ExportBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 8) {
            switch model.exportState {
            case .running(let done, let total, let fraction):
                ProgressView(value: (Double(done) + fraction) / Double(max(1, total)))
                HStack {
                    Text(total == 1 ? "Exporting…" : "Exporting \(min(done + 1, total)) of \(total)…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { model.cancelExport() }
                        .controlSize(.small)
                }
            default:
                statusLine
                if let warning = exportWarning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 14) {
                    Toggle("Vertical 9:16", isOn: $model.exportVertical)
                        .help("Crop to a phone-shaped frame that follows the face of whoever is talking")
                    Toggle("Hide names", isOn: $model.exportHideNames)
                        .help("Paint out the participant names the call app shows on each tile")
                    Spacer()
                }
                .toggleStyle(.checkbox)
                .font(.callout)
                .disabled(model.videoAspect == nil)
                HStack(spacing: 6) {
                    Button(action: { model.export() }) {
                        Text(buttonTitle)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.exportTargets.isEmpty)
                    .help("Export to \(model.exportFolder?.path ?? "") (⌘E)")

                    Menu {
                        if let folder = model.exportFolder {
                            Text("Saving to “\(folder.lastPathComponent)”")
                        }
                        Button("Choose Folder…") { model.chooseExportFolder() }
                        if AppModel.iCloudFolder != nil, !model.exportsToICloud {
                            Button("Save to iCloud Drive (for a Phone)") { model.exportToICloud() }
                        }
                        if model.hasChosenExportFolder {
                            Button("Save Beside the Recording") { model.resetExportFolder() }
                        }
                    } label: {
                        Image(systemName: "folder")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .controlSize(.large)
                    .help("Where clips are saved")
                }
            }
        }
        .padding(12)
    }

    /// What the clips about to be exported need a look at.
    private var exportWarning: String? {
        let targets = model.exportTargets
        let flagged = targets.filter { !model.flags(for: $0).isEmpty }.count
        var parts: [String] = []
        if flagged > 0 {
            parts.append(targets.count == 1 ? "This clip has something to check before posting." : "\(flagged) of \(targets.count) clips have something to check before posting.")
        }
        // A wide clip of a gallery shows every tile, whoever is talking.
        if model.peopleCheckIsOn, !model.exportVertical, model.videoAspect != nil, let project = model.project,
            project.speakers.contains(where: { !model.isOK($0) }), !targets.isEmpty
        {
            parts.append("Wide clips show everyone on the call; Vertical 9:16 shows only who is talking.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private var buttonTitle: String {
        let count = model.checked.count
        if count == 0 { return "Export This Clip" }
        return count == 1 ? "Export 1 Clip" : "Export \(count) Clips"
    }

    @ViewBuilder
    private var statusLine: some View {
        HStack(spacing: 6) {
            switch model.exportState {
            case .finished(let urls):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(urls.count == 1 ? "Exported 1 clip" : "Exported \(urls.count) clips")
                Spacer()
                Button("Show in Finder") { model.revealExports() }
                    .buttonStyle(.link)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Text(message).lineLimit(2)
                Spacer()
            default:
                if model.checked.isEmpty {
                    Text("Tick clips to export several at once")
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    let total = model.exportTargets.reduce(0) { $0 + model.duration(of: $1) }
                    Text("\(model.checked.count) selected · \(TimeFormat.length(total))")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") { model.checkNone() }
                        .buttonStyle(.link)
                }
            }
        }
        .font(.callout)
    }
}

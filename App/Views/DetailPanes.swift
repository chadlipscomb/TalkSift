import AVKit
import ClipKit
import SwiftUI

/// Top right: the whole recording, with a transport bar that is always there.
struct PlayerPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if model.videoAspect != nil {
                    PlayerView(player: model.player)
                } else {
                    Image(systemName: "waveform")
                        .font(.system(size: 54, weight: .light))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { model.togglePlay() }
            TransportBar()
        }
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        // The app draws its own controls so they never auto-hide.
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.allowsPictureInPicturePlayback = false
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

/// Play controls and the timeline of the whole recording.
struct TransportBar: View {
    @Environment(AppModel.self) private var model
    static let height: CGFloat = 46

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                barButton("backward.end.fill", help: "Previous in the list") { model.selectNeighbour(-1) }
                barButton(model.isPlaying ? "pause.fill" : "play.fill", size: 17, help: model.isPlaying ? "Pause (Space)" : "Play (Space)") {
                    model.togglePlay()
                }
                .keyboardShortcut(.space, modifiers: [])
                barButton("forward.end.fill", help: "Next in the list") { model.selectNeighbour(1) }
            }

            Text("\(TimeFormat.clock(model.playhead)) / \(TimeFormat.clock(model.duration))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()

            Timeline()

            Menu {
                Picker("Speed", selection: $model.rate) {
                    Text("1×").tag(Float(1))
                    Text("1.25×").tag(Float(1.25))
                    Text("1.5×").tag(Float(1.5))
                    Text("2×").tag(Float(2))
                }
                .pickerStyle(.inline)
            } label: {
                Text(model.rate == 1 ? "1×" : String(format: "%g×", model.rate))
                    .font(.callout.monospacedDigit())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Playback speed")
        }
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .background(.bar)
    }

    private func barButton(_ symbol: String, size: CGFloat = 12, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// The whole recording as a bar, divided into its conversations. Ticked
/// conversations are solid, the one being played stands taller, and the rest
/// are faint. Moments found by asking run along the top in orange. Click or
/// drag anywhere to move the playhead.
private struct Timeline: View {
    @Environment(AppModel.self) private var model
    @State private var hoverX: CGFloat?

    var body: some View {
        let regions = model.timelineRegions
        let moments = model.momentRegions
        let checked = model.checked
        let selection = model.selection
        GeometryReader { geo in
            let width = geo.size.width
            let mid = geo.size.height / 2
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    for region in regions {
                        let isCurrent = region.id == selection
                        let isChecked = checked.contains(region.id)
                        let x0 = region.from * size.width
                        let x1 = max(x0 + 1.5, region.to * size.width - 1)  // 1 pt gap between conversations
                        let barHeight: CGFloat = isCurrent ? 16 : 8
                        let rect = CGRect(x: x0, y: mid - barHeight / 2, width: x1 - x0, height: barHeight)
                        let color: Color =
                            isChecked ? .accentColor : (isCurrent ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.16))
                        context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
                    }
                    // Found moments: a thin orange strip along the top edge.
                    for moment in moments {
                        let isCurrent = moment.id == selection
                        let x0 = moment.from * size.width
                        let x1 = max(x0 + 2, moment.to * size.width)
                        let rect = CGRect(x: x0, y: 0, width: x1 - x0, height: isCurrent ? 5 : 3)
                        let color = Color.orange.opacity(checked.contains(moment.id) || isCurrent ? 1 : 0.55)
                        context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color))
                    }
                }

                // Playhead
                let x = model.duration > 0 ? model.playhead / model.duration * width : 0
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.primary)
                    .frame(width: 2, height: geo.size.height)
                    .overlay(alignment: .top) { Circle().fill(Color.primary).frame(width: 8, height: 8).offset(y: -3) }
                    .offset(x: x - 1)
                    .allowsHitTesting(false)

                // Name of the conversation under the pointer
                if let hoverX, let title = title(at: hoverX / width) {
                    Text(title)
                        .font(.caption)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                        .fixedSize()
                        .alignmentGuide(.leading) { d in -min(max(0, hoverX - d.width / 2), width - d.width) }
                        .offset(y: -20)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { model.scrub(toFraction: fraction($0.location.x, width), finished: false) }
                    .onEnded { model.scrub(toFraction: fraction($0.location.x, width), finished: true) }
            )
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hoverX = point.x
                case .ended: hoverX = nil
                }
            }
        }
        .frame(height: 24)
    }

    private func fraction(_ x: CGFloat, _ width: CGFloat) -> Double {
        width > 0 ? min(1, max(0, x / width)) : 0
    }

    private func title(at fraction: Double) -> String? {
        guard let region = model.timelineRegions.last(where: { $0.from <= fraction }) else { return nil }
        return model.conversations.first { $0.id == region.id }?.title
    }
}

/// Bottom right: the whole transcript, following the video. The line being
/// spoken is highlighted and kept in view; clicking a line jumps there.
struct TranscriptPane: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: String?
    @State private var newName = ""

    var body: some View {
        if let project = model.project {
            // Lines of the selected conversation or moment read at full strength.
            let selected = model.selectedClip
            let lit = selected.map { $0.first...$0.last }
            VStack(spacing: 0) {
                if let selected {
                    TranscriptHeader(conversation: selected, project: project, isMoment: model.isMoment(selected.id))
                    Divider()
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(project.conversations) { conversation in
                                ConversationDivider(conversation: conversation, number: model.number(of: conversation), project: project)
                                ForEach(project.utterances(in: conversation)) { utterance in
                                    UtteranceRow(
                                        utterance: utterance, project: project,
                                        showsSpeaker: utterance.id == conversation.first
                                            || project.utterances[utterance.id - 1].speaker != utterance.speaker,
                                        inSelection: lit?.contains(utterance.id) ?? false,
                                        canSplit: utterance.id > conversation.first,
                                        onRename: {
                                            newName = project.speakerNames[utterance.speaker] ?? ""
                                            renaming = utterance.speaker
                                        }
                                    )
                                    .id(utterance.id)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 12)
                    }
                    .onChange(of: model.currentUtterance) { _, current in
                        guard let current else { return }
                        withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(current, anchor: .center) }
                    }
                    .onAppear {
                        if let current = model.currentUtterance { proxy.scrollTo(current, anchor: .center) }
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .alert("Rename speaker", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Rename") {
                    if let speaker = renaming { model.renameSpeaker(speaker, to: newName) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            } message: {
                Text("The name is used everywhere this speaker appears in the recording.")
            }
        }
    }
}

/// The current conversation's title (editable), summary and position.
private struct TranscriptHeader: View {
    @Environment(AppModel.self) private var model
    var conversation: Conversation
    var project: Project
    var isMoment = false
    @State private var title = ""
    @FocusState private var editing: Bool

    var body: some View {
        let range = project.timeRange(for: conversation)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if isMoment {
                    Image(systemName: "sparkles")
                        .foregroundStyle(.orange)
                        .help("A moment found by asking")
                }
                TextField("Title", text: $title)
                    .textFieldStyle(.plain)
                    .font(.title3.weight(.semibold))
                    .focused($editing)
                    .onSubmit {
                        commit()
                        editing = false
                    }
                    .help("Click to rename. The title becomes the exported file's name.")
                Spacer(minLength: 12)
                Text("\(TimeFormat.clock(range.lowerBound)) – \(TimeFormat.clock(range.upperBound))  ·  \(TimeFormat.length(range.upperBound - range.lowerBound))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if !conversation.summary.isEmpty {
                Text(conversation.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            let flags = model.flags(for: conversation)
            if !flags.isEmpty {
                Label(flags.map { $0.text(in: project) }.joined(separator: " · "), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .help("Worth a look before this clip is posted")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { title = conversation.title }
        .onChange(of: conversation.id) { old, _ in
            // The field's text belongs to the conversation that was showing.
            if editing { commit(to: old) }
            title = conversation.title
        }
        .onChange(of: conversation.title) { _, new in if !editing { title = new } }
        .onChange(of: editing) { _, isEditing in if !isEditing { commit() } }
    }

    private func commit(to id: Conversation.ID? = nil) {
        let target = id ?? conversation.id
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = model.project?.clip(target)?.title
        if clean.isEmpty {
            if id == nil { title = conversation.title }
        } else if clean != existing {
            model.setTitle(clean, for: target)
        }
    }
}

/// Marks where a conversation starts in the transcript. Click to jump there.
private struct ConversationDivider: View {
    @Environment(AppModel.self) private var model
    var conversation: Conversation
    var number: Int
    var project: Project

    var body: some View {
        let isCurrent = conversation.id == model.selection
        let isChecked = model.isChecked(conversation.id)
        Button {
            model.selection = conversation.id
        } label: {
            HStack(spacing: 8) {
                if isChecked {
                    Image(systemName: "checkmark.square.fill")
                        .foregroundStyle(Color.accentColor)
                }
                Text("\(number).  \(conversation.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
                Rectangle()
                    .fill(isCurrent ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.12))
                    .frame(height: 1)
                Text(TimeFormat.clock(project.timeRange(for: conversation).lowerBound))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.top, 14)
            .padding(.bottom, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Jump to this conversation")
    }
}

private struct UtteranceRow: View {
    @Environment(AppModel.self) private var model
    var utterance: Utterance
    var project: Project
    var showsSpeaker: Bool
    var inSelection: Bool
    var canSplit: Bool
    var onRename: () -> Void
    @State private var hovering = false

    var body: some View {
        let isCurrent = utterance.id == model.currentUtterance
        let color = SpeakerPalette.color(for: utterance.speaker)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if showsSpeaker {
                    Button(action: onRename) {
                        Text(project.displayName(for: utterance.speaker))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(color)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .help("Rename this speaker")
                } else {
                    Color.clear.frame(height: 1)
                }
            }
            .frame(width: 92, alignment: .leading)

            Text(TimeFormat.clock(utterance.start))
                .font(.caption.monospacedDigit())
                .foregroundStyle(isCurrent || hovering ? .secondary : .quaternary)
                .frame(width: 44, alignment: .trailing)

            Text(utterance.text)
                .font(.body)
                .lineSpacing(2)
                .foregroundStyle(isCurrent || inSelection ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            // A name is said aloud in this line of the selected clip.
            if inSelection, let names = model.nameMentions[utterance.id] {
                Image(systemName: "person.wave.2")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help("Said aloud: \(names.joined(separator: ", "))")
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, showsSpeaker ? 7 : 3)
        .padding(.bottom, 3)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(isCurrent ? color.opacity(0.18) : (hovering ? Color.primary.opacity(0.06) : .clear))
        }
        .contentShape(Rectangle())
        .onTapGesture { model.seek(to: utterance.start, play: true) }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Play from Here") { model.seek(to: utterance.start, play: true) }
            Button("Start a New Conversation Here") { model.split(at: utterance.id) }
                .disabled(!canSplit)
            Divider()
            Button("Rename Speaker…", action: onRename)
        }
    }
}

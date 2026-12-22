import AppKit
import ClipKit
import SwiftUI

struct TalkSiftApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("TalkSift", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 600)
        }
        .defaultSize(width: 1320, height: 840)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Recording…") { model.chooseFile() }
                    .keyboardShortcut("o")
                Button("Close Recording") { model.closeRecording() }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(model.sourceURL == nil)
            }
            CommandMenu("Clips") {
                Button("Ask for Moments…") { model.askFocus += 1 }
                    .keyboardShortcut("f")
                    .disabled(model.screen != .ready)
                Button("Shortlist the Best Clips") { model.shortlist() }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(model.screen != .ready || model.isAsking)
                Button(model.review == nil ? "Review This List" : "Stop Reviewing") {
                    if model.review == nil { model.startReviewOfSelection() } else { model.endReview() }
                }
                .keyboardShortcut("r")
                .disabled(model.screen != .ready)
                Divider()
                Button("Export") { model.export() }
                    .keyboardShortcut("e")
                    .disabled(model.exportTargets.isEmpty || model.isExporting)
                Divider()
                Button("Select All for Export") { model.checkAll() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(model.screen != .ready)
                Button("Clear Selection") { model.checkNone() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(model.checked.isEmpty)
                Divider()
                Button("Find Conversations Again") { model.refindConversations() }
                    .disabled(model.screen != .ready || model.isRefinding)
                Button("Analyze Recording Again") { model.reanalyze() }
                    .disabled(model.screen != .ready)
            }
            CommandGroup(before: .windowList) {
                OpenLibraryButton()
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Updater.shared.check(announce: true) }
            }
        }

        Window("Clip Library", id: "library") {
            LibraryView()
                .environment(model)
        }
        .defaultSize(width: 1040, height: 600)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

private struct OpenLibraryButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Clip Library") { openWindow(id: "library") }
            .keyboardShortcut("l", modifiers: [.command, .shift])
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            // Started from the disk image: offer to install before anything else.
            if Installer.offerIfNeeded() { return }
            Inbox.shared.start()
            Updater.shared.checkIfDue()
        }
    }

    /// With a watch folder set the app stays open to keep watching; without
    /// one, closing the last window quits as before.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        WatchFolder.folder == nil
    }

    /// Files dropped on the Dock icon or opened with "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        Task { @MainActor in AppModel.shared.open(url) }
    }
}

struct SettingsView: View {
    /// The tab showing. Kept in the model so a button elsewhere in the app
    /// can open Settings on the tab it is about.
    static let claudeTab = "claude"
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            GeneralSettings()
                .tabItem { Label("Clips", systemImage: "scissors") }
                .tag("clips")
            AutomationSettings()
                .tabItem { Label("Automation", systemImage: "wand.and.stars") }
                .tag("automation")
            ClaudeSettings()
                .tabItem { Label("Claude", systemImage: "sparkles") }
                .tag(Self.claudeTab)
            UpdateSettings()
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
                .tag("updates")
        }
        .frame(width: 620)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSettings: View {
    @AppStorage("exportQuality") private var exportQuality = ExportQuality.high.rawValue
    @AppStorage("exportNotes") private var exportNotes = true
    @AppStorage(LengthLimits.clipShortestKey) private var clipShortest = 20.0
    @AppStorage(LengthLimits.clipLongestKey) private var clipLongest = 90.0
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("Conversations") {
                LengthPickers()
                HStack {
                    Text("Used when a recording is analyzed. Anything shorter is folded into its neighbour; anything longer is divided at a pause.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if model.screen == .ready {
                        Button(model.isRefinding ? "Applying…" : "Apply to This Recording") { model.refindConversations() }
                            .disabled(model.isRefinding)
                    }
                }
            }
            Section("Shortlist") {
                HStack(spacing: 8) {
                    Text("Shortlisted clips run")
                        .foregroundStyle(.secondary)
                    Picker("From", selection: $clipShortest) {
                        ForEach([0, 10, 15, 20, 30, 45, 60] as [Double], id: \.self) { value in
                            Text(value == 0 ? "any length" : "from \(TimeFormat.length(value))").tag(value)
                        }
                    }
                    Text("up to")
                        .foregroundStyle(.secondary)
                    Picker("To", selection: $clipLongest) {
                        ForEach(([0, 30, 45, 60, 90, 120, 180] as [Double]).filter { $0 == 0 || $0 > clipShortest }, id: \.self) { value in
                            Text(value == 0 ? "any length" : TimeFormat.length(value)).tag(value)
                        }
                    }
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: clipShortest) { _, new in
                    if clipLongest > 0, clipLongest <= new { clipLongest = 0 }
                }
                Text("The length Claude aims for when it picks the best standalone clips. A clip that runs over is marked in the review bar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Export") {
                Picker("Quality", selection: $exportQuality) {
                    ForEach(ExportQuality.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Text(
                    exportQuality == ExportQuality.high.rawValue
                        ? "Re-encodes at the recording's resolution so every clip starts on its first frame."
                        : "Copies the recording's video untouched. Some players may show a few seconds before the cut."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                Toggle("Write a text file beside each clip", isOn: $exportNotes)
                Text("The clip's transcript, where it came from, and anything to check before posting.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AutomationSettings: View {
    @AppStorage(AutoSteps.shortlistKey) private var autoShortlist = true
    @AppStorage(AutoSteps.askKey) private var autoAsk = true
    @Environment(AppModel.self) private var model
    @State private var newQuestion = ""
    private var inbox: Inbox { Inbox.shared }

    var body: some View {
        Form {
            Section("After a recording is analyzed") {
                Toggle("Shortlist the best clips", isOn: $autoShortlist)
                Toggle("Ask the saved questions", isOn: $autoAsk)
            }
            Section("Saved questions") {
                ForEach(model.savedQuestions, id: \.self) { question in
                    HStack {
                        Image(systemName: "bookmark.fill").foregroundStyle(.orange)
                        Text(question)
                        Spacer()
                        Button {
                            model.setSaved(question, false)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Remove")
                    }
                }
                HStack {
                    TextField("Add a question", text: $newQuestion, prompt: Text("key moments of realization"))
                        .labelsHidden()
                        .onSubmit(add)
                    Button("Add", action: add)
                        .disabled(newQuestion.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Each is a quick, cheap request. The bookmark beside a question in the list saves it too.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Watch folder") {
                HStack {
                    if let folder = inbox.folder {
                        Image(systemName: "folder.fill").foregroundStyle(.secondary)
                        Text(folder.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(folder.path)
                    } else {
                        Text("None")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if inbox.folder != nil {
                        Button("Stop Watching") { inbox.setFolder(nil) }
                    }
                    Button(inbox.folder == nil ? "Choose Folder…" : "Change…") { inbox.chooseFolder() }
                }
                Text("While TalkSift is open, a recording added to this folder is analyzed in the background, one at a time, and then given the steps above. It shows on the opening screen when it is ready.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func add() {
        model.setSaved(newQuestion, true)
        newQuestion = ""
    }
}

/// How the app reaches Claude: an API key, pasted here once.
private struct ClaudeSettings: View {
    enum KeyCheck: Equatable {
        case idle
        case checking
        case good
        /// Saved, but the API could not be reached to try it.
        case unchecked(String)
        case rejected(String)
    }

    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var access = ClaudeAccess.none
    @State private var hasSavedKey = false
    @State private var check = KeyCheck.idle

    var body: some View {
        Form {
            Section {
                Label {
                    Text(access.summary)
                } icon: {
                    Image(systemName: access == .none ? "bolt.slash" : "checkmark.circle.fill")
                        .foregroundStyle(access == .none ? .orange : .green)
                }
                if hasSavedKey {
                    HStack {
                        Text(savedNote)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Remove Key") {
                            KeychainStore.write("")
                            check = .idle
                            refresh()
                            model.claudeAccessChanged()
                        }
                    }
                } else {
                    SecureField("API key", text: $key, prompt: Text("sk-ant-…"))
                        .onSubmit(save)
                        .disabled(check == .checking)
                    HStack {
                        Link("Create a key at platform.claude.com", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                            .font(.callout)
                        Spacer()
                        if check == .checking { ProgressView().controlSize(.small) }
                        Button("Save", action: save)
                            .keyboardShortcut(.defaultAction)
                            .disabled(trimmedKey.isEmpty || check == .checking)
                    }
                }
                if case .rejected(let why) = check {
                    Text(why)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Anthropic API key")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Claude reads the transcript text to find where conversations begin and end, to shortlist clips, and to answer questions about the recording. Audio and video never leave this Mac. Names said aloud are found on this Mac.")
                    Text("The key is tried when it is saved and kept in your Keychain. What Claude reads is billed by Anthropic to the key's account. A Claude chat plan cannot be signed in to here: Anthropic lets other apps connect with an API key only. Max, Ultra and Team plans include API credits that can be claimed under Billing in claude.ai's settings.")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
    }

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var savedNote: String {
        switch check {
        case .good: return "The key works. It is saved in your Keychain."
        case .unchecked(let why): return "Saved, but it could not be tried: \(why)"
        default: return "A key is saved in your Keychain."
        }
    }

    /// Tries the key before keeping it, so a mistyped one is caught here and
    /// not halfway through an analysis.
    private func save() {
        let candidate = trimmedKey
        guard !candidate.isEmpty, check != .checking else { return }
        check = .checking
        Task {
            do {
                try await ClaudeClient(apiKey: candidate).verify()
                check = .good
            } catch let error as ClaudeError {
                if case .http(let status, _) = error, status == 401 || status == 403 {
                    check = .rejected("Anthropic did not accept that key. Check that all of it was copied.")
                    return
                }
                check = .unchecked(error.localizedDescription)
            } catch {
                check = .unchecked(error.localizedDescription)
            }
            KeychainStore.write(candidate)
            key = ""
            refresh()
            model.claudeAccessChanged()
        }
    }

    private func refresh() {
        hasSavedKey = KeychainStore.read() != nil
        access = ClaudeAccess.resolve()
    }
}

private struct UpdateSettings: View {
    private var updater: Updater { Updater.shared }

    var body: some View {
        @Bindable var updater = updater
        Form {
            Section {
                LabeledContent("Version", value: Updater.currentVersion)
                Toggle("Check for updates automatically", isOn: $updater.checksAutomatically)
                HStack {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if case .available(let release) = updater.state {
                        Button("Install \(release.version)") { updater.install(release) }
                    }
                    Button("Check Now") { updater.check(announce: true) }
                        .disabled(updater.state == .checking)
                }
            } footer: {
                Text("New versions come from the project's releases on GitHub, once a day at most. A download is installed only if it is signed by the same developer as this copy.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var status: String {
        switch updater.state {
        case .idle:
            if let last = updater.lastChecked { return "Last checked \(last.formatted(date: .abbreviated, time: .shortened))." }
            return "Not checked yet."
        case .checking: return "Checking…"
        case .upToDate: return "Up to date."
        case .available(let release): return "Version \(release.version) is available."
        case .downloading(let release): return "Downloading \(release.version)…"
        case .failed(let why): return why
        }
    }
}

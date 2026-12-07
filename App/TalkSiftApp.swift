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
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("Clips", systemImage: "scissors") }
            AutomationSettings()
                .tabItem { Label("Automation", systemImage: "wand.and.stars") }
            ClaudeSettings()
                .tabItem { Label("Claude", systemImage: "sparkles") }
            UpdateSettings()
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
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

/// How the app reaches Claude: a sign-in with a Claude Console account, or
/// an API key pasted here.
private struct ClaudeSettings: View {
    @State private var key = ""
    @State private var access = ClaudeAccess.none
    @State private var hasSavedKey = false
    @State private var tool: URL?
    @State private var signedIn = false
    @State private var looked = false
    @State private var signingIn: Task<Void, Never>?
    @State private var signInError: String?
    @State private var copied = false

    var body: some View {
        Form {
            Section("Sign in with Claude") {
                if !looked {
                    ProgressView().controlSize(.small)
                } else if let tool {
                    HStack {
                        Image(systemName: signedIn ? "checkmark.circle.fill" : "person.crop.circle.badge.questionmark")
                            .foregroundStyle(signedIn ? .green : .secondary)
                        Text(signedIn ? "Signed in" : "Not signed in")
                        Spacer()
                        if signingIn != nil {
                            ProgressView().controlSize(.small)
                            Text("Approve in your browser…")
                                .foregroundStyle(.secondary)
                            Button("Cancel") {
                                signingIn?.cancel()
                                signingIn = nil
                            }
                        } else if signedIn {
                            Button("Sign Out") {
                                ClaudeSignIn.signOut(tool: tool)
                                refresh()
                            }
                        } else {
                            Button("Sign In…") { signIn(with: tool) }
                                .keyboardShortcut(.defaultAction)
                        }
                    }
                    if let signInError {
                        Text(signInError)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                } else {
                    Text("Signing in uses Anthropic's own command-line tool, which keeps the sign-in. Install it with Homebrew in Terminal, then come back here:")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text(ClaudeSignIn.installCommand)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        Button(copied ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(ClaudeSignIn.installCommand, forType: .string)
                            copied = true
                        }
                        Button("Check Again", action: refresh)
                    }
                }
                Text("The sign-in is with a Claude Console account (platform.claude.com), which has its own billing and is separate from a claude.ai chat plan. Max, Ultra and Team plans include API credits that can be claimed under Billing in claude.ai's settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Or use an API key") {
                SecureField("Anthropic API key", text: $key, prompt: Text(hasSavedKey ? "Saved" : "sk-ant-…"))
                    .onSubmit(save)
                HStack {
                    Link("Create a key", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                        .font(.callout)
                    Spacer()
                    if hasSavedKey {
                        Button("Remove") {
                            KeychainStore.write("")
                            refresh()
                        }
                    }
                    Button("Save", action: save)
                        .disabled(key.isEmpty)
                }
                Text("Kept in your Keychain. A saved key is used ahead of a sign-in.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                Label(access.summary, systemImage: access == .none ? "bolt.slash" : "bolt.fill")
                    .foregroundStyle(access == .none ? .orange : .primary)
            } footer: {
                Text("Claude reads the transcript text to find where conversations begin and end, to shortlist clips, and to answer questions about the recording. Audio and video never leave this Mac. Names said aloud are found on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onDisappear { signingIn?.cancel() }
    }

    private func signIn(with tool: URL) {
        signInError = nil
        signingIn = Task {
            do {
                try await ClaudeSignIn.signIn(tool: tool) { url in
                    Task { @MainActor in NSWorkspace.shared.open(url) }
                }
            } catch is CancellationError {
            } catch {
                signInError = error.localizedDescription
            }
            signingIn = nil
            refresh()
        }
    }

    private func save() {
        guard !key.isEmpty else { return }
        KeychainStore.write(key)
        key = ""
        refresh()
    }

    /// Looking for the tool and asking it for its status runs it, so this
    /// happens off the main thread.
    private func refresh() {
        hasSavedKey = KeychainStore.read() != nil
        Task {
            let found = await Task.detached { () -> (URL?, Bool, ClaudeAccess) in
                let tool = ClaudeSignIn.tool()
                return (tool, tool.map(ClaudeSignIn.isSignedIn) ?? false, ClaudeAccess.resolve())
            }.value
            (tool, signedIn, access) = found
            looked = true
        }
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

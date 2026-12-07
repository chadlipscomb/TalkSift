import Foundation
import Testing

@testable import ClipKit

@Suite struct UpdateTests {
    @Test func versionsCompareNumberByNumber() {
        #expect(AppVersion.isNewer("1.10.0", than: "1.9.3"))
        #expect(AppVersion.isNewer("v2.0", than: "1.99.99"))
        #expect(AppVersion.isNewer("1.0.1", than: "1.0"))
        #expect(!AppVersion.isNewer("1.2", than: "1.2.0"))
        #expect(!AppVersion.isNewer("1.0.0", than: "1.0.1"))
        #expect(!AppVersion.isNewer("not a version", than: "1.0.0"))
        #expect(AppVersion.clean(" v1.4.2 ") == "1.4.2")
    }

    @Test func aReleaseIsReadFromGitHubsAnswer() throws {
        let json = """
            {"tag_name": "v1.3.0", "html_url": "https://github.com/o/r/releases/tag/v1.3.0", "body": "Fixes.",
             "assets": [
               {"name": "notes.txt", "browser_download_url": "https://github.com/o/r/releases/download/v1.3.0/notes.txt"},
               {"name": "TalkSift-1.3.0.dmg", "browser_download_url": "https://github.com/o/r/releases/download/v1.3.0/TalkSift-1.3.0.dmg"}
             ], "draft": false}
            """
        let release = try AppRelease.parse(Data(json.utf8))
        #expect(release.version == "1.3.0")
        #expect(release.notes == "Fixes.")
        #expect(release.diskImage?.lastPathComponent == "TalkSift-1.3.0.dmg")
        #expect(release.page.absoluteString.hasSuffix("/tag/v1.3.0"))
    }

    @Test func aReleaseWithoutADiskImageSaysSo() throws {
        let json = #"{"tag_name": "1.0.0", "html_url": "https://github.com/o/r/releases/tag/1.0.0", "body": null, "assets": []}"#
        let release = try AppRelease.parse(Data(json.utf8))
        #expect(release.diskImage == nil && release.notes.isEmpty)
    }

    @Test func aDownloadMustCarryTheSameAppAndTeam() {
        #expect(
            UpdateSource.requirement(bundleID: "com.example.App", team: "ABCDE12345")
                == #"anchor apple generic and identifier "com.example.App" and certificate leaf[subject.OU] = "ABCDE12345""#)
    }

    @Test func anUnsignedFolderIsNotGenuine() throws {
        let fake = FileManager.default.temporaryDirectory.appendingPathComponent("talksift-tests-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: fake, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fake) }
        #expect(throws: UpdateError.self) {
            try UpdateSource.verify(appAt: fake, bundleID: "com.example.App", team: "ABCDE12345")
        }
    }
}

@Suite struct SignInTests {
    // The layout of the tool's status report: only the Credentials block
    // says whether anyone is signed in.
    @Test func aSignedInProfileIsRecognised() {
        let report = """
            Credentials
              (active) * Profile (user_oauth)   default   expires 2026-01-01
            Config
              (active) * base_url   https://api.anthropic.com
            """
        #expect(ClaudeSignIn.statusShowsSignIn(report))
    }

    @Test func activeRowsOutsideCredentialsDoNotCount() {
        let report = """
            Credentials
              (profile "default" not configured; run `ant auth login`)
            Config
              (active) * Profile defaults   base_url
            """
        #expect(!ClaudeSignIn.statusShowsSignIn(report))
    }

    @Test func anAPIKeyIsNotASignIn() {
        let report = """
            Credentials
              (active) * ANTHROPIC_API_KEY   sk-ant-...abcd
            """
        #expect(!ClaudeSignIn.statusShowsSignIn(report))
        #expect(!ClaudeSignIn.statusShowsSignIn(""))
    }

    @Test func theSignInPageIsPickedOutOfTheToolsOutput() {
        let output = "Open this URL in your browser:\n  https://platform.claude.com/oauth/authorize?code=abc&state=xyz\nWaiting...\n"
        #expect(ClaudeSignIn.firstLink(in: output)?.host == "platform.claude.com")
        #expect(ClaudeSignIn.firstLink(in: "nothing here") == nil)
    }
}

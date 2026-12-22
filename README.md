<div align="center">

<img src="App/AppIcon.png" width="120" alt="">

# TalkSift

### Turn recorded video calls and meetings into the clips worth posting.

TalkSift is a Mac app for recordings of video calls and meetings. Drop in a
Zoom, Google Meet or Microsoft Teams recording: TalkSift transcribes it on
your Mac, splits it into conversations, ranks the stretches that work on their
own, and exports them wide or as 9:16 vertical video that follows whoever is
talking.

<a href="https://github.com/chadlipscomb/TalkSift/releases/latest"><img src="https://img.shields.io/badge/Download_for_Mac-f4573a?style=for-the-badge&logo=apple&logoColor=white" alt="Download for Mac" height="36"></a>

<a href="https://github.com/chadlipscomb/TalkSift/releases/latest"><img src="https://img.shields.io/github/v/release/chadlipscomb/TalkSift?label=release&color=f4573a" alt="Latest release"></a>
<img src="https://img.shields.io/badge/macOS-15%2B-1f1f23?logo=apple&logoColor=white" alt="macOS 15 or later">
<img src="https://img.shields.io/badge/Apple_silicon-native-1f1f23" alt="Native on Apple silicon">
<img src="https://img.shields.io/badge/Swift-6.1-f05138?logo=swift&logoColor=white" alt="Swift 6.1">

[What it is for](#made-for-video-calls-and-meetings) · [What it does](#what-it-does) · [Privacy](#your-recording-stays-on-your-mac) · [Install](#install) · [How it works](#how-it-works) · [Questions](#common-questions) · [Guide](GUIDE.md)

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/hero-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/readme/hero-light.svg">
  <img src=".github/readme/hero-dark.svg" width="920" alt="TalkSift, a Mac app that turns Zoom, Google Meet and Microsoft Teams recordings into short clips: a ranked shortlist beside a four-person video call, with a vertical clip that follows the person speaking.">
</picture>

<br>

<table>
<tr>
<td align="center" width="25%"><h3>about 2 min</h3><sub>to analyze an hour-long meeting</sub></td>
<td align="center" width="25%"><h3>0 bytes</h3><sub>of audio or video uploaded to analyze it</sub></td>
<td align="center" width="25%"><h3>1 key</h3><sub>to keep or reject a clip</sub></td>
<td align="center" width="25%"><h3>9:16</h3><sub>that cuts to whoever is talking</sub></td>
</tr>
</table>

</div>

## Made for video calls and meetings

TalkSift is for recordings where people talk to each other on camera: team
meetings, client calls, interviews, panels, webinars and podcasts recorded
over a call. It is not a general video editor. It does one job: find the parts
of a long conversation worth keeping and cut them out cleanly.

- **Zoom, Google Meet and Microsoft Teams recordings**, and anything else
  saved as a video or audio file.
- **Gallery view and speaker view.** In a grid of people the vertical clip
  stays on whoever is talking.
- **Several speakers.** Each voice is told apart and each clip lists who is
  in it.

## What it does

A recorded call is mostly not clips. The three minutes that stand on their own
are somewhere in the hour, and finding them means watching the hour. TalkSift
reads the recording first and hands you a short list to say yes or no to.

<table>
<tr>
<td width="50%" valign="top">

**Finds the conversations**

An hour of call becomes a list of conversations, each with a title, a summary
and its speakers. Click one and the video is there.

</td>
<td width="50%" valign="top">

**Answers questions about the recording**

Type "key moments of realization" and get the stretches that match, marked
along the timeline. Save a question and every new recording is asked it.

</td>
</tr>
<tr>
<td valign="top">

**Ranks what can stand alone**

The shortlist is up to ten clips that need no context: a first line that
earns attention, one complete thought, a clean ending. Best first.

</td>
<td valign="top">

**Review at keyboard speed**

Each clip loops until you decide. <kbd>K</kbd> keeps it, <kbd>X</kbd> rejects
it, and <kbd>[</kbd> <kbd>]</kbd> move the start or end one sentence at a time.

</td>
</tr>
<tr>
<td valign="top">

**9:16 that follows the speaker**

TalkSift matches each voice to the face whose mouth is moving, holds on that
face for the speaker's turn, and cuts when the speaker changes. The result is
1080×1920 vertical video, the size Reels, Shorts and TikTok use, from one
tick box.

</td>
<td valign="top">

**Name labels painted out**

The name plates a call app draws on each tile are found and painted over with
the picture just above them. Captions and slides are left alone.

</td>
</tr>
<tr>
<td valign="top">

**A check before posting**

Flags names said aloud, people who have not agreed to appear, and clips that
repeat something already posted. It flags; it never blocks.

</td>
<td valign="top">

**Ready before you sit down**

While TalkSift is open, recordings that land in a watch folder are analyzed,
shortlisted and asked your saved questions in the background. The library
searches every clip from every recording by the words said.

</td>
</tr>
</table>

Every one of these is covered step by step in the [guide](GUIDE.md).

## Your recording stays on your Mac

Speech recognition, speaker identification, face tracking, name hiding and
export all run on the Mac, on Core ML, Vision and AVFoundation. The one thing
TalkSift sends anywhere is the transcript text, which goes to Claude under
your own account. There is no TalkSift account, no TalkSift server and no analytics.

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/readme/flow-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/readme/flow-light.svg">
  <img src=".github/readme/flow-dark.svg" width="920" alt="Transcribing, identifying speakers, reviewing, following the speaker and exporting run on the Mac. Only the transcript text goes to Claude, which returns line numbers and titles.">
</picture>
</p>

## Install

TalkSift needs a Mac with Apple silicon and macOS 15 or later.

1. Download `TalkSift-<version>.dmg` from the
   [latest release](https://github.com/chadlipscomb/TalkSift/releases/latest)
   and open it.
2. Open TalkSift from the disk image. It asks whether to install itself in
   your Applications folder (or drag it there yourself).
3. Connect Claude in **Settings ▸ Claude** (⌘,).

The app is signed with a Developer ID and notarized by Apple. It checks its
GitHub releases for a newer version once a day and offers to install it. **TalkSift ▸ Check for Updates…** checks
now; the automatic check can be turned off in **Settings ▸ Updates**.

### Connecting Claude

TalkSift does not come with access to Claude: each person connects their own
Anthropic API key.

- **Paste an API key** in **Settings ▸ Claude**. It is tried on the spot and
  kept in the Keychain, and an open recording picks it up straight away.
- **Or use a secrets manager.** The key then never enters the app.

A Claude chat plan cannot be signed in to here: Anthropic lets other apps
connect with an API key only. The [guide](GUIDE.md#connecting-claude) has the
details. With nothing connected, conversations are split on long pauses
instead.

## How it works

| Step | What does it | Where it runs |
|---|---|---|
| Read audio | AVFoundation, to 16 kHz mono | this Mac |
| Transcribe | Parakeet TDT v3 via [FluidAudio](https://github.com/FluidInference/FluidAudio) (Core ML) | this Mac |
| Identify speakers | pyannote segmentation + VBx clustering via FluidAudio | this Mac |
| Find conversations | Claude (`claude-opus-5-5`) reads the transcript text | Anthropic API |
| Answer questions, shortlist | Claude (`claude-haiku-5-5`, fast and cheap) reads the transcript text | Anthropic API |
| Find names said aloud | NaturalLanguage name tagging | this Mac |
| Follow faces, find name labels | Vision (face detection, text recognition) | this Mac |
| Export | AVFoundation + Core Image, H.264 | this Mac |

Only the transcript text is sent to Claude. Audio and video stay on the Mac.
The speech models (a few hundred MB) download once on first use.

Claude returns only the line number where each conversation starts, plus a
title and summary. The app derives the ranges from those, so the conversations
always cover the whole recording with no gaps or overlaps. Claude also names
speakers when the transcript makes a name clear ("Thanks, Dana").

### Length limits

The minimum and maximum are given to Claude with the transcript, and then
enforced on its answer whatever it returned: a conversation under the minimum
is folded into its shorter neighbour, and one over the maximum is divided at
the longest pause near an even split. Divided pieces are titled "… (1/2)".
The limits apply to conversations, not to moments found by asking.

### Vertical 9:16

The export first looks at the clip's picture five times a second. Vision finds
the faces; for each one the app measures how much the mouth changes from one
look to the next, beyond what the rest of the face does. The transcript says
who is speaking when, so over the clip each speaker is matched to the face
that moves while they talk. The window then holds on one face per speaker
turn, drifts with it if the person moves, and cuts when the speaker changes.
An interjection under 1.2 seconds does not cause a cut.

In a grid of tiles the window stays inside the speaker's row, found from the
flat gaps between rows, so it does not show slices of the people above and
below. With no faces at all it is the middle of the picture.

### Hiding names

Once a second the export reads the text on screen. A name label is a few small
bright words on a dark plate that is still there on the next look; captions
(long, and gone a second later) and slides (dark on light) are left alone.
Text matching a known speaker name is always treated as a label. Each label's
plate is traced from the pixels and painted over with the picture just above
it, carried straight down.

## Building

Requires Xcode (the command line tools alone are not enough) and macOS 15+.

```bash
./build.sh --run
```

This builds `build/TalkSift.app` for Apple silicon with SwiftPM. With a
"Developer ID Application" certificate in the keychain the app is signed with
it; without one it is signed ad hoc, which is fine for running it yourself (a
copy built this way does not install updates, since it has no developer to
check a download against). The script passes `--disable-keychain` to SwiftPM:
without it, dependency resolution asks the Keychain for GitHub credentials it
does not need and stalls on the prompt.

`./build.sh --dmg` also makes the disk image. `./release.sh` builds, signs,
notarizes and publishes the version in `VERSION` as a GitHub release. It signs
and notarizes through the Apple account Xcode is signed in to, so it needs no
certificate or password on the Mac; what it does need is listed at the top of
the file. The icon is drawn by
`swift Tools/make-icon.swift App/AppIcon.png`.

```bash
swift test --disable-keychain
```

The pipeline also runs from the command line, as `talksift-cli`: see
[Command line](GUIDE.md#command-line) in the guide. The pictures on this page
are drawn by `python3 Tools/make-readme-hero.py .github/readme`.

## Layout

- `Sources/ClipKit` — the pipeline, with no UI: audio, speech, transcript
  building, the Claude calls, caching, export, the check before posting
  (`PostCheck.swift`) and the library, watch folder and automatic steps
  (`Library.swift`).
- `App` — the SwiftUI app. `AppModel.swift` holds all state for the open
  recording, `Inbox.swift` runs the watch folder, `Updater.swift` installs new
  versions, `Installer.swift` offers to install from the disk image, and
  `Views/` has one file per pane.
- `Sources/talksift-cli` — the command-line runner.
- `Tests/ClipKitTests` — unit tests for the logic that does not need a model.

Projects are cached in `~/Library/Application Support/TalkSift/Projects`.

## Common questions

### Does TalkSift work with Zoom, Google Meet and Microsoft Teams recordings?

Yes. It opens any video or audio file, so a recording saved by Zoom, Meet,
Teams or a screen recorder works the same way. Name hiding is built for the
label style those three apps share.

### How do I get short clips out of a long meeting recording?

Open the recording and TalkSift analyzes it, in about two minutes for an
hour. Go through the shortlist, keeping or rejecting each clip with one key,
then export the ones you kept. Each becomes its own `.mp4`.

### Is my meeting recording uploaded anywhere?

No. Transcription, speaker identification, face tracking and export run on
the Mac. Only the transcript text is sent to Claude, under your own account.

### Can it make vertical video from a call recording?

Yes. Tick **Vertical 9:16** and each clip is exported at 1080×1920, cut to
whoever is speaking. A tile in a 720p gallery recording is small, so those
clips are soft; speaker-view and 1080p recordings look better.

### Is TalkSift free?

The app is a free download. What Claude reads is billed by Anthropic to your
own account. With nothing connected, TalkSift still transcribes the recording
and splits it on long pauses.

## More

- [Guide](GUIDE.md): every feature, the keys, connecting Claude, the command
  line.
- [Known limits](GUIDE.md#known-limits): what TalkSift gets wrong and what it
  does not do.
- [Releases](https://github.com/chadlipscomb/TalkSift/releases): downloads and
  what changed.

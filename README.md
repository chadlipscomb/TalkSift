<img src="App/AppIcon.png" width="96" alt="">

# TalkSift

A native macOS app for cutting clips out of long call and stream recordings.

Drop in a recording. TalkSift transcribes it, works out who is speaking, and
divides it into conversations. Click a conversation to watch it, tick the ones
you want, and export them as separate video files. Ask for anything else in
plain words ("key moments of realization") and it finds those stretches too.
Clips can be exported wide or as 9:16 video that follows whoever is talking,
with the participants' name labels painted out.

Around that sits the workflow for getting from an hour of call to a handful of
clips worth posting: a ranked shortlist, a keyboard review pass, a check for
names and people before anything goes out, a watch folder that prepares new
recordings in the background, and a library of what has been kept, exported
and posted across every recording.

```
┌───────────────────────┬──────────────────────────────────────────┐
│ ✦ Ask for moments…    │                                          │
│ ☐ Welcome and theme   │                                          │
│ ☑ Sam's call with dad │                 video                    │
│ ☐ Homework            │                                          │
│ ☑ Priya's guilt       ├──────────────────────────────────────────┤
│ ☐ Leo: proof versus…  │ ⏮ ▶ ⏭  3:15 / 15:00  ▂▂██▂▂▆▆▂▂██▂▂▂  1× │
│ …                     ├──────────────────────────────────────────┤
│                       │ 5. Priya's guilt about rest ──────── 3:14│
│                       │ Priya   3:14  Can I go next? Mine is…    │
│ ☐ 9:16  ☐ Hide names  │         3:18  Mine is the not productive…│
│ [  Export 2 Clips  ]📁│ Leo     3:31  That sounds exhausting.    │
└───────────────────────┴──────────────────────────────────────────┘
```

## Installing

TalkSift needs a Mac with Apple silicon and macOS 15 or later.

1. Download `TalkSift-<version>.dmg` from the
   [latest release](https://github.com/chadlipscomb/TalkSift/releases/latest)
   and open it.
2. Open TalkSift from the disk image. It asks whether to install itself in
   your Applications folder (or drag it there yourself).
3. Connect Claude in **Settings ▸ Claude** (⌘,): see
   [Connecting Claude](#connecting-claude).

TalkSift checks its GitHub releases for a newer version once a day and offers
to install it. **TalkSift ▸ Check for Updates…** checks now; the automatic
check can be turned off in **Settings ▸ Updates**.

## Using it

- **Open** a recording by dropping it on the window, with ⌘O, or from the
  Recent list. Analysis takes about two minutes per hour of recording; the
  result is cached, so reopening a recording is instant.
- **Before opening**, the two menus under the drop zone set how short and how
  long a conversation may be (also in Settings, with a button to redo the
  open recording).
- **Left: conversations.** Click one to jump the video there and play. ↑ and ↓
  move between them. The tick box (or Return) adds one to the export.
- **Ask** (the field above the list, ⌘F): type what you are looking for and
  press Return. The moments found are listed above the conversations with a
  one-line answer, and marked in orange along the top of the timeline. They are
  free ranges, not tied to conversation boundaries; tick and export them like
  anything else. The ✕ beside a question removes its results.
- **Top right: the whole recording.** The timeline under the video shows every
  conversation: ticked ones are solid, the one playing stands taller. Click or
  drag on it to move the playhead. Space plays and pauses.
- **Bottom right: the transcript.** It follows the video line by line. Click
  any line to jump there. Click a speaker's name to rename them everywhere.
- **Export** writes one `.mp4` per ticked conversation (or the current one if
  nothing is ticked) into a `<recording> clips` folder beside the recording.
  It starts on the click; the folder button changes where clips go.
- **Vertical 9:16** exports 1080×1920 video with the window on the face of
  whoever is talking. **Hide names** paints out the name labels the call app
  draws on each tile. Both are tick boxes above the Export button.
- Ticks are saved with the recording. A clip that has been exported loses its
  tick and shows **Exported**; right-click it to mark it **Posted**.

### Shortlist

**Shortlist** (under the Ask field, ⇧⌘B) has Claude pick up to ten stretches
that work with no context: a first line that earns attention, one complete
thought, a clean ending. They are listed best first with a rank, at the clip
length set in Settings (20 to 90 seconds unless changed). Asking again
replaces the list, keeping any clip already kept, exported or posted.

### Review

**Review** (⌘R, or the Review link beside any list) goes through a list one
clip at a time. The clip plays on a loop until it is decided:

| Key | Does |
|---|---|
| K or Return | Keep (tick for export) and go on |
| X or Delete | Reject and go on |
| L / J | Skip without deciding / back one |
| [ and ] | Start one sentence earlier / later |
| ⇧[ and ⇧] | End one sentence earlier / later |
| R | Play from the start again |
| Esc | Stop reviewing |

Moving the end plays the last three seconds so the new ending can be heard.
A found moment's edges move freely. Conversations cover the whole recording,
so moving one's edge hands the sentence to its neighbour. Rejected clips stay
in the list, dimmed; right-click one to restore it. The keys are left alone
while the cursor is in a text field.

### Check before posting

- **Names said aloud.** Each clip is checked on this Mac for people's names
  in what is said. A clip with one shows "1 thing to check", the transcript
  marks the line, and the note says who and when.
- **People.** The People button lists everyone in the recording. Tick those
  who have agreed to appear. From then on any clip in which someone else
  talks is flagged, names of ticked people are no longer flagged, and the
  shortlist is asked to favour the ticked people. People ticked by name stay
  ticked in other recordings. Until someone is ticked, nobody is flagged for
  appearing.
- **Already posted.** A clip that covers much the same lines as one marked
  Posted says so.

Nothing is blocked: the flags show on the row, above the transcript, above
the Export button and in the clip's text file.

### Saved questions and the watch folder

The bookmark beside a question saves it. After a recording is analyzed, the
shortlist is made and every saved question is asked, without being told to
(both can be turned off in Settings ▸ Automation).

Settings ▸ Automation also sets a **watch folder**. While TalkSift is open,
a recording that lands there is analyzed in the background, one at a time,
once the file has stopped growing, and then given the same steps. It appears
on the opening screen with what was found ("8 shortlisted · 6 moments"). With
a watch folder set, closing the window leaves the app running.

### Library

**Window ▸ Clip Library** (⇧⌘L) lists clips from every analyzed recording:
In progress, Candidates (kept, not exported), Exported, Posted, or Everything.
The search box matches titles, summaries, speakers, recording names and the
words said, so "pricing dana" finds every stretch where Dana talks about
pricing in any recording. Double-click opens the clip in its recording; Mark
as Posted works from here too.

### Handing off

With **Write a text file beside each clip** on (Settings ▸ Clips), every
export gets a `.txt` of the same name: title, source recording and time,
speakers, the question that found it, anything to check, and the transcript.
The folder button offers **Save to iCloud Drive**, which puts clips in a
TalkSift folder that the Files app on a phone shows.

Fixing what the analysis got wrong:

- Rename a conversation by editing its title above the transcript. The title
  becomes the exported file's name.
- Right-click a transcript line and choose **Start a New Conversation Here** to
  split. Right-click a conversation in the list to merge it with a neighbour.
- **Clips ▸ Find Conversations Again** redoes the split without re-transcribing.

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

### Connecting Claude

TalkSift does not come with access to Claude: each person connects their own,
in **Settings ▸ Claude**. It uses the first of these it finds:

1. `ANTHROPIC_API_KEY` in the environment.
2. An **API key** pasted into Settings, kept in the Keychain. Keys are made at
   [platform.claude.com/settings/keys](https://platform.claude.com/settings/keys).
3. A **Claude sign-in**. This goes through Anthropic's command-line tool,
   `ant` (`brew install anthropics/tap/ant`). **Sign In…** opens the browser;
   the tool keeps the sign-in, and TalkSift asks it for a short-lived token
   for each request and stores nothing itself. The account is a Claude
   Console account, which has its own billing and is separate from a
   claude.ai chat plan; Max, Ultra and Team plans include API credits that
   can be claimed in claude.ai's billing settings.
4. A **wrapper command** from a secrets manager, if one is set. The key then
   never enters the app: each request runs in a helper process that the
   wrapper launches with `ANTHROPIC_API_KEY` in its environment. Give the
   tool and its arguments, up to where the program to run would go:
   `defaults write com.chadlipscomb.TalkSift keyWrapper "/path/to/secrets-tool run --"`

With nothing connected, or if a request fails, conversations are split on long
pauses instead, and a notice with a Retry button says why.

Conversation finding enables the API's server-side refusal fallback, so a
transcript a safety classifier declines is retried on another model instead of
failing. Questions run on Haiku, which has no such fallback: a declined
question shows the reason under the field.

### Export quality

**High quality** (default) re-encodes the video, so each file starts exactly on
its first frame and plays the same everywhere. **Original streams** (Settings)
copies the recording's video untouched, which is instant and lossless, but the
file then carries video back to the previous keyframe and hides it with an edit
list. QuickTime, Final Cut and YouTube honour that; players that do not will
show a few seconds from before the cut.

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

There is also a command-line runner for the pipeline:

```bash
swift run --disable-keychain -c release talksift-cli analyze recording.mp4
```

Add `--fresh` to ignore the cache, `--transcript` to print every line, and
`--min 30 --max 180` (seconds) to set length limits. Other commands:

- `find recording.mp4 --min 60 --max 120` redoes the conversations only.
- `ask recording.mp4 "key moments of realization"` finds moments.
- `shortlist recording.mp4 [--min 20 --max 90] [--count 10]` ranks the best
  standalone clips.
- `check recording.mp4` lists what to look at before posting each conversation.
- `notes recording.mp4 3` prints the text file that would go beside
  conversation 3.
- `library [words]` lists kept, exported and posted clips from every
  recording, or searches everything for the words.
- `export recording.mp4 3 out.mp4 [--vertical] [--hide-names]` exports
  conversation 3.
- `clip recording.mp4 180 240 out.mp4 [--vertical] [--hide-names]` exports a
  range given in seconds.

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

## Known limits

- Speaker labels come from voice alone. Two similar voices can be merged, and a
  speaker change can land a word or two early or late.
- The whole recording's audio is held in memory during analysis (about 230 MB
  per hour).
- One recording at a time, one window.
- The 9:16 window is cut from the recording's own pixels. A tile in a 720p
  gallery is about 330 pixels tall, so a vertical clip of one speaker from a
  gallery recording is soft; speaker-view and 1080p recordings fare better.
- Whose face to follow is judged from mouth movement, so someone talking with
  their camera off leaves the window on the previous speaker.
- Name hiding looks for the label style Zoom, Meet and Teams share. A name
  shown some other way (large centred text when a camera is off, a name in a
  virtual background) is not removed. Check a clip before posting it.
- Neither 9:16 nor name hiding has a preview; they show up in the export.
- Names said aloud are flagged, not removed from the sound. The name tagger
  works on the transcript, so a misheard name is missed and an unusual
  capitalised word is now and then taken for one.
- The people check goes by who talks. In a wide clip of a gallery everyone is
  on screen whoever is talking; the export bar says so, and 9:16 is the way to
  show only the speaker.
- The watch folder works only while the app is open, and looks at the folder
  itself, not folders inside it.
- A recording that is moved or re-saved counts as new: its kept, exported and
  posted marks stay with the old analysis, which the library still lists
  while the old file is gone.

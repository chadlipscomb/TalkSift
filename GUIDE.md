# TalkSift guide

How to use every part of TalkSift. For what it is and how to install it, see
the [README](README.md).

- [Using it](#using-it)
  - [Shortlist](#shortlist)
  - [Review](#review)
  - [Check before posting](#check-before-posting)
  - [Saved questions and the watch folder](#saved-questions-and-the-watch-folder)
  - [Library](#library)
  - [Handing off](#handing-off)
- [Connecting Claude](#connecting-claude)
- [Export quality](#export-quality)
- [Command line](#command-line)
- [Known limits](#known-limits)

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

## Connecting Claude

TalkSift does not come with access to Claude: each person connects their own
Anthropic API key. It uses the first of these it finds:

1. `ANTHROPIC_API_KEY` in the environment.
2. An **API key** pasted into **Settings ▸ Claude**. Saving tries the key
   first, so a mistyped one is caught there, then keeps it in the Keychain.
   If a recording is open and was split on pauses for want of a key, its
   conversations are found again and the shortlist is made, with no need to
   press anything. Keys are made at
   [platform.claude.com/settings/keys](https://platform.claude.com/settings/keys).
3. A **wrapper command** from a secrets manager, if one is set. The key then
   never enters the app: each request runs in a helper process that the
   wrapper launches with `ANTHROPIC_API_KEY` in its environment. Give the
   tool and its arguments, up to where the program to run would go:
   `defaults write com.chadlipscomb.TalkSift keyWrapper "/path/to/secrets-tool run --"`

A key belongs to a Claude Console account, which has its own billing and is
separate from a claude.ai chat plan. A chat plan cannot be signed in to from
TalkSift: Anthropic lets other apps connect with an API key only. Max, Ultra
and Team plans include API credits that can be claimed in claude.ai's billing
settings.

With nothing connected, or if a request fails, conversations are split on long
pauses instead, and a notice says why, with a button to add a key or to retry.

Conversation finding enables the API's server-side refusal fallback, so a
transcript a safety classifier declines is retried on another model instead of
failing. Questions run on Haiku, which has no such fallback: a declined
question shows the reason under the field.

## Export quality

**High quality** (default) re-encodes the video, so each file starts exactly on
its first frame and plays the same everywhere. **Original streams** (Settings)
copies the recording's video untouched, which is instant and lossless, but the
file then carries video back to the previous keyframe and hides it with an edit
list. QuickTime, Final Cut and YouTube honour that; players that do not will
show a few seconds from before the cut.

## Command line

The pipeline has a command-line runner, built from a checkout of this
repository (see [Building](README.md#building)):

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

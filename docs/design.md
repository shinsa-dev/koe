# How Koe works

The design record: what Koe does, how it is drawn and why. Read it before changing behaviour it describes. Building,
signing, updates and releases are [development.md](development.md).

## Status

The first version, end to end: the menu bar item, a one-page settings window that asks for the microphone, screen
recording and Accessibility (all three required), on-device transcription with the Fn key and the pill with its
waveform and tools, the comment, screenshot, drop and slow-motion clip tools, and the bundle on the clipboard when
you stop, with recent sessions in the menu.

## Design

Koe is a native Mac app that draws its own content in Shinsa's system. Windows and menus are the system's; inside
them Koe draws Shinsa's controls itself (`KoeButtonStyle`, `KoeSwitchStyle`, `SegmentedTabs`, the web's button,
switch and tabs), with SF Symbols for glyphs. The rest is Shinsa's: ABC Areal (`scripts/fonts.py` cuts it at the web's weights into `Resources/Fonts`), Shinsa's colours
(`scripts/tokens.py` writes `Sources/Koe/UI/Tokens.swift` from shinsa's `globals.css`; `Palette` and `Tone` name
them), its settings cards (`SettingsGroup`, `SettingRow`, `Card`) and its blue as the accent.
Everything that floats over other apps (the pill, the attachment list, the clip review)
is a dark HUD, like the notch: Shinsa's dark canvas over a blur of what is behind with one hairline ring
(`floatingSurface`, `Palette.hudRing`), dark whatever the theme. Copy is sentence case, full sentences, no em dashes.

- One window: Settings, one page with no tabs: Koe's icon and name, then Shinsa's cards for Permissions, Dictation (with the Dictionary card under Transcription),
  While you dictate, Voice commands, When you finish and General. No system toolbar; the page fades out under the window's controls. First launch
  opens it. Every shortcut can be changed: click it and press the new keys (`ShortcutRow`). Starting and
  finishing (Fn alone, watched by `FnKey` as Carbon cannot hold it; it needs Accessibility, and its monitors are added again once Accessibility flips, so no relaunch is needed. Koe only listens, so "Press 🌐 key to" in Keyboard settings should be Do Nothing; the shortcut row says so while it is not) works everywhere, so it needs ⌘, ⌃ or ⌥ (or to be Fn or a function key). The tools are ⌥⇧C to comment, ⌥⇧S for a
  screenshot and ⌥⇧R to record a clip. The screenshot works everywhere (see Screenshot on its own); `ShortcutCenter` holds
  comment and clip only while a session is open (`setDictating`). Every shortcut carries ⌘, ⌃ or ⌥: you type and use your apps as usual while you dictate, so a
  bare key is refused, and so is a ⌘ or ⇧⌘ combo with no ⌥ or ⌃ (`KeyCombo.belongsToApps`): apps use those
  themselves, and ⌘V is how you paste the bundle. No two actions share one (`Shortcuts`); a changed one is saved as
  `shortcut.<action>` = `keyCode:modifiers`. The old shortcuts are unregistered while you press the new one.
  While it is open Koe is a regular app, in the Dock and ⌘Tab, with the standard menu bar (⌘, ⌘W ⌘Q); closing it
  makes Koe a menu bar app again. Clicking Koe in the Dock or Finder opens it.
- The pill sits at the bottom centre of the screen you're on, above the Dock. While you talk it shows a waveform
  of your voice (`AudioLevel`, `LevelHistory`) with the tools on its left (comment, screenshot, clip, then the attachment count: each a
  button, so you never need the shortcuts), the clock (audio time, so it stops while paused, digits rolling with
  `.numericText()`), the attachment count, and pause, discard (red) and finish (blue). Pressing a button deflates the
  background behind its glyph by Shinsa's press inset (1 pt across, 0.5 pt down), the same at any size. When a
  session ends the same capsule shows a badge, a title and one line ("Copied to clipboard", "Press ⌘V to paste your
  words and 2 attachments anywhere"; "Recording thrown away"; "We couldn't hear you"), then fades.

## Recording is instant and never lost

- **No waiting states.** The hotkey opens the microphone at once and the pill is recording straight away.
  `CaptureStream` writes every buffer (16 kHz mono) to the session's `audio.caf` as it arrives and holds it until
  the speech model attaches; the model then catches up on what it missed. The model's setup (`SpeechSetup`: locale,
  assets, format) is worked out at launch and kept. Starting takes a few milliseconds: the microphone engine is
  prepared at launch and again after each session, so a start only asks the device to run, and the audio follows on
  the engine's own queue. A Bluetooth headset is the exception: an engine that merely exists for its microphone
  holds it at call quality, so with one as the input the engine is made at each start (about 0.1 s more before the
  first audio) and let go when the session ends. Asking macOS about the microphone takes 50 to 100 ms, so a start trusts the last answer and
  asks again behind the session (`MicrophoneGate`); if access is gone, the session is thrown away and setup opens.
  Only an answer other than granted is asked before starting.
- **Finishing copies within 50 ms** (`Delivery`): when you finish, the audio ends at once and the model's last pass
  starts straight away. Koe waits for it only for what is left of the 50 ms budget, less 15 ms for the copy itself
  (`Delivery.lastWordsWait`). If the pass is back by then, its words are the copy. Past that it copies what it has,
  the model's latest guess included; when the last words settle later, the session is saved again and the clipboard
  is replaced, unless you copied something else meanwhile (`SessionLibrary.refined`). Beyond that Koe waits only for a
  tool you still have open, or when the model has not produced a single word yet.
- **The 50 ms cap.** Starting (shortcut to pill shown and recording open) and finishing (shortcut to the words on the
  clipboard) each take at most 50 ms. Every session stamps its stages (`LatencyTrace`, `LatencyLog`) and logs them,
  with a line on when the microphone itself started; one over the cap also logs the slowest step (category
  `latency`; `log show --last 1h --predicate 'category == "latency"'` reads them). `scripts/sandbox.sh --with-models
  --latency` plays your recordings into real sessions, prints each stage and a verdict for the model, and exits
  with 2 when any start or finish went over. Parakeet's last pass takes 60 to 220 ms, so its copy usually goes out
  before the last words, which then refine it. Whisper's passes take about 0.67 s: it can't settle the last words
  within the cap, so it suits refining a copy, not streaming one. The microphone device's own start and Koe's paste
  into the app you're in come after the cap and aren't part of it.
- **Nothing is lost.** The audio is on disk as it is recorded (CAF stays readable when Koe is killed mid-write) and
  `draft.json` lists the attachments so far. At launch, a folder with audio and no `session.json` is a recording Koe
  never finished: it is transcribed from the file and saved to Recent sessions (`SessionArchive.unfinished`,
  `SessionLibrary.recover`). A model that fails mid-session leaves the recording running and attaches the audio.
  A new input device (AirPods connecting) restarts the tap instead of ending the session. Discard is the one way a
  recording goes: it deletes the session's folder.

## Pausing what plays

"Pause audio while you dictate" (on by default) pauses music and videos as a session opens and plays them again
when it closes (finished or discarded; pausing the pill keeps them paused). macOS no longer lets an app read what
is playing, and an open output stream says nothing (simulators, a Safari tab or a player paused a minute ago keep
one open while silent). So Koe listens: with System audio allowed (optional, `NSAudioCaptureUsageDescription`), a
private process tap of everything but Koe measures the output's peak (`NowPlaying`, only when another app has a
stream open). The pause has to land as you start, so the tap is set up ahead of time, off the main thread (setting
one up takes 0.2 to 3.5 s), and only its audio runs per session: it starts hearing as Fn goes down, so by the
release Koe already knows, and pauses on the first sound it hears (within 250 ms of silence otherwise). It sends MediaRemote's explicit pause, waits 500 ms and listens 300 ms more: only when
the pause silenced the output is it Koe's to undo, with an explicit play when the session closes (`MediaPause`).
Koe never sends a toggle and never plays what it didn't pause, so it can't start music you had stopped. Nothing is
recorded; the samples are only measured.

## Layout

```
Sources/KoeCore/   Pure logic, unit-tested: the setup checklist, AudioLevel, Session (the timeline), BundleComposer,
                   ClipboardPlan, SessionArchive and HistoryEntry, KoeSettings
Sources/Koe/App/   main, AppDelegate, the status menu, MainMenu, HotKeys (Carbon global shortcuts), SessionLibrary
Sources/Koe/Clipboard/ BundleWriter: the bundle onto NSPasteboard, and ⌘V for you
Sources/Koe/Settings/ The window: settings on one page
Sources/Koe/Transcription/ Transcriber, ActiveTranscriber (picks the model), WindowedTranscriber with Parakeet
                   (FluidAudio) and Whisper (WhisperKit), AppleSpeechTranscriber (SpeechAnalyzer), ModelStore
                   (downloads), AudioSource: microphone and file
Sources/Koe/Session/ SessionController: one session at a time, from the hotkey to the finished Session;
                   WakeListener ("Hey Koe" in standby)
Sources/Koe/HUD/   The pill: a non-activating panel at the bottom of the screen, its waveform, the drop target
Sources/Koe/Tools/ ToolCoordinator, ScreenFreezer, RegionPicker (the frozen-screen overlay), NoteCard, ToolPanel;
                   ClipTool, ClipRecorder, RecordingIndicator, ClipMovie, ClipReviewer (the clip tool)
Sources/Koe/Setup/ PermissionCenter (reads and asks for what macOS gates, and reopens Koe)
Sources/Koe/UI/    Tokens (generated), Palette, Typography, Icon (SF Symbols), Components/
Tests/KoeCoreTests Swift Testing
Resources/         Info.plist, Koe.icns, Fonts/ (generated)
```

## The bundle

A `Session` holds the words you said (`TimedWord`, each with its start and end in the session's audio) and what you
added (`Annotation`: a screenshot, clip, file or note, stamped with the audio time at the moment you started it).
`BundleComposer` turns it into what Koe copies:

```
Look at the sidebar. [1: padding is 8, should be 12] The button here [2] looks off.

[3] Now the menu opens too slowly. [Note: compare with Finder]

Attachments:
[1] Image of Safari, "Settings": ~/Library/Application Support/Koe/Sessions/…/1.png
[2] Image of Safari, "Settings": …/2.png
[3] Video of Figma: …/clip-1.mov
[4] Frame 0.42 s into [3], of Figma: …/clip-1-frame-25.png
```

- Each annotation goes to the word boundary nearest its time. Inside a gap the distance is zero; inside a word it
  goes to the nearer side, and the exact middle goes after the word.
- A sentence end within 0.6 s wins over a nearer gap mid-sentence, so a screenshot doesn't split "the button | here".
- A pause of 2.5 s after a sentence starts a paragraph. An annotation in the later half of that pause opens the next
  paragraph, since you were already on to the next thing.
- Files, screenshots and clips are numbered `[n]` in reading order, not in the order you added them, so the nth
  image pasted is the nth marker. A note on an attachment rides in its marker; a note on its own reads `[Note: …]`.
- A frame picked out of a clip is a screenshot that says which clip it came from and when in it.
- The footer lists every file with its path, for terminal agents that read files rather than pasted images. The
  HTML flavor is the same text, markers in bold, with no images: the files paste in on their own, and a `file://`
  image in a web editor shows broken.

## Voice commands

A session can end without a key: say Koe's name and what to do as your last words, then pause.

- **The phrases.** "Koe, paste" finishes, copies and presses ⌘V in the app in front, even with "Paste for you" off
  (it still needs Accessibility; without it, it only copies). "Koe, copy" finishes and copies only. "Koe, discard"
  throws the recording away, as the pill's discard does. The pill says what happened as it would for the button
  ("Pasted for you", "Copied to clipboard", "Recording thrown away"). Each has a switch in the Voice commands card
  (`VoiceCommandsGroup`), all on by default; one switched off is ordinary speech. Nothing in Koe is typed, so there
  is no field to change them; instead each takes many verbs (`VoiceCommand.verbs`), and its row names a few:
  paste also as "complete", "done", "send", "submit", "enter", "finish" and the like; copy as "copy that", "save",
  "keep", "stop"; discard as "cancel", "delete", "scrap", "scratch that", "never mind", "throw it away". Each list
  also holds how models mishear the verb ("compete", "coffee", "discord", "council"). No verb belongs to two
  commands.
- **Matching** (`VoiceCommand`, `KoeCore`). Only the last words count: a verb, by `CustomDictionary`'s sound key,
  and before it Koe's name as a model may spell it. Read with `--bench --refine --text` on recordings of you saying
  the commands, the models wrote "Koe" as Koei and "who will" (Whisper), cool, kue and QA (Fluid Speech Pro), Kuwait,
  Kui and cool (Apple's), and coe and Kuwait live; `say` gives Co and "Co a". `VoiceCommand.names` holds those and
  the spellings near them (Koi, Koey, Kwee, Kway, Kuei, Kore, "Ko e" and some forty more). "Who will" is left out:
  only Whisper wrote it, which never reads live, and "Who will cancel" is a question you might end with. Spellings
  that are also everyday words (`VoiceCommand.everydayNames`: cool, core, Kuwait, QA, key, queue, coy, quay) count
  only as the first word of a sentence or after 0.3 s of pause (`VoiceCommand.nameGap`), as you stop before you
  address Koe, and only before the plain verbs (`VoiceCommand.plainVerbs`: paste, complete, copy), never a discard:
  "Cool, complete." pastes, while "that's cool, copy", "Key, stop." and "Cool, cancel." stay prose. A transcript
  that ends in a question mark is never a command ("Koe, paste?"). Other punctuation and case don't matter.
  `SessionController` reads the last `VoiceCommand.window` words. Apple's model is given "Koe" as a contextual
  string while any command is on.
- **The pause.** The command acts only once the `LevelTrack` has stayed at the noise floor for 0.8 s
  (`VoiceCommand.pause`), counted from 0.2 s past the verb's end (`VoiceCommand.tail`), as models time a word's end
  before its sound fades. So it acts 1 s after the verb's timed end. So "tell Koe, paste the link here" mid-sentence, with speech right after it, stays prose. `SessionController`
  checks on every transcript update and on a 100 ms tick, so silence alone, with no new words, still ends it. It
  never checks while a tool is open: what you say then is the tool's note.
- **The cut.** The session saves when the command began (`Session.commandAt`). Every word from there is dropped from
  the copy, `session.json`, Recent sessions, the refine (`RefinePlan`) and launch recovery, so a later pass never
  brings the phrase back. The audio keeps it. A command with nothing before it throws the recording away and says
  "Nothing to copy".
- **Latency.** Finishing by voice is timed from the moment the command is recognized, like a key press, and keeps
  the 50 ms cap; the 1 s of quiet before it is what you wait, not part of the cap.
- **False triggers.** `Koe --bench --commands` replays every saved session a word at a time against its levels (or
  the newest `count`, or the `audio.caf` files named; one without saved words, like `scripts/corpus.sh`'s clips,
  streams through the live model as a session does) and prints each command it finds, marked a trigger when its pause
  followed, and counts each spelling of the name it heard. With the wider verbs and names, on this Mac's 712
  sessions (844 minutes) and the 30 corpus clips it found none; the name alone came up 11 times (Koei 8, Koi, Kueh,
  Kuei), and the three commands it found as last words (you describing them mid-sentence: "Koei, complete, and that
  should…", "kui cancel") were each followed by more speech, so none fired. The three commands spoken with `say` all
  trigger, and "tell Koe, paste the link here and then keep going" stays prose (heard as "Telco pays the link").

## Starting with "Hey Koe"

Off by default (`KoeSettings.wakePhrase`, the first row of the Voice commands card). With it on and no session open,
saying "Hey Koe" starts a session that already holds what you said right after the phrase.

- **When it listens** (`WakePlan`, `KoeCore`). Only with the switch on, the microphone allowed, an input that isn't a
  Bluetooth headset, Fluid Speech Pro or a Parakeet loaded as the live model, and no session open. Otherwise the
  row says why, and the microphone closes between sessions as it does with the switch off. `InputDevice` reads
  whether the default input's transport is Bluetooth and follows changes, such as AirPods connecting; headphones
  used only for sound with the Mac's own microphone don't count. Apple's model is never used for it: it streams
  and can't read a short stretch on its own.
- **Standby** (`MicrophoneTap`). The one microphone engine keeps running and its tap feeds a ring of the last 10 s
  (`AudioRing`) and `WakeListener`. Nothing of it is written to disk or kept past the ring.
- **The gate** (`WakeGate`, `KoeCore`). Levels alone, every 50 ms: an utterance starts 10 dB over the room's floor (the
  10th percentile of the last 10 s), needs 0.25 s of loud time, and ends after 0.4 s of quiet. Each utterance gets one
  decode of its first 1.5 s (from 0.2 s before its onset), or less when it ends sooner, and nothing else is read: a
  call or a video costs one decode until it falls quiet. A decode asked for while one runs is dropped, not queued.
- **The phrase** (`WakePhrase`, `KoeCore`). "Hey" ("hay", "hei", "heh", "he", "hi", "hej") and then Koe's name as
  `VoiceCommand.names` spells it, as the first decoded words, or the two run together ("Heiko"). "Hey cool" is
  not the phrase: the everyday spellings (`everydayNames`) never wake, as "hey, cool" is ordinary speech.
- **The hand-over.** A match starts a session with `MicrophoneSource(preroll:)`: the tap goes to the session in one
  step, after the ring's audio from where the phrase ended, so nothing said after it is lost and no device restarts.
  The start is timed from the match, like a key press, and keeps the 50 ms cap. Like a key start it trusts the last
  answer about the microphone and asks again behind the session, throwing it away if access is gone. Standby stays
  open through the session and listens again once it ends.
- **What it costs.** The orange microphone dot stays on while it listens. Bluetooth headsets are left alone, as
  holding their microphone drops their sound to call quality. A decode takes the live model on the Neural Engine for
  about 40 ms (median, worst 99 ms). Over this Mac's recorded sessions, which are nearly all speech, `Koe --bench
  --wake` counted about 12 decodes a minute (9,909 over 843 minutes), so the Neural Engine is busy under 1% of the
  time. A quiet room costs far less: only the levels, a few multiplications per 50 ms on the CPU.
  Wake decodes run beside a refine rather than waiting for it, as a refine can take a minute and "Hey Koe" would be
  deaf after every session; they share the Neural Engine with it, and a session that starts pauses the refine as
  before.
- **False wakes.** `Koe --bench --wake` plays every saved session (or the newest `count`, or the files named) into
  standby as the microphone would, reads each stretch the gate asks for with Fluid Speech Pro, and counts decodes and
  wakes. Saved sessions are speech meant for the clipboard, so any wake in one is false: there were none in
  this Mac's 707 sessions (843 minutes). A clip made with `say` ("Hey Koe, the deploy failed again…") wakes, read as "Heiko".

## The clipboard

When a session ends, `SessionLibrary` saves it as `session.json` in its folder, then `ClipboardPlan` lays out the
clipboard and `BundleWriter` writes it: the first item holds the text (plain and HTML), then one item per file, its
file URL, in marker order. Chat boxes take the text from the first item and every file as an attachment. A file
that no longer exists is left out; with "Copy files with the text" off, only the text goes on.

- Checked with a WebKit view: a paste gets both files with their types and the HTML. WebKit hides the plain text
  when files come with it, so in Safari-based editors the HTML is the text, which is why it carries everything the
  plain text does.
- **One ⌘V for everything** ("Paste everything with one ⌘V", on by default, needs Accessibility). A chat box given
  text and files in one paste keeps one and drops the other. So `BundlePaster` leaves only the words on the
  clipboard and watches every ⌘V; when the text being pasted is a bundle Koe copied (`PasteIndex`, the last 200,
  reloaded from the saved sessions at launch), 80 ms after your ⌘V (`PastePlan.filesDelay`, enough for the app in front to
  read the words, however long you hold ⌘), Koe puts that bundle's files on, presses ⌘V itself and
  puts back whatever the clipboard held (`PastePlan.split`). It goes by the words, not by who wrote the clipboard
  last, so it still works after you copied other things, or when you paste the words out of a clipboard history;
  any other paste is left alone. The files upload like any pasted file, so this works for a remote agent too. In a
  terminal or a code editor such as VS Code, Cursor, Zed or a JetBrains IDE (`PastePlan.takesFiles`) only the words
  go in: they already end with every path. With "Copy attachments with the text" off no files follow, for old
  sessions too (`filesAllowed`). Without Accessibility, or with the setting off, everything goes on the clipboard at
  once as above.
- Finishing before the model has any words says "Copying your words" and only says "Copied" once they are on the
  clipboard. A model that never settles is given 10 s (`settleLimit`); then the session is copied with what it has. When it has
  nothing at all, its folder is kept as an unfinished recording (`EmptyEnding`) and the pill says "Recording kept":
  launch recovery transcribes it. A model that failed keeps it too. Only a model that settled the whole recording and
  heard nothing earns "We couldn't hear you", which deletes the folder.
- "Paste for you" presses ⌘V 100 ms (`PastePlan.autoPasteDelay`) after you let go of the stop hotkey's keys (at most 1 s, `PastePlan.keysHeld`), so a held ⌥ or ⇧ never joins its ⌘V, with Accessibility allowed. Koe's panels never take focus, so it lands
  in the app you were in; when Koe itself is in front it does nothing and the pill says "Copied to clipboard".
- The pill stays up 2.5 s after you stop to say what it copied ("Copied the transcript and 2 files. Paste it
  anywhere."), or that it heard nothing.
- The menu lists the latest sessions (3, 5 or 10, in settings) under "Recent sessions", with when and how many
  attachments; clicking one copies its bundle again from `session.json`, with the settings as they are now.
  A screenshot taken on its own reads "Screenshot of <app>" and copies the picture again.

## Transcription

- **Models.** Nobody picks a model: Koe picks its own (`ModelPlan`). It streams with Fluid Speech Pro (25 European
  languages, 652 MB) once it is downloaded and has loaded, and with Apple's on-device model (built in) until then.
  A Parakeet v3 (about 480 MB) or v2 (English, about 460 MB) already on the Mac streams only while Fluid Speech Pro
  isn't ready, newest first (`ModelID.parakeetFamily`); Koe never downloads them, and once Pro is in they keep no
  role and show only as a download to delete. Deleting Pro takes Koe back to one of them, or to Apple's model.
  Whisper large-v3 turbo (99 languages, about 650 MB) never streams, as its passes run past the 0.9 s budget; it is
  the refine's best reader. Koe downloads Fluid Speech Pro first, then Whisper, in the background with no click
  (`ModelPlan.nextDownload`, one at a time). On an Intel Mac it streams with Apple's model.
- **The Transcription card** shows a read-only row per model (`ModelStatus`): its name, a badge for what Koe uses it
  for ("Live", "Refine", "Live and refine", from what the plan will use once downloads are in), and its state:
  downloading with a progress bar, preparing, loading, ready, didn't load, or failed with Try again. A failure reads
  as a sentence (`DownloadFailure`): no network, Hugging Face too slow, files that weren't the pinned ones, or a
  download that didn't finish; the error itself only goes to the log. "Delete a
  download" is the only other control, a menu of the models on disk. A model you delete is remembered
  (`deletedModels`), so the automatic downloads leave it alone; its row offers Download to bring it back.
- **Where they come from.** Fluid Speech Pro by FluidVoice (CC BY 4.0) is NVIDIA's Parakeet TDT 0.6B v3 fine-tuned
  for noisy rooms, with one small block added before the encoder. Its Core ML build
  (`FluidVoice-Labs/fluid-speech-pro-coreml`) has v3's files, inputs, outputs and vocabulary, so FluidAudio runs it
  as a v3. Koe fetches only its Core ML models and vocabulary, pinned to one commit (`HubSnapshot`), with WhisperKit's
  Hugging Face client, checks each file against the size and SHA-256 pinned with it (a mismatch deletes the folder
  and the row offers Try again), and loads them into `AsrModels` itself: FluidAudio's own loader deletes a folder that fails
  to load and downloads NVIDIA's v3 into it, which would pass that model off as Pro. Parakeet v3 and v2 are
  FluidAudio's Core ML ports of NVIDIA's models, Whisper is WhisperKit's Neural Engine build; all download from
  Hugging Face into `~/Library/Application Support/Koe/Models/
  <model>` (`ModelStore`). A `.koe-installed` file is written last, once the model has loaded, so a download cut
  short never counts. Whisper's first load has Core ML compile it for the Neural Engine, which takes a few minutes
  (then about a second, cached per app until the next macOS update), so its download ends by prewarming it: the row
  reads "Preparing it for this Mac" (`ModelInstall.preparing`, which can't be cancelled) and Apple's model runs
  until it is done. FluidAudio reports no progress, so the card measures the folder against the expected size.
  Besides updates ([development.md](development.md) → Updates), nothing else goes online: audio and text never leave the Mac.
- **First launch** starts downloading Fluid Speech Pro (a download cut short starts again next launch) and transcribes
  with Apple's model meanwhile. An old `transcriptionModel` choice is ignored, so someone who had chosen Apple's model
  keeps it only until Fluid Speech Pro is ready. `ActiveTranscriber` switches as soon as a download lands, without a relaunch;
  a session already running keeps its model. A live model that isn't downloaded, fails to load, or needs Apple
  silicon falls back to Apple's (`TranscriberRoute`). So does one that
  hasn't loaded yet in this run: it loads in the background and takes sessions only once it has, so a session never
  waits on a load, even the minutes-long compile after a macOS update empties the cache (`TranscriberRoute.preparing`).
- **Streaming with models that don't stream.** Parakeet and Whisper read whole stretches of audio, so
  `WindowedTranscriber` decodes again every 0.9 s from the first unsettled word to the newest audio, with 1.5 s of
  settled audio ahead as context. Words that end 2 s or more before the newest audio settle as a final update; the
  rest is a volatile guess the next pass replaces (`RollingWindow`). A window never grows past 14 s. Their sub-word
  tokens join into timed words (`TokenRuns`), so attachments still land at word boundaries. A recording Koe never
  finished is read in one pass with the active model.
- **Keeping the last words.** Parakeet sometimes hears nothing in a few seconds of speech, which is what the end of a
  session looks like. So an empty pass never drops the guess: mid-session the same audio is decoded again, and the
  last pass reaches 12 s back (`finalContext`, inside Parakeet's 15 s single pass). When that pass still stops short,
  the rest of the guess is kept, and a word it times again is never added twice. When that pass returns after the
  copy, its words refine it.
- **Whisper's language.** Whisper finds the language itself, but guessing it on every 0.9 s pass costs a decoder
  step and can flip on a short or quiet window. A session settles it once, from the first pass that read at least
  4 s of audio (`LanguageLock`), and every later pass decodes in it. A whole recording read back is detected afresh.
- **Refine after the copy.** Once a session is copied, `Refiner` reads its `audio.caf` again with every installed
  model at once (Whisper turbo, the newest Parakeet-family model, and Apple's), each in its own task, in the
  background. `TranscriptVote` (`KoeCore`) combines them: the most trusted reading (Whisper, then Fluid Speech Pro,
  Parakeet v3 and v2, then Apple's) is the backbone, the others are lined up against it by text and by time (words
  said more than 1.5 s apart never stand for each other), and each word goes to a vote. A word most readings agree on is kept; one most didn't hear is dropped, leaving its
  full stop to the word before; one most add is added; a tie goes to the most trusted. The backbone has no vote
  against a word said where it heard nothing within 1.5 s, so a stretch it skipped keeps the others' words.
  Punctuation is voted too: the backbone's own mark stands, and where it has none the others' mark is added when at
  least as many readings close the word as leave it open, a reading in a run-on of 25 words or more with no
  sentence end having no say (Whisper reads some stretches without punctuating them). Every sentence then starts
  with a capital. When most models heard
  nothing at all, nothing was said: the one that heard words in a near-silent clip made them up. The result gets the
  cleanup and the dictionary and replaces the session through `SessionLibrary.refined`, so Recent sessions and the
  clipboard (when it still holds that copy) take it; text already pasted into an app stays as it was. A model that
  fails is left out; a recording under 0.5 s of audio is not read, as Apple's model never answers on one. The copy
  itself never waits: it comes from the live words, as fast as before. A session that starts pauses the refine
  (`RefineQueue`), since its live passes need the Neural Engine, and the recording is read again once it ends. The
  refine's models unload after ten idle minutes.
- **Whisper's long recordings.** Whisper reads 30 s at a time, and WhisperKit's own cuts lost the punctuation and
  whole passages past the first window. A whole recording is cut by Koe instead (`SpeechStretches`): at its pauses,
  into stretches under 28 s, skipping any without half a second of speech (Whisper writes "Thank you." over
  silence), and each is read on its own and timed from where it starts. No stretch is prompted with the text before
  it, as a prompt put every word's time at the end of the window, which broke the vote.
- **Tail benchmark.** `Koe --bench` replays the newest 40 recorded sessions on this Mac (or a count, or the
  `audio.caf` files named) through the live window, fed 0.9 s at a time, with Fluid Speech Pro, or the model
  `--model <id>` names (`fluid-speech-pro`, `parakeet-v3`, `parakeet-v2` or Whisper; Apple's streams on its own and can't be replayed). It
  prints whether each ends with the same three words as one decode of the whole recording (`TailScore`), and the
  total; how long the model took to load; and for each recording and in all, how long the passes took against the
  0.9 s they have and how long the whole decode took (`StepTimings`). It also prints what the cleanup takes out of
  the whole decode and of the words the session was copied with, and how long it took, and the same for what the
  dictionary spells differently (with a fresh scan of this Mac's names, saved nowhere). It reads only local
  recordings; none is in the repository.
- **Refine benchmark.** `Koe --bench --refine` reads every recording on this Mac (or a count, or the files named) the
  way `Refiner` does, and scores the live transcript and each model's against the combined one by word error rate
  (`WordErrorRate`), with whether the live ending matches. With no hand-checked transcripts, that is a distance, not
  an accuracy; a `reference.txt` in a session folder holding the right text is scored as the truth. It also times
  the live passes alone and again while a refine runs beside them, and how long each refine took. `--text` prints
  each transcript. Both benches take `--gain off` to hand the models the recording without `InputGain`.
- **Command benchmark.** `Koe --bench --commands` counts voice commands where nobody meant one (Voice commands →
  False triggers).
- **Wake benchmark.** `Koe --bench --wake` counts decodes and false wakes in standby (Starting with "Hey Koe" →
  False wakes).
- **Input gain.** Microphones hand Koe speech around -28 dBFS, so `CaptureStream` runs `InputGain` (`KoeCore`) on a
  copy of each buffer before the transcriber and the waveform see it: it measures 10 ms blocks, moves only on blocks
  10 dB over the room's noise floor, aims speech at -18 dBFS, adds at most 18 dB, eases back to none 0.3 s into a
  pause, and bends samples over 0.5 toward 0.98 so nothing clips. `audio.caf` and the `LevelTrack` stay raw, and
  every reread of a recording (refine, recovery, both benches) runs the same gain, so a replay hears what the session
  heard.
- **Reference corpus.** `scripts/corpus.sh` speaks ten passages with the Mac's voices at three speech levels (quiet
  -40, normal -28, loud -18 dBFS) over faint room noise, each beside a `reference.txt`, outside the repository.
  `Koe --bench --refine` scores them against the truth, in all and per level. Tuning goes one change at a time, and a
  change stays only when the combined transcript loses words wrong without the live ending or start and finish times
  getting worse; a rerun with nothing changed moves the combined score by no word. The first pass, on 729 words:
  gain on took the combined transcript from 20 words wrong to 18 (quiet 12 to 11, normal 5 to 4). Starting the
  limiter at 0.8, letting the gain add 24 dB, and a second of silence after each Parakeet decode (the live transcript
  26 to 24 and endings 25 to 27 of 30, but finishing 38 to 47 ms) left it at 18, so they were dropped. Each of the
  gain's own settings, one round each, did no better: a target of -15 or -21 dBFS gave 20, at most 12 dB gave 18 with
  one ending fewer, and a speech margin of 6 dB gave 19 and of 14 dB gave 20, so -18 dBFS, 18 dB and 10 dB stay. What is left is
  mostly the models hearing a word wrong where they agree, which the vote cannot fix.
- **Cleanup.** What is copied and saved goes through `TranscriptCleanup` (`KoeCore`) first, for every model, in
  `snapshot()` and in recovery. It drops filler words ("um", "uh", "erm" and the like; a sentence that started with
  one starts with the next word, capitalized), the words at the start of the guess that repeat the last settled ones
  (Apple's model timing "broken there." again after the final words), and words heard where the audio stayed at the
  session's noise floor (models invent "Oh" and "Okay." in silence). For the last, `CaptureStream` records a
  `LevelTrack` (the level of each 50 ms) as it captures, and recovery reads one from the file. A word stays unless
  its audio, read 0.35 s either side as models time a word early, never rises 10 dB over the floor (the session's
  10th percentile). Kept words keep their times. On the bench it takes about 2 ms for three minutes of audio.
- **Dictionary.** Settings' Dictionary card (`DictionaryGroup`, rules in `DictionaryCard`) holds the words you add
  and the names Koe learned from this Mac, each learned one with where it came from. After the cleanup, every copy,
  refine and recovered recording goes through `CustomDictionary` (`KoeCore`), for every model. It compares each heard
  word, and each run of up to four, with every entry by a sound key (lower case letters, z as s, c as k, ph as f,
  doubled letters and trailing vowels dropped), so "Shinza", "shin za" and "shins" become Shinsa and "paywall next"
  becomes `paywall-next`. A run that sounds exactly like an entry becomes it; one only one edit off (two for long
  keys) does only as a single word the system's spell checker doesn't know, so "shine" stays. Keys under three
  letters only fix casing. A learned name never replaces a run made only of ordinary words (the bench found "can"
  becoming Kanna and "drop" becoming Droppy); a word you added does, so add Shinsa yourself to also catch "shins".
  A learned name of several parts (`superwall-docs`) never replaces several heard words, so "the Superwall docs"
  stays prose; one you added (`paywall-next`) does.
  A replaced run keeps its first start and last end, its outer punctuation and a capital at a
  sentence start. It takes well under 5 ms for a long session (tested). Apple's model also gets the words as
  contextual strings (`HintWords`), read when a session starts. Whisper gets no prompt: WhisperKit then times every
  word of a stretch at its end, which would move attachments off their words. Whisper and Parakeet rely on the fix.
- **Learned names.** `Vocabulary` shows the last scan's names at once from `Koe/LearnedNames.json` in Application
  Support and scans again in the background when that is over six hours old (checked at launch and every hour while Koe
  runs), never on the path of a session.
  `NameScan` walks the home folder (six levels, at most 40,000 folders) for git repositories, skipping the folders
  macOS guards (Desktop, Documents, Downloads, Library, the media folders) so it never prompts, and lists the apps in
  `/Applications` and `~/Applications`. Only your repositories count: ones you committed in, local-only ones, and ones
  whose GitHub owner is one of those. `NameSources` reads each one's folder name, README title and manifest name
  (`Package.swift`, `package.json`, `Cargo.toml` and the like) and keeps the most deliberately cased spelling
  (BuzzKit over buzzkit); a name made only of ordinary words ("website") or that a model already spells is left out.
  Turning learning off or removing a name keeps it out, even when a scan finds it again. `Koe --names` prints what a
  scan would learn, and saves nothing.
- Apple's `SpeechAnalyzer` with `SpeechTranscriber` (macOS 26) streams on its own. It asks for volatile results and
  for audio time ranges, which time the words.
- `LiveTranscript` (`KoeCore`) keeps settled words and the current guess. A final result times each run; a volatile
  one usually doesn't, so its words share the result's range. A run without a leading space ("'t" after "don")
  continues the word before it.
- The session's clock is the audio the source has delivered (`AudioSource.currentTime`), not the wall clock, so an
  annotation's time lines up with the words' times even when the model lags.
- Stopping closes the source; the session ends once the model settles the last words. A press of the hotkey while
  it finishes is ignored. A failure shows in the pill for six seconds.
- A combo hotkey is Carbon's `RegisterEventHotKey`, which needs no Accessibility permission, but Fn (the default),
  ⇧⌘-click and the one-⌘V paste do, so setup asks for Accessibility as a required step. When another app holds
  its shortcut, the menu says so and starting from the menu still works.

## Tools

Every tool takes a ticket from `SessionController.openTicket()`, stamped with the session's audio time the moment
you start it, so a screenshot lands at the word you were saying when you pressed the key, not when you finished
dragging. A tool used while no session runs starts one. `AnnotationLedger` (`KoeCore`) holds the tickets: a session
you finish while a tool is open never waits for another click (`ToolCoordinator.sessionStopping`): what is picked
attaches with what you said, a clip still recording stops and attaches, and a clip in review attaches with the
frames picked so far.

- **Screenshot on its own, ⌥⇧S with no session.** The same shortcut, or Take a screenshot in the menu, opens the
  picker without starting a session or opening the microphone (`ToolCoordinator.standaloneScreenshot`). There is no note
  to say, so the first click on a window or drag over a region takes the picture; Esc or the pill's discard cancels.
  The pill shows the tool's page with its icon where the waveform would be, and no clock or pause. The PNG is saved
  in a session folder of its own as a session with no words and one screenshot (no `audio.caf`), so Recent sessions
  lists it. A session with no words and a single picture with no note is copied as that picture alone
  (`ClipboardPlan.items(for: Session)`, `ClipboardItem.image`): PNG data and its file URL, no marker text, even with
  "Copy attachments with the text" off, and the pill says "Screenshot copied". "Paste for you" never pastes it and
  it is never refined. Starting dictation while you pick leaves the screenshot to finish and copy on its own. Without
  screen recording allowed, the shortcut opens setup. `--shot x,y,w,h` takes one in the sandbox.
- **Screenshot, ⌥⇧S while you dictate.** `ScreenFreezer` captures every screen with ScreenCaptureKit, leaving Koe's own windows out,
  and lists the windows on them front to back (CGWindowList). The overlay shows the frozen screens dimmed from the moment it opens,
  and clear where you drag or picked. The window under the pointer is framed: clear of the dim and outlined as a
  pick is (`[WindowInfo].frame(at:on:)`, clipped to its screen), and the pill names it. A click takes that window;
  a drag springs the frame down to the region you drag. With "Freeze
  the screen while you pick" off (`KoeSettings.freezeScreen`) the overlay is clear glass over the live screen and
  the picture is taken when you attach. The pill listens from the moment you press (`RegionPicker.onPress`), so
  what you say while you drag is already the screenshot's, and Return or a click anywhere attaches the pick.
  Dragging again picks again and keeps the same note going; a press that picks nothing (the bare desktop) drops
  what it heard back into the transcript. What you say from the press until you attach
  (a `VoiceSpan`) becomes the screenshot's note. Return attaches, Esc cancels. The crop is saved at full resolution as `screenshot-<n>.png`; its source is
  the window you clicked, or the frontmost window under the region's centre.
- **Comment, ⌥⇧C while you dictate.** Agentation for the whole Mac: the screen freezes, you click anything, and the pill listens:
  what you say until you click its check is the comment. Clicking something else finishes that comment and starts
  the next one there (`RegionPicker.onCommit`), each on its own ticket. The pill's buttons keep the session's
  order: discard, pause, confirm; pause is the session's own pause, so the comment greys like the waveform does. The screenshot is the window you clicked (or 640 × 400
  around the spot when there is none) with a blue pin in a wide halo where you clicked, carrying the comment's number in the session (`PinMark`,
  `KoeCore`), and the bundle says it in words too ("at the blue pin numbered 2, 58% across and 60% down",
  `PinPlace`), so an agent that misses the dot still knows the spot. Each comment keeps its own picture: the screen
  as it was when you made it.
- **Comment on anything, ⌘⇧-click, dictating or not.** `ClickTrigger` watches for the click all the time: with no
  session it starts one, straight on the comment's page. `ToolCoordinator.quickComment` pictures the screen at that
  moment and draws what the comment tool draws (the dimmed screen, the window you clicked, the pins) on a window
  that lets every click and key through (`RegionPickerView` with `passive`), so you can move through pages and
  comment as you go. Return (held system-wide meanwhile), the pill's check or your next click anywhere adds it.
  Another ⌘⇧-click keeps the pins before it (`quickTrail`), and the new pin comes out from behind the last one, as
  in the comment tool. A plain click on the app under it fades everything away (`clickedElsewhere`) and forgets
  them, since the page they pointed at may have changed. With Accessibility allowed a click Koe takes is kept from the app under it (an event tap);
  without, the app gets it too. One Koe can't take (another tool is open, screen recording isn't allowed) goes on to
  the app. Browsers open a link in a new tab with ⌘⇧-click, so Settings has "Comment with ⇧⌘-click" to turn it off.
- A clip's recording page has no pause: the clip and its clock keep running, so pausing the audio would stamp the
  frames after it later than the words said as they showed.
- **Nothing is typed.** `BundleComposer.splitVoiceNotes` takes the words said inside each attachment's voice span out
  of the transcript and makes them its note, so `Look at this. [1: the padding is too tight] Next thing.`. A pause
  you spent talking about an attachment never breaks a paragraph.
- **The list.** The paperclip count beside the tools opens what the session holds (`AttachmentList`), to check each
  one, open a picture or clip larger with a click (a clip plays with its own controls: pause, a bar to drag, the speeds), and take any out (`SessionController.remove`). The viewer's card
  is as wide as its picture; pinch or double-click zooms and a drag pans. Previews are made as things are attached
  (`ThumbnailCache`), so the list never opens on a placeholder. A comment is a
  screenshot of what you clicked with a pin on the spot (`Annotation.comment`), named "Comment" there and in the
  bundle.
- **Clip, ⌥⇧R while you dictate.** macOS has no public way to slow other apps down, so Koe records instead and you slow the recording
  down. Pick a region as for a screenshot (the pick starts recording). `ClipRecorder` takes
  ScreenCaptureKit's frames at the screen's refresh rate and encodes them itself (`ClipQuality`: 0.08 bits a pixel
  a frame, 6 to 32 Mbit/s, H.264 or HEVC past 4096 × 2304), since `SCRecordingOutput` has no bit rate to set and
  its pictures were too soft to step through. With the pointer and without Koe's windows, to `clip-<n>.mov`. A dashed red outline shows around the region, and the pill becomes the recording's own page: its clock, discard (this clip only, the session carries on), pause and stop. R again,
  or stopping the session stops it; a clip has no length limit. Then the clip opens at 1× (`PlaybackSpeed`): play
  it at 1×, 0.5×, 0.25× or 0.1×, step with ← and → (⇧ for ten), scrub. Stepping stays in the review's own card, which has no buttons of its own for the clip. While it is open
  the pill names the frame on screen beside the live waveform, with discard, pick this frame (`ToolPrompt.extra`) and attach; it has no pause there. Picking a
  frame starts listening for its note at once: the pill shows the frame's time, its check (Return) keeps the note
  and its discard removes that frame. Return also stops a recording: Koe holds Return and Enter system-wide while a
  clip records (`ClipTool.stopKeys`), since none of its windows has the keys then. The row shows your words as they
  are heard (`SessionController.spoken(in:)`), with say it again and remove beside them. Return attaches, Esc
  discards. The scrubber runs from the first frame to the last (`ClipFrames.fraction`), so the right end is always
  the end, however long the clip holds its last frame.
- A screen recording only stores a frame when something changed, so `ClipMovie` reads the clip's real frame times
  (`ClipFrames`) and stepping goes from one change to the next. Seeks aim at the middle of a frame and frames are
  pulled with zero tolerance, so the image you pick is the one you saw.
- The clip is stamped when recording began, and each picked frame at that time plus its time in the clip, so a frame
  lands at the words you said while it was on screen. All of them close the ticket taken when you pressed R.
  Frames are saved full size as `clip-<n>-frame-<m>.png`.
- **Drop on the pill.** Each file is stamped when it lands and copied (an APFS clone) into the session's folder, so
  the bundle keeps it if the original moves. The pill shows how many attachments the session holds.
- Tool panels are non-activating: they take typing without bringing Koe to the front, so the app you were in keeps
  focus. Esc is caught with a local key monitor, because a text field turns it into completion before the window
  sees it.
- Each session is one folder, `~/Library/Application Support/Koe/Sessions/<date-time-id>/` (`SessionFolder`,
  `SessionArchive`), and holds everything about it:

  ```
  2026-11-10-143200-1A2B/
  ├── session.json     every word with its time, every attachment and note
  ├── transcript.md    the text exactly as it was copied
  ├── audio.caf        what you said
  └── attachments/     screenshot-1.png, clip-1.mov, clip-1-frame-25.png, spec.pdf
  ```

  Attachment names carry no spaces so a pasted path stays one word. Sessions saved before `attachments/` keep
  their files beside `session.json`; their paths are absolute, so they still open and paste.

## Notes

- System audio is read and asked for through TCC directly (`SystemAudioAccess`), as macOS has no public call to
  read it without asking. It is optional, so it never counts towards the three that setup needs.
- Screen recording and Accessibility only report granted or not. Koe remembers whether it has asked
  (`asked.<permission>` in its defaults): before, a row offers the system prompt; after, it opens System Settings.
  macOS only applies a new screen recording grant once the app is reopened, so that row offers "Reopen Koe".
  The window checks again every second while it is open, since System Settings sends no notice.
- `defaults write studio.overclock.koe appearance light|dark` pins a theme. `--setup` and `--settings` open the settings
  window at launch, and `--open-menu` the menu, for
  screenshots. `--audio-file <path>` plays a recording into each session
  instead of the microphone, `--start` starts one at launch, and `--print-session` prints the finished bundle text
  to stdout: `say -o /tmp/s.aiff "Look at this." && ./Koe.app/Contents/MacOS/Koe --audio-file /tmp/s.aiff --start
  --print-session`.
- `--script "<steps>"` plays tools into the session at audio times (`ScriptedStep`): `1.5 shot 120,80,640,360 A
  note; 3 pin 400,300 talk 2; 4 drop /tmp/spec.pdf; 6 clip 120,80,640,360 2 0.4,1.1` (records 2 s and picks
  the frames 0.4 s and 1.1 s in); `shot!`, `pin!` and `clip!` leave the tool open. `--backdrop <png>` shows that
  image instead of capturing your screen, so captures of Koe never show what's on your screen; `--backdrop-windows
  "App:x,y,w,h;…"` lists the windows drawn on it (points from its top left, front to back) for the picker to frame. `--clip-file
  <mov>` stands in for every recorded clip (a scripted one still shows the recording outline for its length). A
  script needs a session, so pair it with `--start`.
- `--download <model>` starts that model's download, and `--snapshot <png>` draws the whole settings page into a
  PNG three seconds in, which works while the screen is locked.

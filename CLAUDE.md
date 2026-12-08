# Koe: development notes

Koe is a menubar-only macOS app (SwiftPM + `build.sh`, no Xcode project) that transcribes your voice on device and
copies one bundle of transcript and attachments. `docs/design.md` is the design record; read it before changing
behaviour it describes. `docs/development.md` covers building, signing, updates and releases.

## Commands

- `swift build` builds; `./build.sh` assembles `Koe.app`; `./build.sh --install` puts it in `/Applications`.
  `KOE_VERSION` and `KOE_BUILD` stamp a release; `KOE_SIGN_IDENTITY` picks the certificate (a Developer ID one is
  timestamped for notarization). Never run a Developer ID build next to the installed one without saying so: macOS
  sees another app and can drop the microphone grant.
- **After every change to the app, run `./build.sh --install`** before you hand over, so the human can always test
  the latest build from `/Applications`. Never leave `/Applications/Koe.app` behind the branch.
- **Test in the background, never with the installed Koe.** `scripts/sandbox.sh` runs a debug Koe with `--background`:
  no menu bar item, window, pill, shortcut, clipboard, focus or media pausing, and its own home for settings, sessions,
  models and the Neural Engine cache (`--fresh` empties it, `--with-models` clones your models in). Drive it with
  `--audio-file <caf> --start --print-session` for a session, and `--snapshots <folder>` for the settings page as PNGs
  each time it changes, with the models' state on stdout. Never launch, quit, click or screenshot the installed app
  or open a window to test.
- `swift test --filter KoeCoreTests` runs the unit tests; CI's `core` job runs them without the app's packages as
  `KOE_CORE_ONLY=1 swift test --disable-automatic-resolution --scratch-path .build/core` (`docs/development.md` → CI). `swiftlint lint --quiet Sources Tests` lints.
  `.build/debug/Koe --bench` replays your newest recorded sessions and scores how often their endings are complete,
  with load and per-pass timings (`--model <id>` picks the model); run it after any change to transcription.
  `scripts/sandbox.sh --with-models --latency` times starting and finishing real sessions from your
  recordings and exits with 2 when either takes over 50 ms; run it after any change to the start or finish path.
  `--bench --refine` reads every recording with every installed model, as the refine after a copy does, and scores
  the live, single-model and combined transcripts by word error rate; run it after any change to the refine or vote.
  `scripts/corpus.sh` writes 30 clips with a `reference.txt` each (three speech levels) to
  `~/Library/Caches/Koe/Corpus`; `--bench --refine <that folder>/*/audio.caf` scores them against the truth, per
  level. Both benches take `--gain off` to compare without the input gain on the same recordings.
  `--bench --commands` replays your saved sessions (or the files named, such as the corpus) a word at a time and
  prints every voice command it finds and whether it would have fired; run it after any change to `VoiceCommand`.
  `--bench --wake` plays recordings into standby, reads what `WakeGate` asks for and counts decodes and wakes (any
  in a saved session is a false one); run it after any change to `WakeGate` or `WakePhrase`. With
  `defaults write studio.overclock.koe.sandbox wakePhrase -bool true`, `scripts/sandbox.sh --with-models --wake-file
  <caf> --print-session` plays the file into standby in place of the microphone.
- Releases run in GitHub Actions (`docs/release.md`): `scripts/release_version.py` holds the version and appcast rules
  (`python3 -m unittest discover -s scripts -p 'test_*.py'`), `scripts/release.sh` the signing, notarizing, DMG and
  R2 steps. `actionlint .github/workflows/*.yml` and `shellcheck build.sh scripts/*.sh` lint them.
  `python3 scripts/dmg.py` redraws the installer background in `Resources/DMG`; `scripts/dmg_settings.py` lays the DMG out.
- `python3 scripts/tokens.py` and `python3 scripts/fonts.py` regenerate Shinsa's colours and ABC Areal from
  `~/Developer/Projects/shinsa` (`--check` on tokens fails on drift). The icon is the Icon Composer
  bundle `Resources/Koe.icon` (Shinsa's curved cut and a blue dot, both glass layers, with a dark variant); `build.sh`
  compiles it with `actool`. The menu bar item is the same mark as a template, `Resources/KoeMark.svg`. `scripts/icon.sh` renders `Resources/Koe.svg` into the fallback `Resources/Koe.icns`. `bun scripts/icons.ts`
  renders every `"Icon…"` named in Swift with shinsa's own icon pipeline into `Resources/Icons` (`--check` on drift);
  run it after naming a new icon.

## Rules

- **Koe's own look, Shinsa's system.** Native windows and menus, but Koe draws its own content: the settings window
  is one page of cards in a full-size content view (no tabs, no sidebar, no system toolbar), and controls are Shinsa's, drawn by Koe:
  `KoeButtonStyle` (the web's `Button`), `KoeSwitchStyle` (the web's `Switch`), `SegmentedTabs` (the web's tabs),
  `SettingsGroup`/`SettingRow` cards, `Badge` (the web's `Badge`), `Kbd`, `TextInput` (the web's `Input`) and
  `.hint(_:shortcut:)` (the web's `Hint` tooltip; never `.help`). Each matches its React file in
  `packages/ui/src/components` size for size and variant for variant; change both together. Shortcuts live in
  hints, never inside a button. A button that sits in a row (close, remove) is a ghost: `.secondary`, or
  `.destructiveGhost` for remove, never a filled one. A list never shows a scroll bar: it is a `FadingScroll`. No focus rings anywhere (`focusEffectDisabled`). Never system push buttons, switches
  or segmented controls. ABC Areal through
  `Typography`, colours through `Palette`/`Tone` (`Tokens.swift` is generated: change the web token and rerun
  `scripts/tokens.py`), glyphs through `Icon`: the web's Central Icons, an SF Symbol only where Central has none.
  Never raw RGB or system colours in views. Text draws without stem darkening (`AppleFontSmoothing` 0 in `main.swift`),
  as the web's `antialiased` does.
- **Nothing is typed.** A note on a comment, screenshot or frame is what you say while the pill listens (`VoiceSpan`);
  the composer moves those words onto the attachment. Never add a text field to a tool. While a tool is open the
  pill says what to do (`ToolStatus`/`ToolPrompt`); nothing is drawn on the frozen screen but the frame of the
  window under the pointer (screenshot and clip only), your drag and your pin.
- Everything that floats over other apps (pill, cards, overlays, the clip review) is a dark HUD, like Droppy and the
  notch: `floatingSurface` on a `ToolPanel` or `PillPanel`, which pin the dark appearance whatever the theme. It
  gives every one the same hairline ring over a material fill (not `glassEffect`, which resizes out of step); never draw a different border on a floating surface.
- A row joins or leaves a list through `RowChange` (from half size, blurred and faded); nothing ever scales from
  zero. Buttons in cards and rows are the web's rounded squares; only the pill's own are round.
- An attachment opens in the viewer (`AttachmentViewer`, a lightbox over the dimmed screen); a list row never
  grows in place. Lists show the newest first.
- In the pill, actions keep one order everywhere: discard on the left, pause in the middle, confirm on the right.
  Finishing a session never waits on an open tool: it attaches what is there (`sessionStopping`). Every tool's
  state is a page of the pill (`ToolPrompt`: picking, confirming, listening, recording), never a card of its own,
  and its discard cancels that tool only, never the session. Every page but a clip's recording shows the
  live waveform, so the session is seen to be listening. Return confirms on every page (held system-wide while a
  clip records), and so does a click anywhere once a screenshot or a comment is picked. A tool's one extra action (a clip's pick this frame) sits between discard and confirm (`ToolPrompt.extra`); its card never repeats the pill's discard or confirm. A clip's frame stepping stays in its card.
- Shortcuts are the user's (`Shortcuts` in `KoeSettings`, registered by `ShortcutCenter`). Only starting and
  finishing is global; ⌘⇧-click to comment (`ClickTrigger`) is global too and starts a session; the screenshot shortcut is global too and, with no
  session open, takes a picture without the microphone; comment's and clip's shortcuts (`isSessionOnly`) are held
  only while a session is open. Start and finish is Fn alone by default (`FnKey`, as Carbon cannot hold it); other standard shortcuts use ⌥ and ⌘, never ⌃; a ⌘ or ⇧⌘ combo without ⌥ or ⌃ is refused, as apps use those (⌘V pastes). A ⌘⇧-click Koe can't take goes on to the app, and Settings can turn it off. Every shortcut carries ⌘, ⌃ or ⌥: Koe never takes a bare key from typing, apart
  from Return while a tool waits for it. Never write a combo
  into a view or a menu: read its name from `ShortcutCenter.shared.name(_:)`.
- Koe is a menu bar app (`LSUIElement`); while its window is open it switches to a regular app (Dock, ⌘Tab, menu
  bar) and back when it closes. Keep that when adding windows.
- Voice commands (`VoiceCommand`) only act as the last words, after a pause, and never while a tool is open; the
  words from `Session.commandAt` on are cut from every copy, refine and recovery. Add a heard spelling of the name
  to `VoiceCommand.names` with a test; an everyday word ("cool") goes in `everydayNames`, which only counts at a
  sentence start or after a pause, before `plainVerbs` only (never a discard). A question is never a command.
  Never loosen the pause.
- "Hey Koe" (`WakeListener`) is off by default and only listens while `WakePlan` says so. Standby audio is held in
  memory, never saved, and `WakeGate` decodes each utterance once, its first 1.5 s; never decode standby audio
  continuously. A match hands the running tap to the session (`MicrophoneTap.handOver`), never restarts the device.
- Copy: sentence case (buttons and titles too), full sentences, no em dashes, American spelling.
- A speech model plugs in behind `Transcriber`: add it to `TranscriptionModel.catalog` (KoeCore), download it in
  `ModelStore.fetch`, and give `WindowedTranscriber` a decoder that returns timed tokens, unless it streams on its own
  like Apple's. Every model must time its words, as `BundleComposer` places attachments at word boundaries. Only model
  files and Koe's own updates (Sparkle, from shinsa.dev/koe) ever go online; audio, text and captures never do.
- Logic that can live without AppKit goes in `KoeCore` and gets Swift Testing tests. `Koe` holds AppKit, SwiftUI
  and system frameworks.
- Swift 6 language mode: UI types are `@MainActor`; anything crossing to audio or capture threads is `Sendable`.
- Windows and panels are AppKit; their content is SwiftUI in an `NSHostingController`/`NSHostingView`.
- `build.sh` runs under macOS `/bin/bash` 3.2: no empty-array `"${A[@]}"` under `set -u`.
- Comments are rare: only a why that the code can't say.

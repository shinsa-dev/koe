import AVFoundation
import AppKit
import KoeCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    let permissions = PermissionCenter(defaults: Launch.defaults)
    private let vocabulary = Vocabulary()
    private(set) lazy var transcriber = ActiveTranscriber(hints: vocabulary.hints)
    private let models = ModelStore()
    private lazy var refiner = Refiner(store: models, library: library, hints: vocabulary.hints) { [vocabulary] in vocabulary.dictionary }
    private(set) lazy var sessions = SessionController(transcriber: transcriber) { [audioFile] in
        LatencyRun.source(playing: audioFile)
    }
    private(set) lazy var tools = ToolCoordinator(
        sessions: sessions, permissions: permissions,
        ensureSession: { [weak self] in self?.ensureSession() ?? false },
        presentSetup: { [weak self] in self?.openSetup() }
    )
    private let clicks = ClickTrigger()
    private let nowPlaying = NowPlaying()
    /// Whether the last phase took audio, so pausing what plays follows the session opening and closing.
    private var sessionWasOpen = false
    private var pausesMedia: Bool { library.settings.pauseMedia && audioFile == nil && !Launch.isBackground }
    private var clickToComment: Bool { library.settings.clickToComment && !Launch.isBackground }
    private(set) lazy var library = SessionLibrary(
        root: SessionController.defaultRoot, defaults: Launch.defaults, touchesClipboard: !Launch.isBackground
    )
    private lazy var updater = Updater(library: library)
    private lazy var settingsWindow: SettingsWindowController = {
        let controller = SettingsWindowController(
            library: library, permissions: permissions, models: models, vocabulary: vocabulary,
            updater: updater, openSessions: { [weak self] in self?.showSessions() }
        )
        // Back to a menu bar app once the window is gone.
        controller.onClose = { NSApp.setActivationPolicy(.accessory) }
        return controller
    }()
    /// Sessions that ended but are still being saved and copied; the pill stays up for their confirmation.
    private var copiesInFlight = 0
    /// The sessions the menu listed when it last opened, so a click copies the one you saw.
    private var listed: [HistoryEntry] = []
    private(set) lazy var pill: PillController = PillController(sessions: sessions, tools: PillTools(
        status: tools.status,
        comment: { [weak self] in self?.addComment() },
        screenshot: { [weak self] in self?.takeScreenshot() },
        clip: { [weak self] in self?.recordClip() },
        drop: { [weak self] urls in self?.tools.drop(urls) },
        attachments: { [weak self] in self?.pill.toggleAttachments() }
    ))
    /// `--audio-file <path>` plays a recording into each session instead of the microphone.
    private let audioFile: URL? = Launch.value(after: "--audio-file").map { URL(fileURLWithPath: $0) }
    /// Listens for "Hey Koe" between sessions while its switch is on (`followWake`).
    private(set) lazy var wakeListener = makeWakeListener()
    var wakeStandby = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Typography.registerFonts()
        applyAppearance()
        NSApp.mainMenu = MainMenu.build(target: self)

        vocabulary.update(settings: library.settings)
        vocabulary.keepFresh()
        wireSessions()
        startTranscription()
        library.onSettingsChange = { [weak self] settings in
            self?.vocabulary.update(settings: settings)
            if let self { followPlan() }
            self?.applyAppearance()
            if let self { clicks.setActive(clickToComment) }
            if settings.shortcuts != ShortcutCenter.shared.shortcuts, !Launch.isBackground {
                ShortcutCenter.shared.apply(settings.shortcuts)
            }
            if let self { nowPlaying.prepare(enabled: pausesMedia) }
            self?.followWake()
        }
        watchWakeConditions()
        permissions.onSystemAudioChange = { [weak self] in if let self { nowPlaying.prepare(enabled: pausesMedia) } }
        nowPlaying.prepare(enabled: pausesMedia)
        FnKey.shared.onPress = { [weak self] in
            if let self, !sessions.phase.isOpen { nowPlaying.warm(enabled: pausesMedia) }
        }
        ShortcutCenter.shared.handlers = [
            .toggleSession: { [weak self] in self?.toggleSession() },
            .comment: { [weak self] in self?.addComment() },
            .screenshot: { [weak self] in self?.takeScreenshot() },
            .clip: { [weak self] in self?.recordClip() },
        ]
        ShortcutCenter.shared.onTrustChange = { [weak self] in
            guard let self else { return }
            permissions.refresh()
            clicks.setActive(false)
            clicks.setActive(clickToComment)
        }
        clicks.onClick = { [weak self] in self?.commentWhereClicked($0) ?? false }
        clicks.onOtherClick = { [weak self] in self?.tools.clickedElsewhere(at: $0) }
        clicks.setActive(clickToComment)
        if let path = Launch.value(after: "--backdrop"), let image = NSImage(contentsOfFile: path) {
            tools.backdrop = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        tools.freezesScreen = { [weak self] in self?.library.settings.freezeScreen ?? true }
        tools.clipFile = Launch.value(after: "--clip-file").map { URL(fileURLWithPath: $0) }
        tools.sessionsRoot = library.root
        tools.onShotOpened = { [weak self] in self?.pill.show() }
        tools.onShot = { [weak self] in self?.shotTaken($0) }

        if !Launch.isBackground { joinTheMac() }
        followLaunchFlags()
    }

    /// What a run for tests (`--background`) leaves out: the menu bar item, the shortcuts, the microphone warming up,
    /// updates and the setup window.
    private func joinTheMac() {
        statusItem = makeStatusItem()
        ShortcutCenter.shared.apply(library.settings.shortcuts)
        if audioFile == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            MicrophoneSource.prewarm()
        }
        updater.start()
        if audioFile == nil, !permissions.checklist.isReady || Launch.has("--setup") {
            openSetup()
        }
    }

    /// The flags that drive Koe for screenshots and tests (README, Notes).
    private func followLaunchFlags() {
        // For screenshots: opens the menu as if clicked, since the status item can't be clicked by script.
        if Launch.has("--open-menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.statusItem?.button?.performClick(nil) }
        }
        if Launch.has("--settings") { openSettings() }
        if Launch.has("--start") { toggleSession() }
        if let script = Launch.value(after: "--script") { play(script) }
        // `--shot x,y,width,height` takes a screenshot of that region with no session, as the shortcut does when
        // nothing is recording; with `--backdrop` it is cut from that image.
        if let region = Launch.value(after: "--shot").flatMap(ScriptedStep.region) { tools.standaloneScreenshot(preset: region) }
        // For screenshots: `--download <model>` downloads a model as its Download button does, and `--snapshot <path>`
        // draws the whole settings page into a PNG three seconds in, since the window scrolls and a locked screen
        // captures nothing.
        if let id = Launch.value(after: "--download").flatMap(ModelID.init(rawValue:)) { models.request(id, in: library) }
        if let path = Launch.value(after: "--snapshot") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.settingsWindow.snapshot(to: URL(fileURLWithPath: path))
            }
        }
        if let path = Launch.value(after: "--snapshots") {
            SettingsWatch.start(into: URL(fileURLWithPath: path), models: models, window: settingsWindow)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        permissions.refresh()
        listed = library.recent()
        StatusMenu.build(menu, state: StatusMenu.State(
            checklist: permissions.checklist, phase: sessions.phase, recordingClip: tools.isRecordingClip,
            shortcuts: ShortcutCenter.shared.shortcuts, takenHotKeys: ShortcutCenter.shared.taken,
            clickToComment: library.settings.clickToComment, recent: listed
        ), target: self)
    }

    @objc func toggleSession() {
        LatencyLog.shared.mark(sessions.phase.toggleIntent == .start ? .startPressed : .finishPressed)
        if sessions.phase.toggleIntent == .start, audioFile == nil, !LatencyRun.isOn {
            if !permissions.startWithMicrophone(start: sessions.toggle, revoked: { [weak self] in
                self?.sessions.cancel()
                self?.openSetup()
            }) { openSetup() }
            return
        }
        sessions.toggle()
    }

    /// Starts a session for a tool used while none runs, and says whether one is running now.
    private func ensureSession() -> Bool {
        if sessions.phase.toggleIntent == .start { toggleSession() }
        return sessions.phase.isActive
    }

    /// Saves and copies the session, then shows what was copied in the pill for a moment.
    private func sessionEnded(_ session: Session, folder: URL, command: VoiceCommand?) {
        copiesInFlight += 1
        Task {
            let message = await library.finished(session, folder: folder, paste: command == .paste)
            copiesInFlight -= 1
            if Launch.has("--print-session") {
                FileHandle.standardOutput.write(Data((BundleComposer().compose(session).text + "\n").utf8))
            }
            refiner.refine(session, folder: folder)
            // A session started meanwhile owns the pill: its waveform stays up and the copy says nothing.
            guard !sessions.phase.isActive else { return }
            sessions.post(message)
            pill.show()
            lingerThenHide()
        }
    }

    private func wireSessions() {
        sessions.onPhaseChange = { [weak self] phase in self?.phaseChanged(phase) }
        sessions.onFinish = { [weak self] in
            if let self { sessionEnded(vocabulary.dictionary.apply(to: $0), folder: $1, command: $2) }
        }
        sessions.voiceCommands = { [weak self] in self?.library.settings.voiceCommands ?? [] }
        sessions.onVoiceCommand = { command in
            // Finishing by voice is timed from the moment the command is recognized, as a shortcut would be.
            if command != .discard { LatencyLog.shared.mark(.finishPressed) }
            if Launch.has("--print-session") {
                FileHandle.standardOutput.write(Data("Voice command: \(command.rawValue)\n".utf8))
            }
        }
        sessions.onRefine = { [weak self] in self?.refiner.settled($0, folder: $1) }
        sessions.onCancel = { [weak self] in
            self?.tools.sessionCancelled()
            self?.lingerThenHide()
        }
        sessions.onCopyPending = { [weak self] in self?.copyPending() }
        sessions.onLateNotice = { [weak self] in
            guard let self, !sessions.phase.isActive else { return }
            pill.show()
            lingerThenHide()
        }
    }

    /// You finished before the model had its first words: the pill says they are on their way, and says "Copied" only
    /// once they are on the clipboard (`sessionEnded`).
    private func copyPending() {
        sessions.post(PillNotice(kind: .neutral, title: "Copying your words", detail: "Wait a moment before you paste."))
    }

    @objc func copyRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let entry = listed.first(where: { $0.id == id }) else { return }
        let items = library.copy(entry.session)
        guard !sessions.phase.isActive else { return }
        if items.isEmpty {
            sessions.post(PillNotice(kind: .neutral, title: "Nothing to copy"))
        } else {
            let summary = ClipboardPlan.summary(for: items, pasted: false, together: library.pastesTogether)
            sessions.post(PillNotice(kind: .success, title: summary.title, detail: summary.detail))
        }
        pill.show()
        lingerThenHide()
    }

    private func lingerThenHide() {
        pill.hide(after: .seconds(2.5)) { [weak self] in
            guard let self else { return false }
            return sessions.phase != .idle || copiesInFlight > 0
        }
    }

    @objc func openSettings() { present() }

    @objc func openSetup() { present() }

    /// A window open means Koe is an app you switch to: it joins the Dock and ⌘Tab until the window closes.
    private func present() {
        guard !Launch.isBackground else { return }
        NSApp.setActivationPolicy(.regular)
        settingsWindow.present()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !settingsWindow.isOpen { openSettings() }
        return true
    }

    private func showSessions() {
        try? FileManager.default.createDirectory(at: library.root, withIntermediateDirectories: true)
        NSWorkspace.shared.open(library.root)
    }

    private func phaseChanged(_ phase: RecorderPhase) {
        if phase == .idle {
            if copiesInFlight > 0 {
                // The copy's confirmation hides the pill once it shows.
            } else if sessions.notice != nil {
                lingerThenHide()
            } else {
                pill.hide()
            }
        } else {
            pill.show()
        }
        ShortcutCenter.shared.setDictating(phase.isOpen)
        if phase.isOpen != sessionWasOpen {
            sessionWasOpen = phase.isOpen
            if phase.isOpen { nowPlaying.sessionOpened(enabled: pausesMedia) } else { nowPlaying.sessionClosed() }
            refiner.sessionOpen(phase.isOpen)
        }
        // Asked again on each change, so the click is kept from the app under it once Accessibility is allowed.
        clicks.setActive(clickToComment)
        if phase == .finishing { tools.sessionStopping() }
        followWake()
    }

    /// The theme from settings. `-appearance light|dark` at launch pins one too, as it shares the defaults key.
    private func applyAppearance() {
        switch library.settings.theme {
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .system: NSApp.appearance = nil
        }
    }

}

extension AppDelegate {
    @objc func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    // A tool takes the screen, so the list of attachments steps out of its way.
    @objc func addComment() {
        pill.closeAttachments()
        tools.comment()
    }

    /// During a session the screenshot is attached with what you say; outside one it is taken on its own and copied,
    /// without starting dictation.
    @objc func takeScreenshot() {
        pill.closeAttachments()
        if sessions.phase.isActive {
            tools.screenshot()
        } else {
            tools.standaloneScreenshot()
        }
    }

    /// A screenshot taken outside a session is saved and copied, and the pill says so; cancelled, the pill goes.
    private func shotTaken(_ shot: (session: Session, folder: URL)?) {
        let notice = shot.map { library.shot($0.session, folder: $0.folder) }
        if let shot, Launch.has("--print-session") {
            FileHandle.standardOutput.write(Data((BundleComposer().compose(shot.session).text + "\n").utf8))
        }
        // A session started meanwhile owns the pill.
        guard !sessions.phase.isActive else { return }
        if let notice { sessions.post(notice) }
        if sessions.notice != nil {
            pill.show()
            lingerThenHide()
        } else {
            pill.hide()
        }
    }

    @objc func recordClip() {
        pill.closeAttachments()
        tools.clip()
    }

    func commentWhereClicked(_ point: CGPoint) -> Bool {
        guard tools.canQuickComment else { return false }
        pill.closeAttachments()
        tools.quickComment(at: point)
        return true
    }
}

extension AppDelegate {
    /// Koe's mark, the icon's curved cut and dot, as a template the menu bar tints.
    fileprivate static var menuBarMark: NSImage {
        let url = Bundle.main.resourceURL?.appendingPathComponent("KoeMark.svg")
        let image = url.flatMap(NSImage.init(contentsOf:)) ?? Icon.microphone.image(side: 16)
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }
}

extension AppDelegate {
    private func makeStatusItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.menuBarMark
        item.button?.setAccessibilityLabel("Koe")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        return item
    }

    /// Koe picks its models itself (`ModelPlan`): it downloads Fluid Speech Pro and then Whisper, one after the other, and
    /// streams with Parakeet once it has loaded; Apple's model transcribes until then.
    private func startTranscription() {
        models.onChange = { [weak self] _ in self?.followPlan() }
        transcriber.onRouteChange = { [weak self, models] in models.route = $0; self?.followWake() }
        followPlan()
        models.route = transcriber.currentRoute
        recoverUnfinished()
    }

    /// Starts the download the plan has due and hands the transcriber the model to stream with.
    private func followPlan() {
        let deleted = library.settings.deletedModels
        models.downloadNext(deleted: deleted)
        transcriber.update(live: models.plan(deleted: deleted).liveCandidate, store: models)
    }

    /// Readies the speech model so the first session's audio reaches it at once, then finishes any recording a crash
    /// or quit left behind.
    private func recoverUnfinished() {
        let unfinished = library.unfinished()
        Task { [transcriber, library, sessions, pill, vocabulary] in
            await transcriber.prewarm()
            let recovered = await library.recover(unfinished, using: transcriber, dictionary: vocabulary.dictionary)
            guard recovered > 0, !sessions.phase.isActive else { return }
            sessions.post(PillNotice(
                kind: .success, title: "Recording saved",
                detail: recovered == 1 ? "A recording is in Recent sessions" : "\(recovered) recordings are in Recent sessions"
            ))
            pill.show()
            pill.hide(after: .seconds(4)) { sessions.phase != .idle }
        }
    }
}

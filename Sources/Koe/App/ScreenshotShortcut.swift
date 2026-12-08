import AppKit
import KoeCore

extension AppDelegate {
    func wireStandaloneShot() {
        tools.sessionsRoot = library.root
        tools.onShotOpened = { [weak self] in self?.pill.show() }
        tools.onShot = { [weak self] in self?.shotTaken($0) }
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
}

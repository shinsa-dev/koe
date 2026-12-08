import AppKit
import KoeCore

extension ToolCoordinator {
    /// A screenshot with no session: the microphone stays shut, the pick is the picture, and it is saved as a session
    /// of its own that holds only it, so Recent sessions lists it. `preset` picks a region at once, for `--shot`.
    func standaloneScreenshot(preset: CGRect? = nil) {
        guard !isBusy else { return }
        permissions.refresh()
        guard backdrop != nil || permissions.checklist.status(of: .screenRecording) == .granted else {
            presentSetup()
            return
        }
        freezing = true
        Task { [self] in
            let freeze: Freeze
            do {
                freeze = try await self.freeze()
            } catch {
                freezing = false
                Self.log.error("Freeze failed: \(error.localizedDescription, privacy: .public)")
                sessions.post(notice: error.localizedDescription)
                onShot?(nil)
                return
            }
            freezing = false
            let picker = RegionPicker(freeze: freeze, purpose: .shot)
            status.prompt = ToolPrompt(stage: .picking, icon: .screenCapture, title: "Drag over a region, or click a window",
                                       detail: nil, confirm: "Copy", canTalk: false, canPause: false, inSession: false)
            status.onCancel = { picker.cancel() }
            picker.onHover = { [weak self] label in self?.status.prompt?.detail = label }
            picker.onFinish = { [weak self] choice in
                guard let self else { return }
                status.clear()
                closeOverlay()
                guard let choice else { return onShot?(nil) ?? () }
                Task { await self.keep(choice) }
            }
            onShotOpened?()
            if let preset {
                picker.preset(preset, note: nil)
            } else {
                showOverlay(for: picker)
            }
        }
    }

    /// Writes the picture into a new session folder and hands that session on.
    private func keep(_ choice: RegionChoice) async {
        let session = Session()
        var folder = SessionFolder(url: sessionsRoot.appending(
            path: SessionFolder.name(startedAt: session.startedAt, id: session.id), directoryHint: .isDirectory
        ))
        let url = folder.nextScreenshot()
        do {
            guard let picture = await cut(choice) else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.createDirectory(at: folder.attachments, withIntermediateDirectories: true)
            try await Task.detached { try PNG.write(picture, to: url) }.value
        } catch {
            Self.log.error("Screenshot failed: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: folder.url)
            sessions.post(notice: "Koe couldn't save the screenshot.")
            onShot?(nil)
            return
        }
        var shot = session
        shot.annotations = [Annotation(time: 0, kind: .screenshot(Asset(url: url)), source: choice.source)]
        onShot?((shot, folder.url))
    }
}

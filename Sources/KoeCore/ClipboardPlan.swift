import Foundation

/// One item Koe puts on the clipboard. Chat boxes read the text from the first item and take every file they find
/// as an attachment, so the text comes first and each file is an item of its own, in marker order.
public enum ClipboardItem: Sendable, Equatable {
    case text(plain: String, html: String)
    case file(URL)
    /// A picture on its own: its PNG data and its file, so an image editor and a chat box both take it.
    case image(URL)
}

public enum ClipboardPlan {
    /// The items for a bundle. Files that no longer exist are left out, since a paste would fail on them, and a
    /// file named twice goes on once. Without `copyFiles` only the text goes on; its footer still lists the paths.
    public static func items(for bundle: ComposedBundle, copyFiles: Bool,
                             exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [ClipboardItem] {
        var items: [ClipboardItem] = []
        if !bundle.text.isEmpty { items.append(.text(plain: bundle.text, html: bundle.html)) }
        guard copyFiles else { return items }
        var seen: Set<URL> = []
        for item in bundle.assets {
            let url = item.asset.url.standardizedFileURL
            guard !seen.contains(url), exists(url) else { continue }
            seen.insert(url)
            items.append(.file(url))
        }
        return items
    }

    /// The items for a session. A screenshot taken with nothing said is the picture alone, whatever `copyFiles` says,
    /// as the picture is all there is; any other session is its bundle.
    public static func items(for session: Session, copyFiles: Bool,
                             exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [ClipboardItem] {
        if let picture = picture(of: session) {
            return exists(picture) ? [.image(picture.standardizedFileURL)] : []
        }
        return items(for: BundleComposer().compose(session), copyFiles: copyFiles, exists: exists)
    }

    /// The screenshot of a session that holds nothing else: no words, one screenshot and no note on it.
    public static func picture(of session: Session) -> URL? {
        guard session.words.isEmpty, session.annotations.count == 1, let only = session.annotations.first,
              case .screenshot(let asset) = only.kind, only.trimmedNote == nil else { return nil }
        return asset.url
    }

    /// What the pill shows once the bundle is on the clipboard, then what to do with it. `together` is when one ⌘V
    /// brings the attachments in after the words.
    public static func summary(for items: [ClipboardItem], pasted: Bool,
                               together: Bool = false) -> (title: String, detail: String) {
        if items.contains(where: { if case .image = $0 { true } else { false } }) {
            return ("Screenshot copied", "Press ⌘V to paste it anywhere")
        }
        let files = items.filter { if case .file = $0 { true } else { false } }.count
        let attachments = files == 0 ? "" : files == 1 ? " and 1 attachment" : " and \(files) attachments"
        if pasted { return ("Pasted for you", "Your words\(attachments) went straight in") }
        if together, files > 0 {
            return ("Copied to clipboard", "Press ⌘V once for your words\(attachments)")
        }
        return ("Copied to clipboard", "Press ⌘V to paste your words\(attachments) anywhere")
    }
}

/// How one ⌘V becomes the whole bundle. A chat box given text and files in one paste keeps one and drops the other,
/// so Koe leaves only your words on the clipboard and, when you paste them, follows with the files as a second paste.
public enum PastePlan {
    public struct Split: Sendable, Equatable {
        /// What sits on the clipboard for your ⌘V.
        public let words: ClipboardItem
        /// What Koe pastes right after it.
        public let files: [URL]
    }

    /// Nil when there is nothing to follow with: no words, or no files.
    public static func split(_ items: [ClipboardItem]) -> Split? {
        guard let words = items.first(where: { if case .text = $0 { true } else { false } }) else { return nil }
        let files = items.compactMap { item -> URL? in
            if case .file(let url) = item { url } else { nil }
        }
        return files.isEmpty ? nil : Split(words: words, files: files)
    }

    /// From your ⌘V to the files' paste. Apps read the clipboard as they handle the key down, so this only has to
    /// outlast that, not your hold on ⌘: Koe's own ⌘V carries the flag itself.
    public static let filesDelay: Duration = .milliseconds(80)

    /// From copying to "Paste for you" pressing ⌘V, so the app in front sees the new clipboard first. It counts from
    /// the moment you let go of the stop hotkey's keys (`keysHeld`), waiting at most `keyReleaseLimit` for that.
    public static let autoPasteDelay: Duration = .milliseconds(100)
    public static let keyReleaseLimit: Duration = .seconds(1)

    /// Whether any of fn, ⇧, ⌃, ⌥ or ⌘ is down in these CGEventFlags bits. Koe's ⌘V would pick up a held one: ⌥⇧⌘V
    /// pastes without formatting, and Fn held is the default stop hotkey still on its way up.
    public static func keysHeld(_ flags: UInt64) -> Bool {
        let shift: UInt64 = 1 << 17, control: UInt64 = 1 << 18, option: UInt64 = 1 << 19
        let command: UInt64 = 1 << 20, function: UInt64 = 1 << 23
        return flags & (shift | control | option | command | function) != 0
    }

    /// Waits until `flags` reads no held key or `keyReleaseLimit` passes, then `autoPasteDelay` more. Returns how long
    /// it waited, so the time to Koe's ⌘V can be checked without the system's keys.
    @discardableResult
    public static func waitForAutoPaste(
        isolation: isolated (any Actor)? = #isolation,
        flags: () -> UInt64,
        sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) async -> Duration {
        let step = Duration.milliseconds(20)
        var waited = Duration.zero
        while waited < keyReleaseLimit, keysHeld(flags()) {
            await sleep(step)
            waited += step
        }
        await sleep(autoPasteDelay)
        return waited + autoPasteDelay
    }

    /// A terminal pastes a file as its path, and the words already end with every path, so the files stay out. So do
    /// code editors, whose editor and built-in terminal paste a file the same way.
    public static func takesFiles(appWithBundleID id: String?) -> Bool {
        guard let id = id?.lowercased() else { return true }
        return !terminals.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

    private static let terminals = [
        "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.warp-stable", "dev.warp.warp",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby",
        "com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.vscodium", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "dev.zed.zed", "dev.zed.zed-preview", "com.jetbrains", "com.google.android.studio",
        "com.sublimetext.4", "com.panic.nova",
    ]
}

/// Every bundle Koe copied lately, found again by its words. The clipboard may no longer be the one Koe wrote: you
/// copied other things since, or pasted the words out of a clipboard history. As long as what you paste reads the
/// same, its files still follow.
public struct PasteIndex: Sendable {
    public let limit: Int
    private var splits: [String: PastePlan.Split] = [:]
    private var order: [String] = []

    public init(limit: Int = 200) {
        self.limit = limit
    }

    public mutating func remember(_ split: PastePlan.Split) {
        guard case .text(let plain, _) = split.words, let key = Self.key(plain) else { return }
        order.removeAll { $0 == key }
        order.append(key)
        splits[key] = split
        while order.count > limit { splits[order.removeFirst()] = nil }
    }

    /// The bundle whose words these are, or nil when Koe never copied them.
    public func split(pasting text: String?) -> PastePlan.Split? {
        text.flatMap(Self.key).flatMap { splits[$0] }
    }

    public static func matches(_ pasted: String?, _ text: String) -> Bool {
        guard let pasted, let key = key(pasted) else { return false }
        return key == Self.key(text)
    }

    /// A clipboard history may trim the ends or change the line endings; nothing else may differ.
    static func key(_ text: String) -> String? {
        let key = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }
}

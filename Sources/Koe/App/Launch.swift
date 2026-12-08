import Foundation

enum Launch {
    static func has(_ flag: String) -> Bool { CommandLine.arguments.contains(flag) }

    /// `--background`: a run for tests (`scripts/sandbox.sh`) that never shows itself or reaches into your Mac: no
    /// menu bar item, windows, pill, shortcuts, clicks, clipboard, media pausing or updates.
    static let isBackground = has("--background")
    /// A background run keeps its settings apart from every other Koe's; `scripts/sandbox.sh --fresh` clears them.
    static var defaults: UserDefaults {
        isBackground ? UserDefaults(suiteName: "studio.overclock.koe.sandbox") ?? .standard : .standard
    }

    static func value(after flag: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: flag), CommandLine.arguments.indices.contains(index + 1)
        else { return nil }
        return CommandLine.arguments[index + 1]
    }
}

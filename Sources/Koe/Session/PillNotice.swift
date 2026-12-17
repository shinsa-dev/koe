import Foundation

/// What the pill says when it has something to say instead of the waveform.
struct PillNotice: Equatable {
    enum Kind { case success, neutral, failure }

    var kind: Kind
    var title: String
    var detail: String?
    /// The glyph in the notice's badge; each kind has its own when none is given.
    var icon: Icon?
}

extension PillNotice {
    /// A session that couldn't start. A missing microphone gets its own words, as it is the one you can fix.
    static func failure(_ reason: String) -> PillNotice {
        guard reason == AudioSourceError.noMicrophone.localizedDescription else {
            return PillNotice(kind: .failure, title: "Koe couldn't start", detail: reason)
        }
        return PillNotice(kind: .failure, title: "No microphone found", detail: "Connect one and try again",
                          icon: .muted)
    }
}

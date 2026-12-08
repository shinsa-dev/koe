import Foundation

/// Whether Koe listens for "Hey Koe" now, and when it doesn't, why, as the Voice commands card says it.
public enum WakePlan: Sendable, Equatable {
    case listening
    /// The switch is off: the microphone stays closed between sessions.
    case off
    /// A session is open; listening resumes once it ends.
    case session
    case microphone
    /// The input is a Bluetooth headset, which would drop to call quality for as long as Koe listened.
    case bluetooth
    /// The live model can't do the short decode yet: Apple's runs, or the chosen one hasn't loaded.
    case model(ModelID)

    public static func decide(enabled: Bool, sessionOpen: Bool, microphone: PermissionStatus, bluetooth: Bool,
                              route: TranscriberRoute) -> WakePlan {
        if !enabled { return .off }
        if microphone != .granted { return .microphone }
        if bluetooth { return .bluetooth }
        if !ModelID.parakeetFamily.contains(route.model) { return .model(route.chosen) }
        if sessionOpen { return .session }
        return .listening
    }

    public var isListening: Bool { self == .listening }

    /// Why Koe isn't listening, for the switch's row; nil when it is, or when the switch is off.
    public var reason: String? {
        switch self {
        case .listening, .off: nil
        case .session: "Koe listens again once this session ends."
        case .microphone: "Koe needs the microphone to hear the phrase."
        case .bluetooth: "Koe doesn't listen through a Bluetooth headset, as it would drop your audio to call quality."
        case .model(let id) where !ModelID.parakeetFamily.contains(id):
            "Hey Koe needs Fluid Speech Pro or Parakeet, so it waits until one is downloaded."
        case .model(let id): "Hey Koe starts once \(TranscriptionModel.model(id).name) is ready."
        }
    }
}

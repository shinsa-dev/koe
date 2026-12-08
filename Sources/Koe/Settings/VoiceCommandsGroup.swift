import KoeCore
import SwiftUI

/// The Voice commands card: "Hey Koe" to start, then each phrase that finishes a session, what it does, and a switch.
/// The phrases are fixed, as nothing in Koe is typed.
struct VoiceCommandsGroup: View {
    let library: SessionLibrary
    let canPaste: Bool

    var body: some View {
        SettingsGroup(title: "Voice commands",
                      description: "End with a command, then pause. Koe leaves it out of what it copies.") {
            SettingRow(title: "Hey Koe", detail: wakeDetail) {
                Toggle("Hey Koe", isOn: wakeBinding).toggleStyle(.koe)
            }
            ForEach(VoiceCommand.allCases, id: \.self) { command in
                SettingRow(title: command.phrase, detail: detail(command)) {
                    Toggle(command.phrase, isOn: binding(command)).toggleStyle(.koe)
                }
            }
        }
    }

    /// Why it isn't listening when it should be, otherwise what listening costs.
    private var wakeDetail: String {
        WakeStatus.shared.plan.reason
            ?? "Keeps the microphone on, with its orange dot, and reads the start of each thing you say on the Neural Engine. "
            + "Uses some battery."
    }

    private var wakeBinding: Binding<Bool> {
        Binding(get: { library.settings.wakePhrase }, set: { isOn in library.update { $0.wakePhrase = isOn } })
    }

    private func detail(_ command: VoiceCommand) -> String {
        let words = command.alternatives.map { "\"\($0)\"" }
        let also = " Also " + words.dropLast().joined(separator: ", ") + " or " + words.last! + "."
        return action(command) + also
    }

    private func action(_ command: VoiceCommand) -> String {
        switch command {
        case .paste: canPaste ? "Finishes and pastes into the app you're in." : "Finishes and copies. Pasting needs Accessibility, above."
        case .copy: "Finishes and copies, without pasting."
        case .discard: "Throws the recording away."
        }
    }

    private func binding(_ command: VoiceCommand) -> Binding<Bool> {
        Binding(get: { library.settings.voiceCommands.contains(command) }, set: { isOn in
            library.update { settings in
                if isOn { settings.voiceCommands.insert(command) } else { settings.voiceCommands.remove(command) }
            }
        })
    }
}

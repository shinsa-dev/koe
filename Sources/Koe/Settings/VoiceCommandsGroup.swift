import KoeCore
import SwiftUI

/// The Voice commands card: each phrase that finishes a session, what it does, and a switch. The phrases are fixed, as
/// nothing in Koe is typed.
struct VoiceCommandsGroup: View {
    let library: SessionLibrary
    let canPaste: Bool

    var body: some View {
        SettingsGroup(title: "Voice commands",
                      description: "Say one as your last words, then pause. Koe leaves it out of what it copies.") {
            ForEach(VoiceCommand.allCases, id: \.self) { command in
                SettingRow(title: command.phrase, detail: detail(command)) {
                    Toggle(command.phrase, isOn: binding(command)).toggleStyle(.koe)
                }
            }
        }
    }

    private func detail(_ command: VoiceCommand) -> String {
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

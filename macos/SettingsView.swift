import SwiftUI

struct SettingsView: View {
    @ObservedObject var preferences: BuilderPreferences
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Settings")
                .font(.system(size: 23, weight: .semibold, design: .serif))
                .accessibilityAddTraits(.isHeader)
            setting("Minimize and close to menu bar",
                    detail: "Keep signing with the Dock icon hidden. Click the stamp in the menu bar to reopen the window.",
                    value: $preferences.menuBar)
            Rule()
            setting("Start builder on launch",
                    detail: "Accept jobs as soon as you open the app.",
                    value: $preferences.autoStart)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(ToolButtonStyle(.start))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .foregroundStyle(Palette.ink)
        .padding(24).frame(width: 426)
        .background(Palette.surface)
        .tint(Palette.accent)
        .onExitCommand { dismiss() }
    }

    private func setting(_ title: String, detail: String, value: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch)
                .accessibilityLabel(title)
                .accessibilityHint(detail)
        }
    }
}

import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var preferences: BuilderPreferences
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            setting("Minimize and close to menu bar",
                    detail: "Keep signing with the Dock icon hidden. Click the stamp in the menu bar to reopen the window.",
                    value: $preferences.menuBar)
            Rule()
            setting("Start builder on launch",
                    detail: "Accept jobs as soon as you open the app.",
                    value: $preferences.autoStart)
            Rule()
            VStack(alignment: .leading, spacing: 10) {
                setting("Open at login",
                        detail: preferences.autoStart
                            ? "Start signing again after this Mac restarts and you log in."
                            : "Open the app when you log in. The builder stays stopped until you start it.",
                        value: Binding(get: { preferences.openAtLogin }, set: { preferences.openAtLogin = $0 }))
                if preferences.loginItem == .requiresApproval {
                    Text("Allow SignTools Builder in System Settings to finish turning this on.")
                        .font(.callout).foregroundStyle(Palette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(ToolButtonStyle(.small))
                } else if let issue = preferences.loginIssue {
                    Text(issue).font(.callout).foregroundStyle(Palette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Rule()
            setting("Keep this Mac awake",
                    detail: "Prevent sleep while the builder waits for jobs. It always stays awake while signing. Closing a laptop’s lid still puts it to sleep.",
                    value: $preferences.keepAwake)
        }
        .foregroundStyle(Palette.ink)
        .padding(24).frame(width: 426)
        .background(Palette.surface)
        .tint(Palette.accent)
        .onExitCommand(perform: close)
        .onAppear { preferences.refreshLoginItem() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            preferences.refreshLoginItem()
        }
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

import AppKit

@main
@MainActor
struct WindowTests {
    private static func check(_ condition: Bool, line: Int = #line) {
        if !condition {
            print("Window test failed on line", line)
            exit(1)
        }
    }

    private static func waitFor(_ condition: () -> Bool, line: Int = #line) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
        check(condition(), line: line)
    }

    static func main() {
        let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]!
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        check(support.path.hasPrefix(URL(fileURLWithPath: home).path + "/"))

        let suite = "SignToolsBuilderTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = BuilderPreferences(defaults: defaults)
        check(preferences.menuBar && preferences.autoStart)
        preferences.autoStart = false  // Inspect presentation without starting a listener.

        let app = NSApplication.shared
        let delegate = AppDelegate(preferences: preferences)
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        Task { @MainActor in
            await exercise(app, delegate, preferences, defaults)
            defaults.removePersistentDomain(forName: suite)
            exit(0)
        }
        app.run()
    }

    private static func exercise(_ app: NSApplication, _ delegate: AppDelegate,
                                 _ preferences: BuilderPreferences, _ defaults: UserDefaults) async {
        await waitFor { delegate.statusItem != nil }
        guard let window = app.windows.first(where: { $0.title == "SignTools Builder" }),
              let menu = delegate.statusItem?.menu else {
            print("Missing window or status menu")
            exit(1)
        }
        check(window.isVisible)
        delegate.menuNeedsUpdate(menu)
        check(menu.item(withTitle: "Start Builder") != nil)
        check(menu.item(withTitle: "Quit SignTools Builder") != nil)

        window.performMiniaturize(nil)
        check(!window.isVisible && !window.isMiniaturized && app.activationPolicy() == .accessory)
        let show = menu.indexOfItem(withTitle: "Show SignTools Builder")
        check(show >= 0)
        menu.performActionForItem(at: show)
        check(window.isVisible && app.activationPolicy() == .regular)

        window.performClose(nil)
        check(!window.isVisible && app.activationPolicy() == .accessory)
        _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false)
        check(window.isVisible && app.activationPolicy() == .regular)

        preferences.menuBar = false
        check(delegate.statusItem == nil)
        let reloaded = BuilderPreferences(defaults: defaults)
        check(!reloaded.menuBar && !reloaded.autoStart)
        window.performMiniaturize(nil)
        await waitFor { window.isMiniaturized && !window.isVisible }
        check(app.activationPolicy() == .regular)
        _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false)
        await waitFor { window.isVisible && !window.isMiniaturized }
        window.performClose(nil)
        check(!window.isVisible && app.activationPolicy() == .regular)
        _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false)
        preferences.menuBar = true
        check(delegate.statusItem != nil)
        await waitFor { window.isVisible }
        print("Menu bar, Dock, minimize, close, reopen and preference checks passed.")
    }
}

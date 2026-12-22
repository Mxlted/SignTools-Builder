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

        // AppKit saves window frames under this program's name, outside the temporary home directory.
        UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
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
            await exerciseSession(defaults)
            await exercise(app, delegate, preferences, defaults)
            defaults.removePersistentDomain(forName: suite)
            UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
            exit(0)
        }
        app.run()
    }

    // Drive the session with a scripted worker and network.
    private static func exerciseSession(_ defaults: UserDefaults) async {
        let old = "192.0.2.10", new = "192.0.2.20"
        var present: Set<String> = [old]
        var events: [String] = []
        try! Connection(address: old, port: 8090, key: "window-test-key").save()

        let session = BuilderSession(defaults: defaults)
        session.addressGrace = 20_000_000
        session.localAddresses = { present }
        session.lanAddress = { present.contains(new) ? new : nil }
        session.makeProcess = { _ in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "read key; printf '%s\\n' \"$@\"; cat >/dev/null", "worker"] + events
            return process
        }
        let ready = #"{"event":"ready","detail":"192.0.2.10:8090"}"#

        // Setup is confirmed by the first request, and a failed job keeps its explanation.
        events = [ready]
        session.open(startAutomatically: true)
        await waitFor { session.state == .listening }
        check(session.contact == nil && session.title == "Waiting for SignTools")
        session.toggle()
        await waitFor { session.state == .stopped }
        events = [ready, #"{"event":"contact","detail":"192.0.2.5"}"#, #"{"event":"jobStarted"}"#,
                  #"{"event":"jobFailed","detail":"Certificate expired","log":"one\ntwo"}"#]
        session.toggle()
        await waitFor { session.unseenFailures == 1 }
        check(session.contact?.host == "192.0.2.5" && session.title == "Ready to sign" && session.lastJobFailed)
        check(session.activity.first?.detail == "Certificate expired" && session.activity.first?.log == "one\ntwo")
        session.markSeen()
        check(session.unseenFailures == 0 && session.lastJobFailed)
        check(BuilderSession(defaults: defaults).contact == nil)  // Not until its connection is loaded.
        let reopened = BuilderSession(defaults: defaults)
        reopened.open(startAutomatically: false)
        check(reopened.contact?.host == "192.0.2.5")

        // A brief drop is ignored. A lost address is reported and clears itself.
        present = []
        session.networkChanged()
        present = [old]
        session.networkChanged()
        try? await Task.sleep(nanoseconds: 60_000_000)
        check(!session.addressMissing)
        present = []
        session.networkChanged()
        await waitFor { session.addressMissing }
        check(session.title == "Can’t be reached" && session.newAddress == nil && session.hasProcess)
        present = [old]
        session.networkChanged()
        check(!session.addressMissing && session.title == "Ready to sign")

        // Moving to the new address needs SignTools to be updated, so contact starts over.
        present = [new]
        session.networkChanged()
        await waitFor { session.addressMissing }
        events = [ready]
        session.useNewAddress()
        await waitFor { session.state == .listening && session.connection?.address == new }
        check(session.contact == nil && !session.addressMissing && session.title == "Waiting for SignTools")
        session.toggle()
        await waitFor { session.state == .stopped }

        // Opening at login can beat the network. The builder starts once its address appears.
        present = []
        events = [#"{"event":"error","detail":"listen tcp: bind: can't assign requested address"}"#]
        session.makeProcess = { _ in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "read key; printf '%s\\n' \"$@\"; test \"$#\" = 1 && test \"${1#*error}\" != \"$1\" || cat >/dev/null", "worker"] + events
            return process
        }
        session.toggle()
        await waitFor { session.state == .failed && !session.hasProcess }
        check(session.addressMissing && session.title == "Can’t be reached")
        events = [ready]
        present = [new]
        session.networkChanged()
        await waitFor { session.state == .listening }
        check(!session.addressMissing)
        session.toggle()
        await waitFor { !session.hasProcess }
        print("Setup confirmation, job failure and network address checks passed.")

        // A job is named after its app, keeps the Mac awake, and can be cancelled on its own.
        let commands = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        session.makeProcess = { _ in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", """
                read key; printf '%s\\n' "$@"; read command; echo "$command" > "$COMMANDS"
                echo '{"event":"jobCancelled"}'; cat >/dev/null
                """, "worker"] + events
            process.environment = ["COMMANDS": commands.path]
            return process
        }
        events = [ready, #"{"event":"jobStarted","detail":"job-id"}"#, #"{"event":"jobApp","detail":"Sample"}"#]
        session.toggle()
        await waitFor { session.title == "Signing Sample" }
        check(session.isKeepingAwake && session.activity.first?.message == "Signing Sample…")
        session.cancelJob("another-job")
        check(!session.cancelling)
        session.cancelJob("job-id")
        check(session.cancelling)
        await waitFor { session.state == .listening }
        check(try! String(contentsOf: commands, encoding: .utf8) == "cancel job-id\n")
        check(session.activity.first?.message == "Sample cancelled" && !session.cancelling && !session.isKeepingAwake)
        session.keepAwake = true
        check(session.isKeepingAwake)
        session.toggle()
        await waitFor { session.state == .stopped }
        check(!session.isKeepingAwake)

        // History survives a relaunch, and clearing it can be undone.
        let history = session.activity.map(\.message)
        check(BuilderSession(defaults: defaults).activity.map(\.message) == history)
        session.clearActivity()
        check(session.activity.isEmpty && BuilderSession(defaults: defaults).activity.isEmpty)
        session.restoreActivity()
        check(session.activity.map(\.message) == history && session.cleared.isEmpty)

        // A crash is retried, then reported. The user can stop it between attempts.
        var launches = 0
        session.makeProcess = { _ in
            launches += 1
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/false")
            return process
        }
        session.retryDelays = [20_000_000, 20_000_000]
        session.toggle()
        await waitFor { session.state == .failed }
        check(launches == 3 && !session.isRunning && session.actionName == "Try Again")
        session.retryDelays = [60_000_000_000]
        session.toggle()
        await waitFor { session.retrying }
        check(session.isRunning && session.actionName == "Stop Builder")
        session.toggle()
        check(session.state == .stopped && !session.isRunning && launches == 4)

        // A port conflict leads with the edit that fixes it.
        events = [#"{"event":"error","detail":"listen tcp: bind: address already in use"}"#]
        session.makeProcess = { _ in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "read key; printf '%s\\n' \"$@\"", "worker"] + events
            return process
        }
        session.toggle()
        await waitFor { session.state == .failed && !session.hasProcess }
        check(session.recovery == .editConnection && session.activity.first?.message == "Port 8090 is in use")
        print("App name, cancellation, history, restart and recovery checks passed.")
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
        // The setup steps wrap. They must not stretch the window to fit a narrower one.
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 200_000_000)
        check(window.frame.height < 700 && window.contentMinSize == NSSize(width: 568, height: 500))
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

        // Settings open on their own, without bringing back the main window.
        window.performClose(nil)
        delegate.menuNeedsUpdate(menu)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Settings…"))
        check(delegate.settingsWindow?.isVisible == true && !window.isVisible)
        delegate.settingsWindow?.performClose(nil)
        check(delegate.settingsWindow?.isVisible == false)
        _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false)
        check(app.mainMenu?.item(withTitle: "Builder")?.submenu?.item(withTitle: "Edit Connection…") != nil)
        check(app.helpMenu != nil)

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

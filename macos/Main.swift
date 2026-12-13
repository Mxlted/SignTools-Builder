import AppKit
import Darwin

@main
@MainActor
struct BuilderApplication {
    static func main() {
        umask(0o077)
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let delegate = AppDelegate(preferences: BuilderPreferences())
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

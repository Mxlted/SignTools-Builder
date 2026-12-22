import AppKit
import Combine
import ServiceManagement
import SwiftUI

@MainActor
final class BuilderPreferences: ObservableObject {
    private let defaults: UserDefaults
    @Published var menuBar: Bool {
        didSet { defaults.set(menuBar, forKey: "RunInMenuBar") }
    }
    @Published var autoStart: Bool {
        didSet { defaults.set(autoStart, forKey: "StartOnOpen") }
    }
    @Published var keepAwake: Bool {
        didSet { defaults.set(keepAwake, forKey: "KeepAwake") }
    }
    @Published var showingConnection: Bool {
        didSet { defaults.set(showingConnection, forKey: "ShowConnection") }
    }
    @Published var editingConnection = false
    @Published private(set) var loginItem = SMAppService.mainApp.status
    @Published private(set) var loginIssue: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["RunInMenuBar": true, "StartOnOpen": true])
        menuBar = defaults.bool(forKey: "RunInMenuBar")
        autoStart = defaults.bool(forKey: "StartOnOpen")
        keepAwake = defaults.bool(forKey: "KeepAwake")
        showingConnection = defaults.bool(forKey: "ShowConnection")
    }

    // macOS owns this setting. The user can also change it in System Settings.
    var openAtLogin: Bool {
        get { loginItem == .enabled || loginItem == .requiresApproval }
        set {
            loginIssue = nil
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                refreshLoginItem()
            } catch {
                refreshLoginItem()
                if openAtLogin != newValue { loginIssue = "macOS could not change this setting. \(error.localizedDescription)" }
            }
        }
    }

    func refreshLoginItem() { loginItem = SMAppService.mainApp.status }
}

// Intercept the yellow button and Cmd-M before macOS creates a Dock thumbnail.
private final class MainWindow: NSWindow {
    var minimizeToMenuBar: (() -> Bool)?

    override func miniaturize(_ sender: Any?) {
        if minimizeToMenuBar?() != true { super.miniaturize(sender) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, NSMenuItemValidation {
    private let session = BuilderSession()
    private let preferences: BuilderPreferences
    private var window: MainWindow!
    private(set) var settingsWindow: NSWindow?
    private(set) var statusItem: NSStatusItem?
    private var subscriptions = Set<AnyCancellable>()

    init(preferences: BuilderPreferences) {
        self.preferences = preferences
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 560),
                            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        window.title = "SignTools Builder"
        window.titlebarSeparatorStyle = .none
        let settings = NSButton(image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")!,
                                target: self, action: #selector(showSettings))
        settings.isBordered = false
        settings.toolTip = "Settings (⌘,)"
        settings.frame.size = NSSize(width: 40, height: 28)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        accessory.view = settings
        window.addTitlebarAccessoryViewController(accessory)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Palette.paperColor
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minimizeToMenuBar = { [weak self] in self?.hideInMenuBar() ?? false }
        let content = NSHostingView(rootView: BuilderWindow(session: session, preferences: preferences))
        // The window sets its own limits. As the content view, SwiftUI would replace them, and would
        // stretch the window to fit text wrapped at zero width.
        content.sizingOptions = []
        content.frame = window.contentView!.bounds
        content.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(content)
        window.contentMinSize = NSSize(width: 568, height: 500)
        window.center()
        window.setFrameAutosaveName("BuilderWindow")
        preferences.$menuBar.removeDuplicates().sink { [weak self] enabled in
            self?.setMenuBar(enabled)
        }.store(in: &subscriptions)
        preferences.$keepAwake.sink { [weak self] in self?.session.keepAwake = $0 }.store(in: &subscriptions)
        session.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in
            self?.updateStatus()
        }.store(in: &subscriptions)
        session.isWatched = { [weak self] in self?.windowIsInView ?? false }
        session.alerts.open = { [weak self] in self?.showBuilderWindow(nil) }
        // After a restart, go straight back to the menu bar.
        if !(openedAtLogin && hideInMenuBar()) { window.makeKeyAndOrderFront(nil) }
        session.open(startAutomatically: preferences.autoStart)
    }

    private var openedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    private var windowIsInView: Bool { NSApp.isActive && window.isVisible && !window.isMiniaturized }

    func windowDidBecomeKey(_ notification: Notification) { session.markSeen() }

    func applicationDidBecomeActive(_ notification: Notification) {
        if window != nil, windowIsInView { session.markSeen() }
    }

    private func setMenuBar(_ enabled: Bool) {
        if enabled {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
            updateStatus()
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            if NSApp.activationPolicy() == .accessory { showBuilderWindow(nil) }
        }
    }

    private var statusText: String {
        var parts = [session.title]
        if session.queued > 0 { parts.append("\(session.queued) queued") }
        if session.unseenFailures > 0 {
            parts.append(session.unseenFailures == 1 ? "1 job failed" : "\(session.unseenFailures) jobs failed")
        }
        return parts.joined(separator: " · ")
    }

    private func updateStatus() {
        guard let button = statusItem?.button else { return }
        let status = statusText
        let title = "SignTools Builder — " + status
        button.image = session.state.menuBarImage(attention: session.unseenFailures > 0 || session.addressMissing)
        button.toolTip = title
        button.setAccessibilityLabel(title)
        statusItem?.menu?.items.first?.title = status
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: statusText, action: nil, keyEquivalent: "")
        if let connection = session.connection {
            menu.addItem(withTitle: connection.url, action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show SignTools Builder", action: #selector(showBuilderWindow(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: session.actionName, action: session.canToggle ? #selector(toggleBuilder) : nil,
                     keyEquivalent: "").target = self
        if session.connection != nil {
            menu.addItem(withTitle: "Copy Service Config", action: #selector(copyConfig), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Quit SignTools Builder", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func toggleBuilder() { session.toggle() }

    @objc private func copyConfig() {
        if let connection = session.connection {
            Clipboard.copy(connection.serviceConfiguration, secret: true)
            BuilderSession.announce("Service config copied")
        }
    }

    @objc private func cancelJob() { session.confirmCancelJob() }

    @objc private func editConnection() {
        showBuilderWindow(nil)
        if window.attachedSheet == nil { preferences.editingConnection = true }
    }

    @objc private func showHelp() {
        NSWorkspace.shared.open(URL(string: "https://github.com/Mxlted/SignTools-Builder#readme")!)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleBuilder):
            item.title = session.actionName
            return session.canToggle
        case #selector(cancelJob): return session.state == .signing && !session.cancelling
        case #selector(copyConfig): return session.connection != nil
        case #selector(editConnection): return session.connection != nil && session.state != .stopping
        default: return true
        }
    }

    private func installMenus() {
        let mainMenu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About SignTools Builder", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide SignTools Builder", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit SignTools Builder", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        mainMenu.addItem(withTitle: "SignTools Builder", action: nil, keyEquivalent: "").submenu = appMenu
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        mainMenu.addItem(withTitle: "File", action: nil, keyEquivalent: "").submenu = file
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        mainMenu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        let builder = NSMenu(title: "Builder")
        builder.addItem(withTitle: "Start Builder", action: #selector(toggleBuilder), keyEquivalent: "r").target = self
        builder.addItem(withTitle: "Cancel Current Job…", action: #selector(cancelJob), keyEquivalent: "").target = self
        builder.addItem(.separator())
        builder.addItem(withTitle: "Copy Service Config", action: #selector(copyConfig), keyEquivalent: "C").target = self
        builder.addItem(withTitle: "Edit Connection…", action: #selector(editConnection), keyEquivalent: "e").target = self
        mainMenu.addItem(withTitle: "Builder", action: nil, keyEquivalent: "").submenu = builder
        let windows = NSMenu(title: "Window")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windows.addItem(.separator())
        windows.addItem(withTitle: "Show Builder Window", action: #selector(showBuilderWindow(_:)), keyEquivalent: "0").target = self
        mainMenu.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = windows
        let help = NSMenu(title: "Help")
        help.addItem(withTitle: "SignTools Builder Help", action: #selector(showHelp), keyEquivalent: "?").target = self
        mainMenu.addItem(withTitle: "Help", action: nil, keyEquivalent: "").submenu = help
        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windows
        NSApp.helpMenu = help
    }

    private func hideInMenuBar() -> Bool {
        guard statusItem != nil else { return false }
        window.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !hideInMenuBar() }

    @objc private func showBuilderWindow(_ sender: Any?) {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if window.isMiniaturized { window.deminiaturize(sender) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(sender)
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let settings = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            settings.title = "SignTools Builder Settings"
            settings.isReleasedWhenClosed = false
            settings.titlebarAppearsTransparent = true
            settings.backgroundColor = Palette.surfaceColor
            let content = NSHostingController(rootView: SettingsView(preferences: preferences) { [weak settings] in settings?.close() })
            content.sizingOptions = .preferredContentSize
            settings.contentViewController = content
            settings.center()
            settings.setFrameAutosaveName("SettingsWindow")
            settingsWindow = settings
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showBuilderWindow(sender)
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        session.requestQuit()
    }
}

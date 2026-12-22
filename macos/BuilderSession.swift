import AppKit
import Foundation

enum BuilderState {
    case starting, listening, signing, stopping, stopped, failed

    var title: String {
        switch self {
        case .starting: return "Starting builder"
        case .listening: return "Ready to sign"
        case .signing: return "Signing app"
        case .stopping: return "Stopping builder"
        case .stopped: return "Builder stopped"
        case .failed: return "Needs attention"
        }
    }
}

private struct BuilderEvent: Decodable {
    let event: String
    let detail: String?
    let log: String?
}

/// The last time SignTools reached this builder with the right key.
struct Contact: Codable, Equatable {
    let date: Date
    let host: String
    // Cleared when the key changes, since SignTools then has to be updated too.
    var url: String

    var source: String { host.hasPrefix("127.") || host == "::1" ? "this Mac" : host }
}

@MainActor
final class BuilderSession: ObservableObject {
    @Published private(set) var state: BuilderState = .stopped {
        didSet { updateAwake() }
    }
    @Published private(set) var connection: Connection?
    @Published private(set) var activity: [Activity] = []
    @Published private(set) var cleared: [Activity] = []
    @Published private(set) var recovery: BuilderError.Recovery?
    @Published private(set) var jobApp: String?
    @Published private(set) var cancelling = false
    @Published private(set) var retrying = false
    @Published private(set) var problem: String?
    @Published private(set) var queued = 0
    @Published private(set) var jobStarted: Date?
    @Published private(set) var unseenFailures = 0
    @Published private(set) var addressMissing = false
    @Published private(set) var newAddress: String?
    @Published private var lastContact: Contact? {
        didSet { defaults.set(try? JSONEncoder().encode(lastContact), forKey: "LastContact") }
    }

    @Published private var child: Process?
    private var control: FileHandle?
    private let discovery = BonjourDiscovery()
    let alerts = FailureAlerts()
    private let defaults: UserDefaults
    private var addressMonitor: AddressMonitor?
    private var addressCheck: Task<Void, Never>?
    // Failures are only news to someone who can't already see them.
    var isWatched: () -> Bool = { false }
    // The window tests replace these with a scripted worker and network.
    var makeProcess: (Connection) throws -> Process = { try $0.makeBuilderProcess() }
    var localAddresses: () -> Set<String> = { Set(Connection.localInterfaces.map(\.address)) }
    var lanAddress: () -> String? = { Connection.lanAddress }
    var addressGrace: UInt64 = 15_000_000_000
    var retryDelays: [UInt64] = [2, 15, 60].map { $0 * 1_000_000_000 }
    private var retry: Task<Void, Never>?
    private var crashes = 0
    private var readySince: Date?
    private var jobID: String?
    private var awake: NSObjectProtocol?
    /// Signing always keeps the Mac awake. This covers the time between jobs.
    var keepAwake = false {
        didSet { updateAwake() }
    }
    private var jobNumber: Int {
        get { defaults.integer(forKey: "LastJobNumber") }
        set { defaults.set(newValue, forKey: "LastJobNumber") }
    }
    private var restartOnExit = false
    private var quitOnExit = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lastContact = defaults.data(forKey: "LastContact").flatMap { try? JSONDecoder().decode(Contact.self, from: $0) }
        activity = ActivityHistory.load()
        addressMonitor = AddressMonitor { [weak self] in self?.networkChanged() }
    }

    var hasProcess: Bool { child != nil }
    /// The user asked for the builder to run, even if it is between attempts.
    var isRunning: Bool { hasProcess || retrying }
    /// A contact counts for the current connection only. SignTools has to be updated after a change.
    var contact: Contact? { lastContact?.url == connection?.url ? lastContact : nil }
    var hasConnectedBefore: Bool { lastContact != nil }
    var lastJobFailed: Bool {
        activity.first { $0.kind == .success || $0.kind == .jobFailure }?.kind == .jobFailure
    }
    var title: String {
        if addressMissing && (state == .listening || state == .failed) { return "Can’t be reached" }
        if state == .listening && contact == nil { return "Waiting for SignTools" }
        if state == .signing, let jobApp { return "Signing \(jobApp)" }
        return state.title
    }
    private var jobName: String { jobApp ?? "Job \(jobNumber)" }
    var addressProblem: String {
        let address = connection?.address ?? "its address"
        return newAddress == nil
            ? "\(address) is not available on this Mac. The builder resumes when it returns."
            : "This Mac is no longer at \(address). Update the address in Connection."
    }
    var canToggle: Bool { state != .stopping && !(state == .failed && hasProcess) }
    var actionName: String {
        if state == .failed { return "Try Again" }
        return isRunning ? "Stop Builder" : "Start Builder"
    }

    func open(startAutomatically: Bool) {
        if startAutomatically {
            start()
        } else {
            do { connection = try Connection.loadOrCreate() }
            catch { fail(error.localizedDescription) }
        }
    }

    func toggle() {
        guard canToggle else { return }
        crashes = 0
        if retrying {
            stopRetrying()
            state = .stopped
            record("Builder stopped")
        } else if !hasProcess {
            start()
        } else if confirmInterruption(action: "Stop Builder") {
            stop()
        }
    }

    private func start() {
        guard child == nil, !quitOnExit else { return }
        problem = nil
        recovery = nil
        stopRetrying()
        clearAddressProblem()
        state = .starting
        do {
            let settings = try Connection.loadOrCreate()
            connection = settings
            let process = try makeProcess(settings)
            let input = Pipe()
            let output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = output
            try process.run()
            child = process
            control = input.fileHandleForWriting
            observe(process, output: output.fileHandleForReading)
            try input.fileHandleForWriting.write(contentsOf: Data((settings.key + "\n").utf8))
        } catch {
            let problem = error as? BuilderError
            fail(error.localizedDescription, note: problem?.note, recovery: problem?.recovery)
            closeControl()
        }
    }

    private func observe(_ process: Process, output: FileHandle) {
        Task.detached { [weak self] in
            do {
                for try await line in output.bytes.lines {
                    if let event = try? JSONDecoder().decode(BuilderEvent.self, from: Data(line.utf8)) {
                        await self?.received(event, from: process)
                    }
                }
            } catch {
                await self?.outputFailed(process, message: error.localizedDescription)
            }
            try? output.close()
            process.waitUntilExit()
            await self?.exited(process)
        }
    }

    private func received(_ message: BuilderEvent, from process: Process) {
        guard child === process, state != .stopping else { return }
        switch message.event {
        case "ready":
            state = .listening
            readySince = Date()
            record("Listening on \(message.detail ?? connection?.address ?? "this Mac")")
            if let connection {
                discovery.publish(connection) { [weak self] message, kind in self?.record(message, kind: kind) }
            }
            networkChanged()
        case "contact":
            guard let connection, let host = message.detail else { return }
            let previous = contact
            let current = Contact(date: Date(), host: host, url: connection.url)
            lastContact = current
            if previous?.host != host { record("SignTools connected from \(current.source)", kind: .discovery) }
            if previous == nil { Self.announce("SignTools connected. Ready to sign.") }
            // Setup just worked, so the user knows why this app would want to reach them.
            alerts.requestPermission()
        case "queue":
            if let count = message.detail.flatMap(Int.init) { queued = count }
        case "jobStarted":
            jobNumber += 1
            jobStarted = Date()
            jobID = message.detail
            jobApp = nil
            cancelling = false
            state = .signing
            record("Signing job \(jobNumber)…", kind: .job)
        case "jobApp":
            guard state == .signing, let name = message.detail else { return }
            jobApp = name
            record("Signing \(name)…", kind: .job)
        case "jobCancelled":
            record("\(jobName) cancelled", kind: .cancelled)
            Self.announce("\(jobName) cancelled")
            finishJob()
        case "jobSucceeded", "jobFailed":
            let seconds = max(0, Date().timeIntervalSince(jobStarted ?? Date()))
            let elapsed = seconds < 1 ? "under a second" : Duration.seconds(seconds.rounded())
                .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
            if message.event == "jobSucceeded" {
                record("\(jobName) signed in \(elapsed)", kind: .success)
                Self.announce("\(jobName) signed")
            } else {
                record("\(jobName) failed after \(elapsed)", kind: .jobFailure,
                       detail: message.detail, log: message.log)
                Self.announce("\(jobName) failed. \(message.detail ?? "")")
                if !isWatched() {
                    unseenFailures += 1
                    alerts.post(.jobs, title: unseenFailures == 1 ? "\(jobName) failed" : "\(unseenFailures) signing jobs failed",
                                body: message.detail ?? "Open Activity for details.")
                }
            }
            finishJob()
        case "error":
            var note: String?
            var recovery: BuilderError.Recovery?
            var detail = message.detail ?? "The builder reported an error."
            if detail.contains("address already in use"), let port = connection?.port {
                note = "Port \(port) is in use"
                detail = "Port \(port) is in use. Choose another port, or quit the app using it."
                recovery = .editConnection
            } else if detail.contains("can't assign requested address") {
                // Only wait for the network when it is the cause, or the retry could loop.
                if let connection, !localAddresses().contains(connection.address) {
                    newAddress = suggestedAddress
                    addressMissing = true
                    note = "\(connection.address) is not available on this Mac"
                    detail = addressProblem
                } else {
                    detail = "This address is unavailable. Choose a current address."
                    recovery = .editConnection
                }
            }
            fail(detail, note: note, recovery: recovery)
        default:
            break
        }
    }

    private func finishJob() {
        jobStarted = nil
        jobID = nil
        jobApp = nil
        cancelling = false
        state = .listening
    }

    func confirmCancelJob() {
        guard let jobID, !cancelling else { return }
        let alert = NSAlert()
        alert.messageText = "Cancel signing \(jobApp ?? "job \(jobNumber)")?"
        alert.informativeText = queued == 0 ? "The builder keeps running." : "The builder continues with the next job."
        alert.addButton(withTitle: "Keep Signing").keyEquivalent = "\r"
        alert.addButton(withTitle: "Cancel Job").hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { cancelJob(jobID) }
    }

    /// The job may have finished while the user was deciding, so name the one they saw.
    func cancelJob(_ id: String) {
        guard id == jobID, let control else { return }
        cancelling = (try? control.write(contentsOf: Data("cancel \(id)\n".utf8))) != nil
    }

    private func outputFailed(_ process: Process, message: String) {
        guard child === process, state != .stopping else { return }
        fail(message)
        closeControl()
    }

    private func stop() {
        guard child != nil, state != .stopping else { return }
        state = .stopping
        closeControl()
    }

    private func closeControl() {
        discovery.stop()
        try? control?.close()
        control = nil
    }

    private func exited(_ process: Process) {
        guard child === process else { return }
        child = nil
        closeControl()
        let healthy = readySince.map { Date().timeIntervalSince($0) > 600 } ?? false
        readySince = nil
        if jobStarted != nil || queued > 0 {
            let count = queued + (jobStarted == nil ? 0 : 1)
            record(count == 1 ? "Signing job cancelled" : "\(count) signing jobs cancelled", kind: .cancelled)
        }
        jobStarted = nil
        jobID = nil
        jobApp = nil
        cancelling = false
        queued = 0
        if quitOnExit {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else if restartOnExit {
            restartOnExit = false
            start()
        } else if state == .stopping {
            clearAddressProblem()
            state = .stopped
            record("Builder stopped")
        } else if state != .failed {
            if healthy { crashes = 0 }
            if crashes < retryDelays.count {
                record("The builder stopped unexpectedly. Restarting it…", kind: .failure)
                startAgain(after: retryDelays[crashes])
                crashes += 1
            } else {
                fail("The builder keeps stopping unexpectedly (status \(process.terminationStatus)).",
                     note: "The builder could not be restarted")
            }
        }
        // The network may have returned while the worker was exiting.
        if addressMissing { networkChanged() }
    }

    private func startAgain(after delay: UInt64) {
        retrying = true
        state = .starting
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }

    private func stopRetrying() {
        retry?.cancel()
        retry = nil
        retrying = false
    }

    private func updateAwake() {
        let wanted = state == .signing || (keepAwake && state == .listening)
        if wanted, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled], reason: "Signing apps")
        } else if !wanted, let activity = awake {
            ProcessInfo.processInfo.endActivity(activity)
            awake = nil
        }
    }

    var isKeepingAwake: Bool { awake != nil }

    static func announce(_ message: String) {
        NSAccessibility.post(element: NSApp.mainWindow ?? NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private var suggestedAddress: String? {
        lanAddress().flatMap { $0 == connection?.address ? nil : $0 }
    }

    func networkChanged() {
        guard let connection else { return }
        newAddress = suggestedAddress
        if connection.isLocal || localAddresses().contains(connection.address) {
            guard addressMissing else { clearAddressProblem(); return }
            if hasProcess {
                guard state != .failed else { return }  // Wait for the failed worker to exit.
                clearAddressProblem()
                record("Reachable again at \(connection.address)", kind: .discovery)
            } else {
                clearAddressProblem()
                if state == .failed { start() }
            }
        } else if state == .listening || state == .signing, !addressMissing, addressCheck == nil {
            // Wi-Fi drops briefly when a Mac wakes or roams.
            addressCheck = Task { [weak self, addressGrace] in
                try? await Task.sleep(nanoseconds: addressGrace)
                guard !Task.isCancelled else { return }
                self?.addressLost()
            }
        }
    }

    private func addressLost() {
        addressCheck = nil
        guard let connection, state == .listening || state == .signing,
              !localAddresses().contains(connection.address) else { return }
        newAddress = suggestedAddress
        addressMissing = true
        record("\(connection.address) is not available on this Mac", kind: .failure)
        Self.announce(addressProblem)
        if !isWatched() { alerts.post(.builder, title: "SignTools can’t reach this Mac", body: addressProblem) }
    }

    private func clearAddressProblem() {
        addressCheck?.cancel()
        addressCheck = nil
        addressMissing = false
    }

    func useNewAddress() {
        guard var settings = connection, let newAddress else { return }
        settings.address = newAddress
        do { _ = try save(settings) }
        catch { record(error.localizedDescription, kind: .failure) }
    }

    /// The user can see the window, so nothing in it is news any more.
    func markSeen() {
        if unseenFailures != 0 { unseenFailures = 0 }
        alerts.clear()
    }

    func save(_ settings: Connection) throws -> Bool {
        guard settings != connection else { return true }
        try settings.validate()
        guard confirmInterruption(action: "Save and Restart") else { return false }
        try settings.save()
        if settings.key != connection?.key { lastContact?.url = "" }
        connection = settings
        clearAddressProblem()
        if child != nil {
            restartOnExit = true
            stop()
        } else if state == .failed || retrying {
            start()
        }
        return true
    }

    private func confirmInterruption(action: String) -> Bool {
        guard jobStarted != nil || queued > 0 else { return true }
        let alert = NSAlert()
        alert.messageText = "Interrupt signing?"
        alert.informativeText = queued == 0
            ? "The current signing job will be cancelled."
            : "The current job will be cancelled and \(queued) queued \(queued == 1 ? "job" : "jobs") will be discarded."
        alert.addButton(withTitle: "Keep Signing").keyEquivalent = "\r"
        alert.addButton(withTitle: action).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    func requestQuit() -> NSApplication.TerminateReply {
        guard child != nil else { return .terminateNow }
        guard state == .stopping || confirmInterruption(action: "Quit Builder") else { return .terminateCancel }
        quitOnExit = true
        restartOnExit = false
        stop()
        return .terminateLater
    }

    func clearActivity() {
        cleared = activity.filter { $0.kind != .job }
        activity.removeAll { $0.kind != .job }
        ActivityHistory.save(activity)
    }

    func restoreActivity() {
        activity = Array((activity + cleared).prefix(ActivityHistory.limit))
        cleared = []
        ActivityHistory.save(activity)
    }

    /// The window shows the message with its remedy. The history keeps the shorter note.
    private func fail(_ message: String, note: String? = nil, recovery: BuilderError.Recovery? = nil) {
        problem = message
        self.recovery = recovery
        state = .failed
        record(note ?? message, kind: .failure)
        Self.announce("Builder needs attention. \(message)")
        if !isWatched() { alerts.post(.builder, title: "SignTools Builder needs attention", body: message) }
    }

    private func record(_ message: String, kind: Activity.Kind = .service,
                        detail: String? = nil, log: String? = nil) {
        // The worker signs one app at a time. Replace the live row with its result.
        if kind.isJob { activity.removeAll { $0.kind == .job } }
        activity.insert(Activity(message: message, detail: detail, log: log, kind: kind), at: 0)
        if activity.count > ActivityHistory.limit { activity.removeLast() }
        if kind != .job { ActivityHistory.save(activity) }
    }
}

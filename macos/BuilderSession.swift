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

struct Activity: Identifiable {
    let id = UUID()
    let date = Date()
    let message: String
    var detail: String?
    var log: String?
    enum Kind {
        case service, discovery, job, success, jobFailure, cancelled, failure

        var isJob: Bool {
            switch self {
            case .job, .success, .jobFailure, .cancelled: return true
            default: return false
            }
        }
    }
    let kind: Kind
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
    let url: String

    var source: String { host.hasPrefix("127.") || host == "::1" ? "this Mac" : host }
}

@MainActor
final class BuilderSession: ObservableObject {
    @Published private(set) var state: BuilderState = .stopped
    @Published private(set) var connection: Connection?
    @Published private(set) var activity: [Activity] = []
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
    private var jobNumber = 0
    private var restartOnExit = false
    private var quitOnExit = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lastContact = defaults.data(forKey: "LastContact").flatMap { try? JSONDecoder().decode(Contact.self, from: $0) }
        addressMonitor = AddressMonitor { [weak self] in self?.networkChanged() }
    }

    var hasProcess: Bool { child != nil }
    /// A contact counts for the current connection only. SignTools has to be updated after a change.
    var contact: Contact? { lastContact?.url == connection?.url ? lastContact : nil }
    var lastJobFailed: Bool {
        activity.first { $0.kind == .success || $0.kind == .jobFailure }?.kind == .jobFailure
    }
    var title: String {
        if addressMissing && (state == .listening || state == .failed) { return "Can’t be reached" }
        if state == .listening && contact == nil { return "Waiting for SignTools" }
        return state.title
    }
    var addressProblem: String {
        let address = connection?.address ?? "its address"
        return newAddress == nil
            ? "\(address) is not available on this Mac. The builder resumes when it returns."
            : "This Mac is no longer at \(address). Update the address in Connection."
    }
    var canToggle: Bool { state != .stopping && !(state == .failed && hasProcess) }
    var actionName: String {
        if state == .failed { return "Try Again" }
        return hasProcess ? "Stop Builder" : "Start Builder"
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
        if !hasProcess {
            start()
        } else if confirmInterruption(action: "Stop Builder") {
            stop()
        }
    }

    private func start() {
        guard child == nil, !quitOnExit else { return }
        problem = nil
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
            fail(error.localizedDescription)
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
            // Setup just worked, so the user knows why this app would want to reach them.
            alerts.requestPermission()
        case "queue":
            if let count = message.detail.flatMap(Int.init) { queued = count }
        case "jobStarted":
            jobNumber += 1
            jobStarted = Date()
            state = .signing
            record("Signing job \(jobNumber)…", kind: .job)
        case "jobSucceeded", "jobFailed":
            let seconds = max(0, Date().timeIntervalSince(jobStarted ?? Date()))
            let elapsed = seconds < 1 ? "under a second" : Duration.seconds(seconds.rounded())
                .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
            if message.event == "jobSucceeded" {
                record("Job \(jobNumber) signed in \(elapsed)", kind: .success)
            } else {
                record("Job \(jobNumber) failed after \(elapsed)", kind: .jobFailure,
                       detail: message.detail, log: message.log)
                if !isWatched() {
                    unseenFailures += 1
                    alerts.post(.jobs, title: unseenFailures == 1 ? "Signing failed" : "\(unseenFailures) signing jobs failed",
                                body: message.detail ?? "Open Activity for details.")
                }
            }
            jobStarted = nil
            state = .listening
        case "error":
            var detail = message.detail ?? "The builder reported an error."
            if detail.contains("address already in use"), let port = connection?.port {
                detail = "Port \(port) is in use. Edit the connection to choose another port."
            } else if detail.contains("can't assign requested address") {
                // Only wait for the network when it is the cause, or the retry could loop.
                if let connection, !localAddresses().contains(connection.address) {
                    newAddress = suggestedAddress
                    addressMissing = true
                    detail = addressProblem
                } else {
                    detail = "This address is unavailable. Edit the connection to select a current address."
                }
            }
            fail(detail)
        default:
            break
        }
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
        if jobStarted != nil || queued > 0 {
            let count = queued + (jobStarted == nil ? 0 : 1)
            record(count == 1 ? "Signing job cancelled" : "\(count) signing jobs cancelled", kind: .cancelled)
        }
        jobStarted = nil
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
            fail("The builder exited unexpectedly (status \(process.terminationStatus)).")
        }
        // The network may have returned while the worker was exiting.
        if addressMissing { networkChanged() }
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
        record(addressProblem, kind: .failure)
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
        if settings.key != connection?.key { lastContact = nil }
        connection = settings
        clearAddressProblem()
        if child != nil {
            restartOnExit = true
            stop()
        } else if state == .failed {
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

    func clearActivity() { activity.removeAll { $0.kind != .job } }

    private func fail(_ message: String) {
        problem = message
        state = .failed
        record(message, kind: .failure)
        if !isWatched() { alerts.post(.builder, title: "SignTools Builder needs attention", body: message) }
    }

    private func record(_ message: String, kind: Activity.Kind = .service,
                        detail: String? = nil, log: String? = nil) {
        // The worker signs one app at a time. Replace the live row with its result.
        if kind.isJob { activity.removeAll { $0.kind == .job } }
        activity.insert(Activity(message: message, detail: detail, log: log, kind: kind), at: 0)
        if activity.count > 100 { activity.removeLast() }
    }
}

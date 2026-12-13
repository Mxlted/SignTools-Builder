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
}

@MainActor
final class BuilderSession: ObservableObject {
    @Published private(set) var state: BuilderState = .stopped
    @Published private(set) var connection: Connection?
    @Published private(set) var activity: [Activity] = []
    @Published private(set) var problem: String?
    @Published private(set) var queued = 0
    @Published private(set) var jobStarted: Date?

    @Published private var child: Process?
    private var control: FileHandle?
    private let discovery = BonjourDiscovery()
    private var jobNumber = 0
    private var restartOnExit = false
    private var quitOnExit = false

    var hasProcess: Bool { child != nil }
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
        state = .starting
        do {
            let settings = try Connection.loadOrCreate()
            connection = settings
            let process = try settings.makeBuilderProcess()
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
                let detail = message.detail.map { " · \($0)" } ?? ""
                record("Job \(jobNumber) failed after \(elapsed)\(detail)", kind: .jobFailure)
            }
            jobStarted = nil
            state = .listening
        case "error":
            var detail = message.detail ?? "The builder reported an error."
            if detail.contains("address already in use"), let port = connection?.port {
                detail = "Port \(port) is in use. Edit the connection to choose another port."
            } else if detail.contains("can't assign requested address") {
                detail = "This address is unavailable. Edit the connection to select a current address."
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
            state = .stopped
            record("Builder stopped")
        } else if state != .failed {
            fail("The builder exited unexpectedly (status \(process.terminationStatus)).")
        }
    }

    func save(_ settings: Connection) throws -> Bool {
        guard settings != connection else { return true }
        try settings.validate()
        guard confirmInterruption(action: "Save and Restart") else { return false }
        try settings.save()
        connection = settings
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
    }

    private func record(_ message: String, kind: Activity.Kind = .service) {
        // The worker signs one app at a time. Replace the live row with its result.
        if kind.isJob { activity.removeAll { $0.kind == .job } }
        activity.insert(Activity(message: message, kind: kind), at: 0)
        if activity.count > 100 { activity.removeLast() }
    }
}

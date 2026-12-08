import AppKit
import Foundation

enum BuilderState {
    case starting, listening, signing, stopping, stopped, failed
}

struct Activity: Identifiable {
    let id = UUID()
    let date = Date()
    let message: String
    enum Kind { case service, discovery, job, success, failure }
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

    @Published private var child: Process?
    private var control: FileHandle?
    private let discovery = BonjourDiscovery()
    private var restartOnExit = false
    private var quitOnExit = false

    var hasProcess: Bool { child != nil }

    func start() {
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
            record("Listening on \(message.detail ?? connection?.address ?? "this Mac").")
            if let connection {
                discovery.publish(connection) { [weak self] message, kind in self?.record(message, kind: kind) }
            }
        case "jobStarted":
            state = .signing
            record("Signing job started.", kind: .job)
        case "jobSucceeded":
            state = .listening
            record("Signing job finished successfully.", kind: .success)
        case "jobFailed":
            state = .listening
            record("Signing job failed. \(message.detail ?? "")", kind: .failure)
        case "error":
            var detail = message.detail ?? "The builder reported an error."
            if detail.contains("address already in use"), let port = connection?.port {
                detail = "Port \(port) is in use. Choose another port in connection settings."
            } else if detail.contains("can't assign requested address") {
                detail = "The selected network address is unavailable. Choose a current address in connection settings."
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

    func stop() {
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
        if quitOnExit {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else if restartOnExit {
            restartOnExit = false
            start()
        } else if state == .stopping {
            state = .stopped
            record("Builder stopped.")
        } else if state != .failed {
            fail("The builder exited unexpectedly (status \(process.terminationStatus)).")
        }
    }

    func save(_ settings: Connection) throws {
        guard settings != connection else { return }
        try settings.save()
        connection = settings
        if child != nil {
            restartOnExit = true
            stop()
        } else if state == .failed {
            start()
        }
    }

    func requestQuit() -> NSApplication.TerminateReply {
        guard child != nil else { return .terminateNow }
        quitOnExit = true
        restartOnExit = false
        stop()
        return .terminateLater
    }

    private func fail(_ message: String) {
        problem = message
        state = .failed
        record(message, kind: .failure)
    }

    private func record(_ message: String, kind: Activity.Kind = .service) {
        activity.insert(Activity(message: message, kind: kind), at: 0)
        if activity.count > 100 { activity.removeLast() }
    }
}

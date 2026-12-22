import Foundation

extension Connection {
    func makeBuilderProcess() throws -> Process {
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
        let signer = contents.appendingPathComponent("Resources/Signer")
        let files = FileManager.default
        guard files.isExecutableFile(atPath: signer.appendingPathComponent("sign.py").path) else {
            throw BuilderError("The signing files are missing. Install a fresh copy of SignTools Builder.")
        }

        // Without these, /usr/bin/python3 and other tools are placeholders that only ask to be installed.
        guard Self.hasDeveloperTools else {
            throw BuilderError("Install Apple’s Command Line Tools, then try again.",
                               note: "Apple’s Command Line Tools are not installed",
                               recovery: .copyCommand("xcode-select --install"))
        }

        var environment = ProcessInfo.processInfo.environment
        let paths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
            + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let missing = ["fastlane", "node", "npm", "python3", "curl"].filter { tool in
            !paths.contains { files.isExecutableFile(atPath: $0 + "/" + tool) }
        }
        if !missing.isEmpty {
            var names: [String] = []
            for name in missing.map({ ["node": "Node.js", "npm": "Node.js", "python3": "Python 3"][$0] ?? $0 })
            where !names.contains(name) { names.append(name) }
            var formulas: [String] = []
            for formula in missing.map({ ["npm": "node", "python3": "python"][$0] ?? $0 })
            where !formulas.contains(formula) { formulas.append(formula) }
            let hasHomebrew = paths.contains { files.isExecutableFile(atPath: $0 + "/brew") }
            let list = ListFormatter.localizedString(byJoining: names)
            throw BuilderError("Install \(list), then try again.",
                               note: "Not installed: \(list)",
                               recovery: hasHomebrew ? .copyCommand("brew install " + formulas.joined(separator: " ")) : nil)
        }
        environment["PATH"] = paths.joined(separator: ":")
        environment["LANG"] = environment["LANG"] ?? "en_US.UTF-8"
        environment["FASTLANE_SKIP_UPDATE_CHECK"] = "1"
        environment["FASTLANE_OPT_OUT_USAGE"] = "1"

        let jobs = files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SignTools Builder/Jobs")
        try files.createDirectory(at: jobs, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let process = Process()
        process.executableURL = contents.appendingPathComponent("Helpers/builder")
        process.arguments = ["-app-session", "-host", address, "-port", String(port), "-files", signer.path]
        process.currentDirectoryURL = jobs
        process.environment = environment
        return process
    }

    private static var hasDeveloperTools: Bool {
        let selection = Process()
        let output = Pipe()
        selection.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        selection.arguments = ["-p"]
        selection.standardOutput = output
        selection.standardError = FileHandle.nullDevice
        guard (try? selection.run()) != nil else { return false }
        let path = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        selection.waitUntilExit()
        return selection.terminationStatus == 0
            && FileManager.default.fileExists(atPath: path.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

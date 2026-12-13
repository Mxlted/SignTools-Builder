import Foundation

extension Connection {
    func makeBuilderProcess() throws -> Process {
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
        let signer = contents.appendingPathComponent("Resources/Signer")
        let files = FileManager.default
        guard files.isExecutableFile(atPath: signer.appendingPathComponent("sign.py").path) else {
            throw BuilderError("The signing files are missing. Install a fresh copy of SignTools Builder.")
        }

        var environment = ProcessInfo.processInfo.environment
        let paths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
            + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let missing = ["fastlane", "node", "npm", "python3", "curl"].filter { tool in
            !paths.contains { files.isExecutableFile(atPath: $0 + "/" + tool) }
        }
        if !missing.isEmpty {
            let tools = ListFormatter.localizedString(byJoining: missing)
            throw BuilderError("Install \(tools), then try again.")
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
}

import Foundation

enum LocalCLIProbe {

    static func findExecutable(named name: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    static func fetchAntigravityQuota() async -> AntigravityQuotaSnapshot {
        guard let agyPath = findExecutable(named: "agy") else {
            return AntigravityQuotaSnapshot(fetchedAt: Date(), buckets: [], errorMessage: "未检测到 agy CLI")
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let output = runCommand(
                    executable: agyPath,
                    args: ["-p", "/usage", "--output-format", "json"],
                    extraEnv: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"],
                    timeoutSeconds: 30
                )
                if let out = output, !out.isEmpty {
                    continuation.resume(returning: Parsers.parseAgyUsageJSON(out))
                } else {
                    continuation.resume(returning: AntigravityQuotaSnapshot(fetchedAt: Date(), buckets: [], errorMessage: "agy /usage 无响应"))
                }
            }
        }
    }

    static func fetchColabStatus() async -> ColabLiveSnapshot {
        guard let colabPath = findExecutable(named: "colab") else {
            return ColabLiveSnapshot(fetchedAt: Date(), email: nil, balanceCU: nil, usageRatePerHour: 0, activeAssignments: 0, errorMessage: "未安装 google-colab-cli")
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let whoami = runCommand(executable: colabPath, args: ["whoami"], extraEnv: [:], timeoutSeconds: 12) ?? ""
                let usage = runCommand(executable: colabPath, args: ["usage"], extraEnv: [:], timeoutSeconds: 15) ?? ""
                continuation.resume(returning: Parsers.parseColabOutput(whoami: whoami, usage: usage))
            }
        }
    }

    private static func runCommand(
        executable: String,
        args: [String],
        extraEnv: [String: String],
        timeoutSeconds: Double
    ) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args

        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
        for (k, v) in extraEnv { env[k] = v }
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return nil
        }

        let sem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in sem.signal() }
        if sem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            process.terminate()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }
}

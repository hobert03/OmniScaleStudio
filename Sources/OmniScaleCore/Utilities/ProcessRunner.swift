import Foundation

public struct ProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
}

public enum ProcessRunnerError: LocalizedError {
    case executableNotFound(String)
    case nonZeroExit(command: String, code: Int32, stderr: String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let path):
            return "找不到執行檔：\(path)"
        case .nonZeroExit(let command, let code, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let tail = trimmed.split(separator: "\n").suffix(6).joined(separator: "\n")
            return "指令失敗 (\(command), code=\(code)):\n\(tail)"
        case .cancelled:
            return "任務已取消"
        }
    }
}

public final class ProcessRegistry: @unchecked Sendable {
    public static let shared = ProcessRegistry()
    private let lock = NSLock()
    private var activeProcesses: [UUID: Process] = [:]

    public func register(_ process: Process) -> UUID {
        let id = UUID()
        lock.lock()
        activeProcesses[id] = process
        lock.unlock()
        return id
    }

    public func unregister(_ id: UUID) {
        lock.lock()
        activeProcesses.removeValue(forKey: id)
        lock.unlock()
    }

    public func terminate(id: UUID) {
        lock.lock()
        let proc = activeProcesses.removeValue(forKey: id)
        lock.unlock()
        if let p = proc, p.isRunning {
            p.terminate()
        }
    }

    public func terminateAll() {
        lock.lock()
        let procs = Array(activeProcesses.values)
        activeProcesses.removeAll()
        lock.unlock()
        for p in procs where p.isRunning {
            p.terminate()
        }
    }
}

private final class OutputAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var stdoutData = Data()
    private var stderrData = Data()

    func appendStdout(_ data: Data) {
        lock.lock()
        stdoutData.append(data)
        lock.unlock()
    }

    func appendStderr(_ data: Data) {
        lock.lock()
        stderrData.append(data)
        lock.unlock()
    }

    func finalize(remainingOut: Data, remainingErr: Data) -> (String, String) {
        lock.lock()
        stdoutData.append(remainingOut)
        stderrData.append(remainingErr)
        let outStr = String(data: stdoutData, encoding: .utf8) ?? ""
        let errStr = String(data: stderrData, encoding: .utf8) ?? ""
        lock.unlock()
        return (outStr, errStr)
    }
}

public enum ProcessRunner {
    public static func run(
        executableURL: URL,
        arguments: [String],
        currentDirectoryURL: URL? = nil,
        environment: [String: String]? = nil,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> ProcessResult {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw ProcessRunnerError.executableNotFound(executableURL.path)
        }

        let process = Process()
        let regID = ProcessRegistry.shared.register(process)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.executableURL = executableURL
                process.arguments = arguments
                if let dir = currentDirectoryURL {
                    process.currentDirectoryURL = dir
                }

                var env = ProcessInfo.processInfo.environment
                let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                env["PATH"] = extraPath + ":" + (env["PATH"] ?? "")
                if let customEnv = environment {
                    for (k, v) in customEnv {
                        env[k] = v
                    }
                }
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let acc = OutputAccumulator()
                let readGroup = DispatchGroup()

                let startReader: (FileHandle, Bool) -> Void = { handle, isStdout in
                    readGroup.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        defer { readGroup.leave() }
                        while true {
                            let chunk = handle.availableData
                            if chunk.isEmpty { break }
                            if isStdout {
                                acc.appendStdout(chunk)
                            } else {
                                acc.appendStderr(chunk)
                            }
                            if let cb = onOutput, let str = String(data: chunk, encoding: .utf8) {
                                cb(str)
                            }
                        }
                    }
                }

                process.terminationHandler = { proc in
                    readGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                        try? stdoutPipe.fileHandleForReading.close()
                        try? stderrPipe.fileHandleForReading.close()
                        let (outStr, errStr) = acc.finalize(remainingOut: Data(), remainingErr: Data())
                        ProcessRegistry.shared.unregister(regID)

                        if Task.isCancelled {
                            continuation.resume(throwing: ProcessRunnerError.cancelled)
                            return
                        }

                        continuation.resume(returning: ProcessResult(
                            exitCode: proc.terminationStatus,
                            stdout: outStr,
                            stderr: errStr
                        ))
                    }
                }

                do {
                    try process.run()
                    // Close parent's write ends immediately so EOF is observed cleanly when child exits
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                    startReader(stdoutPipe.fileHandleForReading, true)
                    startReader(stderrPipe.fileHandleForReading, false)
                } catch {
                    ProcessRegistry.shared.unregister(regID)
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            ProcessRegistry.shared.terminate(id: regID)
        }
    }
}

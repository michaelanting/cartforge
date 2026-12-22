import Foundation

/// Runs a command-line tool (makerom, bannertool, curl) and stops it when the task is cancelled:
/// SIGTERM first, SIGKILL after two seconds. A tool that finished just before the cancel still
/// counts as finished.
enum ProcessRunner {
    struct Result: Sendable {
        let status: Int32
        /// Standard output, plus standard error when `mergeErrors` is set.
        let output: Data
    }

    static func run(_ executable: URL, _ arguments: [String], in directory: URL? = nil, mergeErrors: Bool = false,
                    onErrorOutput: (@Sendable (Data) -> Void)? = nil) async throws -> Result {
        let box = ProcessBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Result, Error>) in
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                if let directory { process.currentDirectoryURL = directory }
                let output = Pipe(), errors = Pipe()
                process.standardOutput = output
                process.standardError = mergeErrors ? output : errors
                // Read while the tool runs, so a full pipe never blocks it.
                let collected = Collector()
                output.fileHandleForReading.readabilityHandler = { collected.append($0.availableData) }
                if !mergeErrors {
                    errors.fileHandleForReading.readabilityHandler = { handle in
                        let data = handle.availableData
                        if !data.isEmpty { onErrorOutput?(data) }
                    }
                }
                process.terminationHandler = { process in
                    output.fileHandleForReading.readabilityHandler = nil
                    errors.fileHandleForReading.readabilityHandler = nil
                    collected.append(output.fileHandleForReading.readDataToEndOfFile())
                    if !mergeErrors {
                        let rest = errors.fileHandleForReading.readDataToEndOfFile()
                        if !rest.isEmpty { onErrorOutput?(rest) }
                    }
                    if box.wasCancelled, process.terminationStatus != 0 {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: Result(status: process.terminationStatus, output: collected.data))
                    }
                }
                do {
                    try box.start(process)
                } catch {
                    output.fileHandleForReading.readabilityHandler = nil
                    errors.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            box.cancel()
        }
    }
}

/// The running process and whether it was cancelled, shared with the cancellation handler.
private final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    var wasCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// Starts the process unless the task was cancelled already.
    func start(_ process: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { throw CancellationError() }
        self.process = process
        try process.run()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let process = self.process
        lock.unlock()
        guard let process, process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}

private final class Collector: @unchecked Sendable {
    private var buffer = Data()
    private let lock = NSLock()
    func append(_ chunk: Data) { lock.lock(); buffer.append(chunk); lock.unlock() }
    var data: Data { lock.lock(); defer { lock.unlock() }; return buffer }
}

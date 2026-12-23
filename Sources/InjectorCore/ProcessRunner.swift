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
                // Read while the tool runs, so a full pipe never blocks it. The run is over when the tool
                // has exited and each pipe was read to its end: the last block may come after the exit.
                let collected = Collector()
                let finished = DispatchGroup()
                finished.enter()
                process.terminationHandler = { _ in finished.leave() }
                func read(_ pipe: Pipe, _ handle: @escaping @Sendable (Data) -> Void) {
                    finished.enter()
                    let ended = Once()
                    pipe.fileHandleForReading.readabilityHandler = { file in
                        let data = file.availableData
                        guard data.isEmpty else { return handle(data) }
                        file.readabilityHandler = nil
                        ended.run { finished.leave() }
                    }
                }
                read(output) { collected.append($0) }
                if !mergeErrors { read(errors) { onErrorOutput?($0) } }
                do {
                    try box.start(process)
                } catch {
                    output.fileHandleForReading.readabilityHandler = nil
                    errors.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                    return
                }
                finished.notify(queue: .global()) {
                    if box.wasCancelled, process.terminationStatus != 0 {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: Result(status: process.terminationStatus, output: collected.data))
                    }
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

/// Runs its action the first time only.
private final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func run(_ action: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { action() }
    }
}

private final class Collector: @unchecked Sendable {
    private var buffer = Data()
    private let lock = NSLock()
    func append(_ chunk: Data) { lock.lock(); buffer.append(chunk); lock.unlock() }
    var data: Data { lock.lock(); defer { lock.unlock() }; return buffer }
}

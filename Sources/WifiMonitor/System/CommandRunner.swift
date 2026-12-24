import Foundation

/// Runs Apple's built-in network tools and collects what they print.
enum CommandRunner {
    private final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private let process = Process()
        private var stopped = false

        func run(_ path: String, _ arguments: [String], timeout: TimeInterval) throws -> Data {
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try lock.withLock {
                if stopped { throw CancellationError() }
                try process.run()
            }
            let deadline = DispatchWorkItem { [weak self] in self?.stop() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
            defer { deadline.cancel() }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return data
        }

        func stop() {
            lock.withLock {
                stopped = true
                if process.isRunning { process.terminate() }
            }
        }
    }

    static func output(_ path: String, _ arguments: [String], timeout: TimeInterval) async throws -> Data {
        let job = Job()
        let data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try job.run(path, arguments, timeout: timeout) })
                }
            }
        } onCancel: {
            job.stop()
        }
        try Task.checkCancellation()
        return data
    }
}

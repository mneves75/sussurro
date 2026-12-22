#if os(macOS)
import Darwin
import Foundation
import Synchronization

/// Opt-in post-transcription script hook (`~/Library/Application Support/Sussurro/hooks/transcription`).
/// Validates file ownership/permissions, streams transcript via stdin, enforces a hard timeout, and fails open.
public enum TranscriptionHookRunner {
    public enum HookValidationResult: Equatable, Sendable {
        case valid
        case missing
        case invalid(reason: String)
    }

    public static var defaultHookURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Sussurro", isDirectory: true)
            .appendingPathComponent("hooks", isDirectory: true)
            .appendingPathComponent("transcription", isDirectory: false)
    }

    public static func validateHookExecutable(at url: URL) -> HookValidationResult {
        var st = stat()
        let rc = url.path.withCString { lstat($0, &st) }
        if rc != 0 {
            if errno == ENOENT || errno == ENOTDIR {
                return .missing
            }
            return .invalid(reason: "stat_failed_\(errno)")
        }

        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            return .invalid(reason: "symlink_not_allowed")
        }
        guard fileType == S_IFREG else {
            return .invalid(reason: "not_regular_file")
        }
        guard st.st_uid == getuid() else {
            return .invalid(reason: "owner_mismatch")
        }
        guard (st.st_mode & 0o022) == 0 else {
            return .invalid(reason: "group_or_world_writable")
        }
        guard access(url.path, X_OK) == 0 else {
            return .invalid(reason: "not_executable")
        }
        return .valid
    }

    private final class HookExecutionControl: Sendable {
        let state = Mutex<(cancelled: Bool, pid: pid_t?)>((false, nil))
    }

    public static func apply(
        _ text: String,
        enabled: Bool,
        hookURL: URL = defaultHookURL,
        timeoutSeconds: Double = 15.0
    ) async -> String {
        guard enabled, !text.isEmpty else { return text }
        guard validateHookExecutable(at: hookURL) == .valid else { return text }

        let boundedTimeout = max(0.05, min(timeoutSeconds, 30.0))
        let control = HookExecutionControl()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = runProcessSync(
                        hookURL: hookURL,
                        inputText: text,
                        timeoutSeconds: boundedTimeout,
                        control: control
                    )
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            let pid = control.state.withLock { s -> pid_t? in
                s.cancelled = true
                return s.pid
            }
            if let pid, pid > 0 {
                kill(pid, SIGTERM)
            }
        }
    }

    private static func runProcessSync(
        hookURL: URL,
        inputText: String,
        timeoutSeconds: Double,
        control: HookExecutionControl
    ) -> String {
        let process = Process()
        process.executableURL = hookURL

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        // A hook can exit without reading stdin. Return EPIPE to this writer instead of terminating the app.
        let writeHandle = stdinPipe.fileHandleForWriting
        guard fcntl(writeHandle.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { return inputText }

        let terminationSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            terminationSemaphore.signal()
        }

        do {
            try process.run()
        } catch {
            return inputText
        }

        let pid = process.processIdentifier
        control.state.withLock { $0.pid = pid }
        defer { control.state.withLock { $0.pid = nil } }

        let inputData = Data(inputText.utf8)
        let delivered = Mutex(false)
        let writeGroup = DispatchGroup()
        writeGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                try? writeHandle.close()
                writeGroup.leave()
            }
            do {
                try writeHandle.write(contentsOf: inputData)
                delivered.withLock { $0 = true }
            } catch {
                return
            }
        }

        let stdoutStorage = Mutex(Data())
        let stdoutGroup = DispatchGroup()
        stdoutGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
            stdoutStorage.withLock { $0 = data }
            stdoutGroup.leave()
        }

        let stderrGroup = DispatchGroup()
        stderrGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            _ = try? stderrPipe.fileHandleForReading.readToEnd()
            stderrGroup.leave()
        }

        let deadline = ContinuousClock.now + .milliseconds(Int(timeoutSeconds * 1000))
        while terminationSemaphore.wait(timeout: .now() + .milliseconds(25)) == .timedOut {
            if control.state.withLock({ $0.cancelled }) || ContinuousClock.now >= deadline {
                if process.isRunning {
                    process.terminate()
                    if terminationSemaphore.wait(timeout: .now() + .milliseconds(200)) == .timedOut, process.isRunning {
                        kill(pid, SIGKILL)
                    }
                }
                return inputText
            }
        }

        guard writeGroup.wait(timeout: .now() + .milliseconds(200)) == .success,
              delivered.withLock({ $0 }),
              stdoutGroup.wait(timeout: .now() + .milliseconds(500)) == .success else { return inputText }
        _ = stderrGroup.wait(timeout: .now() + .milliseconds(200))

        guard !control.state.withLock({ $0.cancelled }), process.terminationStatus == 0 else {
            return inputText
        }

        let rawOutput = stdoutStorage.withLock { $0 }
        guard let decoded = String(data: rawOutput, encoding: .utf8) else {
            return inputText
        }

        let stripped: String
        if decoded.hasSuffix("\r\n") {
            stripped = String(decoded.dropLast(2))
        } else if decoded.hasSuffix("\n") {
            stripped = String(decoded.dropLast(1))
        } else {
            stripped = decoded
        }

        return stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? inputText : stripped
    }
}
#endif

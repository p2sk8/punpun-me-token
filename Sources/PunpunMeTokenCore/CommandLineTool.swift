import Foundation

/// Runs an official CLI and returns its output. The app opens no network connections itself.
enum CommandLineTool {
    enum Failure: Error { case timedOut, exit(Int32) }

    static func locate(_ name: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            .map { "\($0)/\(name)" }
            .first(where: FileManager.default.isExecutableFile(atPath:))
            .map(URL.init(fileURLWithPath:))
    }

    static func run(_ executable: URL, _ arguments: [String], in directory: URL,
                    timeout: TimeInterval = 30) throws -> Data {
        // A file, not a pipe: a background child could hold a pipe open forever.
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("punpun-me-token-\(UUID().uuidString).json")
        FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: output) }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try process.run()
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if done.wait(timeout: .now() + 2) == .timedOut { kill(process.processIdentifier, SIGKILL) }
            throw Failure.timedOut
        }
        guard process.terminationStatus == 0 else { throw Failure.exit(process.terminationStatus) }
        return try Data(contentsOf: output)
    }

    /// True when one of the user's own processes has exactly this name.
    static func isRunning(_ name: String) -> Bool {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var buffer = [CChar](repeating: 0, count: 256)
        return pids.prefix(max(0, Int(count))).contains {
            proc_name($0, &buffer, UInt32(buffer.count)) > 0 && String(cString: buffer) == name
        }
    }
}

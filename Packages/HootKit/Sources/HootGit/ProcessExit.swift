import Darwin
import Foundation

/// Waits for a process to exit. Create it before `run()`.
///
/// Use this instead of `Process.waitUntilExit()`, which waits on the calling thread's run loop and can
/// miss the exit: the process is gone, but the call never returns.
public final class ProcessExit: Sendable {
    /// A semaphore, not a group: a group crashes when freed before its `leave()`, as after a failed launch.
    private let exited = DispatchSemaphore(value: 0)

    public init(of process: Process) {
        let exited = exited
        process.terminationHandler = { _ in exited.signal() }
    }

    /// Blocks until the process has exited. Call it only after `run()` succeeded.
    public func wait() {
        exited.wait()
        exited.signal() // a later wait returns at once
    }
}

/// Reads a pipe to its end on a background thread, keeping what it has read so far.
final class PipeReader: @unchecked Sendable {
    // @unchecked: `buffer` is guarded by `lock`.
    private let lock = NSLock()
    private var buffer = Data()
    private let finished = DispatchSemaphore(value: 0)

    init(_ handle: FileHandle) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            // read(2) returns what's there now; FileHandle's reads wait to fill their buffer or for the end.
            var chunk = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = Darwin.read(handle.fileDescriptor, &chunk, chunk.count)
                if count > 0 {
                    lock.withLock { buffer.append(contentsOf: chunk[..<count]) }
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            finished.signal()
        }
    }

    /// Waits for the end of the pipe, or until `deadline`, whichever comes first.
    func wait(until deadline: DispatchTime) {
        if finished.wait(timeout: deadline) == .success {
            finished.signal() // a later wait returns at once
        }
    }

    var data: Data {
        lock.withLock { buffer }
    }
}

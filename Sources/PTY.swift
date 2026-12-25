import Foundation

/// 프로그램 하나를 가상 터미널에서 실행한다. 읽기와 쓰기는 배경에서 하고, 결과는 메인에서 온 순서대로 알린다.
@MainActor
final class PTY {
    let pid: pid_t
    private(set) var alive = true
    private let handle: Handle
    private let writer = DispatchQueue(label: "com.hunkim.askall.pty.write")
    private var reader: DispatchSourceRead?, watcher: DispatchSourceProcess?

    /// 열린 통로. writer 큐에서만 만진다. 닫은 뒤에 늦은 쓰기가 다른 파일로 가지 않게 한다.
    private final class Handle: @unchecked Sendable { var fd: Int32; init(_ f: Int32) { fd = f } }

    /// 실행하지 못하면 nil. ended는 프로그램이 끝났을 때 한 번 불린다.
    init?(_ program: String, _ arguments: [String], env: [String: String], cwd: String, cols: Int, rows: Int,
          output: @escaping @MainActor (Data) -> Void, ended: @escaping @MainActor () -> Void) {
        var fd: Int32 = -1, size = Self.size(cols, rows)
        let file = strdup(program)!, dir = strdup(cwd)!, top = getdtablesize()
        var argv = (arguments.map { strdup($0) }) + [nil], envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { free(file); free(dir); argv.forEach { free($0) }; envp.forEach { free($0) } }
        let child = argv.withUnsafeMutableBufferPointer { a in envp.withUnsafeMutableBufferPointer { e -> pid_t in
            let p = forkpty(&fd, nil, nil, &size)
            if p == 0 {                                 // 자식: 메모리를 새로 잡지 않는 호출만 쓴다
                var n: Int32 = 3
                while n < top { close(n); n += 1 }      // 다른 프로그램과 이어진 통로를 물려주지 않는다
                Darwin.signal(SIGPIPE, SIG_DFL); chdir(dir)
                execve(file, a.baseAddress!, e.baseAddress!); _exit(127)
            }
            return p
        } }
        guard child > 0 else { return nil }
        pid = child; handle = Handle(fd)

        let r = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "com.hunkim.askall.pty.read"))
        r.setEventHandler { [fd] in
            var b = [UInt8](repeating: 0, count: 65536)
            let n = read(fd, &b, b.count)
            if n > 0 { let d = Data(b[0..<n]); DispatchQueue.main.async { MainActor.assumeIsolated { output(d) } } }
            else if n == 0 || (errno != EAGAIN && errno != EINTR) { r.cancel() }
        }
        r.setCancelHandler { [writer, handle] in writer.async { close(handle.fd); handle.fd = -1 } }
        reader = r; r.resume()

        let w = DispatchSource.makeProcessSource(identifier: child, eventMask: .exit, queue: .main)
        w.setEventHandler { [weak self] in
            waitpid(child, nil, 0)                      // 끝난 프로세스를 거둔다
            w.cancel()
            MainActor.assumeIsolated { self?.alive = false; self?.watcher = nil; ended() }
        }
        watcher = w; w.resume()
    }

    private static func size(_ cols: Int, _ rows: Int) -> winsize { winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: cols), ws_xpixel: 0, ws_ypixel: 0) }

    /// 받는 쪽이 느려도 화면이 멈추지 않게 배경에서 쓴다
    func write(_ s: String) {
        guard alive else { return }
        let b = Array(s.utf8)
        writer.async { [handle] in
            var at = 0
            while at < b.count, handle.fd >= 0 {
                let n = b[at...].withUnsafeBytes { Darwin.write(handle.fd, $0.baseAddress, min($0.count, 1024)) }
                if n > 0 { at += n } else if errno == EINTR || errno == EAGAIN { usleep(2_000) } else { return }
            }
        }
    }

    func resize(_ cols: Int, _ rows: Int) {
        var s = Self.size(cols, rows)
        writer.async { [handle] in if handle.fd >= 0 { _ = ioctl(handle.fd, TIOCSWINSZ, &s) } }
    }

    /// 프로그램과 그 아래 프로그램 모두에 신호를 보낸다
    func send(signal s: Int32) { if alive { kill(-pid, s) } }
}

import Foundation

/// Manages the local Python 3.12 + MLX WebSocket subprocess and bidirectional communication.
final class BackendClient {
    var onJSONEvent: (([String: Any]) -> Void)?
    var onConnectionChanged: ((Bool, String?) -> Void)?

    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private var session: URLSession?
    private var wsTask: URLSessionWebSocketTask?

    private let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private let stateQueue = DispatchQueue(label: "com.local.LiveSubtitle.backendClient")
    private var isStopping = false
    private var isConnected = false

    deinit {
        stop()
    }

    func start(dataDir: URL) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            guard self.process == nil else { return }
            self.isStopping = false
            self.launchProcessAndConnect(dataDir: dataDir)
        }
    }

    func stop() {
        stateQueue.sync {
            isStopping = true
            isConnected = false
            wsTask?.cancel(with: .goingAway, reason: nil)
            wsTask = nil
            session?.invalidateAndCancel()
            session = nil

            try? stdinPipe?.fileHandleForWriting.close()
            stdinPipe = nil

            if let proc = process, proc.isRunning {
                proc.terminate()
                let deadline = Date().addingTimeInterval(1.5)
                while proc.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            }
            process = nil
            stdoutPipe = nil
            stderrPipe = nil
        }
        DispatchQueue.main.async { [weak self] in
            self?.onConnectionChanged?(false, nil)
        }
    }

    func sendJSON(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return }
        send(.string(text))
    }

    func sendPCM(_ pcmData: Data) {
        send(.data(pcmData))
    }

    private func send(_ message: URLSessionWebSocketTask.Message) {
        stateQueue.async { [weak self] in
            guard let self, self.isConnected, let task = self.wsTask else { return }
            task.send(message) { [weak self] error in
                if let error { self?.disconnected(task, error: error) }
            }
        }
    }

    private func disconnected(_ task: URLSessionWebSocketTask, error: Error) {
        stateQueue.async { [weak self] in
            guard let self, !self.isStopping, self.wsTask === task else { return }
            self.wsTask = nil
            self.session?.invalidateAndCancel()
            if let proc = self.process, proc.isRunning { proc.terminate() }
            self.process = nil
            self.isConnected = false
            self.notifyConnection(false, "WebSocket 断开: \(error.localizedDescription)")
        }
    }

    private func resolveBackendDirectory() -> URL? {
        let fm = FileManager.default
        if let envDir = ProcessInfo.processInfo.environment["LIVESUBTITLE_BACKEND_DIR"], !envDir.isEmpty {
            let url = URL(fileURLWithPath: envDir)
            if fm.fileExists(atPath: url.appendingPathComponent("server.py").path) {
                return url
            }
        }

        if let resPath = Bundle.main.resourcePath {
            let bundled = URL(fileURLWithPath: resPath).appendingPathComponent("backend")
            if fm.fileExists(atPath: bundled.appendingPathComponent("server.py").path) {
                return bundled
            }
            let pointerFile = URL(fileURLWithPath: resPath).appendingPathComponent("backend_dir.txt")
            if let raw = try? String(contentsOf: pointerFile, encoding: .utf8) {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let pointed = URL(fileURLWithPath: trimmed)
                    if fm.fileExists(atPath: pointed.appendingPathComponent("server.py").path) {
                        return pointed
                    }
                }
            }
        }

        // Walk upwards from executable / bundle to find macos/backend/server.py
        var probe = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = probe.appendingPathComponent("backend")
            if fm.fileExists(atPath: candidate.appendingPathComponent("server.py").path) {
                return candidate
            }
            let candidateMac = probe.appendingPathComponent("macos/backend")
            if fm.fileExists(atPath: candidateMac.appendingPathComponent("server.py").path) {
                return candidateMac
            }
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }

        return nil
    }

    private func launchProcessAndConnect(dataDir: URL) {
        guard let backendDir = resolveBackendDirectory() else {
            notifyConnection(false, "找不到 Python 后端目录 (backend/server.py)")
            return
        }

        let runtime = backendDir.appendingPathComponent("runtime/bin/python3.12")
        let pythonCandidates: [URL] = [
            runtime,
            URL(fileURLWithPath: "/opt/homebrew/bin/python3.12"),
            URL(fileURLWithPath: "/usr/local/bin/python3.12"),
            URL(fileURLWithPath: "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3.12"),
            backendDir.appendingPathComponent(".venv/bin/python"),
        ]
        guard let venvPython = pythonCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            notifyConnection(false, "未找到系统 Python 3.12，请先运行 macos/scripts/setup_python.sh")
            return
        }
        let serverPy = backendDir.appendingPathComponent("server.py")

        let proc = Process()
        proc.executableURL = venvPython
        proc.arguments = [
            "-B", "-s", "-E", serverPy.path,
            "--port", "0",
            "--token", token,
            "--data-dir", dataDir.path
        ]
        proc.currentDirectoryURL = backendDir

        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "PYTHONPATH")
        env.removeValue(forKey: "PYTHONHOME")
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        self.stdinPipe = inPipe
        self.stdoutPipe = outPipe
        self.stderrPipe = errPipe
        self.process = proc

        proc.terminationHandler = { [weak self] terminated in
            guard let self else { return }
            self.stateQueue.async {
                if !self.isStopping && self.process === terminated {
                    self.process = nil
                    self.wsTask?.cancel(with: .goingAway, reason: nil)
                    self.wsTask = nil
                    self.session?.invalidateAndCancel()
                    self.isConnected = false
                    self.notifyConnection(false, "后端进程已退出 (code=\(terminated.terminationStatus))")
                }
            }
        }

        do {
            try proc.run()
        } catch {
            self.process = nil
            notifyConnection(false, "启动 Python 后端失败: \(error.localizedDescription)")
            return
        }

        // Append Python stderr to logs/backend_error.log so crashes and tracebacks are preserved
        let logsDir = dataDir.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let errLogURL = logsDir.appendingPathComponent("backend_error.log")
        if !FileManager.default.fileExists(atPath: errLogURL.path) {
            FileManager.default.createFile(atPath: errLogURL.path, contents: nil)
        }
        let errLogHandle = try? FileHandle(forWritingTo: errLogURL)
        errLogHandle?.seekToEndOfFile()
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                try? errLogHandle?.close()
                return
            }
            errLogHandle?.write(data)
        }

        stateQueue.asyncAfter(deadline: .now() + 15) { [weak self, weak proc] in
            guard let self, let proc, self.process === proc, !self.isConnected else { return }
            self.process = nil
            proc.terminate()
            self.notifyConnection(false, "等待 Python 后端就绪超时")
        }
        // Wait for the JSON ready line on stdout
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let handle = outPipe.fileHandleForReading
            var buffer = Data()
            var port: Int?

            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nlIdx = buffer.firstIndex(of: 0x0A) {
                    let lineData = buffer.subdata(in: 0..<nlIdx)
                    if let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                       let ready = obj["ready"] as? Bool, ready,
                       let p = obj["port"] as? Int {
                        port = p
                        break
                    }
                    buffer.removeSubrange(0...nlIdx)
                }
                if port != nil { break }
            }

            if let port {
                self.stateQueue.async {
                    guard self.process === proc else { return }
                    self.connectWebSocket(port: port)
                }
                // Keep consuming stdout so verbose native libraries cannot fill the pipe.
                handle.readabilityHandler = { pipe in
                    if pipe.availableData.isEmpty { pipe.readabilityHandler = nil }
                }
            }
        }
    }

    private func connectWebSocket(port: Int) {
        guard !isStopping else { return }
        guard let url = URL(string: "ws://127.0.0.1:\(port)/ws?token=\(token)") else {
            notifyConnection(false, "无效的后端 WebSocket URL")
            return
        }

        // Bypass system HTTP/SOCKS proxy for local 127.0.0.1 WebSocket
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 0

        let urlSession = URLSession(configuration: cfg)
        let task = urlSession.webSocketTask(with: url)
        self.session = urlSession
        self.wsTask = task
        task.resume()

        self.isConnected = true
        notifyConnection(true, nil)
        receiveLoop(task: task)
    }

    private func receiveLoop(task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    if let data = text.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        DispatchQueue.main.async {
                            self.onJSONEvent?(obj)
                        }
                    }
                case .data(let data):
                    if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        DispatchQueue.main.async {
                            self.onJSONEvent?(obj)
                        }
                    }
                @unknown default:
                    break
                }
                self.receiveLoop(task: task)

            case .failure(let error):
                self.disconnected(task, error: error)
            }
        }
    }

    private func notifyConnection(_ connected: Bool, _ errorMsg: String?) {
        DispatchQueue.main.async { [weak self] in
            self?.onConnectionChanged?(connected, errorMsg)
        }
    }
}

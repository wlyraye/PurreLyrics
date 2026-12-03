import Foundation

/// Supervises the lightweight `/usr/bin/perl` + `PurreMediaBridge.dylib` helper process.
public actor MediaRemoteSession: MediaTransportControlling {
    public struct Configuration: Sendable {
        public let perlPath: String
        public let scriptURL: URL
        public let dylibURL: URL

        public init(perlPath: String = "/usr/bin/perl", scriptURL: URL, dylibURL: URL) {
            self.perlPath = perlPath
            self.scriptURL = scriptURL
            self.dylibURL = dylibURL
        }
    }

    private let config: Configuration
    private var enabledBundleIdentifiers: [String] = []
    private var isStopped = false
    private var currentProcess: Process?
    private var stdinHandle: FileHandle?
    private var supervisorTask: Task<Void, Never>?
    private var continuation: AsyncStream<PlaybackSnapshot>.Continuation?

    public init(configuration: Configuration) {
        self.config = configuration
    }

    public func start() -> AsyncStream<PlaybackSnapshot> {
        stopInternal()
        isStopped = false

        let (stream, cont) = AsyncStream.makeStream(of: PlaybackSnapshot.self, bufferingPolicy: .bufferingNewest(8))
        self.continuation = cont

        supervisorTask = Task { [weak self] in
            await self?.superviseLoop()
        }
        return stream
    }

    public func stop() {
        stopInternal()
    }

    public func togglePlayPause(bundleIdentifier: String) async {
        sendTargetedCommand("toggle", bundleIdentifier: bundleIdentifier)
    }

    public func previousTrack(bundleIdentifier: String) async {
        sendTargetedCommand("previous", bundleIdentifier: bundleIdentifier)
    }

    public func nextTrack(bundleIdentifier: String) async {
        sendTargetedCommand("next", bundleIdentifier: bundleIdentifier)
    }

    private func sendTargetedCommand(_ verb: String, bundleIdentifier: String) {
        guard !bundleIdentifier.isEmpty,
              bundleIdentifier.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return }
        sendCommand("\(verb) \(bundleIdentifier)\n")
    }

    public func setEnabledBundleIdentifiers(_ identifiers: [String]) {
        var seen: Set<String> = []
        let normalized = identifiers.filter {
            !$0.isEmpty && $0.rangeOfCharacter(from: .whitespacesAndNewlines) == nil && seen.insert($0).inserted
        }
        guard normalized != enabledBundleIdentifiers else { return }
        enabledBundleIdentifiers = normalized
        sendWatchCommand()
    }

    private func sendWatchCommand() {
        sendCommand("watch \(enabledBundleIdentifiers.joined(separator: " "))\n")
    }

    public func requestRefresh() async {
        sendCommand("refresh\n")
    }

    // MARK: - Process Lifecycle

    private func sendCommand(_ command: String) {
        guard let handle = stdinHandle, let data = command.data(using: .utf8) else { return }
        try? handle.write(contentsOf: data)
    }

    private func stopInternal() {
        isStopped = true
        supervisorTask?.cancel()
        supervisorTask = nil
        terminateCurrentProcess()
        continuation?.finish()
        continuation = nil
    }

    private func terminateCurrentProcess() {
        if let handle = stdinHandle {
            if let quitData = "quit\n".data(using: .utf8) {
                try? handle.write(contentsOf: quitData)
            }
            try? handle.close()
            stdinHandle = nil
        }
        if let proc = currentProcess {
            if proc.isRunning {
                proc.terminate()
            }
            currentProcess = nil
        }
    }

    private func superviseLoop() async {
        var attempt = 0
        while !isStopped && !Task.isCancelled {
            let startedAt = ContinuousClock.now
            await runSingleProcessSession()
            if isStopped || Task.isCancelled { break }

            let uptime = ContinuousClock.now - startedAt
            if uptime > .seconds(10) {
                attempt = 0
            } else {
                attempt += 1
            }
            let backoffSeconds = min(5.0, pow(1.6, Double(min(attempt, 5))))
            Log.bridge.notice("MediaRemote helper exited; restarting in \(backoffSeconds, privacy: .public)s")
            try? await Task.sleep(for: .seconds(backoffSeconds))
        }
    }

    private func runSingleProcessSession() async {
        let fm = FileManager.default
        guard fm.fileExists(atPath: config.scriptURL.path),
              fm.fileExists(atPath: config.dylibURL.path) else {
            Log.bridge.error("Missing PurreMediaBridge resources at \(self.config.dylibURL.path, privacy: .public)")
            isStopped = true
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: config.perlPath)
        proc.arguments = [config.scriptURL.path, config.dylibURL.path]

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let lineReader = LineBufferReader { [weak self] jsonLine in
            guard let snapshot = Self.decodeSnapshot(from: jsonLine) else { return }
            Task { await self?.emit(snapshot) }
        }

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                lineReader.append(chunk)
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else if let msg = String(data: chunk, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !msg.isEmpty {
                Log.bridge.debug("bridge stderr: \(msg, privacy: .public)")
            }
        }

        await withCheckedContinuation { (exitCont: CheckedContinuation<Void, Never>) in
            proc.terminationHandler = { _ in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                exitCont.resume()
            }

            do {
                try proc.run()
                self.currentProcess = proc
                self.stdinHandle = inPipe.fileHandleForWriting
                sendWatchCommand()
            } catch {
                Log.bridge.error("Failed to start PurreMediaBridge: \(error.localizedDescription, privacy: .public)")
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                exitCont.resume()
            }
        }

        terminateCurrentProcess()
    }

    private func emit(_ snapshot: PlaybackSnapshot) {
        guard !isStopped else { return }
        continuation?.yield(snapshot)
    }

    // MARK: - JSON Wire Decoding

    private struct WireSnapshot: Decodable {
        let type: String?
        let active: Bool?
        let bundleIdentifier: String?
        let pid: Int32?
        let isPlaying: Bool?
        let playbackRate: Double?
        let title: String?
        let artist: String?
        let album: String?
        let duration: Double?
        let elapsedTime: Double?
        let timestamp: Double?
        let externalTrackID: String?
        let playingBundles: [String]?
    }

    nonisolated static func decodeSnapshot(from line: String, receivedAt: Date = Date()) -> PlaybackSnapshot? {
        guard let data = line.data(using: .utf8),
              let wire = try? JSONDecoder().decode(WireSnapshot.self, from: data) else {
            return nil
        }

        let active = wire.active ?? false
        let isPlaying = wire.isPlaying ?? false
        let rate = wire.playbackRate ?? (isPlaying ? 1.0 : 0.0)
        let anchorDate = wire.timestamp.map { Date(timeIntervalSince1970: $0) } ?? receivedAt

        let track: NowPlayingTrack?
        if active, let title = wire.title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            track = NowPlayingTrack(
                title: title,
                artist: wire.artist ?? "",
                album: wire.album ?? "",
                duration: wire.duration,
                externalTrackID: wire.externalTrackID
            )
        } else {
            track = nil
        }

        return PlaybackSnapshot(
            bundleIdentifier: wire.bundleIdentifier,
            pid: wire.pid ?? 0,
            active: active && track != nil,
            track: track,
            isPlaying: isPlaying,
            playbackRate: rate,
            anchorElapsed: wire.elapsedTime ?? 0,
            anchorTimestamp: anchorDate,
            playingBundleIdentifiers: wire.playingBundles.map { Set($0) }
        )
    }
}

/// Lock-protected newline splitter for `FileHandle.readabilityHandler` callbacks.
private final class LineBufferReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let onLine: @Sendable (String) -> Void

    init(onLine: @escaping @Sendable (String) -> Void) {
        self.onLine = onLine
    }

    func append(_ data: Data) {
        var readyLines: [String] = []
        lock.lock()
        buffer.append(data)
        while let nlIndex = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer.subdata(in: 0..<nlIndex)
            buffer.removeSubrange(0...nlIndex)
            if let str = String(data: lineData, encoding: .utf8), !str.isEmpty {
                readyLines.append(str)
            }
        }
        lock.unlock()

        for line in readyLines {
            onLine(line)
        }
    }
}

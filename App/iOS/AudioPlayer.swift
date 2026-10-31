import Foundation
import AVFAudio
import MediaPlayer
import Combine
import UIKit
import OSLog

private let prettifyAudioLog = Logger(subsystem: "dev.prettify.ios", category: "Playback")

/// Playback position, published apart from the rest of the player.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published fileprivate(set) var time: TimeInterval = 0
    @Published fileprivate(set) var duration: TimeInterval = 0

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(time / duration, 0), 1)
    }
}

/// A short rolling record of audio-session events kept on the device, so a glitch
/// heard on a real iPhone can be traced afterwards (Settings → Library health).
final class AudioEventLog: @unchecked Sendable {
    static let shared = AudioEventLog()

    private let queue = DispatchQueue(label: "dev.prettify.audio-events", qos: .utility)
    private let url: URL
    private let maxBytes = 96 * 1_024

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = caches.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("audio-events.log")
    }

    func record(_ message: String) {
        prettifyAudioLog.notice("\(message, privacy: .public)")
        let line = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(message)\n"
        queue.async { [url, maxBytes] in
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url, options: .atomic)
            }
            // Keep the newest half once the file outgrows its budget.
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes,
               let contents = try? Data(contentsOf: url) {
                try? contents.suffix(maxBytes / 2).write(to: url, options: .atomic)
            }
        }
    }

    func recentLines(limit: Int = 80) -> [String] {
        queue.sync {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
            return Array(text.split(separator: "\n").suffix(limit).map(String.init).reversed())
        }
    }

    var fileURL: URL { url }
}

@MainActor
final class AudioPlayer: ObservableObject {
    @Published private(set) var currentTrack: MusicTrack? {
        didSet {
            guard oldValue?.id != currentTrack?.id else { return }
            onNowPlayingChanged?()
        }
    }
    @Published private(set) var isPlaying = false {
        didSet {
            guard oldValue != isPlaying else { return }
            onNowPlayingChanged?()
        }
    }
    /// Not published: the position changes four times a second and lives in `clock`,
    /// so only the views that show it redraw, not every observer of the player.
    private(set) var currentTime: TimeInterval = 0 {
        didSet { if clock.time != currentTime { clock.time = currentTime } }
    }
    @Published private(set) var duration: TimeInterval = 0 {
        didSet { clock.duration = duration }
    }
    let clock = PlaybackClock()
    @Published private(set) var spectrum: [Float] = Array(repeating: 0, count: 40)
    @Published var gains: [Float] = Array(repeating: 0, count: 10)
    @Published var isEQEnabled = true {
        didSet {
            refreshEQBypass()
            UserDefaults.standard.set(isEQEnabled, forKey: Self.eqEnabledKey)
        }
    }
    @Published var isShuffled = false {
        didSet {
            guard oldValue != isShuffled else { return }
            rebuildShuffleOrder()
            onPlaybackStateChanged?()
        }
    }
    @Published var repeatMode: RepeatMode = .off {
        didSet { onPlaybackStateChanged?() }
    }
    @Published private(set) var outputProfile: EqualizerOutputProfile = .speakers
    @Published private(set) var outputDeviceName = AudioPlayer.currentOutputDeviceName()
    /// The phone's own speaker or earpiece, as opposed to headphones, AirPlay or a car.
    @Published private(set) var isOnBuiltInOutput = AudioPlayer.currentOutputIsBuiltIn()
    @Published private(set) var playbackSource: PlaybackSource = .none
    var playbackSourceTitle: String? { playbackSource.title }

    @Published private(set) var queue: [MusicTrack] = []
    @Published private(set) var queueIndex = 0
    /// Fires only when the song or the play/pause state changes, never on progress
    /// ticks, so observers can mirror "what is playing" without redrawing 4×/second.
    var onNowPlayingChanged: (() -> Void)?
    /// Asked to fetch the audio when the user presses play on a song that was
    /// restored from a saved queue but is not on this device yet.
    var onAudioUnavailable: ((MusicTrack, TimeInterval) -> Void)?
    var onTrackFinished: (() -> Void)?
    var onNextRequested: (() -> Void)?
    var onPreviousRequested: (() -> Void)?
    var onPlaybackStateChanged: (() -> Void)?
    var onPlaybackFailed: ((Error) -> Void)?

    let frequencies: [Float] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]

    private var engine = AVAudioEngine()
    private var playerNode = AVAudioPlayerNode()
    private var equalizer = AVAudioUnitEQ(numberOfBands: 10)
    private let analyzer = SpectrumAnalyzer()
    private var audioFile: AVAudioFile?
    private var audioFileURL: URL?
    private var progressTimer: Timer?
    private var eqSaveTask: Task<Void, Never>?
    private var scheduledStartTime: TimeInterval = 0
    private var scheduleToken = UUID()
    /// Built once per cover and reused, so the system never has to fetch it again
    /// just because the play state or position changed.
    private var nowPlayingArtwork: MPMediaItemArtwork?
    private var nowPlayingArtworkAlbumID: String?
    private var routeObservation: AnyCancellable?
    private var engineObservation: AnyCancellable?
    private var interruptionObservation: AnyCancellable?
    private var mediaServicesObservation: AnyCancellable?
    private var pauseFadeTask: Task<Void, Never>?
    private var lastLoggedHardwareRate: Double = 0
    private var routeRecoveryTask: Task<Void, Never>?
    private var shouldResumeAfterConfigurationChange = false
    private var wasPlayingBeforeInterruption = false
    private var isAudioSessionInterrupted = false
    private var fadeInTask: Task<Void, Never>?
    private var graphNeedsRebuild = true
    private var connectedFileFormat: AVAudioFormat?
    private var connectedHardwareFormat: AVAudioFormat?
    private var spectrumTapInstalled = false
    /// Track IDs in the order shuffle will visit them, current song first.
    private var shuffleOrder: [String] = []
    private static let eqGainsKey = "prettify.equalizer.gains"
    private static let eqEnabledKey = "prettify.equalizer.enabled"

    init() {
        if let stored = UserDefaults.standard.array(forKey: Self.eqGainsKey) as? [NSNumber],
           stored.count == gains.count {
            gains = stored.map(\.floatValue)
        }
        if UserDefaults.standard.object(forKey: Self.eqEnabledKey) != nil {
            isEQEnabled = UserDefaults.standard.bool(forKey: Self.eqEnabledKey)
        }
        configureAudioSession()
        configureEngine()
        configureRemoteCommands()
        outputProfile = Self.currentOutputProfile()
        loadGains(for: outputProfile)
        routeObservation = NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .sink { [weak self] notification in
                Task { @MainActor in self?.audioRouteDidChange(notification) }
            }
        observeEngineConfiguration()
        interruptionObservation = NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .sink { [weak self] notification in
                Task { @MainActor in self?.audioSessionWasInterrupted(notification) }
            }
        mediaServicesObservation = NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.audioMediaServicesWereReset() }
            }
        analyzer.onSpectrum = { [weak self] values in
            Task { @MainActor in self?.spectrum = values }
        }
    }

    deinit {
        progressTimer?.invalidate()
        routeRecoveryTask?.cancel()
        eqSaveTask?.cancel()
        fadeInTask?.cancel()
        pauseFadeTask?.cancel()
    }

    func load(track: MusicTrack, url: URL, autoplay: Bool, userInitiated: Bool = true,
              startAt: TimeInterval = 0) throws {
        routeRecoveryTask?.cancel()
        shouldResumeAfterConfigurationChange = false
        let file = try AVAudioFile(forReading: url)
        audioFile = file
        audioFileURL = url
        currentTrack = track
        clearNowPlayingArtwork(unlessAlbum: track.albumID)
        duration = Double(file.length) / file.processingFormat.sampleRate
        let start = PlaybackPositionPolicy.resumeTime(position: startAt, duration: duration)
        currentTime = start
        scheduledStartTime = start
        try schedule(from: start, autoplay: autoplay, userInitiated: userInitiated)
        updateNowPlaying()
        onPlaybackStateChanged?()
    }

    /// Puts a saved song back in the player without its audio, so the mini player
    /// survives a relaunch even when the file still lives on the Mac.
    func restore(track: MusicTrack, position: TimeInterval) {
        audioFile = nil
        audioFileURL = nil
        currentTrack = track
        clearNowPlayingArtwork(unlessAlbum: track.albumID)
        duration = max(track.duration, 0)
        currentTime = min(max(position, 0), duration)
        scheduledStartTime = currentTime
        isPlaying = false
        updateNowPlaying()
    }

    /// The song the queue is pointing at, which is the authority for queue edits.
    /// It leads `currentTrack` by the time it takes to fetch and load the audio.
    var currentQueueTrack: MusicTrack? {
        queue.indices.contains(queueIndex) ? queue[queueIndex] : nil
    }

    /// Shows `image` on the Lock Screen and in Control Center for songs from `albumID`.
    func setNowPlayingArtwork(_ image: UIImage?, albumID: String?) {
        guard currentTrack?.albumID == albumID else { return }
        nowPlayingArtwork = image.map(Self.makeNowPlayingArtwork)
        nowPlayingArtworkAlbumID = image == nil ? nil : albumID
        updateNowPlaying()
    }

    private func clearNowPlayingArtwork(unlessAlbum albumID: String) {
        guard nowPlayingArtworkAlbumID != albumID else { return }
        nowPlayingArtwork = nil
        nowPlayingArtworkAlbumID = nil
    }

    /// Redraws the cover into a plain sRGB bitmap: decoded-for-display images can fail
    /// to reach the system's media service. Nonisolated because MediaPlayer calls the
    /// request handler on its own queue.
    nonisolated private static func makeNowPlayingArtwork(from image: UIImage) -> MPMediaItemArtwork {
        let side: CGFloat = 600
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: side, height: side)
        let source = image.size
        let fill = max(side / max(source.width, 1), side / max(source.height, 1))
        let drawn = CGSize(width: source.width * fill, height: source.height * fill)
        let bitmap = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2,
                                  width: drawn.width, height: drawn.height))
        }
        return MPMediaItemArtwork(boundsSize: size) { _ in bitmap }
    }

    func setPlaybackSource(_ source: PlaybackSource) {
        playbackSource = PlaybackSource(
            title: source.title?.trimmingCharacters(in: .whitespacesAndNewlines).prettifyNilIfEmpty,
            kind: source.kind,
            contextID: source.contextID
        )
    }

    #if DEBUG
    func configurePreview(track: MusicTrack) {
        currentTrack = track
        duration = max(track.duration, 198)
        currentTime = min(46, duration)
        isPlaying = true
        queue = [track]
        queueIndex = 0
    }
    #endif

    func togglePlayback() {
        isPlaying ? pause() : resume()
    }

    func pause() {
        routeRecoveryTask?.cancel()
        shouldResumeAfterConfigurationChange = false
        // Stopping/reconfiguring an engine can deliver a scheduled completion too.
        // Invalidate it before touching the node, not after the interruption ends.
        scheduleToken = UUID()
        fadeInTask?.cancel()
        wasPlayingBeforeInterruption = false
        guard isPlaying else { return }
        refreshProgress()
        isPlaying = false
        stopProgressTimer()
        updateNowPlaying()
        // Cutting a waveform mid-cycle clicks; a 60 ms ramp is inaudible as a fade.
        pauseFadeTask?.cancel()
        pauseFadeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.rampPlayerVolume(to: 0, steps: 6, stepMilliseconds: 10)
            guard !Task.isCancelled, !self.isPlaying else { return }
            self.completePause()
        }
    }

    private func completePause() {
        pauseFadeTask = nil
        playerNode.volume = 0
        engine.mainMixerNode.outputVolume = 0
        playerNode.pause()
        engine.pause()
    }

    /// Lowers the volume ahead of a song change so the old track does not end in a
    /// click. The caller loads the next song right after.
    func fadeOutForTrackChange() async {
        guard isPlaying, engine.isRunning else { return }
        fadeInTask?.cancel()
        await rampPlayerVolume(to: 0, steps: 6, stepMilliseconds: 10)
    }

    private func rampPlayerVolume(to target: Float, steps: Int, stepMilliseconds: Int) async {
        let start = playerNode.volume
        for step in 1...max(steps, 1) {
            guard !Task.isCancelled else { return }
            playerNode.volume = start + (target - start) * Float(step) / Float(max(steps, 1))
            try? await Task.sleep(for: .milliseconds(stepMilliseconds))
        }
    }

    func resume() {
        guard let currentTrack else { return }
        guard audioFile != nil else {
            onAudioUnavailable?(currentTrack, currentTime)
            return
        }
        routeRecoveryTask?.cancel()
        shouldResumeAfterConfigurationChange = false
        let position = PlaybackPositionPolicy.resumeTime(position: currentTime, duration: duration)
        do { try schedule(from: position, autoplay: true, userInitiated: true) }
        catch { onPlaybackFailed?(error) }
    }

    func seek(to time: TimeInterval) {
        let target = min(max(time, 0), duration)
        do { try schedule(from: target, autoplay: isPlaying) }
        catch { onPlaybackFailed?(error) }
    }

    func handleForeground() {
        if !isPlaying || !engine.isRunning { graphNeedsRebuild = true }
        outputDeviceName = Self.currentOutputDeviceName()
        isOnBuiltInOutput = Self.currentOutputIsBuiltIn()
    }

    func handleBackground() {
        guard !isPlaying, !shouldResumeAfterConfigurationChange else { return }
        if pauseFadeTask != nil {
            pauseFadeTask?.cancel()
            completePause()
        }
        // Give up an idle session explicitly rather than letting suspension leave
        // an interruption-began notification with no corresponding end event.
        graphNeedsRebuild = true
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func setGain(_ value: Float, band index: Int) {
        guard equalizer.bands.indices.contains(index), gains.indices.contains(index) else { return }
        let safeValue = min(max(value, -12), 12)
        gains[index] = safeValue
        equalizer.bands[index].gain = safeValue
        let peakBoost = gains.max() ?? 0
        equalizer.globalGain = peakBoost > 0 ? -peakBoost * 0.72 : 0
        refreshEQBypass()
        eqSaveTask?.cancel()
        let values = gains
        let key = gainsKey(for: outputProfile)
        eqSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            UserDefaults.standard.set(values, forKey: key)
        }
    }

    func setSpectrumEnabled(_ enabled: Bool) {
        analyzer.setEnabled(enabled)
        if !enabled { spectrum = Array(repeating: 0, count: spectrum.count) }
    }

    func resetEQ() {
        for index in gains.indices { setGain(0, band: index) }
    }

    func advanceQueue(by offset: Int) -> MusicTrack? {
        guard !queue.isEmpty else { return nil }
        if offset > 0, repeatMode == .one { return queue[queueIndex] }
        if isShuffled, queue.count > 1 { return advanceShuffled(by: offset) }

        let proposed = queueIndex + offset
        if queue.indices.contains(proposed) {
            queueIndex = proposed
            return queue[queueIndex]
        }
        if repeatMode == .all {
            queueIndex = proposed < 0 ? queue.count - 1 : 0
            return queue[queueIndex]
        }
        return nil
    }

    /// Walks the precomputed shuffle order so every song plays once per pass and
    /// Previous returns to the song that actually played before this one.
    private func advanceShuffled(by offset: Int) -> MusicTrack? {
        if shuffleOrder.count != queue.count { rebuildShuffleOrder() }
        guard let position = shuffleOrder.firstIndex(of: queue[queueIndex].id) else {
            rebuildShuffleOrder()
            return queue[queueIndex]
        }
        let proposed = position + offset
        if shuffleOrder.indices.contains(proposed) {
            return selectShuffled(at: proposed)
        }
        guard repeatMode == .all else { return nil }
        if proposed < 0 { return selectShuffled(at: shuffleOrder.count - 1) }
        // A finished pass reshuffles, so the next lap plays a different order.
        rebuildShuffleOrder()
        return selectShuffled(at: min(1, shuffleOrder.count - 1))
    }

    private func selectShuffled(at position: Int) -> MusicTrack? {
        guard shuffleOrder.indices.contains(position),
              let index = queue.firstIndex(where: { $0.id == shuffleOrder[position] }) else {
            rebuildShuffleOrder()
            return nil
        }
        queueIndex = index
        return queue[index]
    }

    private func rebuildShuffleOrder() {
        guard isShuffled, queue.count > 1, queue.indices.contains(queueIndex) else {
            shuffleOrder = []
            return
        }
        let currentID = queue[queueIndex].id
        var rest = queue.map(\.id).filter { $0 != currentID }
        rest.shuffle()
        shuffleOrder = [currentID] + rest
    }

    func setQueue(_ tracks: [MusicTrack], currentIndex: Int) {
        queue = tracks
        queueIndex = min(max(currentIndex, 0), max(tracks.count - 1, 0))
        rebuildShuffleOrder()
        onPlaybackStateChanged?()
    }

    func playNext(_ track: MusicTrack) {
        guard currentQueueTrack?.id != track.id else { return }
        let anchorID = currentQueueTrack?.id
        queue.removeAll { $0.id == track.id }
        if let anchorID, let index = queue.firstIndex(where: { $0.id == anchorID }) {
            queueIndex = index
        }
        let insertion = min(queueIndex + 1, queue.count)
        queue.insert(track, at: insertion)
        if !shuffleOrder.isEmpty {
            shuffleOrder.removeAll { $0 == track.id }
            let position = anchorID.flatMap { shuffleOrder.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            shuffleOrder.insert(track.id, at: min(position, shuffleOrder.count))
        }
        onPlaybackStateChanged?()
    }

    func addToQueue(_ track: MusicTrack) {
        guard !queue.contains(where: { $0.id == track.id }) else { return }
        queue.append(track)
        if !shuffleOrder.isEmpty { shuffleOrder.append(track.id) }
        onPlaybackStateChanged?()
    }

    func moveQueueItems(from source: IndexSet, to destination: Int) {
        let anchorID = currentQueueTrack?.id
        queue.move(fromOffsets: source, toOffset: destination)
        if let anchorID, let index = queue.firstIndex(where: { $0.id == anchorID }) {
            queueIndex = index
        }
        onPlaybackStateChanged?()
    }

    func removeQueueItems(at offsets: IndexSet) {
        let currentID = currentQueueTrack?.id
        let safeOffsets = IndexSet(offsets.filter { queue.indices.contains($0) && queue[$0].id != currentID })
        let removedIDs = Set(safeOffsets.map { queue[$0].id })
        queue.remove(atOffsets: safeOffsets)
        shuffleOrder.removeAll { removedIDs.contains($0) }
        if let currentID, let index = queue.firstIndex(where: { $0.id == currentID }) {
            queueIndex = index
        } else {
            queueIndex = min(queueIndex, max(queue.count - 1, 0))
        }
        onPlaybackStateChanged?()
    }

    /// iPhone audio hardware runs at 48 kHz, and so do system sounds and haptics.
    /// Left unset, the session can run the hardware at a song's 44.1 kHz, and the
    /// next screenshot sound or haptic tap switches it back mid-song — the engine
    /// stops and restarts, which is heard as a burst of noise. Pinning 48 kHz keeps
    /// the hardware still; the mixer converts each song's rate instead.
    static let preferredHardwareSampleRate: Double = 48_000

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
        } catch {
            // The player retries when playback starts.
        }
        try? session.setPreferredSampleRate(Self.preferredHardwareSampleRate)
        // ~21 ms: roomy enough that a busy main thread never starves the output.
        try? session.setPreferredIOBufferDuration(1_024 / Self.preferredHardwareSampleRate)
    }

    private static var sessionDescription: String {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: "+")
        return String(format: "hw=%.0fHz io=%.1fms route=%@", session.sampleRate, session.ioBufferDuration * 1_000, outputs)
    }

    private func observeEngineConfiguration() {
        let observedEngine = engine
        engineObservation = NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange, object: observedEngine)
            .sink { [weak self, weak observedEngine] _ in
                Task { @MainActor in
                    guard let self, self.engine === observedEngine else { return }
                    self.audioEngineDidChangeConfiguration()
                }
            }
    }

    private func replaceAudioEngine() {
        engineObservation?.cancel()
        scheduleToken = UUID()
        fadeInTask?.cancel()
        pauseFadeTask?.cancel()
        pauseFadeTask = nil
        stopProgressTimer()
        isPlaying = false
        engine = AVAudioEngine()
        playerNode = AVAudioPlayerNode()
        equalizer = AVAudioUnitEQ(numberOfBands: frequencies.count)
        spectrumTapInstalled = false
        connectedFileFormat = nil
        connectedHardwareFormat = nil
        graphNeedsRebuild = true
        configureEngine()
        loadGains(for: outputProfile)
        observeEngineConfiguration()
    }

    private func audioMediaServicesWereReset() {
        AudioEventLog.shared.record("media services reset; rebuilding playback objects without autoplay")
        routeRecoveryTask?.cancel()
        shouldResumeAfterConfigurationChange = false
        wasPlayingBeforeInterruption = false
        isAudioSessionInterrupted = false
        replaceAudioEngine()
        configureAudioSession()
        if let audioFileURL { audioFile = try? AVAudioFile(forReading: audioFileURL) }
        updateNowPlaying()
    }

    private func audioRouteDidChange(_ notification: Notification) {
        let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        AudioEventLog.shared.record("route changed reason=\(raw.map(String.init) ?? "?") \(Self.sessionDescription)")
        if let raw, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable {
            pause()
        }
        outputDeviceName = Self.currentOutputDeviceName()
        isOnBuiltInOutput = Self.currentOutputIsBuiltIn()
        let profile = Self.currentOutputProfile()
        guard profile != outputProfile else { return }
        outputProfile = profile
        loadGains(for: profile)
    }

    private static func currentOutputIsBuiltIn() -> Bool {
        let builtIn: Set<AVAudioSession.Port> = [.builtInSpeaker, .builtInReceiver]
        return AVAudioSession.sharedInstance().currentRoute.outputs.allSatisfy { builtIn.contains($0.portType) }
    }

    private static func currentOutputDeviceName() -> String {
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first
        return output?.portName ?? UIDevice.current.name
    }

    private func audioEngineDidChangeConfiguration() {
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        AudioEventLog.shared.record(
            "engine configuration changed running=\(engine.isRunning) playing=\(isPlaying) "
                + "connected=\(Int(connectedHardwareFormat?.sampleRate ?? 0))Hz \(Self.sessionDescription)"
        )
        // A notification queued during session activation can arrive after we
        // already rebuilt and started the graph in the correct new format.
        if engine.isRunning, let connected = connectedHardwareFormat,
           connected.sampleRate == hardware.sampleRate, connected.channelCount == hardware.channelCount { return }
        graphNeedsRebuild = true
        guard !isAudioSessionInterrupted, audioFile != nil,
              isPlaying || shouldResumeAfterConfigurationChange else { return }
        suspendForAudioChange()
        recoverAfterAudioChange()
    }

    private func suspendForAudioChange() {
        if isPlaying { refreshProgress() }
        routeRecoveryTask?.cancel()
        fadeInTask?.cancel()
        pauseFadeTask?.cancel()
        pauseFadeTask = nil
        scheduleToken = UUID()
        // Silence both sides of the DSP chain before discarding queued buffers.
        engine.mainMixerNode.outputVolume = 0
        playerNode.volume = 0
        playerNode.stop()
        engine.stop()
        engine.reset()
        graphNeedsRebuild = true
        isPlaying = false
        stopProgressTimer()
        updateNowPlaying()
    }

    private func recoverAfterAudioChange() {
        routeRecoveryTask?.cancel()
        shouldResumeAfterConfigurationChange = true
        routeRecoveryTask = Task { @MainActor [weak self] in
            // Let the recorder release the audio route before reactivating playback.
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled, !self.isAudioSessionInterrupted,
                  self.shouldResumeAfterConfigurationChange else { return }
            self.shouldResumeAfterConfigurationChange = false
            do { try self.schedule(from: self.currentTime, autoplay: true) }
            catch { AudioEventLog.shared.record("automatic recovery failed: \(error.localizedDescription)") }
        }
    }

    private func audioSessionWasInterrupted(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            AudioEventLog.shared.record("interruption began playing=\(isPlaying)")
            isAudioSessionInterrupted = true
            wasPlayingBeforeInterruption = wasPlayingBeforeInterruption || isPlaying || shouldResumeAfterConfigurationChange
            shouldResumeAfterConfigurationChange = false
            suspendForAudioChange()
        case .ended:
            AudioEventLog.shared.record("interruption ended")
            isAudioSessionInterrupted = false
            let options = AVAudioSession.InterruptionOptions(rawValue: notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            if wasPlayingBeforeInterruption, options.contains(.shouldResume) { recoverAfterAudioChange() }
            wasPlayingBeforeInterruption = false
        @unknown default:
            break
        }
    }

    private func loadGains(for profile: EqualizerOutputProfile) {
        let defaults = UserDefaults.standard
        let stored = defaults.array(forKey: gainsKey(for: profile)) as? [NSNumber]
            ?? defaults.array(forKey: Self.eqGainsKey) as? [NSNumber]
        if let stored, stored.count == gains.count {
            gains = stored.map(\.floatValue)
        } else {
            gains = Array(repeating: 0, count: gains.count)
        }
        if equalizer.bands.count == gains.count {
            for index in gains.indices { equalizer.bands[index].gain = gains[index] }
            let peakBoost = gains.max() ?? 0
            equalizer.globalGain = peakBoost > 0 ? -peakBoost * 0.72 : 0
        }
        refreshEQBypass()
    }

    private func refreshEQBypass() {
        equalizer.bypass = !isEQEnabled || gains.allSatisfy { abs($0) < 0.01 }
    }

    private func gainsKey(for profile: EqualizerOutputProfile) -> String {
        "\(Self.eqGainsKey).\(profile.rawValue)"
    }

    private static func currentOutputProfile() -> EqualizerOutputProfile {
        let headphonePorts: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { headphonePorts.contains($0.portType) }
            ? .headphones
            : .speakers
    }

    private func configureEngine() {
        engine.attach(playerNode)
        engine.attach(equalizer)

        for (index, frequency) in frequencies.enumerated() {
            let band = equalizer.bands[index]
            band.filterType = .parametric
            band.frequency = frequency
            band.bandwidth = 1
            band.gain = gains[index]
            band.bypass = false
        }
        refreshEQBypass()

    }

    /// The format the hardware actually runs in. (The output node's *input* format
    /// is only whatever we last connected to it, so comparing against that never
    /// noticed a change.)
    private var hardwareOutputFormat: AVAudioFormat {
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else { return engine.outputNode.inputFormat(forBus: 0) }
        return AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channels: min(hardware.channelCount, 2))
            ?? hardware
    }

    private func rebuildAudioGraph(for file: AVAudioFile) throws {
        let current = hardwareOutputFormat
        guard graphNeedsRebuild || connectedFileFormat != file.processingFormat
            || connectedHardwareFormat?.sampleRate != current.sampleRate
            || connectedHardwareFormat?.channelCount != current.channelCount else { return }
        AudioEventLog.shared.record(
            "rebuilding graph file=\(Int(file.processingFormat.sampleRate))Hz/\(file.processingFormat.channelCount)ch \(Self.sessionDescription)"
        )
        engine.stop()
        engine.reset()
        if spectrumTapInstalled {
            engine.mainMixerNode.removeTap(onBus: 0)
            spectrumTapInstalled = false
        }
        let hardwareFormat = hardwareOutputFormat
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            throw NSError(domain: "dev.prettify.audio", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The audio output isn't ready yet."])
        }
        engine.disconnectNodeOutput(playerNode)
        engine.disconnectNodeOutput(equalizer)
        engine.disconnectNodeOutput(engine.mainMixerNode)
        // The file's PCM format is stable; only the mixer converts to the current
        // hardware format, which may change when another app records audio.
        engine.connect(playerNode, to: equalizer, format: file.processingFormat)
        engine.connect(equalizer, to: engine.mainMixerNode, format: file.processingFormat)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: hardwareFormat)
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1_024, format: nil) { [weak analyzer] buffer, _ in
            analyzer?.consume(buffer)
        }
        spectrumTapInstalled = true
        connectedFileFormat = file.processingFormat
        connectedHardwareFormat = hardwareFormat
        graphNeedsRebuild = false
    }

    private func schedule(from time: TimeInterval, autoplay: Bool, userInitiated: Bool = false, allowRecovery: Bool = true) throws {
        guard let audioFile else {
            throw NSError(domain: "dev.prettify.audio", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "The audio file is unavailable. Select the song again to reload it."])
        }
        stopProgressTimer()
        let token = UUID()
        scheduleToken = token
        fadeInTask?.cancel()
        pauseFadeTask?.cancel()
        pauseFadeTask = nil
        engine.mainMixerNode.outputVolume = 0
        playerNode.volume = 0
        playerNode.stop()
        let sampleRate = audioFile.processingFormat.sampleRate
        let startingFrame = AVAudioFramePosition(time * sampleRate)
        let remaining = max(audioFile.length - startingFrame, 0)
        let frameCount = AVAudioFrameCount(min(remaining, AVAudioFramePosition(UInt32.max)))
        scheduledStartTime = time
        currentTime = time
        guard frameCount > 0 else {
            finishIfCurrent(token)
            return
        }

        var activatedSession = false
        do {
            if PlaybackActivationPolicy.shouldActivate(autoplay: autoplay,
                isInterrupted: isAudioSessionInterrupted, userInitiated: userInitiated) {
                let session = AVAudioSession.sharedInstance()
                if session.category != .playback || session.mode != .default {
                    try session.setCategory(.playback, mode: .default)
                }
                if session.preferredSampleRate != Self.preferredHardwareSampleRate {
                    try? session.setPreferredSampleRate(Self.preferredHardwareSampleRate)
                }
                try session.setActive(true)
                activatedSession = true
                if session.sampleRate != lastLoggedHardwareRate {
                    lastLoggedHardwareRate = session.sampleRate
                    AudioEventLog.shared.record("session active \(Self.sessionDescription)")
                }
                // Only successful activation clears the interruption state. A user
                // pressing Play may recover even if iOS never sent interruption-ended.
                isAudioSessionInterrupted = false
                wasPlayingBeforeInterruption = false
                try rebuildAudioGraph(for: audioFile)
                playerNode.scheduleSegment(audioFile, startingFrame: startingFrame, frameCount: frameCount,
                    at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    Task { @MainActor in self?.finishIfCurrent(token) }
                }
                if !engine.isRunning {
                    engine.prepare()
                    try engine.start()
                }
                playerNode.play()
                isPlaying = true
                startProgressTimer()
                engine.mainMixerNode.outputVolume = 1
                fadeInTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(40))
                    for step in 1...8 {
                        guard let self, !Task.isCancelled, self.scheduleToken == token,
                              self.isPlaying, !self.isAudioSessionInterrupted else { return }
                        self.playerNode.volume = Float(step) / 8
                        try? await Task.sleep(for: .milliseconds(20))
                    }
                }
            } else {
                engine.pause()
                isPlaying = false
            }
        } catch {
            let failure = error as NSError
            AudioEventLog.shared.record("failed to start playback \(failure.domain)/\(failure.code): \(failure.localizedDescription)")
            isPlaying = false
            graphNeedsRebuild = true
            stopProgressTimer()
            if activatedSession, allowRecovery {
                // Once only: replace a stale graph after a long suspension or a
                // system audio reset, keeping the queue and exact requested position.
                engine.mainMixerNode.outputVolume = 0
                playerNode.stop()
                engine.stop()
                replaceAudioEngine()
                try schedule(from: time, autoplay: autoplay, userInitiated: userInitiated, allowRecovery: false)
                return
            }
            updateNowPlaying()
            throw error
        }
        updateNowPlaying()
    }

    private func finishIfCurrent(_ token: UUID) {
        guard scheduleToken == token else { return }
        refreshProgress()
        guard PlaybackCompletionPolicy.shouldAdvance(
            isPlaying: isPlaying, isInterrupted: isAudioSessionInterrupted,
            position: currentTime, duration: duration
        ) else { return }
        scheduleToken = UUID()
        currentTime = duration
        isPlaying = false
        engine.pause()
        stopProgressTimer()
        updateNowPlaying()
        onTrackFinished?()
    }

    private func refreshProgress() {
        guard let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
              playerTime.sampleRate > 0 else { return }
        let elapsed = Double(playerTime.sampleTime) / playerTime.sampleRate
        currentTime = min(scheduledStartTime + elapsed, duration)
        // The Lock Screen extrapolates from the rate set at play, seek and pause.
        // Rewriting the info on every tick makes it drop and refetch the artwork.
    }

    private func startProgressTimer() {
        guard progressTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshProgress() }
        }
        progressTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func configureRemoteCommands() {
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayback() }
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onNextRequested?() }
            return .success
        }
        commands.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onPreviousRequested?() }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistNames.joined(separator: ", "),
            MPMediaItemPropertyAlbumTitle: track.albumTitle,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if queue.indices.contains(queueIndex) {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = queueIndex
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
        }
        if let nowPlayingArtwork {
            info[MPMediaItemPropertyArtwork] = nowPlayingArtwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

enum RepeatMode: String, Codable, CaseIterable {
    case off
    case all
    case one

    var icon: String {
        switch self {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    mutating func advance() {
        switch self {
        case .off: self = .all
        case .all: self = .one
        case .one: self = .off
        }
    }
}

enum EqualizerOutputProfile: String, CaseIterable {
    case speakers
    case headphones

    var displayName: String {
        switch self {
        case .speakers: return "Speakers"
        case .headphones: return "Headphones"
        }
    }
}

private final class SpectrumAnalyzer {
    var onSpectrum: (([Float]) -> Void)?
    private let queue = DispatchQueue(label: "dev.prettify.spectrum", qos: .userInitiated)
    private let busyLock = NSLock()
    private var busy = false
    private var enabled = false
    private var tapCount = 0
    private let barCount = 40

    func setEnabled(_ value: Bool) {
        busyLock.lock()
        enabled = value
        busyLock.unlock()
    }

    func consume(_ buffer: AVAudioPCMBuffer) {
        // The audio render callback must never wait for a UI/analysis lock.
        guard busyLock.try() else { return }
        guard enabled, !busy else {
            busyLock.unlock()
            return
        }
        tapCount += 1
        guard tapCount.isMultiple(of: 4) else {
            busyLock.unlock()
            return
        }
        busy = true
        busyLock.unlock()
        guard let channel = buffer.floatChannelData?[0] else {
            busyLock.lock()
            busy = false
            busyLock.unlock()
            return
        }
        let frameCount = min(Int(buffer.frameLength), 1_024)
        let samples = Array(UnsafeBufferPointer(start: channel, count: frameCount))
        let sampleRate = Float(buffer.format.sampleRate)

        queue.async { [weak self] in
            guard let self else { return }
            let values = self.goertzelSpectrum(samples: samples, sampleRate: sampleRate)
            DispatchQueue.main.async {
                self.onSpectrum?(values)
                self.busyLock.lock()
                self.busy = false
                self.busyLock.unlock()
            }
        }
    }

    private func goertzelSpectrum(samples: [Float], sampleRate: Float) -> [Float] {
        guard !samples.isEmpty, sampleRate > 0 else { return Array(repeating: 0, count: barCount) }
        let low = log(35.0 as Float)
        let high = log(min(18_000, sampleRate * 0.46))

        return (0..<barCount).map { index in
            let position = Float(index) / Float(max(barCount - 1, 1))
            let frequency = exp(low + (high - low) * position)
            let omega = 2 * Float.pi * frequency / sampleRate
            let coefficient = 2 * cos(omega)
            var previous: Float = 0
            var previous2: Float = 0
            for sample in samples {
                let next = sample + coefficient * previous - previous2
                previous2 = previous
                previous = next
            }
            let power = max(previous2 * previous2 + previous * previous - coefficient * previous * previous2, 0)
            let magnitude = sqrt(power) / Float(samples.count)
            let decibels = 20 * log10(max(magnitude, 0.000_001))
            return min(max((decibels + 58) / 58, 0), 1)
        }
    }
}

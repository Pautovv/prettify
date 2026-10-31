import XCTest
import AVFAudio

@MainActor
final class AudioPlayerRecoveryTests: XCTestCase {
    private func fixture() throws -> (MusicTrack, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("playback-\(UUID().uuidString).wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        do {
            let output = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 176_400))
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<Int(format.channelCount) {
                buffer.floatChannelData?[channel].initialize(repeating: 0, count: Int(buffer.frameLength))
            }
            try output.write(from: buffer)
        }
        let track = MusicTrack(id: UUID().uuidString, title: "Recovery test", artistNames: ["Test"],
            albumID: "test", albumTitle: "Test", albumArtist: "Test", year: nil, genre: nil,
            trackNumber: 1, discNumber: 1, duration: 4, fileExtension: "wav",
            hasArtwork: false, hasLyrics: false, hasSyncedLyrics: false)
        return (track, url)
    }

    private func interrupt(_ player: AudioPlayer) async {
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        try? await Task.sleep(for: .milliseconds(80))
    }

    func testRealEngineResumesWithoutAnInterruptionEndedNotification() async throws {
        let (track, url) = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        defer { player.pause() }
        var completions = 0
        player.onTrackFinished = { completions += 1 }
        try player.load(track: track, url: url, autoplay: true)
        player.seek(to: 1)
        player.pause()
        player.handleBackground()
        await interrupt(player)
        player.handleForeground()
        XCTAssertFalse(player.isPlaying)
        player.resume()
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.currentTrack?.id, track.id)
        XCTAssertEqual(player.currentTime, 1, accuracy: 0.15)
        XCTAssertEqual(completions, 0)
    }

    func testRealEngineCanLoadAnotherSongAfterAnUnfinishedInterruption() async throws {
        let (track, url) = try fixture()
        let (secondTrack, secondURL) = try fixture()
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: secondURL)
        }
        let player = AudioPlayer()
        defer { player.pause() }
        try player.load(track: track, url: url, autoplay: true)
        await interrupt(player)
        try player.load(track: secondTrack, url: secondURL, autoplay: true, userInitiated: true)
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.currentTrack?.id, secondTrack.id)
    }

    func testRealEngineDoesNotAutomaticallyResumeOverRecording() async throws {
        let (track, url) = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        defer { player.pause() }
        try player.load(track: track, url: url, autoplay: true)
        await interrupt(player)
        try player.load(track: track, url: url, autoplay: true, userInitiated: false)
        XCTAssertFalse(player.isPlaying)
    }

    func testRealEngineRebuildsAfterMediaServicesResetWithoutAutoplay() async throws {
        let (track, url) = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        defer { player.pause() }
        try player.load(track: track, url: url, autoplay: true)
        player.seek(to: 1)
        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.currentTrack?.id, track.id)
        player.resume()
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.currentTime, 1, accuracy: 0.15)
    }

    func testRealEngineRestartsAtZeroAfterSongFinished() async throws {
        let (track, url) = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        defer { player.pause() }
        try player.load(track: track, url: url, autoplay: true)
        player.seek(to: player.duration)
        XCTAssertFalse(player.isPlaying)
        player.resume()
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.currentTime, 0, accuracy: 0.1)
    }
}

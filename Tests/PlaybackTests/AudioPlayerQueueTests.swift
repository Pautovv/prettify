import AVFAudio
import MediaPlayer
import UIKit
import XCTest

@MainActor
final class AudioPlayerQueueTests: XCTestCase {
    private func track(_ id: String) -> MusicTrack {
        MusicTrack(id: id, title: id, artistNames: ["Test"], albumID: "album", albumTitle: "Album",
            albumArtist: "Test", year: nil, genre: nil, trackNumber: 1, discNumber: 1, duration: 10,
            fileExtension: "wav", hasArtwork: false, hasLyrics: false, hasSyncedLyrics: false)
    }

    private func queue(_ count: Int) -> [MusicTrack] {
        (0..<count).map { track("t\($0)") }
    }

    func testLinearOrderWalksTheQueueAndStopsAtTheEnd() {
        let player = AudioPlayer()
        let tracks = queue(3)
        player.setQueue(tracks, currentIndex: 0)
        XCTAssertEqual(player.advanceQueue(by: 1)?.id, "t1")
        XCTAssertEqual(player.advanceQueue(by: 1)?.id, "t2")
        XCTAssertNil(player.advanceQueue(by: 1))
    }

    func testRepeatAllWrapsInBothDirections() {
        let player = AudioPlayer()
        player.setQueue(queue(3), currentIndex: 0)
        player.repeatMode = .all
        XCTAssertEqual(player.advanceQueue(by: -1)?.id, "t2")
        XCTAssertEqual(player.advanceQueue(by: 1)?.id, "t0")
    }

    func testShufflePlaysEverySongExactlyOncePerPass() {
        let player = AudioPlayer()
        let tracks = queue(12)
        player.setQueue(tracks, currentIndex: 0)
        player.isShuffled = true

        var played = ["t0"]
        for _ in 1..<tracks.count {
            let next = player.advanceQueue(by: 1)
            XCTAssertNotNil(next)
            played.append(next?.id ?? "")
        }
        XCTAssertEqual(Set(played), Set(tracks.map(\.id)), "every song should play once")
        XCTAssertEqual(played.count, Set(played).count, "no song should repeat within a pass")
        XCTAssertNil(player.advanceQueue(by: 1), "the pass ends when repeat is off")
    }

    func testShuffleStartsFromTheSongTheUserPicked() {
        let player = AudioPlayer()
        player.setQueue(queue(8), currentIndex: 5)
        player.isShuffled = true
        XCTAssertEqual(player.currentQueueTrack?.id, "t5")
        XCTAssertNotEqual(player.advanceQueue(by: 1)?.id, "t5")
    }

    func testShufflePreviousReturnsToTheSongThatJustPlayed() {
        let player = AudioPlayer()
        player.setQueue(queue(10), currentIndex: 0)
        player.isShuffled = true
        let second = player.advanceQueue(by: 1)?.id
        let third = player.advanceQueue(by: 1)?.id
        XCTAssertNotNil(third)
        XCTAssertEqual(player.advanceQueue(by: -1)?.id, second)
        XCTAssertEqual(player.advanceQueue(by: -1)?.id, "t0")
    }

    func testShuffleWithRepeatAllStartsANewPass() {
        let player = AudioPlayer()
        let tracks = queue(5)
        player.setQueue(tracks, currentIndex: 0)
        player.isShuffled = true
        player.repeatMode = .all
        for _ in 1..<tracks.count { _ = player.advanceQueue(by: 1) }
        XCTAssertNotNil(player.advanceQueue(by: 1), "repeat all keeps going past the end of a pass")
    }

    func testTurningShuffleOffResumesTheOriginalOrder() {
        let player = AudioPlayer()
        let tracks = queue(6)
        player.setQueue(tracks, currentIndex: 0)
        player.isShuffled = true
        _ = player.advanceQueue(by: 1)
        player.isShuffled = false
        let index = try! XCTUnwrap(Int(XCTUnwrap(player.currentQueueTrack?.id).dropFirst()))
        let expected = index + 1 < tracks.count ? "t\(index + 1)" : nil
        XCTAssertEqual(player.advanceQueue(by: 1)?.id, expected)
    }

    func testPlayNextIsPlayedNextEvenWhileShuffled() {
        let player = AudioPlayer()
        var tracks = queue(8)
        player.setQueue(tracks, currentIndex: 0)
        player.isShuffled = true
        let jumper = track("jumper")
        tracks.append(jumper)
        player.playNext(jumper)
        XCTAssertEqual(player.advanceQueue(by: 1)?.id, "jumper")
    }

    func testNowPlayingChangesAreReportedForTheSongAndPlayState() throws {
        let player = AudioPlayer()
        var notifications = 0
        player.onNowPlayingChanged = { notifications += 1 }

        let url = try silentAudioFile()
        defer {
            player.pause()
            try? FileManager.default.removeItem(at: url)
        }

        try player.load(track: track("mirrored"), url: url, autoplay: true, userInitiated: true)
        XCTAssertGreaterThan(notifications, 0, "starting a song must be reported")
        XCTAssertEqual(player.currentTrack?.id, "mirrored")
        XCTAssertTrue(player.isPlaying)

        let afterLoad = notifications
        player.pause()
        XCTAssertFalse(player.isPlaying)
        XCTAssertGreaterThan(notifications, afterLoad, "pausing must be reported")

        let afterPause = notifications
        player.seek(to: 0.4)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(notifications, afterPause, "seeking while paused must not be reported")
    }

    func testRestoringASongWithoutItsAudioKeepsItOnScreenAndFetchesOnPlay() {
        let player = AudioPlayer()
        var requested: (track: MusicTrack, position: TimeInterval)?
        player.onAudioUnavailable = { requested = ($0, $1) }

        player.restore(track: track("saved"), position: 7)
        XCTAssertEqual(player.currentTrack?.id, "saved", "the mini player needs a song to show")
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.currentTime, 7, accuracy: 0.01)

        player.resume()
        XCTAssertEqual(requested?.track.id, "saved")
        XCTAssertEqual(requested?.position ?? 0, 7, accuracy: 0.01)
        XCTAssertFalse(player.isPlaying, "playback waits for the audio to arrive")
    }

    func testLoadingWithAStartPositionResumesThere() throws {
        let url = try silentAudioFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        defer { player.pause() }
        try player.load(track: track("resumed"), url: url, autoplay: false, startAt: 1.2)
        XCTAssertEqual(player.currentTime, 1.2, accuracy: 0.05)
    }

    func testTheSessionHoldsTheHardwareAtItsNativeRate() throws {
        let url = try silentAudioFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        defer { player.pause() }
        // A 44.1 kHz song must not pull the hardware away from 48 kHz, or the next
        // system sound switches it back mid-song.
        try player.load(track: track("rate"), url: url, autoplay: true, userInitiated: true)
        XCTAssertEqual(AVAudioSession.sharedInstance().preferredSampleRate, AudioPlayer.preferredHardwareSampleRate)
        XCTAssertTrue(player.isPlaying)
        XCTAssertFalse(AudioEventLog.shared.recentLines().isEmpty, "activation is recorded for diagnosis")
    }

    func testResumingDuringThePauseFadeKeepsPlaying() async throws {
        let url = try silentAudioFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        defer { player.pause() }
        try player.load(track: track("fade"), url: url, autoplay: true, userInitiated: true)
        XCTAssertTrue(player.isPlaying)

        player.pause()
        XCTAssertFalse(player.isPlaying, "the UI flips to paused at once, while the audio fades")
        player.resume()
        XCTAssertTrue(player.isPlaying)

        // Longer than the fade: a stale pause must not land on the resumed song.
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(player.isPlaying)
    }

    func testTheCoverStaysOnTheLockScreenAcrossStateChanges() throws {
        let url = try silentAudioFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        defer { player.pause() }
        let first = track("cover")
        try player.load(track: first, url: url, autoplay: false)

        let cover = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.systemPink.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        player.setNowPlayingArtwork(cover, albumID: "someone-else")
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork],
                     "a cover for another album must be ignored")

        player.setNowPlayingArtwork(cover, albumID: first.albumID)
        let artwork = try XCTUnwrap(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
        XCTAssertNotNil(artwork.image(at: CGSize(width: 100, height: 100)))

        player.seek(to: 0.5)
        XCTAssertNotNil(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork],
                        "seeking rewrites the info but must keep the cover")

        // The next song from the same album keeps the cover until a new one arrives.
        try player.load(track: track("cover-2"), url: url, autoplay: false)
        XCTAssertNotNil(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork])

        var other = track("elsewhere")
        other.albumID = "another-album"
        try player.load(track: other, url: url, autoplay: false)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork],
                     "another album's song must not show the previous cover")
    }

    /// Two seconds of silence, closed before it is read back.
    private func silentAudioFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mirror-\(UUID().uuidString).wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88_200))
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<Int(format.channelCount) {
                buffer.floatChannelData?[channel].initialize(repeating: 0, count: Int(buffer.frameLength))
            }
            try file.write(from: buffer)
        }
        return url
    }

    func testRepeatOneStaysOnTheSameSong() {
        let player = AudioPlayer()
        player.setQueue(queue(4), currentIndex: 1)
        player.repeatMode = .one
        XCTAssertEqual(player.advanceQueue(by: 1)?.id, "t1")
        XCTAssertEqual(player.advanceQueue(by: 1)?.id, "t1")
    }

    func testRemovingQueueItemsKeepsShuffleConsistent() {
        let player = AudioPlayer()
        player.setQueue(queue(6), currentIndex: 0)
        player.isShuffled = true
        player.removeQueueItems(at: IndexSet([3, 4]))
        var seen: Set<String> = [player.currentQueueTrack?.id ?? ""]
        while let next = player.advanceQueue(by: 1) {
            XCTAssertTrue(seen.insert(next.id).inserted, "\(next.id) played twice")
        }
        XCTAssertEqual(seen.count, player.queue.count)
    }
}

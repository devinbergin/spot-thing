import CoreGraphics
import Foundation
import Testing

@Suite struct PlaybackTests {
    let account = SpotifyAccount(session: Session(store: FakeStore()))

    private func read(_ json: String) throws -> Playback? { try PlayerReply(Data(json.utf8)).playback }

    @Test func readsATrack() throws {
        #expect(try read(trackReply) == Playback(
            playing: true, shuffle: true, repeatMode: .track, position: 1, duration: 200,
            uri: "spotify:track:1", title: "Fade Away", titleURL: URL(string: "https://s/t"),
            artist: "Logic, Guest", artistURL: URL(string: "https://s/a"),
            album: "The Incredible True Story", albumURL: URL(string: "https://s/al"),
            artURL: URL(string: "https://i/big")))
    }

    @Test func readsAPodcastEpisode() throws {
        let episode = try #require(try read("""
            {"is_playing":true,"item":{"type":"episode","uri":"spotify:episode:1","name":"Ep 1","duration_ms":5,"images":[],
            "show":{"name":"The Show","images":[{"url":"https://i/cover"}],"external_urls":{"spotify":"https://s/s"}}}}
            """))
        #expect(episode.artist == "The Show")
        #expect(episode.albumURL == URL(string: "https://s/s"))
        #expect(episode.artURL == URL(string: "https://i/cover"))
    }

    @Test func copesWithGapsAdvertsAndLocalFiles() throws {
        #expect(try read(#"{"is_playing":true,"item":null}"#) == nil)
        #expect(try read(#"{"currently_playing_type":"ad","item":null}"#)?.title == "Advertisement")
        let local = try #require(try read("""
            {"item":{"type":"track","is_local":true,"uri":"spotify:local:x","name":"Demo","external_urls":{},
            "artists":[{"name":"Me","external_urls":{}}],"album":{"name":"","images":[],"external_urls":{}}}}
            """))
        #expect(local.uri == nil && local.artURL == nil && local.titleURL == nil)
        #expect(local.artist == "Me")
    }

    @Test func readsTheSpotifyApp() {
        var track = AppTrack(
            playing: true, position: 61.5, shuffle: true, repeats: true,
            uri: "spotify:track:4QRWA5UqYU1st9aO0UfxOj", title: "Fade Away", artist: "Logic",
            album: "Album", milliseconds: 200_000, art: "http://i.scdn.co/image/1")
        let page = URL(string: "spotify:track:4QRWA5UqYU1st9aO0UfxOj")
        #expect(track.playback == Playback(
            playing: true, shuffle: true, repeatMode: .context, position: 61.5, duration: 200,
            title: "Fade Away", titleURL: page, artist: "Logic", album: "Album", albumURL: page,
            artURL: URL(string: "https://i.scdn.co/image/1")))
        for uri in ["spotify:ad:1", "spotify:local:Me:Album:Song:120", "", nil] {
            track.uri = uri
            #expect(track.playback.titleURL == nil)
        }
        track.art = ""
        #expect(track.playback.artURL == nil)
    }

    @Test func recognisesWhyTheSpotifyAppRefused() {
        #expect(SpotifyApp.problem(-1743, "") == .denied)
        #expect(SpotifyApp.problem(-600, "") == .closed)
        #expect(SpotifyApp.problem(-1712, "slow") == .failed("slow"))
    }

    @Test func movesProgressOnBetweenChecks() {
        var playback = Playback(playing: true, position: 1, duration: 3)
        #expect(playback.position(after: 0.5) == 1.5)
        #expect(playback.position(after: 9) == 3)
        playback.playing = false
        #expect(playback.position(after: 9) == 1)
    }

    @Test func checksSoonerAtTheEndOfATrack() {
        var playback = Playback(playing: true, position: 0, duration: 200)
        let app = SpotifyApp()
        #expect(account.pollDelay(playback) == 5 && app.pollDelay(playback) == 2)
        playback.position = 200
        #expect(account.pollDelay(playback) == 1 && app.pollDelay(playback) == 0.5)
        #expect(account.pollDelay(nil) == 10 && app.pollDelay(nil) == 3)
    }

    @Test func cyclesRepeatModes() {
        #expect(RepeatMode.off.next(in: account.repeatModes) == .context)
        #expect(RepeatMode.context.next(in: account.repeatModes) == .track)
        #expect(RepeatMode.track.next(in: account.repeatModes) == .off)
        #expect(RepeatMode.context.next(in: SpotifyApp().repeatModes) == .off)
    }

    @Test func averagesAlbumArt() throws {
        let context = try #require(CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let colour = try #require(averageColour(of: context.makeImage()!))
        #expect(colour.red > 0.99 && colour.green < 0.01 && abs(colour.blue - 0.2) < 0.01)
    }

    @Test func keepsWhiteTextReadableOnPaleCovers() {
        let pale = [RGB(red: 1, green: 1, blue: 1), RGB(red: 0.9, green: 0.89, blue: 0.895), RGB(red: 1, green: 0.9, blue: 0.1)]
        for colour in pale {
            #expect(1.05 / (colour.luminance + 0.05) < 4.5)
            #expect(1.05 / (colour.behindWhiteText.luminance + 0.05) > 4.49)
        }
        // Still yellow.
        let yellow = pale[2].behindWhiteText
        #expect(yellow.red > yellow.green && yellow.green > yellow.blue * 3)
    }

    @Test func leavesDarkCoversAlone() {
        for colour in [RGB.standard, RGB(red: 0, green: 0, blue: 0), RGB(red: 0.58, green: 0.36, blue: 0.17)] {
            #expect(colour.behindWhiteText == colour)
        }
    }
}

<div align="center">
  <img src="images/logo.png" alt="" width="120">

  # spot-thing

  A small Spotify player for your Mac.

  [Download](https://github.com/devinbergin/spot-thing/releases/latest) · [Report a bug](https://github.com/devinbergin/spot-thing/issues/new) · [Buy me a coffee](https://www.buymeacoffee.com/devinbergin)

  <img src="images/player.png" alt="spot-thing showing a song's artwork, title and artist above the playback buttons" width="560">
</div>

## About

I built spot-thing to be the Spotify mini player I always wanted on my desktop. I tried several and none really hit the mark. Then I saw the release of Car Thing, and it looked like the perfect design for a mini player.

It stays on top of your other windows, takes its colour from the album art, and controls whatever Spotify is playing.

Version 2.0 is a native Mac app, rebuilt in Swift. The earlier versions were an Electron app for Windows.

> [!WARNING]
> **Version 1.3 for Windows is no longer supported.** You can still download [v1.3.0](https://github.com/devinbergin/spot-thing/releases/tag/v1.3.0), but it won't get bug fixes or security updates, and it may stop working when Spotify changes something. Version 2.0 only runs on Macs.

## Getting started

You need macOS 14 or later, on Apple silicon or Intel, and the [Spotify app](https://www.spotify.com/download/mac/).

1. Open spot-thing and choose **Get started**.
2. When your Mac asks if spot-thing can control Spotify, choose **Allow**.
3. Play something in Spotify.

<p align="center"><img src="images/welcome.png" alt="The welcome screen, with a Get started button" width="460"></p>

That's it: there's no login. If you chose **Don't Allow**, you can change it in System Settings > Privacy & Security > Automation.

### Connecting a Spotify account (optional)

This adds the heart button, "repeat one" and control of playback on your other devices. It needs Spotify Premium and a Spotify developer app of your own:

1. In the [Spotify dashboard](https://developer.spotify.com/dashboard), create an app and tick **Web API**.
2. Add this redirect URI: `http://127.0.0.1:8888/callback`
3. In spot-thing, open the menu at the top left and choose **Connect a Spotify account**.
4. Paste in your app's Client ID. The Client Secret isn't needed.

Your login is kept in the Mac's Keychain.

## Development

Open `spot-thing.xcodeproj` in Xcode and press Run (⌘R) or Test (⌘U). There are no packages to install.

By default, builds are signed for your own Mac only. macOS may then ask for Spotify permission again after each build. To avoid that, sign with your own Apple account: see `Signing.xcconfig`.

`Core` has no interface code, so the tests can use it without opening the app.

| File | Job |
|---|---|
| `Core/Player.swift` | What the window shows, what its buttons do and when to check Spotify |
| `Core/Playback.swift` | What's playing, and what any source of playback must offer |
| `Core/SpotifyApp.swift` | The Spotify app on this Mac |
| `Core/SpotifyAccount.swift` | Spotify Web API calls |
| `Core/Session.swift` | Login and access tokens |
| `Core/LoginListener.swift` | Catches Spotify's login redirect |
| `Core/TokenStore.swift` | Stores the login in the Keychain |
| `Core/ArtworkColour.swift` | Picks the colour from the album art |
| `App/SpotThingApp.swift` | Starts the app |
| `App/ContentView.swift` | Title bar, menu and messages |
| `App/PlayerView.swift` | The player |
| `App/MessageScreen.swift` | Welcome, login and "nothing playing" screens |
| `App/WindowSetup.swift` | Keeps the window on top and draggable |

### Release

You need a paid Apple Developer account. Set up once:

1. Create `Local.xcconfig` with your team ID, as `Signing.xcconfig` explains.
2. In Xcode > Settings > Accounts > Manage Certificates, add a **Developer ID Application** certificate.
3. Save a login for Apple's notarization service. It asks for your Apple ID and an [app-specific password](https://support.apple.com/102654):

   ```sh
   xcrun notarytool store-credentials spot-thing --team-id <your team ID>
   ```

Then, for each release, raise `MARKETING_VERSION` in Xcode and run:

```sh
./scripts/release.sh
```

It tests, builds, signs and notarizes the app, and leaves a zip in `build/release` to attach to a GitHub release.

## Credits

Made by Devin Bergin. The code is public domain under [CC0 1.0](LICENSE.md). The [Montserrat](https://github.com/JulietaUla/Montserrat) font is under the SIL Open Font License. spot-thing isn't made or endorsed by Spotify.

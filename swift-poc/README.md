# spot-thing in Swift (proof of concept)

The spot-thing player rebuilt as a native Mac app with SwiftUI. It uses only what comes with macOS, with no other packages. It needs macOS 14 or later, on Apple silicon or Intel. The original app in the folder above is unchanged.

## Connecting to Spotify

**There is nothing to set up.** spot-thing controls the Spotify app on the same Mac. macOS asks once whether to allow it.

**Connecting an account** (menu > Connect a Spotify account) adds the heart button, "repeat one" and playback on other devices. It needs your own Spotify developer app:

1. Open your app in the [Spotify dashboard](https://developer.spotify.com/dashboard) and go to Settings.
2. Add `http://127.0.0.1:8888/callback` as a redirect URI. Spotify no longer accepts `localhost`.
3. Copy the Client ID into spot-thing. The Client Secret isn't needed.

## Run it

Open `spot-thing.xcodeproj` in Xcode and press Run (⌘R), or Test (⌘U). From a terminal in this folder:

```sh
xcodebuild -scheme spot-thing -configuration Release -derivedDataPath build -destination 'generic/platform=macOS' build
```

```sh
xcodebuild -scheme spot-thing -derivedDataPath build -destination 'platform=macOS' test
```

The built app is `build/Build/Products/Release/spot-thing.app`. It is signed to run on this Mac only, so macOS may ask for permission again after each build. Sharing it needs an Apple Developer account.

## How it fits together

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

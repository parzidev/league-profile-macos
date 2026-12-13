# League Profile for macOS

A SwiftUI app for customizing your League of Legends profile through the local League client.

## Install

Requires an Apple Silicon Mac and macOS 14 or later. The app interface is in Turkish.

1. Download `League-Profile-macOS-arm64.zip` from the [latest release](https://github.com/parzidev/league-profile-macos/releases/latest).
2. Unzip it and move `League Profile.app` to Applications.
3. Open the League of Legends client, sign in, then launch League Profile.

The release is ad hoc signed and has no Apple notarization. If macOS blocks the first launch, see [Apple’s instructions for opening an app from an unidentified developer](https://support.apple.com/en-us/102445).

## Features

- Browse champion art and set your profile background.
- Search summoner icons by name or ID, filter to owned icons, and browse classic Chibi icons.
- Edit your status message, set your presence to online or away, and change the rank shown on the chat card.
- Choose up to three challenge tokens and repeat a token across all three slots.
- Set titles, owned banners, profile crests, level borders, and Clash flags. Preview locked banners.
- Choose the Eternals featured for each champion.

## Build from source

Install Xcode or its command-line tools with Swift 5.9 or later. Run the build script from the repository root.

```bash
./build-app.sh
```

The build creates `dist/League Profile.app`. Run `swift test` to run the tests.

## Windows

The releases in this repository are for macOS. For Windows, see [MManoah’s League Profile Tool](https://github.com/MManoah/league-profile-tool). That project is distributed separately, and its README says it is no longer maintained.

## Disclaimer

League Profile for macOS is an independent project. Riot Games is unaffiliated with it and does not endorse, certify, or support it. League of Legends, Riot Games, and associated marks and game assets belong to their respective rights holders. The app uses the [League Client API](https://developer.riotgames.com/docs/lol#league-client-api), which Riot does not officially support for third-party apps.

Use this app at your own risk. To the extent permitted by applicable law, neither this project’s maintainer nor Riot Games accepts responsibility for account warnings, restrictions, suspensions, bans, or other harm arising from its use.

The linked Windows project and its downloads are separate from this repository. This project’s maintainer does not control or guarantee the safety of its current or future builds, and accepts no responsibility for malware, data loss, or other harm from downloading or running them, to the extent permitted by applicable law.

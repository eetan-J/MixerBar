# MixerBar

**Every Mac app gets its own volume.** MixerBar is a menu bar volume mixer for macOS: turn your music down during a call, mute one noisy app, or boost a quiet video to 150%, without touching anything else.

**[Download MixerBar](https://eetan-j.github.io/MixerBar/MixerBar.zip)** · [Website](https://eetan-j.github.io/MixerBar/) · Requires macOS 14.2 or later

![MixerBar icon](docs/icon.png)

## Features
- A slider and mute button for every app that's playing sound
- Boost quiet apps up to 150%
- Remembers each app's level, even after switching to headphones or AirPods
- No audio driver to install: uses Apple's Core Audio process taps (macOS 14.2+)
- Apps left at 100% are never touched
- Light and Dark mode, follows your accent colour
- No network access, no analytics, nothing recorded

## Install
1. [Download MixerBar.zip](https://eetan-j.github.io/MixerBar/MixerBar.zip) and open it.
2. Drag **MixerBar** to your Applications folder and open it.
3. Click the slider icon in your menu bar. The first time you change an app's volume, click **Allow** when macOS asks for audio access.

## Build from source
Open `MixerBar.xcodeproj` in Xcode 16 or later, set your own team under Signing & Capabilities, and press ⌘R.

| File | What it does |
| --- | --- |
| `MixerBarApp.swift` | App entry and menu bar icon |
| `MixerView.swift` | The panel UI |
| `MixerModel.swift` | App list, saved levels, launch at login |
| `ProcessTap.swift` | Audio engine: process tap → gain → output device |
| `AppIdentity.swift` | Groups helper processes (e.g. Chrome Helper) under their app |
| `CoreAudioHelpers.swift` | Core Audio utilities |

## Support
See the [support page](https://eetan-j.github.io/MixerBar/#support), [open an issue](https://github.com/eetan-J/MixerBar/issues), or email xcodeapps12@gmail.com.

© 2026 Matthew Jeffress

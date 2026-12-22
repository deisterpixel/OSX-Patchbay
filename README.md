<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo-dark.png">
  <img src="docs/logo-light.png" width="440" alt="OSX Patchbay">
</picture>

**Route audio between Mac apps with virtual cables.**<br>
Plug Spotify, VLC or your browser into GarageBand or Logic Pro, or record it straight to a WAV file. All from the menu bar.

[![License: MIT](https://img.shields.io/github/license/deisterpixel/OSX-Patchbay?color=1f7ed0)](LICENSE)
[![Last commit](https://img.shields.io/github/last-commit/deisterpixel/OSX-Patchbay?color=3fa34d)](https://github.com/deisterpixel/OSX-Patchbay/commits/main)
![Status: prototype](https://img.shields.io/badge/status-prototype-e58e0a)
![macOS 14.4 or later](https://img.shields.io/badge/macOS-14.4%2B-24292f?logo=apple&logoColor=white)<br>
![App: Swift](https://img.shields.io/badge/app-Swift-f05138?logo=swift&logoColor=white)
![Driver: C](https://img.shields.io/badge/driver-C-5c6bc0)
![Audio: Core Audio](https://img.shields.io/badge/audio-Core_Audio-8a5cd6)
![Languages: English and German](https://img.shields.io/badge/languages-EN_%7C_DE-168a8a)

<img src="docs/hero.jpg" width="100%" alt="The OSX Patchbay panel below the menu bar with three cables: Spotify to GarageBand, VLC to the recorder, Safari to the speakers">

<sub>Rendered from the app with sample data.</sub>

[Features](#features) · [Install](#install) · [GarageBand and Logic Pro](#use-it-with-garageband-or-logic-pro) · [How it works](#how-it-works) · [Uninstall](#uninstall)

</div>

> [!NOTE]
> This is a working prototype. Routing into GarageBand has been tried by hand; Logic Pro uses the same path but has not been tested yet.

## Features

- **Cables:** real patch cables with plugs. Drag from an app or its jack to the other side, or click both ends one after the other. It works in both directions, and every cable gets its own plug. One source can feed several targets, and several sources are mixed in one target.
- **Volume per cable:** click a cable or a plug and move the slider. Double-click the slider for 100 %. Cables that are turned down carry a small tag with their value.
- **Open apps only:** the lists show only apps that are running. Close an app and its cable returns when you open it again.
- **On/off switch:** pauses all routing. Your cables stay plugged in and are saved.
- **Level meters:** segmented stereo meters for every connected source and target.
- **Recorder:** records to 24-bit WAV files in `Music/OSX Patchbay`.
- **Monitoring:** choose per source whether you still hear it through the speakers.
- **Launch at login**
- English and German user interface

## Requirements

- macOS 14.4 or later
- Xcode to build the app (there is no prebuilt download)

## Install

```bash
git clone https://github.com/deisterpixel/OSX-Patchbay.git
cd OSX-Patchbay
./build.sh install
```

This builds the app, moves it to `/Applications` and starts it. The app is signed with the first code signing identity in your keychain, or ad hoc if there is none. Set `SIGN_ID` to choose another one. With ad hoc signing, macOS may ask for the audio permission again after each build.

### Audio driver

Cables to other apps need a small virtual audio driver, which is included. When you plug in the first one, click **Install …** at the bottom of the panel and enter your admin password.

**Installing the driver restarts the macOS audio service**, so all sound stops for a moment. Save your work in audio apps first.

Speakers and recorder work without the driver.

## Use it with GarageBand or Logic Pro

1. Open both apps and add them with **+**: the player on the left, the DAW on the right.
2. Drag the player onto the DAW and allow audio access if macOS asks.
3. In the DAW's audio settings, choose **Patchbay – GarageBand** or **Patchbay – Logic Pro** as the input device.
4. Create an audio track with input 1/2, play something and record.

Any other app can be a target too. It gets **Patchbay 1** or **Patchbay 2**, so two additional target apps are possible.

A connected source is muted on your speakers unless it also has a cable to **Speakers**.

## How it works

```
source app ──► Core Audio process tap ──► volume per cable, mix ──┬──► WAV file
                                                                  ├──► speakers (cables below 100 %)
                                                                  └──► virtual device ──► input of the target app
```

The app taps the audio of the source with a [Core Audio process tap](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps). DAWs received only silence when reading such a tap directly, so the app plays the audio into its own virtual device, which looks like a normal audio interface to the DAW.

A speaker cable at 100 % leaves the normal macOS output untouched. Below 100 % the app mutes the original and plays the quieter version itself. This is not available for multi-output devices.

| Path | Content |
| --- | --- |
| `Sources/OSXPatchbay` | The Swift app: UI, patch logic, audio engine |
| `Driver` | The virtual audio driver in C, and its test |
| `Resources` | Icon, translations, `Info.plist` |
| `Tools` | Script that draws the app icon |

To match browser helper processes to their app, the code uses a private macOS function (`responsibility_get_pid_responsible_for_pid`). The app is therefore not suitable for the Mac App Store in this form.

## Privacy

Audio stays on your Mac. The app makes no network connections. macOS may ask for microphone access because it treats virtual inputs like microphones; the app does not use your real microphone.

## Tests

```bash
# Driver, without installing it
clang -o /tmp/driver-test Driver/test.c -framework CoreFoundation -framework CoreAudio && /tmp/driver-test

# App: logic, mouse input and real audio with a muted test tone
./build.sh
mkdir -p /tmp/patchbay-check
open -W -n "build/OSX Patchbay.app" --args --check /tmp/patchbay-check
cat /tmp/patchbay-check/check.txt
```

## Uninstall

Turn off **Launch at login** in the gear menu, quit the app and delete it from `/Applications`. Then remove the driver. This also restarts the audio service:

```bash
sudo rm -rf "/Library/Audio/Plug-Ins/HAL/OSX Patchbay.driver" && sudo killall coreaudiod
```

## License

[MIT](LICENSE)

---

GarageBand, Logic Pro and macOS are trademarks of Apple Inc. This project is not affiliated with Apple or with any app shown in the screenshot.

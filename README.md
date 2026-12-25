<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_128@2x.png" width="128" alt="App icon">
</p>

<h1 align="center">MacSurround</h1>

<p align="center">Turns the Macs and speakers you already have into surround sound for a movie playing on one Mac.</p>

<p align="center">
  <a href="https://github.com/itsaditya2836/MacSurround/releases/latest/download/MacSurround.dmg"><b>Download for Mac</b></a>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://github.com/itsaditya2836/MacSurround/releases/latest/download/MacSurround-Setup.exe"><b>Download for Windows (beta)</b></a><br>
  <sub>Mac: macOS 15 or later. The first launch needs <a href="#install-on-a-mac">an extra step</a>.</sub><br>
  <sub>Windows: Windows 11, or 64-bit Windows 10 version 2004 or later. Not yet tried on a real Windows PC.</sub>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/main-dark.png">
  <img src="docs/main-light.png" alt="The main window: a map of the room with four Macs and a Bluetooth speaker around the listener, and their volumes on the right">
</picture>

<p align="center"><sub>The Macs and speakers shown are examples.</sub></p>

## What you need

- Macs with macOS 15 Sequoia or later, with Apple silicon or Intel. A Windows PC can join with the beta.
- All of them on the same Wi-Fi network.
- The app on the computer that plays the movie, and on every one used as a speaker.

One Mac is enough if you add a Bluetooth or wired speaker to it.

## What it does

- **Room map:** drag each speaker, and yourself, to where you really are.
- **Surround placement:** each speaker plays the part that fits its place: left, right, centre or behind you.
- **In sync:** all speakers play together, up to five in all, counting the Mac that plays the movie.
- **Bluetooth and external speakers:** they play along with the Mac's own speakers.
- **Clearer voices:** lifts speech over music and effects.
- **Night mode:** softens loud scenes and lifts quiet ones.
- **Bass control:** send the deep sound to the speaker that handles it best.
- **PIN pairing:** a Mac plays sound only from Macs you have paired with it.
- **Menu bar controls:** change the volumes or stop without opening the window.

The Windows beta does most of this too. [What it lacks](#windows-beta) is listed below.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/pin-dark.png">
    <img src="docs/pin-light.png" width="350" alt="The PIN that a speaker Mac shows when another Mac wants to connect">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/menu-dark.png">
    <img src="docs/menu-light.png" width="350" alt="The menu bar panel with a volume for every speaker">
  </picture>
</p>

<p align="center"><sub>The PIN on a speaker Mac, and the menu bar controls.</sub></p>

## Download

- **Mac:** [MacSurround.dmg](https://github.com/itsaditya2836/MacSurround/releases/latest/download/MacSurround.dmg), always the newest version.
- **Windows (beta):** [MacSurround-Setup.exe](https://github.com/itsaditya2836/MacSurround/releases/latest/download/MacSurround-Setup.exe), always the newest version. Read [what to expect](#windows-beta) first.

## Install on a Mac

1. Open the downloaded DMG and drag the app to **Applications**.
2. Open the app. macOS says it cannot check it, because it is not registered with Apple. Click **Done**.
3. Open **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.
4. Allow what macOS asks for: finding devices on your network, and recording this Mac's sound so it can be sent to the others.

Steps 2 and 3 are needed once for each new version, on each Mac.

## Install on Windows

1. Open the downloaded `MacSurround-Setup.exe`.
2. Windows may warn you, because the installer is not signed. Click **More info**, then **Run anyway**.
3. Click **Yes**, then **Install**.

## Use it

1. On each speaker Mac, open the app and choose **Use as speaker**.
2. On the Mac with the movie, choose **Play from this Mac**. Click **Add** beside each Mac or speaker in the list.
3. The first time, type the PIN that the speaker Mac shows.
4. Drag everything on the map to where it really is, including **You**.
5. Click **Start** and play your movie.

The [guide](docs/guide.md) has the details.

## Known limits

- The sound runs slightly behind the picture: about 0.16 seconds with the normal setting, and usually more with Bluetooth. The Delay setting can lower it if your network is good.
- Surround is made from the movie's stereo sound. Real 5.1 sound is not used.
- Paired Macs prove who they are, but the sound sent between them is not encrypted. Someone on the same network could listen in.
- Netflix and Apple TV have not been confirmed to work.
- It has not been tested on macOS 15 or on a real Intel Mac.
- AirPlay speakers cannot be used, because they play about two seconds late.

### Windows beta

- It has not been tried on a real Windows PC yet. Start with **Use as speaker**, and play from a Mac to the PC.
- **Play from this PC** is untested.
- It does not have **Plays through**, extra speakers on the map or the **Timing** slider.

## Build it yourself

This repository has the Mac app. You need Xcode 26 or later. Open the project in Xcode and click **Run**, or use Terminal in the project folder:

| Command | What it does |
| --- | --- |
| `scripts/make-dmg.sh` | Builds the app and its installer DMG in `Installer` |
| `swift test -c release -Xswiftc -enable-testing` | Runs the tests |
| `scripts/screenshots.sh` | Takes the pictures on this page again |

## How it works

The playing Mac captures its own sound and holds it back for a moment. It works out each speaker's part from its place on the map and sends it over Wi-Fi in small pieces, each marked with the moment it must be heard. The Macs keep comparing their clocks, so every speaker plays the same piece at the same time. Speakers that are farther away play slightly earlier, so all the sound reaches you together.

## License

Free to use, change and share under the [MIT License](LICENSE).

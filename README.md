<p align="center">
  <img src="docs/icon.png" width="112" alt="The MacSurround icon: a white speaker on blue">
</p>

<h1 align="center">MacSurround</h1>

<p align="center">Turns the Macs and speakers you already have into surround sound for a movie playing on one Mac.</p>

<p align="center">
  <a href="https://github.com/itsaditya2836/MacSurround/releases/latest/download/MacSurround.dmg"><img src="docs/download.svg" width="230" alt="Download for Mac"></a>
</p>

<p align="center">
  <a href="https://itsaditya2836.github.io/MacSurround/">Website</a>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="docs/guide.md">Guide</a>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#get-started">Get started</a>
</p>

<p align="center"><sub>Free. macOS 15 or later.</sub></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.svg">
    <img src="docs/hero-light.svg" width="100%" alt="A room seen from above. Four Macs and a Bluetooth speaker stand around the listener, and their sound arrives at the same moment.">
  </picture>
</p>

## The problem

A movie on a MacBook comes from two small speakers in one spot, right in front of you. The other Mac on the desk and the Bluetooth speaker on the shelf stay silent.

Real surround sound usually means buying speakers and running cables around the room. Playing the same movie on every device yourself doesn't work either: they drift apart, and you hear an echo.

## The answer

MacSurround takes the sound of the movie on one Mac and shares it among all your speakers. Each one plays the part that fits its place in the room, and all of it reaches you together.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/compare-dark.svg">
    <img src="docs/compare-light.svg" width="100%" alt="Two rooms side by side. Now, one Mac plays and the others are silent. With MacSurround, all five play around the listener.">
  </picture>
</p>

## What it does

### The room

Put everything on the map where it really is, and the app works out the rest.

- **Your real room.** Drag each speaker, and yourself, to the right place.
- **The right part for each.** Left, right, centre or behind you. Nearer speakers play softer, so none drowns out the others.
- **Up to five speakers,** counting the Mac that plays the movie.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/main-dark.png">
    <img src="docs/main-light.png" alt="The main window: a map of the room with four Macs and a Bluetooth speaker around the listener, and their volumes on the right">
  </picture>
</p>

<p align="center"><sub>The Macs and speakers in the pictures are examples.</sub></p>

### The sound

- **In sync.** The Macs keep comparing their clocks, so they don't drift apart.
- **Bluetooth and wired speakers.** They play together with the Mac's own speakers. With one of these, a single Mac is enough.
- **Clearer voices** lifts speech over music and effects.
- **Night mode** softens loud scenes and lifts quiet ones.
- **Bass control** sends the deep sound to the speaker that handles it best.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/voices-dark.svg">
    <img src="docs/voices-light.svg" width="100%" alt="Two drawings of a movie's loudness: talking, an explosion, then whispering. With both features on, the voices are louder and the explosion is softer.">
  </picture>
</p>

<p align="center"><sub>A drawing of clearer voices and night mode. Blue is speech, grey is everything else.</sub></p>

### The controls

- **Pair once, with a PIN.** A Mac plays sound only from Macs you have paired with it.
- **In the menu bar.** Change the volumes or stop while the movie fills the screen.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/pin-dark.png">
    <img src="docs/pin-light.png" width="350" align="middle" alt="The PIN that a speaker Mac shows when another Mac wants to connect">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/menu-dark.png">
    <img src="docs/menu-light.png" width="350" align="middle" alt="The menu bar panel, with a volume for every speaker, clearer voices and night mode">
  </picture>
</p>

## How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/how-dark.svg">
    <img src="docs/how-light.svg" width="100%" alt="Four steps: capture the sound, split it by position, send it in small timed pieces, and play it together">
  </picture>
</p>

1. **Capture.** The Mac with the movie takes the sound of its apps and holds it back for a moment.
2. **Split.** It works out each speaker's part from its place on the map.
3. **Send.** The parts travel over your Wi-Fi in small pieces. Each piece is marked with the moment it must be heard.
4. **Play.** Every speaker plays the same moment of the movie together. Nearer speakers wait slightly for the farthest one.

## Get started

You need Macs with macOS 15 Sequoia or later, with Apple silicon or Intel, on the same Wi-Fi network. Each one needs the app.

### Install

1. [Download MacSurround.dmg](https://github.com/itsaditya2836/MacSurround/releases/latest/download/MacSurround.dmg), open it and drag the app to **Applications**.
2. Open the app. macOS says it cannot check it, because it is not registered with Apple. Click **Done**.
3. Open **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.
4. Allow what macOS asks for: finding devices on your network, and recording this Mac's sound so it can be sent to the others.

Steps 2 and 3 are needed once for each new version, on each Mac.

### Use

1. On each speaker Mac, open the app and choose **Use as speaker**.
2. On the Mac with the movie, choose **Play from this Mac**. Click **Add** beside each Mac or speaker in the list.
3. The first time, type the PIN that the speaker Mac shows.
4. Drag everything on the map to where it really is, including **You**.
5. Click **Start** and play your movie.

The [guide](docs/guide.md) has the details.

## Good to know

- **The sound runs slightly behind the picture:** about 0.16 seconds with the normal setting, and usually more with Bluetooth. The Delay setting can lower it if your network is good.
- **The sound is not encrypted.** Paired Macs prove who they are, but someone on the same network could listen in.
- **Surround is made from the movie's stereo sound.** Real 5.1 sound is not used.
- **Netflix and Apple TV** have not been confirmed to work.
- **Windows** is in development. It has not been tried on a real PC, so there is no download yet.

<details>
<summary>Smaller limits</summary>

- It has not been tested on macOS 15 itself, or on a real Intel Mac.
- AirPlay speakers cannot be used, because they play about two seconds late.
- On some older Macs the headphone jack replaces the built-in speakers, and only one of them can play.

</details>

## Build it yourself

You need Xcode 26 or later. Open `MacSurround.xcodeproj` and click **Run**, or use Terminal in the project folder:

| Command | What it does |
| --- | --- |
| `scripts/make-dmg.sh` | Builds the app and its installer in `Installer` |
| `swift test -c release -Xswiftc -enable-testing` | Runs the tests |
| `scripts/screenshots.sh` | Takes the screenshots again |

| Folder | What is in it |
| --- | --- |
| `App` | The windows, the menu bar, capturing and playing sound |
| `Core` | The room, timing, pairing and sound features |
| `Tests` | Tests for `Core` |
| `docs` | The website, the guide and the pictures |

## License

Free to use, change and share under the [MIT License](LICENSE).

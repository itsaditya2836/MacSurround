# MacSurround

Plays one Mac's sound on up to five Macs and speakers at the same moment, with each one playing the part that matches where it sits in the room. Needs macOS Sequoia (15) or later and one Wi-Fi network.

## Use it

1. On each speaker Mac, open MacSurround and choose **Use as speaker** at the top.
2. On the Mac playing the movie, choose **Play from this Mac**, add the others from the list on the right and click **Start**. The first time, enter the PIN that the speaker Mac shows.
3. Drag every Mac, and "You", to where they really are, or use the arrow keys. The screen is at the top of the map.
4. Drag a Mac off the map to disconnect it.

Position sets each Mac's part, volume and timing. The playing Mac can sit anywhere too: use Left, Centre or Right, or drag it. If a side has no Mac, the front Mac plays that side as well. "Play the full mix" gives a Mac the whole soundtrack.

Click a Mac to open its settings. **All Macs** turns every Mac up or down together. Closing the window does not stop the sound: the menu bar icon has the same controls, and **Quit**.

## Bluetooth and other speakers

A Bluetooth, headphone jack, USB or HDMI speaker connected to the playing Mac appears under **Nearby**. Click **Add**, and it plays together with the Mac's own speakers, with its own place, volume and tests. It needs no PIN.

**Plays through** chooses the output for a Mac's own part. On a Mac used as a speaker, **Also through** adds a second output that plays the same part. MacSurround never changes the output or volume set in macOS.

Bluetooth plays late, so everything else waits for it. If the slowest speaker needs more than the Delay setting, the app uses more and says so. If a speaker still sounds early or late, use its **Timing** slider, or **Measure sync**. Measuring uses the Mac's built-in microphone, which cannot hear headphones: set those by ear.

AirPlay speakers are about two seconds late, so they are not offered. On some older Macs the headphone jack replaces the built-in speakers, and only one of them can play.

## Pairing

A speaker Mac shows a new four-digit PIN for every Mac that asks, and the PIN works once. After that the two Macs know each other. **Paired Macs**, at the bottom of the right panel, lists them; **Forget** ends the connection and asks for a PIN next time. After three wrong PINs there is a wait of 30 seconds, and longer each time after that.

## Sound

These are off until you turn them on. They work on the playing Mac.

- **Clearer voices** lifts speech over music and effects. It looks for sound in the middle of the stereo picture, so music that is also in the middle is lifted too.
- **Night mode** softens loud scenes and lifts quiet ones.
- **Deep sound from** sends the bass to one Mac. **Play bass test** plays a low sweep from each Mac in turn, so you can choose by ear. If that Mac goes offline, every Mac plays the bass until it is back.

## Check it

- **Test sound** chirps from one Mac, so you can tell which is which.
- **Measure sync** compares one speaker with this Mac. Put the two side by side first. Distance on the map is ignored while measuring.

## Limits of this version

- Surround is made from the movie's stereo sound. True 5.1 is not captured.
- Only paired Macs can connect or change anything, but the sound itself is not encrypted: someone on the same network could listen in.
- Every Mac needs version 0.7 or later, and 0.8 to use a Bluetooth speaker on a speaker Mac. Older versions cannot connect to it.
- Sound runs about as far behind the picture as the Delay setting, or more if a Bluetooth speaker needs it.

`swift test -c release -Xswiftc -enable-testing` runs the timing, room, sound, output and pairing tests.

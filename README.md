# MacSurround

Plays one Mac's sound on up to five Macs at the same moment, with each Mac playing the part that matches where it sits in the room. Needs macOS Sequoia (15) or later and one Wi-Fi network.

## Use it

1. On each speaker Mac, open MacSurround and choose **Use as speaker** at the top.
2. On the Mac playing the movie, choose **Play from this Mac**, add the others from the list on the right and click **Start**.
3. Drag every Mac, and "You", to where they really are, or use the arrow keys. The screen is at the top of the map.
4. Drag a Mac off the map to disconnect it.

Position sets each Mac's part, volume and timing. The playing Mac can sit anywhere too: use Left, Centre or Right, or drag it. If a side has no Mac, the front Mac plays that side as well. "Play the full mix" gives a Mac the whole soundtrack.

Click a Mac to open its settings. **All Macs** turns every Mac up or down together. Closing the window does not stop the sound: the menu bar icon has the same controls, and **Quit**.

## Sound

These are off until you turn them on. They work on the playing Mac, so the speaker Macs do not need this version.

- **Clearer voices** lifts speech over music and effects. It looks for sound in the middle of the stereo picture, so music that is also in the middle is lifted too.
- **Night mode** softens loud scenes and lifts quiet ones.
- **Deep sound from** sends the bass to one Mac. **Play bass test** plays a low sweep from each Mac in turn, so you can choose by ear. If that Mac goes offline, every Mac plays the bass until it is back.

## Check it

- **Test sound** chirps from one Mac, so you can tell which is which.
- **Measure sync** compares one speaker with this Mac. Put the two side by side first. Distance on the map is ignored while measuring.

## Limits of this version

- Surround is made from the movie's stereo sound. True 5.1 is not captured.
- No pairing or encryption, so use it only on a network you trust.
- Use built-in or wired speakers. Bluetooth adds its own delay.
- Sound runs about as far behind the picture as the Delay setting.

`swift test -c release -Xswiftc -enable-testing` runs the timing, room and sound tests.

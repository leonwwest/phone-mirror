# Phone Mirror

See and control your own iPhone in a window on your Mac, over Wi-Fi or USB. Made for the EU, where Apple's
iPhone Mirroring is not available. Native Swift, no extra app on the phone.

<img src="docs/screenshot.png" width="260" alt="Phone Mirror window with the built-in simulated phone">

*(The picture shows the built-in demo phone.)*

> **Early prototype.** It uses private Apple interfaces, so an update of Xcode, macOS or iOS can break it.
> Not affiliated with or endorsed by Apple. Use it only with your own iPhone.

## What you need

- A Mac with Apple silicon and **Xcode 27** (opened once, so its components are installed)
- An iPhone with **iOS 27** or later and **Developer Mode** on
  (Settings > Privacy & Security > Developer Mode)
- The iPhone paired with Xcode: connect it by cable once and trust the Mac, or use
  Xcode > Open Developer Tool > Device Hub > File > Pair Nearby Device

Tested only with Xcode 27.3, macOS 27.3 and an iPhone 17 Pro Max on iOS 27.3.

## Build and start

```bash
git clone https://github.com/leonwwest/phone-mirror.git
cd phone-mirror
./build.sh
cp -R "build/Phone Mirror.app" /Applications/
open "/Applications/Phone Mirror.app"
```

After that, start **Phone Mirror** from Spotlight or the Applications folder. With several iPhones, choose one:
`open "/Applications/Phone Mirror.app" --args --device <UDID>`.

## Controls

| Mac | iPhone |
|---|---|
| Click, drag | Tap, swipe |
| Two-finger scroll | Scroll |
| ⌘1 | Home |
| ⌘2 | App Switcher |
| ⌘+ / ⌘− / ⌘0 | Window size |
| ⌘T | Keep the window above other apps on or off (on by default) |

Move the mouse to the top edge of the phone to show the bar with the window buttons, Home and App Switcher.

## Known limits

- No keyboard input, sound or landscape yet
- Scrolling and the App Switcher are not yet verified on a real phone
- About 150–190 ms from touch to picture, almost all of it inside the iPhone
- Some touches had no visible effect in a few Wi-Fi test runs; the cause is still open

## For developers

Run `build/Phone\ Mirror.app/Contents/MacOS/PhoneMirror` with:

- `--demo`: simulated phone, no device needed
- `--selftest`: checks clicks and the latency meter against the simulated phone
- `--measure --from-home --journal`: presses Home, nudges the page 15 times and prints the latency
- `--usb`: picture only, through Apple's public screen capture (cable and camera permission; untested)

## Kurz auf Deutsch

Phone Mirror zeigt dein iPhone in einem Fenster auf dem Mac und lässt sich mit Maus und Trackpad bedienen, auch in der EU.
Du brauchst Xcode 27, iOS 27, den Entwicklermodus auf dem iPhone und eine einmalige Kopplung mit Xcode. Danach die
Befehle unter „Build and start“ ausführen.

## License

MIT, see [LICENSE](LICENSE). Third-party parts: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

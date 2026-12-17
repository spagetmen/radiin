# Testing

## Desktop

```sh
./build.sh test
```

This runs the real C core and the real Lisp against a fake Android: about 17,000
checks covering every default chord in all 25 split pairs, mirroring, modifiers,
the binder and conflicts, passthrough, config migration, secure fields, recovery,
every pane, codec fuzzing, and every example in [lisp.md](lisp.md). A second run
proves that the watchdog interrupts an infinite loop.

Run it before sending a change.

## On a phone

```sh
./build.sh install --dev
mkdir -p build/shots
python test/e2e.py --shots build/shots
./build.sh install
```

`test/e2e.py` creates a virtual gamepad in Xbox mode and checks what lands in a
real text field. Radiin must be the current keyboard and the phone unlocked. The
test stops injecting if Radiin loses focus. It backs your config up to
`build/e2e-config-backup.jdn` and restores it afterwards.

## Known gaps

Reports and fixes are welcome for all of these:

- Phones other than the Pixel 6, and Android 12 to 16
- Controllers other than the BSP-D11, and modes other than Xbox
- Long sessions and battery use
- Behavior in third-party apps: terminals, browsers, games, Super shortcuts
- Typing into password fields on a device (covered on the desktop only)
- Touches passing through the floating overlay
- System actions through the accessibility helper
- File import and export, the share sheet, and notification taps
- The end-to-end suite has not run since the app id became `com.lukefaez.radiin`
- Building on Linux
- AddressSanitizer, which MSYS2 does not ship

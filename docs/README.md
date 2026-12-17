<img src="icon.png" alt="" width="96" align="right">

# Radiin

Radiin turns a game controller into an Android keyboard. Two thumbsticks make a
chord: hold one in a direction, flick the other, and the pair types a key. Triggers,
bumpers and stick clicks add layers and modifiers, and an on-screen which-key
display shows what every next move would do.

- **Everything is mappable,** on the phone, with the controller: chords, modifiers,
  macros, modes and prefix keys, with conflicts shown before anything is saved.
- **Any split from 4 to 8 sectors,** set separately for each stick. A generator
  lays out the keys for the geometry you choose.
- **Passthrough** hands the controller back to games and apps with L3+R3.
- **Programmable in Lisp.** Keymaps, engine, overlay and settings are written in
  [Janet](https://janet-lang.org/) on a small C99 core, and can be redefined while
  running. Macros can open panes, popups and Android intents.
- **No internet permission.**

Radiin is young. It has been developed on a Pixel 6 (Android 17) with a BSP-D11 in
Xbox Wireless Controller mode, and little else has been tried.

## Requirements

- A 64-bit ARM phone with Android 12 or newer
- A game controller with two sticks

## Install

1. Download the APK from [Releases](https://github.com/spagetmen/radiin/releases),
   or [build it](building.md) if none is published yet.
2. Open Radiin. Its SETUP list has a Fix button for each thing that is missing.
3. Connect the controller and tap any text field. Input mode turns on by itself.

Android may refuse the optional overlay or accessibility permission to an app
installed from an APK. If so, open App info for Radiin, then the three-dot menu,
then *Allow restricted settings*.

## First minutes

1. Watch the two wheels. Hold one stick to see what the other completes.
2. Press **Menu**, then **X**, to bind anything.
3. Tap **R2** to clear modifiers and modes.
4. **Y** is next field and **L1+Y** is previous.

To get out, **L3+R3** toggles passthrough and holding **View+Menu for two seconds**
cancels everything. To change keyboard, press **Menu**, then **D-pad down**, or
touch the keyboard button on the overlay.

## A word on trust

Radiin is a keyboard that runs the code you give it, and that code can see what you
type. Import only configs and snippets you trust. [security.md](security.md) has
the details.

## Documentation

For users:

- [User guide](guide.md): defaults, binding, macros, splits, tuning, recovery
- [Controllers](controller.md): the BSP-D11, Xbox mode, M1 and M2
- [Permissions and security](security.md)

For hackers and contributors:

- [Hacking in Lisp](lisp.md): examples and API reference
- [Architecture](architecture.md): how the pieces fit, and the invariants
- [Building](building.md): toolchain, commands, editor setup
- [Testing](testing.md): the test suites and the known gaps

Report bugs at [Issues](https://github.com/spagetmen/radiin/issues), with your
phone, Android version, controller and controller mode.

## License

[MIT](../LICENSE). Vendored Janet is also MIT, see [its license](../vendor/janet/LICENSE).

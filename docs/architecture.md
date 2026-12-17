# Architecture

```text
controller
   │  key and joystick events (Android offers them to the active IME first)
   ▼
RadiinIme / Pads         Java: normalize only
   │  Vm.send("axes" | "key" | ...)
   ▼
rd_jni → rd_vm           C99: Janet VM, watchdog, wire codec
   │  (on-event kind args...)
   ▼
lisp/                    policy: recognizer config, chords, keymaps, UI
   │  (host :commit "x") (host :surface ...)
   ▼
Host / Surfaces / Views  Java: do what was asked
   ▼
InputConnection, windows, Android
```

## Why an input method

`ViewRootImpl` passes key events and joystick motion to the active IME before the
focused app ([source](https://github.com/aosp-mirror/platform_frameworks_base/blob/master/core/java/android/view/ViewRootImpl.java)).
An IME can therefore consume controller input and type through `InputConnection`
without root, Shizuku or an accessibility service. Accessibility joystick capture
was rejected because it can
[starve apps of controller input](https://github.com/switchifyapp/switchify-android/pull/3022).
The optional accessibility helper exists only for global actions such as Back and Home.

The limit of this choice is that Radiin sees the controller only while it is the
current keyboard and the focused window accepts an IME.

## Layers

### C (`native/`)

| File | |
|---|---|
| `rd_stick.c` | one stick to a sector: 4 to 8 arbitrary centers, engage and release radii, latched angle, hysteresis, flick window, settle, spring-back lockout |
| `rd_codec.c` | bounded binary codec for nil, booleans, numbers, strings, keywords, lists and maps |
| `rd_vm.c` | one VM, late binding, watchdog thread |
| `rd_jni.c` | byte arrays in and out, nothing else |
| `host_main.c` | desktop runner for the tests |

### Lisp (`lisp/`, loaded in file-name order)

| File | |
|---|---|
| `00-core` | utilities, timers, hooks, commands |
| `10-geometry` | sectors, chord ids, names |
| `20-config` | schema, validation, undo |
| `30-actions` | actions as data, key syntax |
| `40-layout` | layout generator |
| `50-keymap` | resolution, binding, conflicts, split remap |
| `60-engine` | the modal state machine |
| `70-android` | Android API |
| `80-ui` | view trees, panes, popups |
| `81-minibuffer` | prompts |
| `82-overlay` | which-key |
| `83-bind` | binder, macros |
| `84-wizards` | calibration, button identification |
| `85-panes` | settings panes |
| `90-main` | commands, boot, `on-event` |

### Java (`android/java/`)

It makes no decisions. `Host` is a single switch of operations, `Views` reconciles
trees in place, `Surfaces` places them, and `Reflect` is the `java/*` bridge.

## Invariants

- **Main thread only.** Events that arrive while Lisp runs are queued.
- **A swallowed press has its release swallowed, and a passed one passed,** across
  mode changes.
- **Fallback key events are judged, never blindly passed.** Android synthesizes
  keys from gamepad events the app ignored (`THUMBL` becomes `DPAD_CENTER`, which
  is Enter in a terminal) and offers them to the IME again. `fallback` in
  `60-engine` swallows them when engaged, when they come from a wake or escape
  button, or while one is held. With no answer from Lisp they are swallowed.
- **The layout ranks nominal angles, never calibrated ones,** so calibrating
  cannot move a letter.
- **An exact binding wins.** Otherwise the largest held modifier combination peels
  off, and that reading is final.
- **Config stores keymap differences only.** The generated layout is never saved, so
  changing a split or improving the generator does not fight saved copies. The
  generator's input strings are saved, so changing their shape needs a step in
  `migrate` and a `config-version` bump.
- **All config edits go through `change-config`:** snapshot, mutate, sanitize,
  apply, save.
- **Config is parsed and never evaluated.** Bindings inside it can contain Lisp,
  which runs when triggered.
- **Prompts float.** Docking one in landscape leaves the app zero height and the
  text field loses focus.
- **The escape hatch reads physical signals** and is not bindable or renamable.
- **There is always a touchable exit,** even if Lisp never booted.

## Extending

- **New behavior:** Lisp.
- **New Android operation:** try `java/*` first. If it needs an Activity or is hot,
  add a case in `Host.call` and a wrapper in `70-android.janet`.
- **New widget:** a case in `Views.create` and `Views.apply`.
- **New tunable:** a default and a `tuning-spec` row in `20-config.janet`. The
  slider and the validation follow from the row.
- **Layout ergonomics:** `sector-cost` and `pair-bonus` in `40-layout.janet`.

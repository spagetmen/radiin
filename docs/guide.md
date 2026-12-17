# User guide

Nothing here requires editing a file.

## Input mode and passthrough

- **Input mode:** Radiin owns the controller. It starts automatically in a text field.
- **Passthrough:** the app gets the controller. Radiin watches only for **L3+R3**.

L3+R3 switches between them at any time. A manual choice lasts until it agrees with
the automatic one. To make input mode manual only, use *Tune chord detection*.

When an app ignores a controller button, Android invents a key for it: L3, R3 and
Menu become D-pad center, which a terminal treats as **Enter**. In passthrough
Radiin blocks those invented keys for the buttons it asks you to press (L3, R3,
View, Menu, and any other toggle chord you bind), along with the arrow a stick
makes when nudged during a click. The app still gets the real button.

Other buttons keep Android's behavior in passthrough. In a terminal **A can still
be Enter and a stick can still be arrows**. None of this protection applies while
another keyboard is active.

## Making a chord

1. Push one stick past the engage radius. Its sector lights up, and the other wheel
   now shows exactly what each direction would produce.
2. Push the other stick.
3. Let either one return. The chord fires.

Stick order does not matter. You can keep one stick held and roll the other to type
several characters. If you push one stick and let go, nothing happens unless that
flick has its own binding.

With the same split on both sticks the layout is **mirrored**: every chord also
works with the hands swapped and reflected. The group east on the left stick is
west on the right, so push whichever stick is convenient first.

Directions are named by axis: `LY-` is left stick up, `RX-Y+` is right stick
down-left. Sectors without an axis-aligned name use degrees clockwise from up (`L72°`).

## Default buttons

| Control | Tap | Hold |
|---|---|---|
| A / B / X / Y | Space / Backspace / Enter / Tab | repeats |
| D-pad | Arrows | repeats |
| L1 | one-shot Shift | Shift |
| R1 | one-shot Ctrl | Ctrl |
| L1+R1 | one-shot Alt | Alt |
| L1+L2 | one-shot Super | Super |
| Sticks alone | | letters |
| R2 | clear modifiers, locks, prefix and mode | numbers |
| L2 | Esc | symbols and punctuation |
| L2+R2 | | Home, End, paging, F-keys and other keys |
| L3 | prefix for the `more` keymap | |
| R3 | navigation mode | |
| View | show or hide which-key | |
| Menu | leader keymap | |
| View+Menu | command palette | 2 s: escape hatch |
| L3+R3 | input or passthrough | |

Tap a modifier again to lock it and a third time to clear it. **Tap R2 to clear
everything at once**: one-shot and locked modifiers, a pending `more` or leader
prefix, and modes such as nav. It leaves an open prompt or a recording alone.

**Next field is Y and previous field is L1+Y** (Tab and Shift+Tab). Tapping L1 and
then Y works too. In a terminal L1+Y sends backtab.

Letters, numbers, symbols and keys never share a layer. With smaller splits a class
can need more than one layer, which moves the others along. The overlay labels each
trigger with what is behind it: `abc`, `123`, `#+=` or `keys`.

A held combination has one meaning. With L1+L2 held you are typing Super-something;
an empty slot types nothing and does not fall back to Shift plus a symbol. For Super
plus a symbol, tap L1+L2 for one-shot Super, then chord the symbol.

Super reaches the focused app as Meta. Android keeps system-wide Super shortcuts
for itself.

### Leader (press Menu, then)

| Button | Does |
|---|---|
| A | command palette |
| B | cancel prefix, modifiers, recording |
| X | bind a chord |
| Y | start or finish recording a macro |
| D-pad up | dock or float the overlay |
| D-pad down | switch keyboard |
| D-pad left | undo the last config change |
| D-pad right | settings |
| L1 | tune chord detection |
| R1 | describe a chord |

### Navigation mode (R3)

Left stick flicks are arrows. Right stick flicks are Page Up, Page Down and word
left and right. A is Enter and B is Esc. R3 again returns to typing.

### Inside a prompt

These buttons are fixed, so no binding can trap you in a prompt.

| | In a list | In a text prompt |
|---|---|---|
| A | pick | space |
| B | erase the filter, then go back | erase |
| X or Menu | pick | accept |
| View | cancel | cancel |
| D-pad | move, left and right page | move |
| Chords | filter | type |

## Reading the overlay

- **Idle:** each wedge previews the keys reachable from that direction, and the
  middle lists what each button does. `clear/123` means tap to clear, hold for numbers.
- **One stick held:** that wedge is highlighted and the other wheel shows one
  result per direction.
- **Buttons held:** everything relabels, and the modifier or layer name appears
  above the button list.
- **Binding and prompts:** both wheels stay up and preview the keymap you are
  binding into, or the text you are about to enter.
- **Password fields:** stick highlights are off and the window is excluded from
  screenshots. Highlights return while a prompt has the controller, because
  nothing you chord then reaches the field.

Portrait docks under the app and landscape floats over it. Both can be changed in
*Overlay*, along with size and opacity.

## Binding

Press **Menu, X**, perform the chord, and let go. Then choose what it does:

- type text
- press a key, with modifiers (`C-x`, `M-RET`, `s-SPC`, `<f5>`)
- act as a modifier (how L1+L2 is Super) or a modifier lock
- run a command, open an app, or open a link
- open a prefix keymap or switch to a mode, including new ones you name on the spot
- evaluate Lisp
- play a macro you record

Before anything is saved, Radiin shows the consequences:

- what the chord replaces, or hides from a parent keymap
- where else the same action lives
- characters that could no longer be typed
- buttons that would start firing on release and stop repeating
- layers a new modifier combination would cover

On mirrored sticks **Bind (both hands)** is the default and changes the twin chord
too. Pick *Only this chord, without its mirror* for a one-handed exception.

When the action has one other home, or one mirrored pair, **Swap** exchanges the two. A change
that would remove the last way to toggle input or open the palette is blocked.

You can also tap any row in *Keymaps and bindings*. Every change can be undone with
Menu, D-pad left, up to 40 steps per session.

### Macros

Press **Menu, Y**, type, press **Menu, Y** again, then perform the chord to bind it
to. This is the quickest way to give A, B, X and Y their own macros. Secure fields
are never recorded.

## Splits

*Splits and generator* sets each stick to 4 to 8 sectors independently, with
rotation. The layout is regenerated for that geometry.

Mirroring is on by default. It needs the same split on both sticks with opposite
rotations (0 and 0, or 10 and -10). Other combinations, such as 5 and 7, get an
independent layout and the pane says so. Mirroring can also be switched off there.
Switching it keeps each letter in its group on the left stick, as far as it fits.

Your own bindings move to the nearest new angle. If two land on one sector, the
closer wins and the other is **parked** in *Conflicts* with a Place button.

| Split | Chords per layer | Different characters per layer |
|---|---|---|
| 4 x 4 mirrored | 16 | 10 |
| 5 x 5 mirrored | 25 | 15 |
| 8 x 8 mirrored | 64 | 36 |
| 4 x 8 | 32 | 32 |
| 5 x 7 | 35 | 35 |

The four generator strings (letters, numbers, punctuation, symbols, most frequent
first) are editable on the same pane. The default letter order is ordinary English
frequency and the ergonomic ranking is an educated guess. Expect to change both.

## Tuning

Do these in order:

1. **Calibrate sticks.** It measures rest position and range, then asks for three
   flicks in each direction and moves each sector center to where your thumb goes.
2. **Tune chord detection**, with *Live test* on so you can feel each detent.

| Symptom | Adjust |
|---|---|
| Diagonals come out as cardinals | calibrate, or lower boundary hysteresis |
| The sector changes as you let go | raise release radius |
| A phantom opposite flick on release | raise spring-back lockout |
| Fast flicks land one sector early | raise flick window |
| The sector flickers near a boundary | raise hysteresis or sector settle |
| Light touches register | raise engage radius |
| Modifier taps are read as holds | raise modifier tap limit |
| Waiting for release feels slow | commit when both settle |

*Haptics* sets length and strength for each kind of feedback and can also use the
phone's motor.

## When something goes wrong

| Problem | Way out |
|---|---|
| Stuck in anything | Hold View+Menu for 2 s. This ignores button renames. |
| A bad binding | Menu, D-pad left, or Reset in Settings |
| The controller is gone | The keyboard shows Space, Backspace, Enter and Switch keyboard |
| A macro loops forever | It is interrupted after 2 s |
| `init.janet` has an error | The error is reported and Radiin continues without the rest of it |
| Lisp is broken beyond use | The keyboard becomes one Switch keyboard button. Open Radiin and tap *Restart without init.janet* |
| The config file is corrupt | Defaults load and the bad file is kept as `config.jdn.bad` |

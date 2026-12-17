# BSP-D11 notes

## Xbox Wireless Controller mode

In this mode the D11 reports as `045e:02e0` and uses Android's stock Xbox key layout.

| Control | Android sees |
|---|---|
| A B X Y, L1 R1, View, Menu, L3 R3, Guide | 11 button key codes |
| Sticks | `X`/`Y` and `Z`/`RZ` |
| L2 / R2 | analog `LTRIGGER`/`RTRIGGER` (or `BRAKE`/`GAS`) |
| D-pad | hat axes |
| Rumble | reported as force feedback |

Android or the firmware may keep Guide for itself.

## M1 and M2

In this mode M1 and M2 **send nothing to Android** (confirmed on a D11), so
Radiin cannot bind them. The manuals describe them as firmware
clones of another button, recorded with the programming key.

If you program them, or try another mode, open *Identify buttons, M1 and M2*, tap
**Listen**, and press each.

- **A new signal appears:** tap *Name this signal* and choose M1 or M2. They then
  bind like any other button, including in combinations.
- **The name of another button appears:** it is a clone, and Android cannot tell
  the two apart. Either leave it as a more comfortable copy (L3 and R3 are good
  candidates, since clicking a stick spoils a chord), or clone a button you can
  give up and rename that signal to M1. The original then becomes M1 too.
- **Nothing appears:** there is nothing for Radiin to work with.

Radiin refuses a rename that would cost you the input toggle or the palette.

Manuals:

- [BSP-D11 manual](https://www.scribd.com/document/1032255457/BSP-D11-game-controller-user-manual)
- [ShootingPlus BSP-D11 manual](https://manuals.plus/m/2ac0a57a6fe8efb2129538332793541969f989ba85cd6cef036d22ae0fe9b763)
- [Programming steps](https://manuals.plus/ae/3256811824994557)
- [Back-key cloning](https://manuals.plus/ae/1005007621898629)

## Other modes and controllers

Any Android gamepad with two sticks should work, but only the BSP-D11 in Xbox
mode and a virtual pad imitating it have been tried. Buttons with
unknown codes appear as `key-…` or `scan-…` and can be bound or renamed.

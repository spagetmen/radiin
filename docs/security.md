# Permissions and security

Radiin is a keyboard that runs arbitrary user code. Treat every snippet and config
you import as a program with access to what you type.

## Permissions

| Permission | Why | Required |
|---|---|---|
| Input method (enabled by you) | the product | yes |
| `VIBRATE` | haptics | automatic |
| `POST_NOTIFICATIONS` | `notify` | optional |
| `SYSTEM_ALERT_WINDOW` | `popup` and overlays over apps | optional |
| Accessibility helper (enabled by you) | Back, Home, Recents and similar | optional |

There is no `INTERNET`, storage, contacts, location or microphone permission. Files
go through the system picker.

## What the missing INTERNET permission does not do

It stops Lisp from opening sockets. **It does not stop exfiltration.** Code can put
data in a link and open it in a browser, send an intent to another app, write the
clipboard, or write a document whose provider syncs to a cloud.

## Trust boundaries

- **Your Lisp is fully trusted.** Through reflection it can do anything the app can.
  It can redefine the secure-field protections below, so those guard against
  accidents and well-behaved extensions. They do not contain hostile code.
- **Imported config is validated and parsed as data,** but may contain `:lisp`
  bindings. Import asks before replacing yours.
- **Other apps** can reach three exported components. The launcher activity ignores
  its intent. The IME and the accessibility service can only be bound by the system.
  Panes and the relay activity are not exported, and notification intents are
  explicit and immutable.
- **Dev builds** add an eval receiver guarded by `android.permission.DUMP`. Standard
  builds do not contain the class.
- **Backups are off** (`allowBackup=false`). Use Export.

## Secure fields

In password fields Radiin:

- marks its window `FLAG_SECURE`
- hides stick highlights and live dots, except while a prompt has the controller
  and nothing chorded can reach the field
- does not name unbound chords
- does not record macros
- does not run `:action` or `:sector` hooks

Terminals often declare "visible password, no suggestions" just to turn off
autocorrect. Radiin deliberately treats that combination as an ordinary field.

## Robustness

- A watchdog interrupts Lisp after 2 s per event (10 s per file at load). It cannot
  interrupt a blocking Java or C call.
- Five consecutive failed events stop the VM and show a keyboard-switch button
  plus a repair screen.
- The wire decoder bounds depth and size and is fuzzed by the test suite.
- Private file names cannot contain paths, and `read-uri` and `write-uri` accept
  `content://` only.

This has had a self-review against Google's Android security checklists. It has
not had an independent audit.

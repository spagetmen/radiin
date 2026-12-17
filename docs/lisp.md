# Hacking Radiin in Lisp

The language is [Janet](https://janet-lang.org/docs/index.html), without its event
loop and network modules. Everything in `lisp/` shares one environment with late
binding: redefine a function and every caller uses the new one immediately.

There are four places to write code:

- **init.janet:** *Settings → init.janet*. Runs at every start.
- **REPL:** *Settings → Lisp REPL*, or the `eval` command in the palette.
- **A binding:** choose *Lisp expression* in the binder.
- **From a computer:** `tools/eval.sh '(toast "hi")'`, on `--dev` builds only.

The `janet` blocks in this file are evaluated by the test suite, and every function
in the reference tables is checked to exist.

## Examples

A command. It appears in the palette and the binder:

```janet
(defcmd shrug "Type a shrug" []
  (emit-text "¯\\_(ツ)_/¯"))
```

Four macros on A, B, X and Y:

```janet
(bind-all [["input" "a" [:seq [:text "git status"] [:key "RET"]]]
           ["input" "b" [:key "C-g"]]
           ["input" "x" [:seq [:key "C-x"] [:wait 60] [:key "C-s"]]]
           ["input" "y" [:cmd "shrug"]]])
```

A chord as Super, and the example chord as "x":

```janet
(bind "input" "l1+l2" [:mod :super])
(bind "input" "ls:0+rs:5" [:text "x"])
```

A pane. Its function runs again on every refresh, so state lives outside it:

```janet
(var presses 0)
(define-pane "counter" "Counter"
  (fn []
    [(txt (string "Pressed " presses " times") {:size 20})
     (btn "Press" (fn [] (++ presses) (vibrate 40 0.7) (refresh-panes)))]))
(defcmd counter "Open the counter" [] (open-pane "counter"))
```

A popup over whatever app is in front:

```janet
(defcmd battery-card "Battery in a popup" []
  (popup "Battery" (string (battery) "%") 3000))
```

A floating overlay of your own:

```janet
(defcmd hud "Show a label at the top of the screen for 2 s" []
  (show-surface "hud" {:kind :overlay :gravity :top}
                [:col {:bg :panel :pad 10 :radius 12}
                 (txt "Recording" {:color :warn :bold true})])
  (after 2000 |(close-surface "hud")))
```

A notification with actions. Command names survive a restart; functions do not:

```janet
(defcmd remind "Remind me in five seconds" []
  (after 5000
         |(notify {:id 7 :title "Radiin" :text "Stretch your thumbs"
                   :on-tap "settings"
                   :actions [["Battery" "battery-card"]]})))
```

A prompt that can be driven entirely by controller:

```janet
(defcmd sign-off "Pick a sign-off" []
  (read-choice "Sign off with" ["Cheers" "Thanks" "Later"] emit-text))
```

A prefix keymap under Menu, then L2:

```janet
(change-config |(put-in $ [:maps "snippets"] @{}))
(bind "leader" "l2" [:map "snippets"])
(bind "snippets" "a" [:text "TODO: "])
```

A mode that inherits from input:

```janet
(change-config |(put-in $ [:maps "terminal"] @{:parent "input"}))
(bind "terminal" "y" [:key "C-c"])
(defcmd terminal-mode "Terminal bindings" [] (set-mode "terminal"))
```

Switch mode by app:

```janet
(add-hook :editor
          (fn pick-mode [info]
            (when (= "com.termux" (get info :package)) (set-mode "terminal"))))
```

Open a file and type it:

```janet
(defcmd insert-file "Type the contents of a file" []
  (pick-file (fn [uri] (when uri (after 600 |(emit-text (read-uri uri)))))
             "text/*"))
```

Anything else in the SDK, by reflection:

```janet
(defcmd media-volume "Show media volume" []
  (def audio (java/call (java/context) "getSystemService" "audio"))
  (def music 3) # AudioManager.STREAM_MUSIC
  (toast (string "Volume " (java/call audio "getStreamVolume" music)))
  (java/release audio))
```

## Chords

A chord is a string: held buttons, then left sector, then right, joined by `+`.

```text
l1+r2+ls:6+rs:1
```

Sectors count clockwise from up, starting at 0. `(chord-id ["r2" "l1"] 6 1)` puts
the parts in canonical order for you. Buttons are `l1 r1 l2 r2 l3 r3 select start
guide m1 m2 up down left right a b x y`. (`select` is View and `start` is Menu.)

## Actions

Actions are plain data.

| Action | Meaning |
|---|---|
| `[:text "abc"]` | type text |
| `[:key "C-M-x"]` | press a key: `C-` Ctrl, `M-` Alt, `s-` Super, `S-` Shift |
| `[:mod :super]` | modifier: hold, or tap for one-shot |
| `[:lock :shift]` | toggle a modifier lock |
| `[:map "more"]` | open a keymap for the next chord |
| `[:mode "nav"]` | switch mode |
| `[:cmd "palette"]` | run a command, with optional arguments |
| `[:lisp "(toast \"hi\")"]` | evaluate |
| `[:wait 120]` | pause, inside a `:seq` |
| `[:seq a b c]` | macro |

Named keys are `RET TAB SPC ESC DEL <delete> <left> <right> <up> <down> <home>
<end> <prior> <next> <insert> <f1>` to `<f12>`.

## View trees

A view is `[tag props children...]`. A nil child keeps its place, so conditional
children never move their siblings.

| Tag | Props |
|---|---|
| `:col` `:row` | `:gap :pad :bg :radius :fill` |
| `:scroll` | one child |
| `:text` | `:text :size :color :bold :mono :align :lines :pad` |
| `:button` | `:text :on-tap :bg :color :compact :align` |
| `:edit` | `:text :hint :on-change :mono :multiline :password :scratch` |
| `:slider` | `:value :min :max :step :on-change` |
| `:canvas` | `:vw :h :ops` |
| `:space` | empty |

Any child takes `:weight`. Colors are theme keywords (`:bg :panel :wedge :hot :text
:dim :faint :left :right :warn :error :clear`) or `"#AARRGGBB"`. `:scratch` means
the field owns its text and Lisp never overwrites it.

Canvas ops, in virtual units where the width is `:vw`:

```text
["wedge" cx cy inner outer start-deg sweep-deg color]
["circle" cx cy r color]
["rect" x y w h color radius]
["text" x y string size color align bold max-width]
["dot" "left"|"right" cx cy travel color]
```

`dot` follows the live stick without waking Lisp. Pass colors through `color`.

## Reference

### Output

| Call | |
|---|---|
| `(emit-text s)` | type, honoring modifiers |
| `(emit-key "C-x")` | press a key |
| `(edit-action "paste")` | copy, cut, paste, select-all, undo, redo |
| `(vibrate ms amp side)` | rumble |
| `(feedback kind)` | a configured rumble pattern |

### Keymaps and config

| Call | |
|---|---|
| `(bind map chord action)` | bind exactly that chord, not its mirror |
| `(both-hands edits)` | edits plus their mirror images, for `bind-all` |
| `(mirror-chord chord)` | the twin of a chord, or nil |
| `(bind-all edits)` | bind several as one undo step |
| `(unbind map chord)` | unbind |
| `(where-is action)` | every chord with that action |
| `(assess edits)` | the conflicts an edit would cause |
| `(audit)` | standing problems |
| `(set-split side n)` | change a split |
| `(set-option path value)` | change one option |
| `(change-config f)` | change anything, validated and undoable |
| `(undo-config)` | undo |
| `(bind-interactively)` | start the binder |

### Interface

| Call | |
|---|---|
| `(define-pane name title f)` | define a pane |
| `(open-pane name)` | open it |
| `(close-pane name)` | close it |
| `(refresh-panes)` | re-render |
| `(show-surface id spec tree)` | IME, pane or overlay surface |
| `(close-surface id)` | remove one |
| `(popup title body ms)` | floating card |
| `(flash text level)` | line in the status strip |
| `(read-choice title items f)` | pick from a list |
| `(read-text title initial f)` | ask for text |
| `(capture-chord title f map)` | get the next chord, previewing map |
| `(txt s props)` | text node |
| `(btn title f props)` | button node |

### Android

| Call | |
|---|---|
| `(toast text)` | toast |
| `(notify opts)` | notification |
| `(cancel-notification id)` | remove one |
| `(clipboard)` | read the clipboard |
| `(set-clipboard text)` | write it |
| `(intent spec)` | activity, service or broadcast |
| `(open-url url)` | open a link |
| `(share-text text)` | share sheet |
| `(installed-apps)` | launchable apps |
| `(open-app package)` | launch one |
| `(pick-file f mime)` | document picker |
| `(create-file name f)` | save picker |
| `(read-uri uri)` | read a `content://` document |
| `(write-uri uri text)` | write one |
| `(read-file name)` | private file |
| `(write-file name text)` | private file |
| `(request-permission name)` | ask for a declared permission |
| `(can-overlay?)` | overlay permission |
| `(global-action name)` | back, home and so on, via the accessibility helper |
| `(battery)` | percent |

### Reflection

| Call | |
|---|---|
| `(java/context)` | application Context |
| `(java/ime)` | the InputMethodService |
| `(java/class name)` | a Class |
| `(java/new class args)` | construct, always returns a handle |
| `(java/call target method args)` | instance method, or static with a class name |
| `(java/get target field)` | public field |
| `(java/proxy interface f)` | implement an interface |
| `(java/release handle)` | free a handle |

Returned numbers, booleans and strings become Lisp values. Other objects are
handles and **live until released**.

### Plumbing

| Call | |
|---|---|
| `(after ms f)` | timer |
| `(cancel-timer id)` | cancel it |
| `(add-hook hook f)` | observe |
| `(remove-hook hook f)` | stop observing |
| `(run-command name)` | run a command |
| `(register-command name doc f)` | what `defcmd` uses |
| `(host op args)` | the raw bridge |

Hooks are `:boot :editor :mode :action :sector :config :engaged :pane-hidden
:pane-closed`. `:action` and `:sector` do not fire in secure fields.

## Rules

- There is one thread. Never sleep or poll; use `after`.
- An event gets two seconds before the watchdog interrupts it.
- Off-thread Java callbacks reach Lisp later and cannot return a value.
- A new Android permission has to be added to the manifest and rebuilt.

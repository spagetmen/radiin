"""End-to-end test on a real phone, with no thumbs required.

Creates a kernel-level gamepad with the BSP-D11's Xbox-mode identity (045e:02e0),
then checks what lands in a real EditText:

    uinput -> InputReader -> key layout -> app window -> IME -> Janet -> InputConnection

Needs `build.sh install --dev`, Radiin as the current keyboard, and an unlocked
phone. It refuses to inject anything unless a Radiin window has focus, and it
puts your config back when it finishes.

    python test/e2e.py [--shots DIR]
"""
import base64
import json
import math
import pathlib
import re
import subprocess
import sys
import time

PKG = "com.lukefaez.radiin"
BACKUP = pathlib.Path(__file__).resolve().parent.parent / "build" / "e2e-config-backup.jdn"
KEYS = {"a": 0x130, "b": 0x131, "x": 0x132, "y": 0x133, "l1": 0x134, "r1": 0x135,
        "select": 0x136, "start": 0x137, "l3": 0x138, "r3": 0x139, "guide": 0x8B}
ABS = {"lx": 0, "ly": 1, "l2": 2, "rx": 3, "ry": 4, "r2": 5, "hx": 16, "hy": 17}
EV_SYN, EV_KEY, EV_ABS = 0, 1, 3
CENTER = 32768


def adb(*args, binary=False):
    out = subprocess.run(["adb", *args], capture_output=True, check=False).stdout
    return out if binary else out.decode("utf-8", "replace")


def lisp(source):
    b64 = base64.b64encode(source.encode()).decode()
    reply = adb("shell", f"am broadcast -n {PKG}/.DevReceiver --es b64 '{b64}'")
    match = re.search(r'data="(.*)"', reply, re.S)
    if not match:
        raise SystemExit(f"no Lisp reply (dev build installed?): {reply}")
    if match.group(1).startswith('error'):
        raise RuntimeError(match.group(1))
    return match.group(1)


def lisp_str(source):
    """Evaluate to a string and return it, immune to %q escaping."""
    digits = lisp(f'(string/join (map string (string/bytes (string {source}))) ",")').strip('"')
    return bytes(int(d) for d in digits.split(",") if d).decode("utf-8")


def orient(value):
    """Rotates Radiin's own panes only (0 landscape, 1 portrait, -1 as the user has it)."""
    adb("shell", f"am broadcast -n {PKG}/.DevReceiver --ei orientation {value}")
    time.sleep(2)


def keylog(op):
    """Keys that got past the IME to the app underneath."""
    reply = adb("shell", f"am broadcast -n {PKG}/.DevReceiver --es keylog {op}")
    match = re.search(r'data="(.*)"', reply)
    if not match:
        raise SystemExit(f"no key log (dev build installed?): {reply}")
    return [k for k in match.group(1).split(",") if k]


def require_focus():
    focus = adb("shell", "dumpsys window | grep mCurrentFocus")
    if PKG not in focus:
        raise SystemExit(f"stopping: Radiin is not in front, so nothing more will be injected ({focus.strip()})")


class Pad:
    def __init__(self):
        axis = lambda code, lo, hi, value, fuzz, flat: {"code": code, "info": {
            "value": value, "minimum": lo, "maximum": hi, "fuzz": fuzz, "flat": flat, "resolution": 0}}
        self.proc = subprocess.Popen(["adb", "shell", "uinput", "-"], stdin=subprocess.PIPE,
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.send(command="register", name="Radiin test pad", vid=0x045E, pid=0x02E0, bus="bluetooth",
                  configuration=[
                      {"type": "UI_SET_EVBIT", "data": ["EV_KEY", "EV_ABS"]},
                      {"type": "UI_SET_KEYBIT", "data": sorted(KEYS.values())},
                      {"type": "UI_SET_ABSBIT", "data": sorted(ABS.values())}],
                  abs_info=[axis(c, 0, 65535, CENTER, 255, 4095) for c in (0, 1, 3, 4)]
                  + [axis(c, 0, 1023, 0, 3, 63) for c in (2, 5)]
                  + [axis(c, -1, 1, 0, 0, 0) for c in (16, 17)])
        time.sleep(2.5)

    def send(self, **command):
        self.proc.stdin.write((json.dumps({"id": 1, **command}) + "\n").encode())
        self.proc.stdin.flush()

    def begin(self):
        require_focus()
        self.send(command="updateTimeBase")
        self.queued = 0.0

    def wait(self, ms):
        self.send(command="delay", duration=ms)
        self.queued += ms / 1000

    def emit(self, *triples):
        events = []
        for triple in triples:
            events += triple
        self.send(command="inject", events=events + [EV_SYN, 0, 0])

    def key(self, name, down):
        if name in ("l2", "r2"):
            self.emit([EV_ABS, ABS[name], 1023 if down else 0])
        else:
            self.emit([EV_KEY, KEYS[name], int(down)])

    def stick(self, side, angle=None, radius=1.0):
        x = y = CENTER
        if angle is not None:
            t = math.radians(angle)
            x = max(0, min(65535, round(CENTER + 32767 * radius * math.sin(t))))
            y = max(0, min(65535, round(CENTER - 32767 * radius * math.cos(t))))
        self.emit([EV_ABS, ABS[side + "x"], x], [EV_ABS, ABS[side + "y"], y])

    def tap(self, name, hold=50):
        self.key(name, True)
        self.wait(hold)
        self.key(name, False)
        self.wait(70)

    def hat(self, axis, value):
        self.emit([EV_ABS, ABS[axis], value])
        self.wait(50)
        self.emit([EV_ABS, ABS[axis], 0])
        self.wait(70)

    def flick(self, side, angle):
        # A thumb, not a teleport: pass through partial deflection both ways.
        for radius in (0.4, 0.8, 1.0):
            self.stick(side, angle, radius)
            self.wait(9)

    def center(self, side, angle):
        for radius in (0.7, 0.45, 0.2):
            self.stick(side, angle, radius)
            self.wait(8)
        self.stick(side)
        self.wait(60)

    def chord(self, btns, left, right):
        for b in btns:
            self.key(b, True)
            self.wait(25)
        self.flick("l", left)
        self.flick("r", right)
        self.wait(20)
        self.center("r", right)
        self.center("l", left)
        for b in reversed(btns):
            self.key(b, False)
            self.wait(25)

    def end(self, settle=0.7):
        time.sleep(self.queued + settle)

    def close(self):
        self.proc.stdin.close()
        try:
            self.proc.wait(5)
        except subprocess.TimeoutExpired:
            self.proc.kill()


SETUP = r"""
(var e2e-value "")
(def e2e-notes @[])
(define-pane "e2e" "Radiin end-to-end test"
  (fn [] [[:edit {:text "" :hint "test field" :scratch true :multiline true :color :text
                  :on-change |(set e2e-value $)}]]))
(defn e2e-table []
  (def out @[])
  (eachp [chord a] (keymaps "input")
    (def {:btns b :ls l :rs r} (parse-chord chord))
    (when (and l r (= :text (first a)))
      (array/push out
        (string (string/join (map string (string/bytes (in a 1))) ".") "|" (string/join b "+") "|"
                (in (centers-of (get-in config [:sticks :left])) l) "|"
                (in (centers-of (get-in config [:sticks :right])) r)))))
  (string/join out ","))
(open-pane "e2e")
:ok
"""


def main():
    shots = sys.argv[sys.argv.index("--shots") + 1] if "--shots" in sys.argv else None
    require_focus()
    if BACKUP.exists():
        # An interrupted run left this; it is the real config, the phone has test state.
        backup = BACKUP.read_bytes().decode()
    else:
        backup = lisp_str("(encode-config config)")
        BACKUP.parent.mkdir(exist_ok=True)
        BACKUP.write_bytes(backup.encode())
    failures = []
    total = 0

    def check(got, want, what):
        nonlocal total
        total += 1
        print(("PASS " if got == want else "FAIL ") + what + ("" if got == want else f": got {got!r}, want {want!r}"))
        if got != want:
            failures.append(what)

    def shot(name):
        if shots:
            require_focus()
            png = adb("exec-out", "screencap", "-p", binary=True)
            with open(f"{shots}/{name}.png", "wb") as f:
                f.write(png)

    def value():
        return lisp_str("e2e-value")

    def table():
        out = {}
        for row in lisp_str("(e2e-table)").split(","):
            code, btns, left, right = row.split("|")
            text = bytes(int(n) for n in code.split(".")).decode()
            out[text] = ([b for b in btns.split("+") if b], float(left), float(right))
        return out

    def clear():
        pad.begin()
        pad.key("r1", True)
        pad.wait(30)
        pad.chord([], *chords["a"][1:])
        pad.key("r1", False)
        pad.wait(60)
        pad.tap("b")
        pad.end()

    pad = None
    try:
        lisp("(change-config (fn [c] (table/clear c) (merge-into c (default-config)))) :ok")
        lisp('(close-pane "e2e") :ok')
        time.sleep(1)
        lisp(SETUP)
        time.sleep(2)
        require_focus()
        pad = Pad()
        adb("shell", "uiautomator dump /data/local/tmp/radiin-ui.xml")
        xml = adb("shell", "cat /data/local/tmp/radiin-ui.xml; rm /data/local/tmp/radiin-ui.xml")
        box = re.search(r'class="android\.widget\.EditText"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml)
        if not box:
            raise SystemExit("test field not found")
        x0, y0, x1, y1 = map(int, box.groups())
        require_focus()
        adb("shell", f"input tap {(x0 + x1) // 2} {(y0 + y1) // 2}")
        time.sleep(1.5)

        check(lisp("(truthy? (engaged?))"), "true", "a focused field engages input mode")
        check(lisp("(truthy? (st :shown))"), "true", "the IME window is shown")
        chords = table()

        def write(text):
            # Short bursts: whatever is under Radiin may be a terminal, so look often.
            for at in range(0, len(text), 5):
                burst(text[at:at + 5])

        def burst(text):
            pad.begin()
            for ch in text:
                if ch == " ":
                    pad.tap("a")
                elif ch.isupper():
                    pad.key("l1", True)
                    pad.wait(25)
                    pad.chord(*chords[ch.lower()])
                    pad.key("l1", False)
                    pad.wait(50)
                else:
                    pad.chord(*chords[ch])
            pad.end()

        shot("idle")
        pangram = "sphinx of black quartz, judge my vow."
        write(pangram)
        check(value(), pangram, "chorded pangram")

        clear()
        check(value(), "", "R1+chord sends a real Ctrl-A, B deletes")

        symbols = lisp_str("(string (get-in config [:layout :digits]) (get-in config [:layout :symbols]))")
        write(symbols)
        check(value(), symbols, "every symbol through the trigger layers")

        clear()
        write("Hello World")
        check(value(), "Hello World", "L1 shifts")

        clear()
        write("ac")
        pad.begin()
        pad.hat("hx", -1)
        pad.end()
        write("b")
        check(value(), "abc", "D-pad moves the cursor")

        clear()
        write("abcdefghij")
        pad.begin()
        pad.tap("b", hold=650)
        pad.end()
        check(len(value()) <= 6, True, "held B auto-repeats")

        clear()
        pad.begin()
        pad.flick("l", 0)
        pad.end(0.8)
        shot("left-held")
        pad.begin()
        pad.flick("r", 225)
        pad.end(0.8)
        shot("both-held")
        pad.begin()
        pad.center("r", 225)
        pad.center("l", 0)
        pad.key("l2", True)
        pad.end(0.8)
        shot("layer-held")
        pad.begin()
        pad.key("l2", False)
        pad.key("l1", True)
        pad.wait(40)
        pad.key("l2", True)
        pad.end(0.8)
        shot("super-held")
        pad.begin()
        pad.key("l2", False)
        pad.key("l1", False)
        pad.end()

        clear()
        hole = lisp_str(
            '(do (var h "") (for i 0 8 (for j 0 8 '
            '(when (and (nil? (lookup "input" (chord-id [] i j))) (lookup "input" (chord-id ["l2"] i j))) '
            '(set h (string (* 45 i) "|" (* 45 j)))))) h)')
        pad.begin()
        pad.chord(["l1", "l2"], *map(float, hole.split("|")))
        pad.end()
        check(value(), "", "Super on an empty slot does not decay into a Shifted symbol")

        # The brief's example, bound entirely from the controller.
        clear()
        pad.begin()
        pad.tap("start")
        pad.tap("x")
        pad.wait(200)
        pad.chord([], 0, 225)
        pad.end(1)
        shot("binder-menu")
        pad.begin()
        pad.tap("a")
        pad.wait(200)
        pad.chord(*chords["x"])
        pad.tap("x")
        pad.end(1)
        shot("binder-confirm")
        check(lisp("(truthy? (st :editor))"), "true", "the text field keeps focus under a prompt")
        pad.begin()
        pad.tap("a")
        pad.wait(400)
        pad.chord([], 0, 225)
        pad.end()
        check(value(), "x", 'bind LY- RX-Y+ to "x" by controller alone')
        clear()
        pad.begin()
        pad.chord([], 135, 0)
        pad.end()
        check(value(), "x", "and it lands on the mirrored chord too")

        lisp('(bind-all [["input" "y" [:seq [:text "mac"] [:wait 60] [:text "ro"]]]]) :ok')
        clear()
        pad.begin()
        pad.tap("y")
        pad.end()
        check(value(), "macro", "Y runs a macro")

        lisp("(change-config (fn [c] (table/clear c) (merge-into c (default-config)))) :ok")
        lisp("(set-split :left 5) (set-split :right 7) :ok")
        time.sleep(0.6)
        chords = table()
        clear()
        write("five by seven")
        check(value(), "five by seven", "5-split left, 7-split right")
        shot("split-5x7")

        lisp("(set-split :left 4) (set-split :right 4) :ok")
        time.sleep(0.6)
        chords = table()
        clear()
        write("four")
        check(value(), "four", "4-split on both")
        shot("split-4x4")

        pad.begin()
        pad.key("l3", True)
        pad.wait(40)
        pad.key("r3", True)
        pad.wait(40)
        pad.key("r3", False)
        pad.key("l3", False)
        pad.wait(100)
        pad.chord(*chords["e"])
        pad.end()
        check(value(), "four", "passthrough types nothing")
        check(lisp("(truthy? (engaged?))"), "false", "L3+R3 leaves input mode")
        shot("passthrough")
        pad.begin()
        pad.key("l3", True)
        pad.wait(40)
        pad.key("r3", True)
        pad.wait(40)
        pad.key("r3", False)
        pad.key("l3", False)
        pad.end()
        check(lisp("(truthy? (engaged?))"), "true", "L3+R3 comes back")

        # ---- nothing Android invents reaches the app (L3 was Enter in Termux)

        lisp("(change-config (fn [c] (table/clear c) (merge-into c (default-config)))) :ok")
        time.sleep(0.6)
        chords = table()

        def toggle(first="l3", second="r3", nudge=False):
            pad.key(first, True)
            pad.wait(40)
            if nudge:
                pad.flick(first[0], 180)
                pad.wait(120)
            pad.key(second, True)
            pad.wait(50)
            if nudge:
                pad.center(first[0], 180)
            pad.key(second, False)
            pad.key(first, False)

        def invented(steps):
            keylog("start")
            pad.begin()
            steps()
            pad.end(1.0)
            return [k for k in keylog("read") if "~" in k]

        check(invented(toggle), [], "leaving input mode invents no key")
        for button in ("l3", "r3", "start", "select"):
            check(invented(lambda: pad.tap(button)), [], f"passthrough {button} invents no key")

        def nudged_click():
            pad.key("l3", True)
            pad.flick("l", 180)
            pad.wait(150)
            pad.center("l", 180)
            pad.key("l3", False)

        check(invented(nudged_click), [], "a stick nudged while clicking invents no arrow")

        # Positive controls: "no key arrived" is worthless from a log that cannot see one.
        def bare_flick():
            pad.flick("l", 180)
            pad.wait(150)
            pad.center("l", 180)

        check(any("DPAD_CENTER" in k for k in invented(lambda: pad.tap("a"))), True, "control: the log sees A become DPAD_CENTER")
        check(any("DPAD_DOWN" in k for k in invented(bare_flick)), True, "control: the log sees a stick become an arrow")
        for label, steps in (("L3 then R3", lambda: toggle()), ("R3 then L3", lambda: toggle("r3", "l3")),
                             ("nudged L3 then R3", lambda: toggle(nudge=True))):
            if lisp("(truthy? (engaged?))") == "true":
                check(invented(toggle), [], f"off again before {label}")
            check(invented(steps), [], f"waking with {label} invents no key")
            check(lisp("(truthy? (engaged?))"), "true", f"{label} wakes input mode")

        # ---- numbers and symbols live apart; R2 clears

        clear()
        write("egh42?'")
        check(value(), "egh42?'", "letters, numbers and symbols all type")
        check((chords["e"][0], chords["4"][0], chords["?"][0]), ([], ["r2"], ["l2"]), "each class has its own layer")

        clear()
        pad.begin()
        pad.tap("l1")
        pad.tap("l1")
        pad.tap("r2", hold=80)
        pad.chord(*chords["a"])
        pad.end()
        check(value(), "a", "R2 clears a locked Shift")
        for button, what in (("r3", "nav"), ("l3", "more"), ("start", "leader")):
            pad.begin()
            pad.tap(button)
            pad.end()
            check(lisp(f'(truthy? (or (= "{what}" (st :mode)) (= "{what}" (st :prefix))))'), "true", f"{what} opens")
            shot(f"state-{what}")
            pad.begin()
            pad.tap("r2", hold=80)
            pad.end()
            check(lisp('(truthy? (and (= "input" (st :mode)) (nil? (st :prefix))))'), "true", f"R2 leaves {what}")

        # ---- the wheels stay up while binding, both orientations

        for way, value_ in (("portrait", 1), ("landscape", 0)):
            orient(value_)
            shot(f"idle-{way}")
            lisp('(run-command "bind") :ok')
            time.sleep(1)
            pad.begin()
            pad.flick("l", 90)
            pad.end(0.8)
            check(lisp("(truthy? (and (st :capture) (st :shown) (st :editor)))"), "true", f"{way}: capture is shown over the field")
            shot(f"capture-{way}")
            pad.begin()
            pad.flick("r", 0)
            pad.wait(30)
            pad.center("r", 0)
            pad.center("l", 90)
            pad.end(1)
            pad.begin()
            pad.tap("a")
            pad.end(0.8)
            pad.begin()
            pad.flick("l", 90)
            pad.end(0.8)
            check(lisp("(truthy? (= :text (get-in st [:modal :kind])))"), "true", f"{way}: the binder asks for text")
            shot(f"binder-text-{way}")
            pad.begin()
            pad.center("l", 90)
            pad.chord(*chords["q"])
            pad.tap("x")
            pad.end(1)
            shot(f"binder-notes-{way}")
            pad.begin()
            pad.tap("select")
            pad.end(1)
            check(lisp("(truthy? (st :editor))"), "true", f"{way}: the field keeps focus")
        orient(-1)

        # ---- Y and L1+Y walk fields forwards and back

        lisp('(var e2e-fields @["" "" ""]) (close-pane "e2e") '
             '(define-pane "e2e-fields" "Field order" (fn [] (seq [i :range [0 3]] '
             '[:edit {:text "" :hint (string "field " i) :scratch true :color :text '
             ':on-change |(put e2e-fields i $)}]))) (open-pane "e2e-fields") :ok')
        time.sleep(2)
        require_focus()
        adb("shell", "uiautomator dump /data/local/tmp/radiin-ui.xml")
        xml = adb("shell", "cat /data/local/tmp/radiin-ui.xml; rm /data/local/tmp/radiin-ui.xml")
        box = re.search(r'class="android\.widget\.EditText"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml)
        if not box:
            raise SystemExit("field-order test fields not found")
        x0, y0, x1, y1 = map(int, box.groups())
        require_focus()
        adb("shell", f"input tap {(x0 + x1) // 2} {(y0 + y1) // 2}")
        time.sleep(1.5)
        write("a")
        pad.begin()
        pad.tap("y")
        pad.end()
        write("b")
        pad.begin()
        pad.tap("y")
        pad.end()
        write("c")
        pad.begin()
        pad.key("l1", True)
        pad.wait(50)
        pad.tap("y")
        pad.key("l1", False)
        pad.end()
        write("d")
        check(lisp_str('(string/join e2e-fields "|")'), "a|bd|c", "L1+Y returns to the previous field")
        pad.begin()
        pad.tap("l1")
        pad.tap("y")
        pad.end()
        write("e")
        check(lisp_str('(string/join e2e-fields "|")'), "ae|bd|c", "tapped L1, then Y, also goes back")

        # ---- binding from a pane, where no keyboard is up

        lisp('(close-pane "e2e-fields") (open-pane "keymap") :ok')
        time.sleep(2)
        lisp('(run-command "bind") :ok')
        time.sleep(1.2)
        pad.begin()
        pad.flick("l", 90)
        pad.end(0.8)
        check(lisp("(truthy? (st :capture))"), "true", "a pane can start a capture")
        check(lisp("(truthy? (or (not (st :shown)) (nil? (pane-header))))"), "true", "and shows one prompt")
        shot("capture-pane")
        lisp("(put st :capture nil) (refresh-panes) (sync-engaged) :ok")
        pad.begin()
        pad.center("l", 90)
        pad.end()
        lisp('(close-pane "keymap") :ok')
    finally:
        if pad:
            pad.close()
        orient(-1)
        lisp("(put st :capture nil) (put st :modal nil) (sync-engaged) :ok")
        restore = base64.b64encode(backup.encode()).decode()
        chunks = ",".join(str(b) for b in base64.b64decode(restore))
        lisp(f'(def saved (string/from-bytes ;(map scan-number (string/split "," "{chunks}")))) '
             "(change-config (fn [c] (table/clear c) (merge-into c (decode-config saved)))) :ok")
        if lisp_str("(encode-config config)") != backup:
            raise SystemExit(f"config restore could not be verified; your config is in {BACKUP}")
        BACKUP.unlink()

    print(f"{total - len(failures)}/{total} passed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())

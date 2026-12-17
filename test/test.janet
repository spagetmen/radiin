# Behavioral tests: real native core, real Lisp, fake Android, virtual clock.
# Everything goes through on-event, exactly as it does on the phone.

(var checks 0)
(def failures @[])

(defn check [ok what]
  (++ checks)
  (unless ok (array/push failures what)))

(defn check= [got want what]
  (check (deep= (freeze got) (freeze want)) (string/format "%s: got %q, want %q" what got want)))

# ---- fake Android

(var clock 10000)
(def sent @[])
(def files @{})
(def surfaces @{})
(def fake-timers @{})
(def logs @[])
(def ops-seen @{})

(defn now [] clock)

(defn host [op & args]
  # Whatever Lisp hands Android must survive the real wire format.
  (def a (rd/roundtrip (array ;args)))
  (put ops-seen op true)
  (case op
    :timer (do (put fake-timers (in a 0) (+ clock (in a 1))) nil)
    :timer-cancel (do (put fake-timers (in a 0) nil) nil)
    :commit (do (array/push sent [:commit (in a 0)]) nil)
    :key (do (array/push sent [:key (in a 0) (sort (array ;(map keyword (in a 1))))]) nil)
    :char-key (do (array/push sent [:char (in a 0) (sort (array ;(map keyword (in a 1))))]) nil)
    :rumble (do (array/push sent [:rumble (in a 2)]) nil)
    :read (get files (in a 0))
    :write (do (put files (in a 0) (in a 1)) nil)
    :surface (do (put surfaces (in a 0) a) nil)
    :surface-close (do (put surfaces (in a 0) nil) nil)
    :status @{:package "com.lukefaez.radiin"}
    :apps @[@{:label "Termux" :package "com.termux"}]
    :log (do (array/push logs (in a 0)) nil)
    :can-overlay false
    :pane-visible false
    nil))

(defn advance [ms]
  (def target (+ clock ms))
  (var guard 0)
  (forever
    (var due nil)
    (eachp [id at] fake-timers
      (when (and (<= at target) (or (nil? due) (< at (fake-timers due)))) (set due id)))
    (unless due (break))
    (when (> (++ guard) 5000) (error "timer storm"))
    (set clock (max clock (fake-timers due)))
    (put fake-timers due nil)
    (on-event "timer" due))
  (set clock target))

(defn out
  "Output since the last call, without rumble."
  []
  (def r (filter |(not= :rumble (first $)) sent))
  (array/clear sent)
  r)

(defn typed []
  (string ;(seq [e :in (out) :when (= :commit (first e))] (in e 1))))

# ---- fake thumbs

(def pad @{:lx 0 :ly 0 :rx 0 :ry 0 :lt 0 :rt 0 :hx 0 :hy 0})

(defn sample []
  (on-event "axes" clock (pad :lx) (pad :ly) (pad :rx) (pad :ry)
            (pad :lt) (pad :rt) (pad :hx) (pad :hy)))

(defn deflect [side angle &opt r]
  (default r 1)
  (def [x y] (polar 0 0 r angle))
  (if (= side :left) (merge-into pad {:lx x :ly y}) (merge-into pad {:rx x :ry y}))
  (advance 8)
  (sample))

(defn neutral [side]
  (if (= side :left) (merge-into pad {:lx 0 :ly 0}) (merge-into pad {:rx 0 :ry 0}))
  (advance 8)
  (sample)
  (advance 55))

(defn press [b]
  (advance 8)
  (case b
    "l2" (do (put pad :lt 1) (sample))
    "r2" (do (put pad :rt 1) (sample))
    (on-event "key" b true clock)))

(defn lift [b]
  (advance 8)
  (case b
    "l2" (do (put pad :lt 0) (sample))
    "r2" (do (put pad :rt 0) (sample))
    (on-event "key" b false clock)))

(defn tap [b]
  (press b)
  (advance 30)
  (lift b)
  (advance 20))

(defn angle-of [side i]
  (in (centers-of (get-in config [:sticks side])) i))

(defn perform [chord]
  (def {:btns btns :ls ls :rs rs} (parse-chord chord))
  (each b btns (press b))
  (when ls (deflect :left (angle-of :left ls)))
  (when rs (deflect :right (angle-of :right rs)))
  (when rs (neutral :right))
  (when ls (neutral :left))
  (each b (reverse btns) (lift b))
  (advance 20))

(defn chord-typing [text]
  (first (sort (seq [[chord a] :pairs (keymaps "input")
                     :when (and (indexed? a) (same-action? a [:text text])
                                (= :number (type ((parse-chord chord) :ls))))]
                 chord))))

(defn fresh []
  (table/clear files)
  (table/clear fake-timers)
  (table/clear surfaces)
  (table/clear open-panes)
  (array/clear history)
  (each k [:modal :capture :monitor :recording :message :manual :prefix] (put st k nil))
  (each t [:down :swallowed :held :oneshot :locked] (table/clear (st t)))
  (put st :mode "input")
  (eachk k pad (put pad k 0))
  (on-event "boot" {:width 411 :height 900 :landscape false :devices [{:name "Test pad" :rumble true}]})
  (on-event "ime" true)
  (on-event "shown" true)
  (on-event "editor" {:active true :secure false})
  (advance 500)
  (array/clear sent)
  (array/clear logs))

(defn choose
  "Accept the minibuffer item with this value."
  [value]
  (def m (st :modal))
  (def i (when m (find-index |(= value ($ :value)) (m :matches))))
  (check i (string/format "prompt offers %q" value))
  (when i
    (put m :sel i)
    (tap "a")))

# ---- late binding: the promise made to hackers

(defn late-a [] 1)
(defn late-b [] (late-a))
(defn late-a [] 2)
(check= (late-b) 2 "redefining a function affects existing callers")

# ---- codec

(each v [nil true false 0 -1.5 1e30 "héllo ⌫ 🙂" :kw @[1 @[2 @{:a "b"}]] @{:x 1 "y" @[]}]
  (check= (rd/roundtrip v) v "codec round trip"))
(check (not (first (protect (rd/roundtrip inc)))) "functions do not cross the bridge")
(let [cyclic @[]]
  (array/push cyclic cyclic)
  (check (not (first (protect (rd/roundtrip cyclic)))) "cycles are rejected"))
(check (not (first (protect (rd/decode "\x06\xff\xff\xff\xff")))) "huge list length is rejected")
(check (not (first (protect (rd/decode "\x04\xff\xff\xff\x7f")))) "huge string length is rejected")
(def rng (math/rng 7))
(for i 0 200000
  (def b (math/rng-buffer rng (math/rng-int rng 24)))
  (when (pos? (length b)) (put b 0 (mod (in b 0) 9)))
  (protect (rd/decode b)))
(check true "decoder survived fuzzing")

# ---- recognizer

(def s (rd/stick))
(defn feed [r angle t]
  (def [x y] (polar 0 0 r angle))
  (rd/stick-feed s x y t))

(for n 4 9
  (each rot [0 10 -22.5]
    (def cs (even-centers n rot))
    (rd/stick-config s {:centers cs})
    (eachp [i c] cs
      (each off [0 (* 0.45 (/ 360 n)) (* -0.45 (/ 360 n))]
        (rd/stick-reset s)
        (check= (feed 1 (+ c off) 1000) i (string "split " n " rot " rot " sector " i))))))

(rd/stick-config s {:centers (even-centers 8) :hysteresis 4 :flick-ms 70 :settle-ms 25 :rebound-ms 45})
(check= (feed 0.5 0 1000) nil "below engage radius is neutral")
(check= (feed 0.9 0 1010) 0 "engages")
(check= (feed 0.95 45 1030) 1 "flick window follows immediately")
(check= (feed 0.95 24 1200) 1 "hysteresis holds near the boundary")
(check= (feed 0.95 2 1210) 1 "settle delays a late change")
(check (rd/stick-deadline s) "a pending change asks for a tick")
(check= (rd/stick-tick s 1236) 0 "tick promotes a held change")
(check= (feed 0.45 120 1250) 0 "angle is latched between the radii")
(check= (feed 0.1 180 1260) nil "releases")
(check= (feed 0.7 180 1270) nil "spring-back is ignored")
(check= (feed 0.95 180 1275) 4 "a hard flick overrides the lockout")
(feed 0 0 1300)
(check= (feed 0.7 90 1310) nil "lockout again")
(check= (rd/stick-tick s 1346) 2 "held through the lockout engages on tick")
(check= (rd/stick-feed s math/nan 0 1400) 2 "NaN is ignored")
(check= (rd/stick-feed s math/inf 0 1400) 2 "infinity is ignored")
(check (not (first (protect (rd/stick-config s {:centers [0 1 2]})))) "3-split is refused")
(check (not (first (protect (rd/stick-config s {:centers (even-centers 9)})))) "9-split is refused")
(check (not (first (protect (rd/stick-config s {:centers [0 2 90 180]})))) "colliding centers are refused")
(check (not (first (protect (rd/stick-config s {:centers (even-centers 4) :engage 0.2 :release 0.3}))))
       "release above engage is refused")

# ---- geometry

(check= (sector-name :left 0) "LY-" "LY-")
(check= (sector-name :right 225) "RX-Y+" "RX-Y+")
(check= (sector-name :left 72) "L72°" "odd angle")
(check= (signed-delta 350 10) 20 "wrap delta")
(check= (chord-id ["r2" "a" "l1"] 2 5) "l1+r2+a+ls:2+rs:5" "canonical chord")

# ---- every binding of every split, performed physically

(def printable (seq [c :range [33 127] :when (not (and (>= c 65) (<= c 90)))] (string/from-bytes c)))
(var gestures 0)

(for nl 4 9
  (for nr 4 9
    (fresh)
    (set-split :left nl)
    (set-split :right nr)
    (advance 100)
    (def tag (string nl "x" nr))
    (def have (typable keymaps))
    (each ch printable (check (get have ch) (string tag " cannot type " ch)))
    (check= (audit) @[] (string tag " audit"))

    (each name ["input" "more"]
      (eachp [chord a] (get keymaps name)
        (def {:ls ls :rs rs} (parse-chord chord))
        (when (and ls rs)
          (when (= name "more") (tap "l3"))
          (array/clear sent)
          (perform chord)
          (++ gestures)
          (def got (out))
          (if (= :text (first a))
            (check= got [[:commit (in a 1)]] (string tag " " name " " chord))
            (check (and (= 1 (length got)) (has-item? [:key :char] (first (first got))))
                   (string tag " " name " " chord " did not press a key"))))))))

# ---- the example from the brief: LY- and RX-Y+ = "x"

(fresh)
(bind "input" "ls:0+rs:5" [:text "x"])
(out)
(perform "ls:0+rs:5")
(check= (typed) "x" "LY- RX-Y+ types x")
(deflect :right 225)
(deflect :left 0)
(neutral :left)
(neutral :right)
(check= (typed) "x" "stick order does not matter")
(deflect :left 0)
(repeat 3 (deflect :right 225) (neutral :right))
(neutral :left)
(check= (typed) "xxx" "hold one stick, roll the other")
(deflect :left 0)
(neutral :left)
(check= (out) [] "an abandoned single flick types nothing")
(deflect :left 0)
(deflect :right 225)
(tap "a")
(neutral :right)
(neutral :left)
(check= (typed) "x " "rollover commits the chord before the button")

(set-option [:behavior :commit] :engage)
(deflect :left 0)
(deflect :right 225)
(check= (typed) "" "engage mode waits for the dwell")
(advance 80)
(check= (typed) "x" "engage mode commits without release")
(neutral :right)
(neutral :left)
(check= (typed) "" "engage mode does not commit twice")

# ---- modifiers and layers

(fresh)
(check (all (fn [[_ c]] (not (empty? ((parse-chord c) :btns)))) (where-is [:key "<f5>"])) "rare keys sit behind a trigger")
(def e-chord (chord-typing "e"))
(press "l1") (press "l2")
(perform e-chord)
(lift "l2") (lift "l1")
(check= (out) [[:char "e" [:super]]] "hold L1+L2 is Super")

(press "l1") (press "l2") (lift "l2") (lift "l1")
(check (get-in st [:oneshot :super]) "tap L1+L2 is one-shot Super")
(perform e-chord)
(check= (out) [[:char "e" [:super]]] "one-shot applies")
(perform e-chord)
(check= (typed) "e" "one-shot is consumed")

(press "l1") (perform e-chord) (lift "l1")
(check= (typed) "E" "L1 shifts")
(tap "l1") (tap "l1")
(check (get-in st [:locked :shift]) "double tap locks")
(perform e-chord) (perform e-chord)
(check= (typed) "EE" "lock persists")
(tap "l1")
(perform e-chord)
(check= (typed) "e" "third tap clears")

(press "r1") (tap "a") (lift "r1")
(check= (out) [[:key "SPACE" [:ctrl]]] "Ctrl-Space")
(press "r1") (tap "up") (lift "r1")
(check= (out) [[:key "DPAD_UP" [:ctrl]]] "Ctrl-Up")

(tap "l2")
(check= (out) [[:key "ESCAPE" []]] "a quick L2 tap is Esc")
(press "l2") (advance 600) (lift "l2")
(check= (out) [] "holding L2 to read which-key types nothing")
(press "l2") (deflect :left 0) (neutral :left) (lift "l2")
(check= (out) [] "an abandoned layer chord types nothing")

(def zero (first (filter |(string/find "r2" $) (map last (where-is [:text "0"])))))
(def zp (parse-chord zero))
(each b (zp :btns) (press b))
(deflect :left (angle-of :left (zp :ls)))
(deflect :right (angle-of :right (zp :rs)))
(each b (zp :btns) (lift b))
(neutral :right) (neutral :left)
(check= (typed) "0" "releasing the layer before the sticks keeps the layer")

# ---- a held modifier combination never decays into the smaller one inside it

(for nl 4 9
  (for nr 4 9
    (fresh)
    (set-split :left nl)
    (set-split :right nr)
    (def tag (string nl "x" nr))
    (each btns [["l1" "l2"] ["l1" "r1"] ["l1" "l2" "r2"]]
      (def want (mod-of "input" (if (= 3 (length btns)) ["l1" "l2"] btns)))
      (for i 0 nl
        (for j 0 nr
          (when-let [r (resolve-chord "input" "input" btns i j)]
            (check (or (empty? (r :mods)) (has-item? (r :mods) want))
                   (string/format "%s %q %d,%d lost %q: %q" tag btns i j want r))))))))

(fresh)
(var hole nil)
(for i 0 8
  (for j 0 8
    (when (and (nil? (lookup "input" (chord-id [] i j)))
               (lookup "input" (chord-id ["l2"] i j)))
      (set hole (chord-id [] i j)))))
(check hole "the default layout has an empty bare slot with a symbol behind L2")
(when hole
  (press "l1") (press "l2")
  (perform hole)
  (lift "l2") (lift "l1")
  (check= (out) [] "Super on an empty slot types nothing"))

# ---- repeat

(fresh)
(press "b")
(advance 600)
(lift "b")
(def n-del (length (filter |(= "DEL" (get $ 1)) (out))))
(check (and (>= n-del 4) (<= n-del 7)) (string "held backspace repeats, got " n-del))
(advance 1000)
(check= (out) [] "repeat stops on release")

# ---- macros on A B X Y

(fresh)
(bind-all [["input" "a" [:seq [:text "git "] [:text "status"] [:key "RET"]]]
           ["input" "b" [:lisp "(emit-text (string (+ 40 2)))"]]
           ["input" "x" [:seq [:text "1"] [:wait 100] [:text "2"]]]
           ["input" "y" [:cmd "nav-toggle"]]])
(tap "a")
(check= (out) [[:commit "git "] [:commit "status"] [:key "ENTER" []]] "A macro")
(tap "b")
(check= (typed) "42" "B Lisp macro")
(tap "x")
(check= (typed) "1" "X before its wait")
(advance 120)
(check= (typed) "2" "X after its wait")
(tap "y")
(check= (st :mode) "nav" "Y mode switch")
(perform "ls:4")
(check= (out) [[:key "DPAD_DOWN" []]] "nav flick")

(fresh)
(run-command "macro-record")
(perform (chord-typing "t"))
(perform (chord-typing "o"))
(tap "b")
(run-command "macro-record")
(check (st :capture) "finishing a recording asks for a chord")
(tap "y")
(choose :apply)
(out)
(tap "y")
(check= (out) [[:commit "to"] [:key "DEL" []]] "recorded macro replays")

# ---- interactive binding

(fresh)
(tap "start")
(check= (st :prefix) "leader" "Menu opens the leader map")
(tap "x")
(check (st :capture) "leader x starts binding")
(press "l1") (press "r2")
(deflect :left 0)
(deflect :right 225)
(neutral :right) (neutral :left)
(lift "r2") (lift "l1")
(check= (get-in st [:modal :kind]) :choice "capture leads to the action menu")
(check= (out) [] "capture executes nothing")
(choose :text)
(perform (chord-typing "h"))
(perform (chord-typing "i"))
(check= (get-in st [:modal :input]) "hi" "chords type into the minibuffer")
(check= (out) [] "minibuffer typing does not reach the app")
(tap "x")
(choose :apply)
(out)
(press "l1") (press "r2")
(perform "ls:0+rs:5")
(lift "r2") (lift "l1")
(check= (typed) "hi" "the new binding works")
(check (string/find "hi" (files "config.jdn")) "the binding was saved")

(run-command "undo")
(out)
(check (nil? (get-in config [:keymap "input" "l1+r2+ls:0+rs:5"])) "undo removes it")

(run-command "bind")
(tap "b")
(check (st :modal) "capturing B opens the menu instead of cancelling")
(tap "b")
(check (not (st :modal)) "B backs out of a menu")

# ---- conflicts

(fresh)
(check (blocked? (assess [["global" "l3+r3" :unbound]])) "cannot delete the only toggle")
(check (blocked? (assess [["input" "l3+r3" [:text "q"]]])) "cannot shadow the toggle in input")
(check (blocked? (assess [["global" "select+start" :unbound]])) "cannot lose the palette")
(check (blocked? (assess [["input" "ls:8+rs:1" [:text "q"]]])) "cannot bind a missing sector")

(def e (chord-typing "e"))
(def z (chord-typing "z"))
(defn warns? [edits s]
  (truthy? (some |(string/find s ($ :text)) (assess edits))))
(check (warns? [["input" e [:text "z"]]] "Replaces") "replacement is reported")
(check (warns? (both-hands [["input" e [:text "z"]]]) "No longer typable: e") "lost characters are reported")
(check (warns? [["input" "a+b" [:text "ab"]]] "stop auto-repeating") "timing change is reported")
(check (warns? [["input" "select" [:text "q"]]] "Hides") "shadowing is reported")
(check (warns? [["input" "r1+l2" [:mod :super]]] "not the") "layer shadowed by a modifier is reported")
(check (warns? [["input" "ls:0" [:text "q"]]] "abandon") "single flick hazard is reported")
(def e-z (both-hands [["input" e [:text "z"]] ["input" z [:text "e"]]]))
(check= (filter |(= :warn ($ :level)) (assess e-z))
        (filter |(string/find "Replaces" ($ :text)) (assess e-z))
        "a swap loses nothing")

(run-command "bind")
(perform e)
(choose :text)
(perform z)
(tap "x")
(choose :swap)
(out)
(perform e)
(perform z)
(check= (typed) "ze" "swap exchanged both chords")

(bind "input" "a+b" [:text "ab"])
(out)
(press "a")
(check= (out) [] "A now waits for release")
(press "b") (lift "b") (lift "a")
(check= (typed) "ab" "A+B chord")
(tap "a")
(check= (typed) " " "A alone still works as a tap")

(bind "input" "select" :unbound)
(check (nil? (lookup "input" "select")) "unbind masks an inherited binding")
(bind "input" "select" nil)
(check (lookup "input" "select") "reset restores it")

# ---- passthrough

(fresh)
(on-event "editor" {:active false})
(out)
(check= (on-event "key" "a" true clock) false "A reaches the app")
(check= (on-event "key" "a" false clock) false "A release reaches the app")
(check= (sample) false "axes reach the app")
(deflect :left 0) (deflect :right 90) (neutral :right) (neutral :left)
(check= (out) [] "passthrough types nothing")
(check= (on-event "key" "l3" true clock) false "first half of the wake chord passes")
(check= (on-event "key" "r3" true clock) true "wake chord is swallowed")
(check (engaged?) "wake chord engages")
(check= (on-event "key" "r3" false clock) true "its release is swallowed")
(check= (on-event "key" "l3" false clock) false "a passed press has its release passed")
(check= (st :prefix) nil "waking does not also open the L3 keymap")

(press "l3") (press "r3")
(check= (on-event "key" "r3" false clock) true "toggle off swallows its release")
(check= (on-event "key" "l3" false clock) true "and the other one")
(check (not (engaged?)) "toggled off")

(on-event "editor" {:active true})
(check (engaged?) "an editor engages automatically")
(press "a")
(on-event "editor" {:active false})
(check= (on-event "key" "a" false clock) true "a consumed press has its release consumed")

# ---- keys Android invents: an L3 click must never be Enter in a terminal

(fresh)
(set-input false)
(defn fb [from down &opt code] (on-event "fallback" from (or code 23) down))
(check= (on-event "key" "l3" true clock) false "passthrough: the app gets the real L3")
(check= (fb "l3" true) true "but never the DPAD_CENTER made from it")
(check= (fb "stick" true 21) true "nor an arrow from the nudge of clicking")
(on-event "key" "l3" false clock)
(check= (fb "l3" false) true "the invented release is swallowed")
(check= (fb "stick" false 21) true "a swallowed invented press has its release swallowed")
(each b ["r3" "start" "select"]
  (on-event "key" b true clock)
  (check= (fb b true) true (string b " never becomes another key"))
  (on-event "key" b false clock)
  (check= (fb b false) true (string b " release neither")))
(check= (fb "a" true) false "other buttons still navigate in passthrough")
(check= (fb "a" false) false "and release")
(check= (fb "stick" true 20) false "sticks still navigate in passthrough")
(fb "stick" false 20)
(set-input true)
(each from ["a" "stick" "unknown"]
  (check= (fb from true) true "no invented key reaches the app in input mode")
  (fb from false))

# ---- secure fields

(fresh)
(on-event "editor" {:active true :secure true})
(var leaked 0)
(def spy (fn [r] (++ leaked)))
(add-hook :action spy)
(perform (chord-typing "e"))
(remove-hook :action spy)
(check= leaked 0 "hooks do not see secure input")
(deflect :left 0)
(def seen (string/format "%q" (stick-visual :left 100 100 90)))
(check (not (string/find (color :hot) seen)) "secure fields show no highlight")
(neutral :left)
(put st :recording @[])
(perform (chord-typing "e"))
(check= (st :recording) @[] "secure input is never recorded")
(put st :recording nil)

# ---- escape hatch

(fresh)
(run-command "palette")
(press "select") (press "start")
(advance 2100)
(check (not (st :modal)) "hatch closes prompts")
(check (not (engaged?)) "hatch drops to passthrough")
(lift "start") (lift "select")

(fresh)
(capture-chord "x" (fn [_]))
(press "select") (press "start")
(advance 2100)
(check (not (st :capture)) "hatch cancels capture")
(lift "start") (lift "select")

# ---- renaming buttons cannot lock you out

(fresh)
(rename-signal "l3" "m1")
(check (nil? (get-in config [:aliases "l3"])) "renaming away the only toggle is blocked")
(rename-signal "x" "m1")
(check= (get-in config [:aliases "x"]) "m1" "an ordinary rename works")

(fresh)
(set-option [:aliases "start"] "m1") # as an imported config could
(check (not (empty? (audit))) "the audit reports the lost palette")
(press "select") (press "start")
(advance 2100)
(check (not (engaged?)) "the hatch ignores renames")
(lift "start") (lift "select")

(fresh)
(on-event "editor" {:active true :secure true})
(var moves 0)
(def stick-spy (fn [& _] (++ moves)))
(add-hook :sector stick-spy)
(deflect :left 0) (neutral :left)
(remove-hook :sector stick-spy)
(check= moves 0 "sector hooks do not see secure input")
(check (> callback-serial 63) "callback ids do not restart at 1")

# ---- splits keep custom bindings

(fresh)
(bind-all [["input" "ls:0+rs:0" [:text "N"]] ["input" "ls:1+rs:0" [:text "NE"]]
           ["input" "ls:4+rs:2" [:text "S"]]])
(set-split :left 4)
(check= (get-in config [:keymap "input" "ls:0+rs:0"]) @[:text "N"] "nearest angle wins")
(check= (get-in config [:keymap "input" "ls:2+rs:2"]) @[:text "S"] "south follows south")
(def kept (+ (length (get-in config [:keymap "input"])) (length (config :parked))))
(check= kept 3 "nothing is dropped silently")
(set-split :left 5)
(set-split :right 7)
(check= [(get-in config [:sticks :left :n]) (get-in config [:sticks :right :n])] [5 7] "5 left, 7 right")

# ---- persistence and hostile config

(fresh)
(bind "input" "y" [:text "why\n\"quoted\" λ 🙂"])
(set-option [:tuning :engage] 0.71)
(def saved (files "config.jdn"))
(fresh)
(put files "config.jdn" saved)
(on-event "boot" {:width 411})
(check= (get-in config [:tuning :engage]) 0.71 "tuning survives restart")
(check= (get-in config [:keymap "input" "y"]) @[:text "why\n\"quoted\" λ 🙂"] "binding survives restart")
(check= (encode-config (decode-config saved)) saved "save is stable")

(def hostile
  (decode-config
    `{:version 1 :tuning {:engage 99 :release "no"} :sticks {:left {:n 40}}
      :keymap {"input" {"a" [:evil] "b" [:text "ok"]}}}`))
(check= (get-in hostile [:tuning :engage]) 0.95 "values are clamped")
(check= (get-in hostile [:sticks :left :n]) 8 "split is clamped")
(check= (get-in hostile [:keymap "input"]) @{"b" @[:text "ok"]} "invalid actions are dropped")
(check (not (first (protect (decode-config `{:version 99}`)))) "future versions are refused")

(put files "config.jdn" "{:broken")
(on-event "boot" {:width 411})
(check= (files "config.jdn.bad") "{:broken" "corrupt config is kept aside")
(check= (get-in config [:sticks :left :n]) 8 "and defaults load")

(fresh)
(put files "init.janet" "(this is broken")
(check= (on-event "boot" {:width 411}) true "broken init.janet cannot stop boot")

# ---- calibration

(fresh)
(calibrate)
(advance 1900)
(check= (cal :step) :range "rest step finishes")
(for i 0 49
  (def a (* i 15))
  (deflect :left a 0.9)
  (deflect :right a 0.9))
(neutral :left) (neutral :right)
(check= (cal :step) :flick "range step finishes")
(while (and cal (= :flick (cal :step)))
  (def [side _ a] (cal-flick-target))
  (deflect side (+ a 6) 0.88)
  (neutral side))
(check= (cal :step) :done "flick step finishes")
(tap "a")
(check (not (st :monitor)) "wizard releases the controller")
(check (< (angle-distance 6 (first (centers-of (get-in config [:sticks :left])))) 0.5) "centers follow the thumb")
(check (< (math/abs (- 0.882 (get-in config [:sticks :right :scale]))) 0.01) "range is learned")

(fresh)
(calibrate)
(set-split :left 5)
(check (not (first (protect (cal-save)))) "calibration for an old split is refused")
(check (nil? (get-in config [:sticks :left :centers])) "and writes no centers")
(check (not (st :monitor)) "and releases the controller")

# ---- what the overlay says

(fresh)
(press "l1") (press "l2")
(check (not (string/find "s-e" (string/format "%q" (stick-visual :left 100 100 90))))
       "wedges do not repeat the held modifier")
(lift "l2") (lift "l1")
(fresh)
(check (some |(= ["R2" "clear/123"] (tuple ;$)) (button-hints)) "idle hints show the R2 layer")
(check (some |(= ["L2" "Esc/#+="] (tuple ;$)) (button-hints)) "idle hints show the L2 layer")
(check (some |(= ["Y" "next/L1:prev"] (tuple ;$)) (button-hints)) "idle hints show the way to the previous field")
(on-event "editor" {:active true :secure true})
(unbound [] 0 0)
(check= (get-in st [:message :text]) "Unbound chord" "secure fields do not name the unbound chord")

# ---- every view renders and crosses the bridge

(each landscape [false true]
  (each [nl nr] [[4 4] [5 7] [8 8] [4 8]]
    (fresh)
    (set-split :left nl)
    (set-split :right nr)
    (on-event "screen" {:width (if landscape 870 411) :landscape landscape})
    (check (surfaces "ime") "IME view renders")
    (deflect :left 0)
    (def view (string/format "%q" (surfaces "ime")))
    (check (string/find (color :hot) view) "held sector is highlighted")
    (neutral :left)
    (eachk name panes
      (open-pane name)
      (def view (string/format "%q" (surfaces (string "pane:" name))))
      (check (not (string/find "Pane error" view)) (string "pane " name ": " view)))
    (table/clear open-panes)
    (run-command "palette")
    (check (surfaces "ime") "palette renders")
    (put st :modal nil)
    (on-event "devices" [])
    (check (surfaces "ime") "no-controller view renders")))

(fresh)
(open-pane "splits")
(var five nil)
(defn find-five [node]
  (def [tag props kids] node)
  (when (and (nil? five) (= tag :button) (= "5" (get props :text))) (set five (get props :on-tap)))
  (each k kids (find-five k)))
(find-five (get-in surfaces ["pane:splits" 2]))
(on-event "ui" five nil)
(check= (get-in config [:sticks :left :n]) 5 "a tap on a rendered button works")

# ---- nothing invisible keeps the controller

(fresh)
(calibrate)
(check (engaged?) "the wizard owns the controller")
(on-event "editor" {:active false})
(on-event "pane-hidden" "calibrate")
(check (not (st :monitor)) "leaving the wizard's pane releases the controller")
(check (not (engaged?)) "and drops to passthrough")
(check (nil? cal) "and discards the half-finished run")

(fresh)
(put open-panes "settings" true) # open, but behind another app
(run-command "palette")
(on-event "shown" false)
(check (not (st :modal)) "a hidden prompt cannot eat input")
(table/clear open-panes)

# ---- focus survives conditional nodes

(fresh)
(defn shape [surface]
  (map |(first $) (get-in surfaces [surface 2 2])))
(open-pane "settings")
(def before-shape (shape "pane:settings"))
(on-event "shown" false)
(read-choice "x" ["y"] (fn [_]))
(check= (shape "pane:settings") before-shape "a prompt does not shift pane children")
(put st :modal nil)
(table/clear open-panes)

(def bad (decode-config `{:haptics {:detent "loud" :commit [1]} :aliases {"a" 7} :parked [7]}`))
(check= (get-in bad [:haptics :detent]) @[22 0.22] "bad haptics fall back")
(check= (bad :aliases) @{} "bad aliases are dropped")
(check= (bad :parked) @[] "bad parked entries are dropped")

# ---- classes never share a layer, and equal splits mirror

(defn char-class [a]
  (if (= :key (first a))
    :key
    (let [c (in (in a 1) 0)]
      (cond (and (>= c 97) (<= c 122)) :letter (and (>= c 48) (<= c 57)) :digit :symbol))))

(for nl 4 9
  (for nr 4 9
    (each mirror [true false]
      (fresh)
      (change-config
        (fn [c]
          (put-in c [:layout :mirror] mirror)
          (put-in c [:sticks :left :n] nl)
          (put-in c [:sticks :right :n] nr)))
      (def tag (string nl "x" nr (if mirror " mirrored" "")))
      (check= (audit) @[] (string tag " audit"))
      (def found @{})
      (def classes @{})
      (each name ["input" "more"]
        (eachp [chord a] (keymaps name)
          (def {:btns btns :ls l :rs r} (parse-chord chord))
          (when (and l r)
            (put found (string (first a) (get a 1)) true)
            (def layer (string name "/" (chord-id btns nil nil)))
            (def class (char-class a))
            (when-let [seen (get classes layer)]
              (check= class seen (string tag " " layer " mixes classes")))
            (put classes layer class)
            (def twin (mirror-chord chord))
            (when twin (check= (get-in keymaps [name twin]) a (string tag " twin of " chord)))
            (check (or (nil? twin) (and mirror (= nl nr))) (string tag " has a twin it should not")))))
      (check= (get classes "input/") :letter (string tag " bare sticks are letters"))
      (each k extra-keys (check (get found (string :key (in k 1))) (string tag " cannot press " (in k 1)))))))

(fresh)
(check= (first (row-preview :left 2)) (first (row-preview :right 6)) "east-left reads the same as west-right")
(check= (last (row-preview :left 2)) (last (row-preview :right 6)) "on both lines")
(defn letters-in
  "The bare-stick letters in one wedge."
  [maps side i]
  (def out @{})
  (eachp [chord a] (maps "input")
    (def {:btns btns :ls l :rs r} (parse-chord chord))
    (when (and l r (empty? btns) (= :text (first a)) (= i (if (= side :left) l r)))
      (put out (in a 1) true)))
  out)

(def unmirrored
  (last (build-keymaps (put-in (default-config) [:layout :mirror] false))))
(for i 0 8
  (def now-here (letters-in keymaps :left i))
  (eachk ch (letters-in unmirrored :left i)
    (check (get now-here ch) (string "mirroring moved " ch " out of left group " i)))
  (check= (letters-in keymaps :right (mod (- 8 i) 8)) now-here (string "right group mirrors left " i)))
(each ch ["d" "x" "t"]
  (check (get (letters-in keymaps :left 2) ch) (string ch " is east on the left stick"))
  (check (get (letters-in keymaps :right 6) ch) (string ch " is west on the right stick")))
(each rot [0 22.5]
  (def turned (put-in (default-config) [:sticks :left :rot] rot))
  (put-in turned [:sticks :right :rot] (- rot))
  (change-config (fn [c] (table/clear c) (merge-into c turned)))
  (def [_ to-left] (mirroring config))
  (for i 0 8
    (check= (row-preview :right i) (row-preview :left (in to-left i)) (string "mirror reads the same at " rot "/" i))))
(fresh)
(def before-cal (deep-copy (keymaps "input")))
(set-option [:sticks :left :centers] @[3 49 86 133 184 221 275 311])
(check= (keymaps "input") before-cal "calibrating never moves a letter")

# ---- mirrored binding

(fresh)
(run-command "bind")
(perform "ls:0+rs:5")
(choose :text)
(perform (chord-typing "x"))
(tap "x")
(choose :apply)
(out)
(perform "ls:0+rs:5")
(perform "ls:3+rs:0")
(check= (typed) "xx" "a binding lands on both hands")
(run-command "bind")
(perform "ls:0+rs:1")
(choose :text)
(perform (chord-typing "h"))
(tap "x")
(choose :one)
(check= (get-in config [:keymap "input" "ls:0+rs:1"]) @[:text "h"] "one hand when asked")
(check (nil? (get-in config [:keymap "input" (mirror-chord "ls:0+rs:1")])) "and only one")

# ---- R2 clears

(fresh)
(tap "l1") (tap "r1") (tap "r1")
(tap "r2")
(check (and (empty? (st :oneshot)) (empty? (st :locked))) "R2 clears one-shot and locked modifiers")
(tap "r3") (tap "r2")
(check= (st :mode) "input" "R2 leaves nav")
(each [b prefix] [["l3" "more"] ["start" "leader"]]
  (tap b)
  (check= (st :prefix) prefix (string prefix " is open"))
  (tap "r2")
  (check= (st :prefix) nil (string "R2 leaves " prefix)))
(tap "l1") (tap "l1")
(out)
(def five-chord
  (first (seq [[m c] :in (where-is [:text "5"]) :when (= m "input")] (parse-chord c))))
(perform (chord-id (five-chord :btns) (five-chord :ls) (five-chord :rs)))
(check= (typed) "5" "holding R2 is still a layer")
(check (get-in st [:locked :shift]) "and using it as a layer clears nothing")
(fresh)
(run-command "bind")
(tap "a")
(choose :text)
(tap "l1") (tap "r2")
(check (and (st :modal) (empty? (st :oneshot))) "R2 clears modifiers without closing a prompt")

# ---- the wheels stay up while binding

(each landscape [false true]
  (fresh)
  (on-event "screen" {:width (if landscape 870 411) :landscape landscape})
  (run-command "bind")
  (deflect :left 0)
  (def shown (string/format "%q" (surfaces "ime")))
  (check (and (string/find "wedge" shown) (string/find (color :hot) shown)) "capture shows the wheels")
  (neutral :left)
  (choose :text)
  (check (string/find "wedge" (string/format "%q" (surfaces "ime"))) "text entry shows the wheels"))

(each what [:capture :modal]
  (fresh)
  (open-pane "keymap")
  (on-event "shown" false)
  (if (= what :capture) (capture-chord "x" (fn [_])) (read-text "x" "" (fn [_])))
  (refresh-panes)
  (on-event "screen" {:width 411})
  (check (string/find "wedge" (string/format "%q" (surfaces "pane:keymap"))) (string "a pane's " what " shows the wheels"))
  (on-event "shown" true)
  (check (not (string/find "wedge" (string/format "%q" (surfaces "pane:keymap"))))
         (string "a pane's " what " is not drawn twice"))
  (table/clear open-panes))

(fresh)
(def both-notes (map |($ :text) (assess (both-hands [["input" (chord-typing "l") [:text "q"]]]))))
(check= (length both-notes) (length (distinct both-notes)) "a mirrored edit says each thing once")

# ---- version 1 configs

(def old-style
  (decode-config
    `{:version 1 :keymap {"input" {"l1+r2+a" [:text "mine"]}}
      :layout {:letters "etaoinsrhldcumfpgwybvkxjqz" :punct ".,'?-!" :symbols "0123456789/:;"}}`))
(check= (get-in old-style [:layout :symbols]) "/:;" "migration moves digits out of symbols")
(check= (get-in old-style [:layout :digits]) "0123456789" "into their own class")
(check= (get-in old-style [:keymap "input" "l1+r2+a"]) @[:text "mine"] "and keeps bindings")
(check= (get-in old-style [:layout :mirror]) true "and mirrors")
(check= (old-style :version) 2 "and is version 2")

# ---- the documentation is true

(def lisp-doc (string/replace-all "\r" "" (slurp "docs/lisp.md")))

(fresh)
(var examples 0)
(each chunk (array/slice (string/split "```janet\n" lisp-doc) 1)
  (def src (string/slice chunk 0 (string/find "```" chunk)))
  (++ examples)
  (def [ok err] (protect (lisp-eval src "docs")))
  (check ok (string "docs example " examples ": " err)))
(each name ["shrug" "counter" "battery-card" "hud" "remind" "sign-off" "terminal-mode"
            "insert-file" "media-volume"]
  (def [ok err] (protect (run-command name)))
  (check ok (string "docs command " name ": " err))
  (put st :modal nil))
(advance 5100)

(def reference (string/slice lisp-doc (string/find "## Reference" lisp-doc)))
(var documented 0)
(each chunk (array/slice (string/split "| `(" reference) 1)
  (def name (first (string/split " " (string/replace-all ")" " " chunk))))
  (++ documented)
  (check (get root-env (symbol name)) (string "docs list a missing function: " name)))
(check (> documented 60) "the API reference was found")
(table/clear open-panes)

# ---- cost of one input sample

(fresh)
(def t0 (os/clock :monotonic))
(for i 0 50000
  (on-event "axes" (+ clock i) (* 0.1 (math/sin i)) 0 0 0 0 0 0 0))
(def per (/ (* 1e6 (- (os/clock :monotonic) t0)) 50000))
(check (< per 100) (string "sample cost " per "us"))

(printf "%d checks, %d physical gestures, %.1f us per input sample" checks gestures per)
(if (empty? failures)
  (print "PASS")
  (do
    (each f (array/slice failures 0 (min 30 (length failures))) (print "FAIL " (truncate f 400)))
    (errorf "%d failed" (length failures))))

# The modal chord engine.
#
#   passthrough  only wake chords are watched; everything else reaches the app
#   engaged      controller input is Radiin's
#   modal        a minibuffer prompt owns the fixed buttons; chords type into it
#   capture      the next chord is reported to whoever asked, not executed
#   monitor      raw input goes to a wizard (calibration, button identify)

(def st
  @{:mode "input" :prefix nil
    :manual nil :editor false :was-engaged false
    :secure false :package nil :ime false :shown false :devices @[]
    :down @{}        # physical button -> logical name
    :swallowed @{}   # physical buttons whose press we consumed
    :held @{}        # logical hold-buttons taking part in chords
    :used true :press-at 0
    :axes @{:lx 0 :ly 0 :rx 0 :ry 0 :lt 0 :rt 0}
    :ls nil :rs nil :ls-used true :rs-used true :paired false
    :oneshot @{} :locked @{}
    :modal nil :capture nil :monitor nil :recording nil :message nil
    :dirty true :dirty-panes true})

(def recognizers {:left (rd/stick) :right (rd/stick)})
(def stick-keys {:left [:ls :ls-used :lx :ly] :right [:rs :rs-used :rx :ry]})

(defn refresh []
  (put st :dirty true))

(defn refresh-panes []
  (put st :dirty true)
  (put st :dirty-panes true))

# ---- feedback

(defn feedback
  "Rumble one of the configured patterns. side picks the motor under that thumb."
  [kind &opt side]
  (def h (config :haptics))
  (when (h :enabled)
    (when-let [[ms amp] (get h kind)]
      (host :rumble ms (clamp (* amp (h :gain)) 0 1) (or side :both) (truthy? (h :phone))))))

(var message-timer nil)

(defn flash
  "Show a line in the overlay status strip."
  [text &opt level]
  (default level :info)
  (put st :message {:text (string text) :level level})
  (cancel-timer message-timer)
  (set message-timer
       (after (if (= level :error) 3500 2200)
              (fn []
                (set message-timer nil)
                (put st :message nil)
                (refresh))))
  (refresh))

(defn report-error [where err]
  (def text (string where ": " err))
  (host :log text)
  (feedback :error)
  (flash text :error))

# ---- modes

(defn auto-engaged? []
  (truthy? (and (get-in config [:behavior :auto-engage]) (st :editor))))

(defn input-active? []
  (if (nil? (st :manual)) (auto-engaged?) (st :manual)))

(defn engaged? []
  (truthy? (or (st :modal) (st :capture) (st :monitor) (input-active?))))

(defn base-mode []
  (if (st :modal) "input" (if (get keymaps (st :mode)) (st :mode) "input")))

(defn current-map []
  # While capturing, which-key previews the keymap being bound into.
  (or (st :prefix) (get-in st [:capture :map]) (base-mode)))

(defn held-list []
  (sort-buttons (keys (st :held))))

(var repeat-timer nil)
(var repeat-owner nil)
(var dwell-timer nil)
(var escape-timer nil)
(def deadline-timers @{})

(defn stop-repeat [&opt owner]
  (when (or (nil? owner) (= owner repeat-owner))
    (cancel-timer repeat-timer)
    (set repeat-timer nil)
    (set repeat-owner nil)))

(defn reset-transient
  "Forget the chord in progress. Physical state is left alone."
  []
  (stop-repeat)
  (cancel-timer dwell-timer)
  (set dwell-timer nil)
  (each side [:left :right]
    (cancel-timer (get deadline-timers side))
    (put deadline-timers side nil)
    (rd/stick-reset (recognizers side)))
  (table/clear (st :held))
  (merge-into st {:used true :ls-used true :rs-used true :paired false})
  (put st :ls nil)
  (put st :rs nil)
  (put st :prefix nil)
  (refresh))

(defn sync-engaged
  "Notice transitions between passthrough and engaged."
  []
  (def on (engaged?))
  (when (not= on (st :was-engaged))
    (put st :was-engaged on)
    (reset-transient)
    (unless on
      (table/clear (st :oneshot))
      (table/clear (st :locked)))
    (run-hooks :engaged on)
    (refresh)))

(defn set-input
  "Turn input mode on or off. Falls back to automatic when that agrees."
  [on]
  (put st :manual (if (= on (auto-engaged?)) nil on))
  (feedback :engaged)
  (flash (if on "Input on" "Passthrough"))
  (when (and on (st :ime) (not (st :shown))) (host :show-self))
  (sync-engaged))

(defn set-mode [name]
  (unless (get keymaps name) (errorf "no keymap named %s" name))
  (put st :mode name)
  (put st :prefix nil)
  (feedback :lock)
  (run-hooks :mode name)
  (refresh))

# ---- output

(defn active-mods [extra]
  (filter |(or (has-item? extra $) (get (st :oneshot) $) (get (st :locked) $)) all-mods))

(defn consume-oneshot []
  (unless (empty? (st :oneshot))
    (table/clear (st :oneshot))
    (refresh)))

(defn cycle-mod
  "Tap once for one-shot, again to lock, again to clear."
  [m]
  (def {:oneshot once :locked lock} st)
  (cond
    (get lock m) (do (put lock m nil) (feedback :mod))
    (get once m) (do (put once m nil) (put lock m true) (feedback :lock))
    (do (put once m true) (feedback :mod)))
  (refresh))

(defn toggle-lock [m]
  (def lock (st :locked))
  (put lock m (if (get lock m) nil true))
  (put (st :oneshot) m nil)
  (feedback :lock)
  (refresh))

(defn record-step [step]
  (when-let [r (st :recording)]
    (if (st :secure)
      (flash "Not recording in a secure field")
      (array/push r step))))

(defn minibuffer-input
  "Redefined by the minibuffer: receives text and keys while a prompt is open."
  [kind value mods]
  nil)

(defn emit-key [spec &opt extra]
  (default extra [])
  (def k (parse-key spec))
  (def mods (active-mods (array/concat @[] (k :mods) extra)))
  (cond
    (st :modal) (minibuffer-input :key (k :name) mods)
    (do
      (if (k :code)
        (host :key (k :code) mods)
        (host :char-key (k :char) mods))
      (record-step [:key (string ;(map |(get mod-prefix $) mods) (k :name))])))
  (consume-oneshot))

(defn emit-text [text &opt extra]
  (default extra [])
  (def mods (active-mods extra))
  (def commanding (some |(not= $ :shift) mods))
  (if (and commanding (= 1 (length text)))
    (emit-key (case text " " "SPC" "\n" "RET" "\t" "TAB" text) mods)
    (do
      (def out (if (has-item? mods :shift) (upper-glyphs text) text))
      (if (st :modal)
        (minibuffer-input :text out mods)
        (do
          (host :commit out)
          (record-step [:text out])))
      (consume-oneshot))))

(defn execute
  "Run an action."
  [action &opt mods depth]
  (default mods [])
  (default depth 0)
  (when (> depth 16) (error "macro recursion is too deep"))
  (def kind (first action))
  (def v (get action 1))
  (case kind
    :text (emit-text v mods)
    :key (emit-key v mods)
    :mod (cycle-mod v)
    :lock (toggle-lock v)
    :map (do
           (unless (get keymaps v) (errorf "no keymap named %s" v))
           (put st :prefix v)
           (feedback :mod)
           (refresh))
    :mode (set-mode v)
    :cmd (do
           (run-command v ;(slice action 2))
           (refresh-panes))
    :lisp (lisp-eval v "binding")
    :wait nil
    :seq (do
           (def steps (array ;(slice action 1)))
           (defn continue-from [i]
             (when (< i (length steps))
               (def step (in steps i))
               (if (= :wait (first step))
                 (after (get step 1)
                        (fn []
                          (try (continue-from (+ i 1))
                            ([err] (report-error "macro" err)))))
                 (do
                   (execute step mods (+ depth 1))
                   (continue-from (+ i 1))))))
           (continue-from 0))
    (errorf "bad action %q" action)))

(defn mask-secure?
  "Should the overlay avoid revealing what is being typed?"
  []
  (truthy? (and (st :secure) (not (st :modal)) (not (st :capture))
                (get-in config [:overlay :mask-secure]))))

(defn invoke
  "Execute a resolved chord, with feedback."
  [r &opt side quiet]
  (def {:action action :mods mods} r)
  (when (and (st :prefix) (not= :mod (first action)))
    (put st :prefix nil))
  (try
    (do
      (execute action mods)
      (unless quiet
        (when (has-item? [:text :key :seq :lisp :cmd] (first action)) (feedback :commit side)))
      # Never hand what is typed into a secure field to hooks or the screen.
      (unless (st :secure) (run-hooks :action r)))
    ([err] (report-error (if (st :secure) "action" (action-describe action)) err)))
  (refresh))

(defn unbound [btns ls rs]
  (feedback :error)
  (put st :prefix nil)
  (flash (if (st :secure)
           "Unbound chord"
           (string (chord-title (chord-id btns ls rs)) " is unbound"))
         :error))

# ---- chords

(defn resolve-here [btns ls rs]
  (resolve-chord (current-map) (base-mode) btns ls rs))

(defn commit-pair
  "Both sticks latched and not yet committed: fire."
  [&opt side]
  (cancel-timer dwell-timer)
  (set dwell-timer nil)
  (def {:ls ls :rs rs} st)
  (when (and ls rs (not (st :paired)))
    (merge-into st {:paired true :ls-used true :rs-used true :used true})
    (def btns (held-list))
    (if-let [r (resolve-here btns ls rs)]
      (invoke r side)
      (unbound btns ls rs))))

(defn arm-dwell []
  (cancel-timer dwell-timer)
  (set dwell-timer nil)
  (when (and (= :engage (get-in config [:behavior :commit]))
             (st :ls) (st :rs) (not (st :paired)))
    (set dwell-timer
         (after (get-in config [:tuning :dwell-ms])
                (fn [] (set dwell-timer nil) (commit-pair))))))

(defn fire-single [side sector]
  (def ls (when (= side :left) sector))
  (def rs (when (= side :right) sector))
  (def btns (held-list))
  (when-let [r (resolve-here btns ls rs)]
    (put st :used true)
    (invoke r side)))

(defn tap-action
  ``What tapping held buttons does. The clear tap also works inside prefixes
  and modes that leave it unbound: it is the way out of them.``
  [btns ls rs]
  (def chord (chord-id btns ls rs))
  (if-let [[action] (lookup (current-map) chord)]
    action
    (when-let [[action] (lookup "input" chord)]
      (when (and (= :cmd (first action)) (= "clear-state" (get action 1))) action))))

# ---- capture

(defn capture-size []
  (+ (length (st :held)) (if (st :ls) 1 0) (if (st :rs) 1 0)))

(defn capture-grow []
  (when-let [cap (st :capture)]
    (def n (capture-size))
    (when (and (> n 0) (>= n (cap :size)))
      (put cap :size n)
      (put cap :chord (chord-id (held-list) (st :ls) (st :rs))))))

(defn capture-finish []
  (when-let [cap (st :capture)]
    (when (and (cap :chord) (zero? (capture-size)))
      (put st :capture nil)
      (put st :used true)
      (feedback :commit)
      (try ((cap :done) (cap :chord))
        ([err] (report-error "capture" err)))
      (sync-engaged)
      (refresh-panes))))

(defn capture-chord
  "(capture-chord title f): call f with the next chord performed. map is what which-key previews."
  [title done &opt map-name]
  (put st :capture @{:title title :done done :size 0 :map map-name})
  (reset-transient)
  (when (and (st :ime) (not (st :shown))) (host :show-self))
  (sync-engaged)
  (refresh-panes))

# ---- sticks

(defn stick-change [side sector]
  (def [k used-k] (stick-keys side))
  (def other (if (= side :left) :right :left))
  (def [other-k] (stick-keys other))
  (def before (st k))
  (when (not= before sector)
    (cond
      (st :monitor) (put st k sector)

      (st :capture)
      (do
        (put st k sector)
        (when sector (feedback :detent side) (capture-grow))
        (capture-finish))

      sector
      (do
        (put st k sector)
        (when (nil? before)
          (put st used-k false)
          # A layer you steered with is no longer a tap.
          (put st :used true)
          (put st :paired false))
        (feedback :detent side)
        (arm-dwell))

      (do
        # Neutral: the sector it is leaving is still latched while we commit.
        (cond
          (st other-k) (commit-pair side)
          (not (st used-k)) (fire-single side before))
        (put st k nil)
        (put st used-k true)))
    # A wizard needs the sticks; anyone else would be reading a password.
    (when (or (st :monitor) (not (st :secure))) (run-hooks :sector side sector))
    (refresh)))

(defn schedule-deadline [side t]
  (def r (recognizers side))
  (cancel-timer (get deadline-timers side))
  (put deadline-timers side nil)
  (when-let [due (rd/stick-deadline r)]
    (put deadline-timers side
         (after (+ 1 (- due t))
                (fn []
                  (put deadline-timers side nil)
                  (when (engaged?) (stick-change side (rd/stick-tick r (now)))))))))

(defn stick-sample [side x y t]
  (def r (recognizers side))
  (stick-change side (rd/stick-feed r x y t))
  (when (or (rd/stick-deadline r) (get deadline-timers side))
    (schedule-deadline side t)))

# ---- buttons

(def modal-buttons
  {:choice {"a" :accept "x" :accept "start" :accept "b" :back "select" :cancel
            "up" :prev "down" :next "left" :page-up "right" :page-down}
   :text {"a" :space "x" :accept "start" :accept "b" :back "select" :cancel
          "up" :prev "down" :next}})

(defn modal-key
  "The minibuffer's fixed buttons, so no rebinding can lock you out of it."
  [b]
  (when-let [m (st :modal)]
    (when (empty? (st :held))
      (get-in modal-buttons [(m :kind) b]))))

(defn start-repeat [b r]
  (stop-repeat)
  (when (has-item? [:text :key] (first (r :action)))
    (set repeat-owner b)
    (defn again []
      (set repeat-timer
           (after (get-in config [:tuning :repeat-ms])
                  (fn []
                    (invoke r nil true)
                    (again)))))
    (set repeat-timer
         (after (get-in config [:tuning :repeat-delay])
                (fn []
                  (invoke r nil true)
                  (again))))))

(defn fire-trigger
  "A button that fires on press, qualified by whatever is held."
  [b]
  (when (and (st :ls) (st :rs)) (commit-pair)) # rollover: the chord came first
  (def btns (array/push (array ;(held-list)) b))
  (def {:ls ls :rs rs} st)
  (var r nil)
  (when (not= (nil? ls) (nil? rs))
    (when-let [[action] (lookup (current-map) (chord-id btns ls rs))]
      (put st (if ls :ls-used :rs-used) true)
      (set r @{:action action :mods @[]})))
  (unless r (set r (resolve-here btns nil nil)))
  (put st :used true)
  (if r
    (do
      (invoke r)
      (start-repeat b r))
    (unbound btns nil nil)))

(defn engaged-down [b t]
  (stop-repeat)
  (def op (modal-key b))
  (cond
    (st :monitor) nil

    (st :capture)
    (do
      (put (st :held) b true)
      (capture-grow))

    op (minibuffer-input :op op [])

    (get hold-buttons b)
    (do
      (put (st :held) b true)
      (put st :used false)
      (put st :press-at t)
      (feedback :detent))

    (fire-trigger b)))

(defn engaged-up [b t]
  (stop-repeat b)
  (when (get (st :held) b)
    (def btns (held-list))
    (cond
      (st :capture)
      (do
        (put (st :held) b nil)
        (capture-finish))

      (st :monitor) (put (st :held) b nil)

      (do
        (def {:ls ls :rs rs} st)
        (cond
          # Letting go of the layer before the sticks still means that layer.
          (and ls rs (not (st :paired))) (commit-pair)

          (and (not (st :used))
               (<= (- t (st :press-at)) (get-in config [:tuning :tap-ms])))
          (do
            (put st :used true)
            (when-let [action (tap-action btns ls rs)]
              (when ls (put st :ls-used true))
              (when rs (put st :rs-used true))
              (invoke @{:action action :mods @[]}))))
        (put (st :held) b nil)))))

(defn escape-hatch
  "Hard-wired: hold View+Menu for two seconds to get out of anything."
  []
  (set escape-timer nil)
  (each k [:modal :capture :monitor :recording :prefix]
    (put st k nil))
  (put st :mode "input")
  (table/clear (st :oneshot))
  (table/clear (st :locked))
  (put st :manual (if (auto-engaged?) false nil))
  (reset-transient)
  (sync-engaged)
  (feedback :error)
  (flash "Escape hatch: everything cancelled, passthrough")
  (refresh-panes))

(defn watch-escape []
  # The physical signals: renaming a button cannot disarm this.
  (def raws (keys (st :down)))
  (if (and (has-item? raws "select") (has-item? raws "start"))
    (unless escape-timer (set escape-timer (after 2000 escape-hatch)))
    (when escape-timer
      (cancel-timer escape-timer)
      (set escape-timer nil))))

(defn wake-chord
  "In passthrough only global input-toggle chords are ours."
  []
  (when-let [[action] (lookup "global" (chord-id (distinct (values (st :down))) nil nil))]
    (when (and (= :cmd (first action)) (= "input-toggle" (get action 1)))
      action)))

(defn guarded-buttons
  ``Buttons Radiin tells people to press while in passthrough: the wake chord
  and the escape hatch. Android must never turn one of these into another key.``
  []
  (def out @{"select" true "start" true})
  (eachp [chord a] (get keymaps "global" {})
    (when (and (indexed? a) (= :cmd (first a)) (= "input-toggle" (get a 1)))
      (each b ((parse-chord chord) :btns) (put out b true))))
  out)

(def swallowed-fallbacks @{})

(defn fallback
  ``A key Android made up from a button or stick the app ignored. Returns true
  to keep it from the app, which has already had the real event.``
  [from code down]
  (def id (string from "/" code))
  (def guarded (guarded-buttons))
  (def name (get-in config [:aliases from] from))
  (def mine
    (truthy? (or (engaged?)
                 (get guarded from)
                 (get guarded name)
                 (get swallowed-fallbacks id)
                 # Clicking a stick nudges it, and a nudge becomes an arrow key.
                 (some |(get guarded $) (values (st :down))))))
  (put swallowed-fallbacks id (when (and down mine) true))
  mine)

(def default-aliases
  {"axis-l2" "l2" "axis-r2" "r2" "key-l2" "l2" "key-r2" "r2"
   "hat-up" "up" "hat-down" "down" "hat-left" "left" "hat-right" "right"
   "key-up" "up" "key-down" "down" "key-left" "left" "key-right" "right"})

(defn button
  "A physical button edge. Returns true when the app must not see it."
  [raw down t]
  (def was (get (st :down) raw))
  (cond
    (and down was) (truthy? (get (st :swallowed) raw))
    (and (not down) (not was))
    (do
      (def mine (truthy? (get (st :swallowed) raw)))
      (put (st :swallowed) raw nil)
      mine)
    (do
      (def name (or was (get-in config [:aliases raw]) (get default-aliases raw) raw))
      (put (st :down) raw (when down name))
      (watch-escape)
      (var mine false)
      (def on (engaged?))
      (when-let [m (st :monitor)]
        (when-let [f (get m :button)] (f raw name down t)))
      (cond
        down
        (if on
          (do
            (engaged-down name t)
            (set mine true))
          (when-let [action (wake-chord)]
            (invoke @{:action action :mods @[]})
            (set mine true)))
        (do
          (set mine (truthy? (get (st :swallowed) raw)))
          (when on (engaged-up name t))))
      (put (st :swallowed) raw (when (and down mine) true))
      (sync-engaged)
      (refresh)
      mine)))

(defn trigger-axis [raw value t]
  (def {:trigger-press press :trigger-release release} (config :tuning))
  (if (get (st :down) raw)
    (when (< value release) (button raw false t))
    (when (>= value press) (button raw true t))))

(defn hat-axis [neg pos value t]
  (each [raw on] [[neg (< value -0.5)] [pos (> value 0.5)]]
    (when (not= on (truthy? (get (st :down) raw)))
      (button raw on t))))

(defn axes
  "One joystick sample. Returns true when the app must not see it."
  [t lx ly rx ry lt rt hx hy]
  (def ax (st :axes))
  (merge-into ax {:lx lx :ly ly :rx rx :ry ry :lt lt :rt rt})

  # Triggers and hat first, so a layer pressed in the same sample applies.
  (trigger-axis "axis-l2" lt t)
  (trigger-axis "axis-r2" rt t)
  (hat-axis "hat-left" "hat-right" hx t)
  (hat-axis "hat-up" "hat-down" hy t)

  (def on (engaged?))
  (when on
    (when-let [m (st :monitor)]
      (when-let [f (get m :axes)] (f t ax)))
    (stick-sample :left lx ly t)
    (stick-sample :right rx ry t))
  on)

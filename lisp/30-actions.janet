# Actions are plain data, so they can be recorded, saved and diffed:
#
#   [:text "x"]        [:key "C-x"]       [:mod :super]     [:lock :shift]
#   [:map "more"]      [:mode "nav"]      [:cmd "palette"]  [:lisp "(toast :hi)"]
#   [:wait 200]        [:seq action ...]

(def all-mods [:ctrl :alt :super :shift])
(def mod-prefix {:ctrl "C-" :alt "M-" :super "s-" :shift "S-"})
(def mod-names {:ctrl "Ctrl" :alt "Alt" :super "Super" :shift "Shift"})
(def prefix-mod {"C-" :ctrl "M-" :alt "s-" :super "S-" :shift})

# name -> [KeyEvent suffix, overlay glyph]
(def named-keys
  (merge
    {"RET" ["ENTER" "⏎"]
     "TAB" ["TAB" "⇥"]
     "SPC" ["SPACE" "␣"]
     "ESC" ["ESCAPE" "Esc"]
     "DEL" ["DEL" "⌫"]
     "<delete>" ["FORWARD_DEL" "⌦"]
     "<left>" ["DPAD_LEFT" "←"]
     "<right>" ["DPAD_RIGHT" "→"]
     "<up>" ["DPAD_UP" "↑"]
     "<down>" ["DPAD_DOWN" "↓"]
     "<home>" ["MOVE_HOME" "Home"]
     "<end>" ["MOVE_END" "End"]
     "<prior>" ["PAGE_UP" "PgUp"]
     "<next>" ["PAGE_DOWN" "PgDn"]
     "<insert>" ["INSERT" "Ins"]}
    (tabseq [i :range-to [1 12]] (string "<f" i ">") [(string "F" i) (string "F" i)])))

(defn parse-key
  "Emacs kbd syntax for one key: \"C-M-x\", \"s-SPC\", \"<f5>\"."
  [spec]
  (def mods @[])
  (var rest spec)
  (var more true)
  (while more
    (set more false)
    (when (> (length rest) 2)
      (when-let [m (get prefix-mod (string/slice rest 0 2))]
        (unless (has-item? mods m) (array/push mods m))
        (set rest (string/slice rest 2))
        (set more true))))
  (cond
    (get named-keys rest) {:mods mods :code (first (get named-keys rest)) :name rest}
    (= 1 (length (glyphs rest))) {:mods mods :char rest :name rest}
    (errorf "unknown key %j (try C-x, M-RET, s-SPC, <f5>)" spec)))

(defn key-title [spec]
  (def [ok k] (protect (parse-key spec)))
  (if ok
    (string ;(map |(get mod-prefix $) (k :mods))
            (if-let [named (get named-keys (k :name))] (last named) (k :name)))
    spec))

(defn upper-glyphs [s]
  (string/ascii-upper s))

(def cmd-labels {"overlay-toggle" "keys" "nav-toggle" "nav" "input-toggle" "input" "clear-state" "clear"})

(defn action-title
  "Short label for a wedge."
  [a &opt mods]
  (default mods [])
  (def kind (get a 0))
  (def v (get a 1))
  (def base
    (case kind
      :text (cond
              (= v " ") "␣"
              (= v "\n") "⏎"
              (truncate v 9))
      :key (key-title v)
      :mod (get mod-names v)
      :lock (string (get mod-names v) " lock")
      :map (string v "…")
      :mode (string "‹" v "›")
      :cmd (get cmd-labels v (truncate v 16))
      :lisp "λ"
      :wait (string v "ms")
      :seq (let [steps (slice a 1)]
             (if (all |(= :text (first $)) steps)
               (truncate (string ;(map |(get $ 1) steps)) 9)
               (string "▶" (length steps))))
      "?"))
  (cond
    (and (= kind :key) (= v "TAB") (deep= (freeze (array ;mods)) (freeze @[:shift]))) "⇤"
    (empty? mods) base
    (not (has-item? [:text :key] kind)) base
    (and (= kind :text) (all |(= $ :shift) mods)) (upper-glyphs base)
    (string ;(map |(get mod-prefix $) (filter |(has-item? mods $) all-mods)) base)))

(defn action-describe
  "Full sentence for prompts and lists."
  [a]
  (cond
    (nil? a) "nothing"
    (= a :unbound) "unbound"
    (let [v (get a 1)]
      (case (first a)
        :text (string "type “" v "”")
        :key (string "press " (key-title v))
        :mod (string (get mod-names v) " (hold, or tap for one-shot)")
        :lock (string "lock " (get mod-names v))
        :map (string "prefix keymap " v)
        :mode (string "switch to mode " v)
        :cmd (string "run " v)
        :lisp (string "eval " (truncate v 40))
        :wait (string "wait " v " ms")
        :seq (string "macro: " (truncate (string/join (map |(action-title $) (slice a 1)) " ") 40))
        "invalid"))))

(defn same-action? [a b]
  (= (freeze a) (freeze b)))

(defn compact-steps
  "Merge adjacent text steps of a recorded macro."
  [steps]
  (def out @[])
  (each s steps
    (def prev (last out))
    (if (and prev (= :text (first prev)) (= :text (first s)))
      (put out (- (length out) 1) [:text (string (in prev 1) (in s 1))])
      (array/push out (tuple ;s))))
  out)

(defn steps->action [steps]
  (def compacted (compact-steps steps))
  (if (= 1 (length compacted))
    (first compacted)
    [:seq ;compacted]))

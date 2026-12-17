# Effective keymaps, chord resolution, rebinding and conflict analysis.

(var keymaps @{})     # generated layout with the user's overrides applied
(var generated @{})   # generated layout alone
(var hold-buttons @{}) # buttons that wait for release instead of firing on press

(def builtin-parents {"input" "global" "nav" "input"})

(defn map-parent [name]
  (or (get builtin-parents name) (get-in config [:maps name :parent])))

(defn map-chain [name]
  (def out @[])
  (var m name)
  (while (and m (not (has-item? out m)))
    (array/push out m)
    (set m (map-parent m)))
  out)

(defn map-names []
  (sort (keys keymaps)))

(defn build-keymaps [c]
  (def gen (generate-layout c))
  (def eff (deep-copy gen))
  (eachk name (c :maps)
    (unless (get eff name) (put eff name @{})))
  (eachp [name binds] (c :keymap)
    (unless (get eff name) (put eff name @{}))
    (def m (get eff name))
    (eachp [chord action] binds
      (put m chord (if (indexed? action) (deep-copy action) action))))
  [gen eff])

(defn derive-holds
  "A button waits for release when some binding needs it held."
  [maps]
  (def holds (tabseq [b :in base-holds] b true))
  (eachp [_ m] maps
    (eachp [chord action] m
      (unless (= action :unbound)
        (def {:btns btns :ls ls :rs rs} (parse-chord chord))
        (def others (without btns base-holds))
        (when (or (> (length others) 1)
                  (and ls rs)
                  (and (indexed? action) (= :mod (first action)) (not (or ls rs))))
          (each b others (put holds b true))))))
  holds)

(var layer-sets @{})   # map -> held-button set -> what lives behind it

(def layer-ranks ["abc" "#+=" "123" "keys"])

(defn action-class
  "Which kind of layer an action makes: one of layer-ranks."
  [a]
  (def v (get a 1))
  (if (and (= :text (first a)) (= 1 (length (glyphs v))))
    (cond
      (string/find v "0123456789") "123"
      (string/find v "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ") "abc"
      (> (length v) 1) "abc" # letters beyond ASCII
      "#+=")
    "keys"))

(defn derive-layers [maps]
  (tabseq [[name m] :pairs maps]
    name (do
           (def sets @{})
           (eachp [chord action] m
             (def {:btns btns :ls ls :rs rs} (parse-chord chord))
             (when (and (not= action :unbound) (or ls rs) (not (empty? btns)))
               (def id (chord-id btns nil nil))
               (def class (action-class action))
               (def old (get sets id))
               (when (or (nil? old) (< (index-of class layer-ranks) (index-of old layer-ranks)))
                 (put sets id class))))
           sets)))

(defn rebuild-keymaps []
  (def [gen eff] (build-keymaps config))
  (set generated gen)
  (set keymaps eff)
  (set layer-sets (derive-layers eff))
  (set hold-buttons (derive-holds eff)))

(defn layer-name
  "What kind of stick chords live behind these held buttons, if any."
  [map-name btns]
  (def id (chord-id btns nil nil))
  (var found nil)
  (each name (map-chain map-name)
    (when-let [class (get-in layer-sets [name id])]
      (set found class)
      (break)))
  found)

(defn lookup
  "[action map-it-came-from], or nil."
  [map-name chord &opt maps]
  (default maps keymaps)
  (var hit nil)
  (each name (map-chain map-name)
    (when-let [a (get-in maps [name chord])]
      (set hit [a name])
      (break)))
  (when (and hit (not= :unbound (first hit))) hit))

(defn subsets
  "Non-empty subsets, largest first."
  [xs]
  (def n (length xs))
  (def out @[])
  (when (<= n 8)
    (for mask 1 (math/pow 2 n)
      (array/push out [mask (seq [i :range [0 n]
                                  :when (not= 0 (band mask (blshift 1 i)))]
                              (in xs i))])))
  # sort is unstable, and equal-sized combinations must always rank the same.
  (map last (sort-by (fn [[mask combo]] [(- (length combo)) mask]) out)))

(defn mod-of
  "The modifier a set of held buttons stands for, if it does."
  [mode btns &opt maps]
  (when-let [[action] (lookup mode (chord-id btns nil nil) maps)]
    (when (= :mod (first action)) (get action 1))))

(defn resolve-chord
  ``What a chord means. An exact binding wins; otherwise held buttons that
  are bound to modifiers peel off, largest combination first, so L1+L2 bound
  to Super turns L1+L2+<x> into Super-x. The first combination to match is
  the only reading: if Super-<x> means nothing, it is not retried as Shift.``
  [map-name mode btns ls rs &opt maps]
  (default maps keymaps)
  (def chord (chord-id btns ls rs))
  (if-let [[action from] (lookup map-name chord maps)]
    @{:action action :mods @[] :chord chord :from from}
    (do
      (var found nil)
      (each combo (subsets btns)
        (def rest (without btns combo))
        (when (or ls rs (not (empty? rest)))
          (when-let [m (mod-of mode combo maps)]
            (when-let [inner (resolve-chord map-name mode rest ls rs maps)]
              (array/push (inner :mods) m)
              (set found inner))
            (break))))
      found)))

(defn held-mods
  "Modifiers implied by the buttons held right now, for which-key."
  [mode btns]
  (var left (array ;btns))
  (def out @[])
  (var again true)
  (while again
    (set again false)
    (each combo (subsets left)
      (when-let [m (mod-of mode combo)]
        (array/push out m)
        (set left (without left combo))
        (set again true)
        (break))))
  [out left])

(defn chord-title [chord]
  (def {:btns btns :ls ls :rs rs} (parse-chord chord))
  (def parts (map button-name btns))
  (each [side i] [[:left ls] [:right rs]]
    (when i
      (def centers (centers-of (get-in config [:sticks side])))
      (array/push parts (if (< i (length centers))
                          (sector-name side (in centers i))
                          (string (if (= side :left) "L" "R") "#" i " (gone)")))))
  (if (empty? parts) "(none)" (string/join parts " ")))

(defn where-is
  "Every [map chord] bound to an action."
  [action &opt maps]
  (default maps keymaps)
  (sort (seq [[name m] :pairs maps
              [chord a] :pairs m
              :when (and (not= a :unbound) (same-action? a action))]
          [name chord])))

# ---- editing

(defn same-as-generated? [gen name chord action]
  (def g (get-in gen [name chord]))
  (if (= action :unbound)
    (nil? g)
    (and g (same-action? g action))))

(defn with-edits
  "A copy of config with [map chord action] edits. action nil means reset to default."
  [c edits]
  (def out (deep-copy c))
  (def gen (generate-layout out))
  (each [name chord action] edits
    (unless (get-in out [:keymap name]) (put-in out [:keymap name] @{}))
    # A nested unbind must still mask whatever the parent binds.
    (def masks-parent
      (and (= action :unbound)
           (map-parent name)
           (lookup (map-parent name) chord)))
    (put-in out [:keymap name chord]
            (cond
              (nil? action) nil
              masks-parent :unbound
              (same-as-generated? gen name chord action) nil
              (= action :unbound) :unbound
              (deep-copy action)))
    (when (empty? (get-in out [:keymap name])) (put-in out [:keymap name] nil)))
  out)

(defn bind-all [edits]
  (change-config
    (fn [c]
      (put c :keymap ((with-edits c edits) :keymap)))))

(defn bind
  "(bind \"input\" \"l1+l2\" [:mod :super])"
  [name chord action]
  (unless (or (nil? action) (= action :unbound) (valid-action? action))
    (errorf "not an action: %q" action))
  (bind-all [[name chord action]]))

(defn unbind [name chord]
  (bind name chord :unbound))

# ---- conflicts

(def critical
  # [map, command, why]
  [["global" "input-toggle" "there would be no way to toggle input mode while it is off"]
   ["input" "input-toggle" "input mode could not be turned off"]
   ["input" "palette" "the palette, your way back from any mistake, would be unreachable"]])

(defn producible?
  "Can any physical signal still act as this button, given the renames?"
  [b]
  (def aliases (config :aliases))
  (or (nil? (get aliases b)) (has-item? (values aliases) b)))

(defn command-reachable? [maps name cmd]
  (var found false)
  (each m (map-chain name)
    (eachp [chord a] (get maps m {})
      (when (and (indexed? a) (= :cmd (first a)) (= cmd (get a 1))
                 (all producible? ((parse-chord chord) :btns)))
        (def hit (lookup name chord maps))
        (when (and hit (same-action? (first hit) a))
          # Reaching it only through a prefix would not survive a broken prefix key.
          (set found true)))))
  found)

(defn typable
  "Set of single characters reachable in a keymap set."
  [maps]
  (def out @{})
  (each name ["input" "more"]
    (eachp [_ a] (get maps name {})
      (when (and (indexed? a) (= :text (first a)) (= 1 (length (glyphs (get a 1)))))
        (put out (get a 1) true))))
  out)

(defn note [level text]
  {:level level :text text})

(defn assess
  ``Everything worth telling the user before applying edits.
  :error blocks, :warn needs a look, :info is context.``
  [edits]
  (def notes @[])
  (def next-config (with-edits config edits))
  (def [_ after] (build-keymaps next-config))

  (each [name cmd why] critical
    (when (and (command-reachable? keymaps name cmd)
               (not (command-reachable? after name cmd)))
      (array/push notes (note :error (string "Blocked: " why)))))

  (each [name chord action] edits
    (def bound? (and action (not= action :unbound)))
    (def title (chord-title chord))
    (def {:btns btns :ls ls :rs rs} (parse-chord chord))

    (each [side i] [[:left ls] [:right rs]]
      (when (and bound? i (>= i (get-in config [:sticks side :n])))
        (array/push notes (note :error (string title " does not exist in this split")))))

    (def own (get-in keymaps [name chord]))
    (cond
      (and own (not= own :unbound))
      (unless (and bound? (same-action? own action))
        (array/push notes (note :warn (string "Replaces: " (action-describe own) " (on " title ")"))))

      bound?
      (if-let [[inherited from] (and (map-parent name) (lookup (map-parent name) chord))]
        (array/push notes (note :warn (string "Hides “" (action-describe inherited) "” from " from)))
        (when-let [r (resolve-chord name "input" btns ls rs)]
          (unless (empty? (r :mods))
            (array/push notes
                        (note :warn (string "Takes priority over "
                                            (action-title (r :action) (r :mods))
                                            ", which this chord produced through modifiers")))))))

    (when bound?
      (when (and (= :mod (first action)) (not (or ls rs)) (not (empty? btns)))
        (var explicit 0)
        (var layered 0)
        (eachp [other a] (get keymaps name {})
          (unless (or (= a :unbound) (= other chord))
            (def p (parse-chord other))
            (def obs (p :btns))
            (when (and (not (empty? obs)) (or (p :ls) (p :rs) (> (length obs) 0)))
              (def covers (all |(has-item? obs $) btns))
              (def inside (and (or (p :ls) (p :rs))
                               (< (length obs) (length btns))
                               (all |(has-item? btns $) obs)))
              (cond
                covers (++ explicit)
                inside (++ layered)))))
        (when (> explicit 0)
          (array/push notes (note :warn (string explicit " explicit bindings already use " title
                                                " and still win over " (get mod-names (get action 1))))))
        (when (> layered 0)
          (array/push notes (note :warn (string "While all of " title " is held you get "
                                                (get mod-names (get action 1)) ", not the "
                                                layered " chords on the smaller layer")))))

      (when (and (empty? btns) (or ls rs) (not (and ls rs)))
        (array/push notes (note :warn "A single-stick flick also fires if you abandon a chord from there")))

      (when (has-item? btns "guide")
        (array/push notes (note :warn "Android or the controller firmware may keep Guide for itself")))

      (def elsewhere (filter |(not (some (fn [[m c]] (and (= m (first $)) (= c (last $)))) edits))
                             (where-is action)))
      (unless (empty? elsewhere)
        (array/push notes
                    (note :info (string "Also on "
                                        (truncate (string/join (map |(chord-title (last $)) elsewhere) ", ")
                                                  48)))))))

  (def new-holds (derive-holds after))
  (eachk b new-holds
    (unless (get hold-buttons b)
      (array/push notes (note :warn (string (button-name b)
                                            " will fire on release and stop auto-repeating")))))

  (def still (typable after))
  (def lost (sort (seq [ch :keys (typable keymaps) :when (not (get still ch))] ch)))
  (unless (empty? lost)
    (array/push notes (note :warn (string "No longer typable: " (string/join lost " ")))))
  # Both hands of a mirrored edit have much the same to say: say it once.
  (def said @{})
  (filter (fn [n]
            (def text (n :text))
            (unless (get said text) (put said text true) true))
          notes))

(defn blocked? [notes]
  (truthy? (some |(= :error ($ :level)) notes)))

(defn audit
  "Standing problems in the current configuration."
  []
  (def notes @[])
  (def [gen _] (build-keymaps (default-config)))
  (def have (typable keymaps))
  (def wanted (typable gen))
  (each part [:letters :digits :punct :symbols]
    (each ch (glyphs (get-in config [:layout part])) (put wanted ch true)))
  (def lost (sort (seq [ch :keys wanted :when (not (get have ch))] ch)))
  (unless (empty? lost)
    (array/push notes (note :warn (string "Not typable: " (string/join lost " ")))))
  (each [name cmd why] critical
    (unless (command-reachable? keymaps name cmd)
      (array/push notes (note :error why))))
  (eachp [name m] keymaps
    (eachp [chord a] m
      (def {:ls ls :rs rs} (parse-chord chord))
      (when (or (and ls (>= ls (get-in config [:sticks :left :n])))
                (and rs (>= rs (get-in config [:sticks :right :n]))))
        (array/push notes (note :error (string "Unreachable in " name ": " (chord-title chord)))))
      (when (and (indexed? a) (= :map (first a)) (not (get keymaps (get a 1))))
        (array/push notes (note :error (string (chord-title chord) " opens missing keymap " (get a 1)))))
      (when (and (indexed? a) (= :cmd (first a)) (not (get commands (get a 1))))
        (array/push notes (note :warn (string (chord-title chord) " runs unknown command " (get a 1)))))))
  notes)

# ---- splits

(defn remap-split
  ``Change one stick's geometry, moving custom bindings to the nearest new
  angle. When several land on one sector the closest wins and the rest are
  parked for the user to place: nothing is dropped silently.``
  [c side n rot]
  (def stick (get-in c [:sticks side]))
  (def old-centers (array ;(centers-of stick)))
  (def new-centers (even-centers n rot))
  (def field (if (= side :left) :ls :rs))
  (def moved @{})

  (eachp [name binds] (c :keymap)
    (def candidates @{})
    (each chord (sort (keys binds))
      (def action (get binds chord))
      (def p (parse-chord chord))
      (def i (get p field))
      (var target chord)
      (var err 0)
      (when i
        (def angle (if (< i (length old-centers)) (in old-centers i) 0))
        (def [j d] (nearest-center new-centers angle))
        (put p field j)
        (set target (chord-id (p :btns) (p :ls) (p :rs)))
        (set err d))
      (unless (get candidates target) (put candidates target @[]))
      (array/push (get candidates target) [err chord action]))

    (def out @{})
    (eachp [target cs] candidates
      # A masked default never beats a real binding.
      (sort-by |(tuple (if (= :unbound (in $ 2)) 1 0) (in $ 0)) cs)
      (def [_ _ winner] (first cs))
      (put out target winner)
      (each [_ chord action] (array/slice cs 1)
        (unless (= action :unbound)
          (array/push (c :parked) @{:map name :was (chord-title chord) :action action}))))
    (put moved name out))

  (put c :keymap moved)
  (put stick :n n)
  (put stick :rot rot)
  (put stick :centers nil)
  c)

(defn set-split
  "(set-split :left 5) with optional rotation in degrees."
  [side n &opt rot]
  (unless (and (<= min-split n) (<= n max-split) (= n (math/floor n)))
    (errorf "a split is %d to %d" min-split max-split))
  (default rot (get-in config [:sticks side :rot]))
  (change-config |(remap-split $ side n rot)))
